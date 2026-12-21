using System.Globalization;
using System.Security.Cryptography;
using RemotePlay;

namespace NativeCoop;

internal interface IGame
{
    (State? State, Pads Pads, PadCheck Check) Capture(long now);
    void Apply(Pads pads, State? correction);
}

// A pair can verify game state on a real link before installing virtual controllers.
// Keep the read-only path separate from WindowsGame, including during negotiation.
internal sealed class ComparisonGame(Bridge bridge) : IGame
{
    public static byte[] BuildId(byte[] build) => SHA256.HashData((byte[])[.. "compare"u8, .. build]);

    public (State?, Pads, PadCheck) Capture(long now) => (bridge.Read(now), default, new(true, 0));
    public void Apply(Pads pads, State? correction) { }

    public string Status(long now) => bridge.Status(now);

    public static string Compare(State local, State peer)
    {
        if (local.Position is { } a && peer.Position is { } b)
        {
            double distance = Math.Sqrt(a.Zip(b, (x, y) => (x-y)*(x-y)).Sum()) / 100;
            return $"Compared  {local.Context}  {distance:F2} m apart";
        }
        var action = local.Action!;
        int start = local.Battle == null ? 4 : 5;
        int differences = local.Text.Split(' ').Skip(start).Zip(peer.Text.Split(' ').Skip(start)).Count(p => p.First != p.Second);
        return $"Compared  turn {local.Context.Split(' ')[2]}  {action.Owner}  {action.Phase}  {action.Skill}  hit {action.Effect}  differing stat rows {differences}";
    }
}

// Sender ticks and receiver ticks have different origins. Subtracting the
// lowest recent arrival offset cancels that unknown clock difference and
// estimates how far behind a queued snapshot is. Two buckets let it age out.
internal sealed class MovementTiming
{
    const int WindowMs = 5000;
    long bucket = -1;
    long offset = long.MaxValue, priorOffset = long.MaxValue;
    long rtt = long.MaxValue, priorRtt = long.MaxValue;
    public long BaselineRtt => Math.Min(rtt, priorRtt);

    public void Record(long now, Packet peer)
    {
        var next = now / WindowMs;
        if (next != bucket)
        {
            priorOffset = next == bucket + 1 ? offset : long.MaxValue;
            priorRtt = next == bucket + 1 ? rtt : long.MaxValue;
            offset = rtt = long.MaxValue;
            bucket = next;
        }
        offset = Math.Min(offset, now - peer.Tick);
        if (peer.Echo > 0) rtt = Math.Min(rtt, now - peer.Echo);
    }

    public bool Fresh(long now, long senderTick) =>
        now - senderTick - Math.Min(offset, priorOffset) <= 100;
}

internal sealed class Prediction
{
    State? last;
    long when;
    double vx, vy, vz;

    public State Ahead(State current, long timestamp, long roundTrip)
    {
        if (current.Position is not { } p)
        {
            last = null;
            return current;
        }
        if (current.Text != last?.Text)
        {
            long dt = timestamp - when;
            vx = vy = vz = 0;
            if (last?.Position is { } q && last.Context == current.Context && dt is >= 20 and <= 150)
            {
                vx = (p[0] - q[0]) / dt;
                vy = (p[1] - q[1]) / dt;
                vz = (p[2] - q[2]) / dt;
                // Reject teleports and implausible velocities.
                if (vx*vx + vy*vy + vz*vz > 9) vx = vy = vz = 0;
            }
            when = timestamp;
            last = current;
        }
        if (timestamp - when > 80 || (vx == 0 && vy == 0 && vz == 0)) return current;
        double lead = Math.Clamp(roundTrip / 2.0, 0, 75);
        string[] fields = current.Text.Split(' ');
        var next = new[] { p[0]+vx*lead, p[1]+vy*lead, p[2]+vz*lead };
        if (next.Any(x => Math.Abs(x) > 100_000_000)) return current;
        for (int i = 0; i < 3; i++) fields[3+i] = next[i].ToString("F2", CultureInfo.InvariantCulture);
        return current with { Text=string.Join(' ', fields), Position=next };
    }
}

internal sealed record LinkStatus(string Phase, long? RoundTripMs, int LeadMs = 0, string? Windup = null);

// A short, bounded head start for the designated pad. Count each acknowledgement
// once. Echo includes the sender's poll interval, so this is only an estimate.
internal sealed class DefenseTiming
{
    readonly int[] samples = new int[24];
    long echo;
    int index, count;
    internal int LeadMs { get; private set; }

    public void Record(long now, long ack)
    {
        if (ack <= echo || ack > now) return;
        echo = ack;
        if (now - ack > 500) { index = count = LeadMs = 0; return; }
        samples[index] = (int)(now - ack);
        index = (index + 1) % samples.Length;
        count = Math.Min(count + 1, samples.Length);
        if (count < 4) return;
        Span<int> sorted = stackalloc int[count];
        samples.AsSpan(0, count).CopyTo(sorted);
        sorted.Sort();
        int delay = sorted[(count * 9 - 1) / 10] / 2;
        LeadMs = delay < 16 ? 0 : Math.Min(delay, 120);
    }
}

internal sealed class Session(bool host, IGame game, Action<string> log, Action<LinkStatus>? monitor = null,
    CampaignLink? campaign = null, int defender = 0)
{
    volatile bool campaignReady = campaign == null;
    readonly bool compare = game is ComparisonGame;
    readonly Lock gate = new();
    readonly PadLayout layout = (game as IPlayer)?.Layout ?? PadLayout.Pair;
    readonly CombatInput first = new(), second = new();
    readonly CombatAgreement agreement = new();
    PadCheck check = new(true, 0);
    uint seen;
    long hostStartUntil;
    bool blockGuestStart;
    readonly MovementTiming timing = new();
    readonly DefenseTiming defenseTiming = new();
    Prediction prediction = new();
    Packet? remote;
    State? lastBattle;
    long battleArrival;
    long received, lastCapture, lastStatus;
    (State? State, Pads Pads) local;
    string? status;
    string? lastSignal;

    internal void Step(long now, Packet? incoming = null)
    {
        lock (gate)
        {
            if (incoming != null)
            {
                if (incoming.Tick <= (remote?.Tick ?? 0) || incoming.Echo < 0 || incoming.Echo > now ||
                    incoming.Echo < (remote?.Echo ?? 0)) throw new InvalidDataException("Invalid peer clock");
                if (incoming.State?.Battle is { } result)
                {
                    if (!compare && result.Host == host)
                        throw new InvalidDataException("Wrong combat sender");
                    if (result.Defender != 0 && result.Defender != defender)
                        throw new InvalidDataException("Wrong group defender");
                    if (result.Seat > layout.Total)
                        throw new InvalidDataException("Combat controller outside negotiated layout");
                    // Many pad reports can refer to one game-thread observation.
                    // They may neither change that snapshot nor refresh its age.
                    if (lastBattle?.Battle is { } prior && result.Revision <= prior.Revision)
                    {
                        if (result.Revision != prior.Revision || incoming.State.Text != lastBattle.Text)
                            throw new InvalidDataException("Conflicting or stale battle revision");
                    }
                    else
                    {
                        lastBattle = incoming.State;
                        battleArrival = now;
                    }
                }
                if (layout.Multi)
                {
                    if (incoming.Revision < seen || incoming.Seen > check.Revision ||
                        incoming.Seen < (remote?.Seen ?? 0)) throw new InvalidDataException("Invalid controller revision");
                    if (remote != null && incoming.Revision != seen)
                    {
                        ((IPlayer)game).Recheck();
                        lastCapture = 0;
                    }
                    seen = incoming.Revision;
                }
                remote = incoming;
                received = now;
                if (monitor != null) defenseTiming.Record(now, incoming.Echo);
                if (!host && !compare) timing.Record(now, incoming);
            }
            if (now - lastCapture >= 5)
            {
                // Status, revision and buttons come from one poll so a hot-plug
                // cannot combine reports from one assignment with another.
                var sample = game.Capture(now);
                check = layout.Multi ? sample.Check : new(true, 0);
                local = sample.Check.Ready && campaignReady ? (sample.State, sample.Pads) : default;
                lastCapture = now;
            }
            string reason;
            string? signal = null;
            bool synchronized = false, sampling = false, repairing = false;
            Pads input = default;
            bool conflict = !compare && agreement.Blocked(local.State, remote?.State);
            if (remote == null || remote.Echo == 0) reason = "Waiting for peer";
            else if (now - received > 250 || now - remote.Echo > 500) reason = "Link stalled";
            else if (!check.Ready) reason = check.Prompt;
            else if (layout.Multi && (!remote.Ready || remote.Seen != check.Revision)) reason = "Waiting for peer controllers";
            else if (!campaignReady) reason = "Waiting for host checkpoint";
            else if (conflict) reason = "Different combat results. Reload a shared checkpoint";
            else if (local.State == null) reason = game is ComparisonGame check
                ? check.Status(now) : "Local standby. Check F8, game focus, pad and UE4SS.log";
            else if (remote.State == null) reason = "Peer in standby";
            else if (remote.State.Battle != null && now - battleArrival > 250) reason = "Waiting for fresh combat result";
            else if (!compare && local.State.Battle is { } battle && battle.Host != host) reason = "Wrong local combat role";
            else if (local.State.Battle is { Defender: > 0 } active && active.Defender != defender)
                reason = "Wrong local group defender";
            else if (local.State.Battle?.Seat > layout.Total) reason = "Wrong local combat controller";
            else if (!host && !compare && remote.State.Battle != null && !timing.Fresh(now, remote.Tick))
                reason = "Waiting for fresh combat result";
            else
            {
                bool waitingHit = local.State.Battle?.Hit?.Waiting == true || remote.State.Battle?.Hit?.Waiting == true;
                if (!compare) signal = waitingHit ? HitReceipt.Signal(local.State,remote.State) :
                    local.State.WindupSignal(remote.State);
                sampling = !compare && !waitingHit && !local.State.Paused && !remote.State.Paused;
                if (sampling)
                {
                    input = new(first.Sample(now, local.State, remote.State, remote.Pads.First),
                        layout.Count(!host) == 2 ? second.Sample(now, local.State, remote.State, remote.Pads.Second) : default);
                    if (local.State.Battle is { Seat: > 0 } cue)
                        input = layout.Route(!host, cue.Seat, input);
                    // A simultaneous request from opposite PCs reaches each game
                    // in reverse order. Let the host side win close START races.
                    if (host && layout.Multi && local.State.Position != null)
                    {
                        if (local.Pads.Start) hostStartUntil = now + 250;
                        if (!input.Start) blockGuestStart = false;
                        else if (now < hostStartUntil) blockGuestStart = true;
                        if (blockGuestStart) input = input.WithoutStart();
                    }
                }
                synchronized = local.State.Matches(remote.State);
                repairing = !compare && !synchronized &&
                    (host ? remote.State.CanInstall(local.State) : local.State.CanInstall(remote.State));
                reason = waitingHit ? "Waiting for host hit commit" :
                    synchronized ? "Live" : repairing ? "Reconciling host combat result" :
                    local.State.Battle is {} a && remote.State.Battle is {} b && a.SameBattle(b) &&
                    a.Damage!=b.Damage ? "Waiting for damage observations" :
                    local.State.WaitingForLife(remote.State) ? "Waiting for KO or revive effects" :
                    local.State.Battle?.Opening?.Phase == 'x' || remote.State.Battle?.Opening?.Phase == 'x'
                        ? "Missed combat opening" :
                    local.State.Battle?.Opening?.Phase == 'w' || remote.State.Battle?.Opening?.Phase == 'w'
                        ? "Synchronizing combat opening" :
                    local.State.Battle is { } here && remote.State.Battle is { } there && here.SameBattle(there) &&
                    !here.SameCue(there) ? (here.Cue != there.Cue || here.Seat != there.Seat ?
                        "Waiting for matching combat controls" : here.Cue switch
                        {
                            'q' => "Waiting for attack QTE",
                            's' => "Waiting for defense",
                            _ => "Waiting for group defense"
                        }) :
                    "Paused. " + local.State.Difference(remote.State);
            }

            if (monitor != null && (incoming != null || reason != status || signal != lastSignal))
            {
                lastSignal = signal;
                var phase = reason switch
                {
                    "Live" => "live",
                    "Reconciling host combat result" => "combat",
                    "Waiting for KO or revive effects" => "life",
                    "Waiting for damage observations" => "damage",
                    "Waiting for host hit commit" => "hit",
                    "Waiting for group defense" => "defense",
                    "Waiting for matching combat controls" => "cue",
                    "Waiting for attack QTE" => "qte",
                    "Waiting for defense" => "single",
                    "Synchronizing combat opening" => "windup",
                    "Missed combat opening" => "missed",
                    "Different combat results. Reload a shared checkpoint" => "conflict",
                    "Link stalled" => "stalled",
                    "Waiting for peer" => "waiting",
                    "Waiting for peer controllers" => "controllers",
                    _ when !check.Ready => "verify",
                    _ when local.State == null => "standby",
                    _ when remote?.State == null => "peer",
                    _ when local.State.Paused || remote.State.Paused => "paused",
                    _ => "mismatch"
                };
                monitor(new(phase, remote is { Echo: > 0 } && phase != "stalled" ? received - remote.Echo : null,
                    phase is "live" or "combat" or "mismatch" or "windup" ? defenseTiming.LeadMs : 0, signal));
            }
            if (synchronized && !compare)
            {
                var peer = remote!;
                State? target = null;
                if (!host)
                {
                    // Feed the estimator in sender order, including TCP bursts.
                    // Never pull a moving guest back to a delayed world sample.
                    var estimate = prediction.Ahead(peer.State!, peer.Tick, timing.BaselineRtt);
                    if (estimate.Position == null || timing.Fresh(now, peer.Tick)) target = estimate;
                }
                game.Apply(input, target);
            }
            else if (!compare)
            {
                if (status == "Live") prediction = new();
                if (!sampling || repairing)
                {
                    first.Reset();
                    second.Reset();
                    hostStartUntil = 0;
                    blockGuestStart = false;
                }
                game.Apply(default, repairing && !host ? remote!.State : null);
            }
            if (reason != status || (reason == "Live" && now - lastStatus > (compare ? 1000 : 5000)))
            {
                if (reason == "Live")
                {
                    var message = compare
                        ? ComparisonGame.Compare(local.State!, remote!.State!) : $"Live  {local.State!.Context}";
                    log($"{message}  RTT ~{received-remote!.Echo} ms");
                }
                else if (reason == "Link stalled")
                    log($"Link stalled. Last packet {now-received} ms ago, last acknowledgment {now-remote!.Echo} ms old.");
                else log(reason);
                status = reason;
                lastStatus = now;
            }
        }
    }

    public async Task Run(Stream stream, CancellationToken ct)
    {
        using var stop = CancellationTokenSource.CreateLinkedTokenSource(ct);
        var token = stop.Token;
        long start = Environment.TickCount64;
        async Task Receive()
        {
            while (true)
            {
                if (campaign != null) await campaign.Read(stream, token);
                var frame = await Packet.Read(stream, token, layout.Multi ? layout.Count(!host) : 0);
                Step(Environment.TickCount64, frame);
            }
        }

        async Task Send()
        {
            using var timer = new PeriodicTimer(TimeSpan.FromMilliseconds(8));
            Packet? last = null;
            while (await timer.WaitForNextTickAsync(token))
            {
                Packet frame;
                campaign?.Advance(Environment.TickCount64, token);
                lock (gate)
                {
                    long now = Environment.TickCount64;
                    if (campaign != null && campaignReady != campaign.Ready)
                    {
                        campaignReady = campaign.Ready;
                        lastCapture = 0;
                        local = default;
                    }
                    if (now - (received == 0 ? start : received) > 8000) throw new TimeoutException("Peer timed out");
                    Step(now);
                    var advertised = agreement.Outgoing(local.State);
                    frame = new(now, remote?.Tick ?? 0, advertised is { Paused: false } ? local.Pads : default,
                        advertised, check.Revision, seen, check.Ready);
                }
                if (last != null && (frame.Tick == last.Tick || (campaign?.Sending != true && frame.Tick - last.Tick < 40 &&
                    frame.Pads == last.Pads && frame.Revision == last.Revision && frame.Seen == last.Seen &&
                    frame.Ready == last.Ready && frame.State?.Text == last.State?.Text))) continue;
                if (campaign != null) await campaign.Write(stream, token);
                await stream.WriteAsync(frame.Encode(layout.Multi ? layout.Count(host) : 0), token);
                last = frame;
            }
        }

        // Runs independently of either socket direction, even during backpressure.
        async Task Watchdog()
        {
            using var timer = new PeriodicTimer(TimeSpan.FromMilliseconds(50));
            while (await timer.WaitForNextTickAsync(token)) Step(Environment.TickCount64);
        }

        var tasks = new[] { Receive(), Send(), Watchdog() };
        var first = await Task.WhenAny(tasks);
        await stop.CancelAsync();
        try { await Task.WhenAll(tasks); }
        catch { await first; }
        finally { game.Apply(default, null); }
    }
}
