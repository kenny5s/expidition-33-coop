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
        if (local.Screen != null) return $"Compared  {local.Screen}";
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

    double travelX,travelY,travelZ;
    long movingAt;
    public void Reset()
    {
        last=null;
        vx=vy=vz=travelX=travelY=travelZ=0;
    }

    public State Ahead(State current, long timestamp, long roundTrip, State? follower=null)
    {
        if (current.Position is not { } p)
        {
            Reset();
            return current;
        }
        if (current.Text != last?.Text)
        {
            long dt = timestamp - when;
            vx = vy = vz = 0;
            if (last?.Position is { } q && last.Context == current.Context && last.Outcome==current.Outcome &&
                last.Script==null && current.Script==null && dt is >= 20 and <= 150)
            {
                vx = (p[0] - q[0]) / dt;
                vy = (p[1] - q[1]) / dt;
                vz = (p[2] - q[2]) / dt;
                // Reject teleports and implausible velocities.
                double speed2=vx*vx + vy*vy + vz*vz;
                if (speed2 > 9) Reset();
                else if (speed2>0)
                {
                    travelX=vx; travelY=vy; travelZ=vz;
                    movingAt=timestamp;
                }
            }
            else Reset();
            when = timestamp;
            last = current;
        }
        double[] next;
        if (timestamp - when > 80 || (vx == 0 && vy == 0 && vz == 0))
        {
            // A follower can coast past a stop before the stick release
            // arrives. Limit the first backward pulls without slowing down
            // catch-up behind the leader. Lua closes a quarter of this gap.
            if (follower?.Position is not {} local || !follower.Matches(current) ||
                timestamp-movingAt is <0 or >400) return current;
            double x=p[0]-local[0],y=p[1]-local[1],z=p[2]-local[2];
            if (x*travelX+y*travelY+z*travelZ>=0) return current;
            double distance=Math.Sqrt(x*x+y*y+z*z);
            if (distance<=80) return current;
            double gain=80/distance;
            next=[local[0]+x*gain,local[1]+y*gain,local[2]+z*gain];
        }
        else
        {
            double lead = Math.Clamp(roundTrip / 2.0, 0, 75);
            next=[p[0]+vx*lead,p[1]+vy*lead,p[2]+vz*lead];
        }
        string[] fields = current.Text.Split(' ');
        if (next.Any(x => Math.Abs(x) > 100_000_000)) return current;
        for (int i = 0; i < 3; i++) fields[3+i] = next[i].ToString("F2", CultureInfo.InvariantCulture);
        return current with { Text=string.Join(' ', fields), Position=next };
    }
}

internal sealed record LinkStatus(string Phase, long? RoundTripMs, int LeadMs = 0, string? Windup = null,
    string? Permission = null, string? FirstConflict = null, CampaignRoles? Roles = null);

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
    ICampaignTransfer? campaign = null, int defender = 0, string? heroes = null, CampaignReport? report=null,
    RoomPulse? pulse=null,Action<State?>? observe=null)
{
    volatile bool campaignReady = campaign == null;
    readonly bool compare = game is ComparisonGame;
    readonly Lock gate = new();
    readonly PadLayout layout = (game as IPlayer)?.Layout ?? PadLayout.Pair;
    readonly CombatInput first = new(), second = new();
    readonly CombatAgreement agreement = new();
    readonly ChoiceWindow choice = new();
    readonly Transitions transitions = new(campaign!=null && heroes!=null ? new(heroes,defender) : null);
    internal int Verified => transitions.Verified;
    int Party => transitions.Roles?.Party ?? defender;
    int RoleRevision => transitions.Roles?.Revision ?? 0;
    bool CheckDevices => layout.Multi || campaign!=null;
    bool DevicesReady(Packet frame) => !CheckDevices || check.Ready && frame.Ready && frame.Seen==check.Revision;
    bool approved;
    PadCheck check = new(true, 0);
    readonly SharedReaction shared = new();
    Pads outbound;
    uint seen;
    long hostStartUntil;
    bool blockGuestStart;
    readonly MovementTiming timing = new();
    readonly DefenseTiming defenseTiming = new();
    readonly Prediction prediction = new();
    Packet? remote;
    State? lastBattle;
    long battleArrival;
    long received, lastCapture, lastStatus;
    (State? State, Pads Pads) local;
    string? status;
    string? lastSignal, lastPermission;

    // Only direct a player to enter a fight when its number immediately
    // follows their last completed encounter on this exact map and load.
    // In particular, never suggest another fight to a player who just won.
    static string EncounterPhase(State here, State there)
    {
        if (here.MapKey != there.MapKey) return "mismatch";
        var world = here.Position != null ? here : there;
        var battle = here.Position != null ? there : here;
        if (world.Position == null || battle.Battle == null) return "mismatch";
        int last = world.Outcome?.Encounter ?? 0;
        if (battle.Battle.Encounter - 1 == last)
            return here.Position != null ? "enter" : "entering";
        return battle.Battle.Encounter == last ? "finishing" : "mismatch";
    }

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
                    if (result.Defender != 0 && result.Defender != Party ||
                        result.Cue=='i' && (campaign==null || Party!=0 || result.IndividualMask>=(1<<layout.Total)))
                        throw new InvalidDataException("Wrong group defender");
                    if (result.Seat > layout.Total)
                        throw new InvalidDataException("Combat controller outside negotiated layout");
                    // Many pad reports can refer to one game-thread observation.
                    // They may neither change that snapshot nor refresh its age.
                    if (lastBattle?.Battle is { } prior && result.Revision <= prior.Revision)
                    {
                        if (result.Revision != prior.Revision || incoming.State.Wire != lastBattle.Wire)
                            throw new InvalidDataException("Conflicting or stale battle revision");
                    }
                    else
                    {
                        lastBattle = incoming.State;
                        battleArrival = now;
                    }
                }
                // A peer can see both verification receipts one packet before us.
                // Still process that transition, but withhold controls until agreement.
                if (incoming.RoleRevision < (remote?.RoleRevision ?? 0) ||
                    incoming.RoleRevision > RoleRevision + (transitions.Roles==null ? 0 : 1))
                    throw new InvalidDataException("Invalid campaign role revision");
                if (CheckDevices)
                {
                    if (incoming.Revision < seen || incoming.Seen > check.Revision ||
                        incoming.Seen < (remote?.Seen ?? 0)) throw new InvalidDataException("Invalid controller revision");
                    if (remote != null && incoming.Revision != seen)
                    {
                        if (layout.Multi) ((IPlayer)game).Recheck();
                        lastCapture = 0;
                    }
                    seen = incoming.Revision;
                }
                remote = incoming;
                received = now;
                if (monitor != null) defenseTiming.Record(now, incoming.Echo);
                if (!host && !compare) timing.Record(now, incoming);
            }
            if (now - lastCapture >= 5 || game is RoomView)
            {
                // Status, revision and buttons come from one poll so a hot-plug
                // cannot combine reports from one assignment with another.
                var sample = game.Capture(now);
                check = CheckDevices ? sample.Check : new(true, 0);
                local = sample.Check.Ready && campaignReady ? (sample.State, sample.Pads) : default;
                lastCapture = now;
            }
            string reason;
            string? signal = null;
            string? permission = null;
            bool synchronized = false, sampling = false, repairing = false;
            bool readyForScript = false;
            Pads input = default;
            bool conflict = !compare && agreement.Blocked(local.State, remote?.State,layout.Host);
            if (transitions.Failed) reason = "Scripted transitions disagree";
            else if (conflict) reason = "Different combat results. Reload a shared checkpoint";
            else if (remote == null || remote.Echo == 0) reason = "Waiting for peer";
            else if (now - received > 250 || now - remote.Echo > 500) reason = "Link stalled";
            else if (!check.Ready) reason = check.Prompt;
            else if (!DevicesReady(remote) || remote.RoleRevision!=RoleRevision &&
                local.State?.Script==null && remote.State?.Script==null) reason = "Waiting for peer controllers";
            else if (!campaignReady) reason = "Waiting for host checkpoint";
            else if (local.State == null) reason = game is ComparisonGame check
                ? check.Status(now) : "Local standby. Check F8, game focus, pad and UE4SS.log";
            else if (remote.State == null) reason = "Peer in standby";
            else if (campaign!=null && (local.State.Outcome is { Result:0 } || remote.State.Outcome is { Result:0 }))
                reason = "Waiting for confirmed battle outcome";
            else if (remote.State.Battle != null && now - battleArrival > 250) reason = "Waiting for fresh combat result";
            else if (!compare && local.State.Battle is { } battle && battle.Host != host) reason = "Wrong local combat role";
            else if (local.State.Battle is { Defender: > 0 } active && active.Defender != Party)
                reason = "Wrong local group defender";
            else if (local.State.Battle?.Seat > layout.Total) reason = "Wrong local combat controller";
            else if (!host && !compare && (remote.State.Battle != null || campaign!=null) && !timing.Fresh(now, remote.Tick))
                reason = "Waiting for fresh combat result";
            else if (!host && campaign != null && local.State.MapKey==remote.State.MapKey &&
                local.State.Outcome==remote.State.Outcome && remote.State.Sample>0 &&
                (local.State.Position!=null && remote.State.Screen?.StartsWith("inventory.")==true ||
                 local.State.Screen?.StartsWith("inventory.")==true && remote.State.Position!=null))
            {
                var toggle=local.State.Position!=null ? 'O' : 'C';
                readyForScript = true;
                if (Transitions.Proposed(remote.State,toggle))
                    permission = $"{toggle}{local.State.LoadNumber}.{remote.State.Sample} ";
                reason = permission==null ? "Waiting for host transition" : "Following host game menu";
            }
            else if (!host && campaign != null && local.State.Position != null && remote.State.Paused &&
                remote.State.MapKey == local.State.MapKey && local.State.LoadNumber > 0 &&
                remote.State.Text.Split(' ')[2] is "painting" or "menu" or "dialogue" or "pause")
            {
                readyForScript = true;
                permission = $"P{local.State.LoadNumber} ";
                reason = remote.State.Text.Split(' ')[2] switch
                {
                    "painting" => "Host is choosing a tower trial",
                    "dialogue" => "Host is in dialogue",
                    _ => "Host is in a menu"
                };
            }
            else if (!host && campaign != null && Transitions.Proposed(remote.State,'T') &&
                TowerTrial.Follow(local.State,remote.State) is {} follow)
            {
                readyForScript = true;
                permission = follow;
                reason = "Following host tower selection";
            }
            else if (!host && campaign != null && Transitions.Proposed(remote.State,'E') &&
                WorldEnemy.Follow(local.State,remote.State) is {} enemy)
            {
                readyForScript = true;
                permission = enemy;
                reason = "Following host world encounter";
            }
            else
            {
                readyForScript = true;
                bool waitingHit = local.State.Battle?.Hit?.Waiting == true || remote.State.Battle?.Hit?.Waiting == true;
                if (!compare)
                {
                    if (campaign!=null) signal=DefensePlayback.Signal(local.State,remote.State,layout);
                    signal ??= waitingHit ? HitReceipt.Signal(local.State,remote.State,layout.Host) :
                        local.State.WindupSignal(remote.State);
                }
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

            if (campaign != null)
            {
                if (readyForScript && (local.State?.Script!=null || remote?.State?.Script!=null || transitions.Pending))
                {
                    // Existing local entry adapters can finish preparing their
                    // matching key. Never permit pads, repairs or a reload here.
                    var order=transitions.Step(host,local.State!,remote!.State!,now,layout);
                    synchronized = sampling = repairing = false;
                    input = default;
                    signal = null;
                    permission = transitions.Failed ? null : order + (permission?.StartsWith('P')==true ? null : permission);
                    reason = transitions.Failed ? "Scripted transitions disagree" : "Synchronizing scripted transition";
                }
                approved = choice.Advance(host, synchronized ? local.State : null, remote?.State, remote?.Grant ?? 0, now);
                input = CampaignControls.Filter(layout,!host,local.State,input,approved);
                if (synchronized && (local.State!.Action?.Phase == "choose" || local.State.Battle==null))
                {
                    if (approved)
                    {
                        permission = host && local.State.Position!=null
                            ? $"L{local.State.LoadNumber}.{local.State.Sample} " : $"U{local.State.ControlRevision} ";
                        if (local.State.Screen!=null) reason="Host navigating shared screen";
                    }
                    else
                    {
                        synchronized = sampling = false;
                        reason = local.State.Battle!=null ? "Waiting for host turn agreement" : "Waiting for host transition";
                    }
                }
                if (!synchronized && reason.StartsWith("Paused.") &&
                    (local.State?.Screen!=null || remote?.State?.Screen!=null || local.State?.MapKey!=remote?.State?.MapKey))
                    reason="Waiting for host transition";
            }
            if (monitor != null && (incoming != null || reason != status || signal != lastSignal || permission != lastPermission))
            {
                lastSignal = signal;
                lastPermission = permission;
                var phase = reason switch
                {
                    "Live" => "live",
                    "Following host tower selection" => "tower",
                    "Following host world encounter" => "enemy",
                    "Waiting for host turn agreement" => "approval",
                    "Host navigating shared screen" => "shared",
                    "Following host game menu" => "opening",
                    "Waiting for host transition" => "transition",
                    "Synchronizing scripted transition" => "script",
                    "Scripted transitions disagree" => "scriptError",
                    "Waiting for confirmed battle outcome" => "outcome",
                    "Host is choosing a tower trial" => "painting",
                    "Host is in dialogue" => "dialogue",
                    "Host is in a menu" => "menu",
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
                    _ when campaign!=null && EncounterPhase(local.State,remote.State)=="enter" => "transition",
                    _ => EncounterPhase(local.State, remote.State)
                };
                var snapshot=new LinkStatus(phase, remote is { Echo: > 0 } && phase != "stalled" ? received - remote.Echo : null,
                    phase is "live" or "combat" or "mismatch" or "windup" ? defenseTiming.LeadMs : 0, signal, permission,
                    transitions.FirstConflict ?? agreement.FirstConflict, transitions.Roles);
                if (pulse!=null) snapshot=RoomGate.Guest(snapshot,pulse.Flags);
                observe?.Invoke(local.State);
                report?.Observe(snapshot,local.State,remote?.State,synchronized,approved,transitions.Verified,incoming!=null);
                monitor(snapshot);
            }
            outbound=local.Pads;
            if (layout.SharesHere(host))
            {
                var joint=shared.Sample(layout,host,local.State,local.Pads,campaign!=null && synchronized &&
                    sampling && check.Ready && remote?.RoleRevision==RoleRevision);
                if (game is not ISharedReaction destination) throw new InvalidOperationException("Shared controller unavailable");
                destination.Shared(joint);
                outbound=host ? outbound with {Second=joint} : outbound with {First=joint};
            }
            if (synchronized && !compare)
            {
                var peer = remote!;
                State? target = null;
                if (!host && peer.State?.Screen==null)
                {
                    // Feed the estimator in sender order, including TCP bursts.
                    // Never pull a moving guest back to a delayed world sample.
                    var estimate = prediction.Ahead(peer.State!, peer.Tick, timing.BaselineRtt,local.State);
                    if (estimate.Position == null || timing.Fresh(now, peer.Tick)) target = estimate;
                }
                else if (!host) prediction.Reset();
                game.Apply(input, target);
            }
            else if (!compare)
            {
                if (!host) prediction.Reset();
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
                else if ((transitions.FirstConflict ?? agreement.FirstConflict) is {} detail)
                    log($"{detail}. {reason}");
                else log(reason);
                status = reason;
                lastStatus = now;
            }
        }
    }

    // A room evaluates one read-only view per guest against the same
    // captured host sample. Only the room can publish a resulting command.
    internal Packet Frame(long now,IEnumerable<Packet>? incoming=null)
    {
        if (campaign != null && campaignReady != campaign.Ready)
        {
            campaignReady = campaign.Ready;
            if (campaignReady && report!=null)
            {
                var receipt=campaign.Receipt;
                report.Loaded(receipt.Load,receipt.Digest);
            }
            lastCapture = 0;
            local = default;
        }
        if (incoming!=null) foreach (var packet in incoming) Step(now,packet);
        Step(now);
        var advertised = agreement.Outgoing(local.State);
        var controls = campaign!=null ? CampaignControls.Filter(layout,host,advertised,outbound,approved) :
            advertised is { Paused: false } ? local.Pads : default;
        if (campaign!=null && (remote==null || !DevicesReady(remote) || remote.RoleRevision!=RoleRevision))
            controls=default;
        return new(now, remote?.Tick ?? 0, controls,
            advertised, check.Revision, seen, check.Ready, choice.Outgoing, RoleRevision);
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
                var flags=pulse==null ? null : await pulse.Read(stream,token);
                var frame = await Packet.Read(stream, token, CheckDevices ? layout.Count(!host) : 0, campaign != null);
                lock (gate)
                {
                    if (flags!=null) pulse!.Accept(flags);
                    Step(Environment.TickCount64, frame);
                }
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
                    if (now - (received == 0 ? start : received) > 8000) throw new TimeoutException("Peer timed out");
                    frame = Frame(now);
                }
                if (last != null && (frame.Tick == last.Tick || (campaign?.Sending != true && frame.Unchanged(last)))) continue;
                if (campaign != null) await campaign.Write(stream, token);
                await stream.WriteAsync(frame.Encode(CheckDevices ? layout.Count(host) : 0, campaign != null), token);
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
        finally
        {
            try { if (layout.SharesHere(host) && game is ISharedReaction pad) pad.Shared(default); }
            finally { game.Apply(default,null); }
        }
    }
}
