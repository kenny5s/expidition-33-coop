using RemotePlay;

namespace NativeCoop;

// The result lists grow on the game thread. A proper prefix can catch up.
// A contradictory completed observation cannot, even after a turn change.
internal sealed class CombatAgreement
{
    State? lastLocal, lastPeer;
    State? conflict;

    internal static bool Contradict(string a, string b)
    {
        if (a == "-" || b == "-" || a == b) return false;
        if (a.Length > b.Length) (a,b) = (b,a);
        return a.Length == b.Length || b[a.Length] != ',' || !b.StartsWith(a,StringComparison.Ordinal);
    }

    static bool Disagree(State? local, State? peer) =>
        local?.Battle is { Opening.Phase:'a' } a && peer?.Battle is { Opening.Phase:'a' } b &&
        a.Host != b.Host && a.SameOpening(b) && a.SameBattle(b) && a.Cue == b.Cue && a.Seat == b.Seat &&
        local.MapKey == peer.MapKey && local.Action!.Owner == peer.Action!.Owner &&
        local.Action.Skill == peer.Action.Skill && Contradict(a.Reactions,b.Reactions);

    static bool DifferentResults(State local, State? peer, int hosts)
    {
        if (peer == null || local.MapKey != peer.MapKey) return false;
        // Never treat a buffered world sample from BEFORE this encounter
        // as the peer's final result. Only compare like encounter numbers.
        if (local.Outcome is {} x && peer.Outcome is {} y)
            return x.Encounter == y.Encounter && (x.Damage!=y.Damage || x.LastTurn!=y.LastTurn ||
                x.Result!=0 && y.Result!=0 && x.Result!=y.Result);
        if (local.Battle is not {} a || peer.Battle is not {} b ||
            a.Host == b.Host || a.Encounter != b.Encounter) return false;
        int shared = Math.Min(a.Damage.Length,b.Damage.Length);
        return a.Trial != b.Trial || a.Enemy != b.Enemy || HitReceipt.Conflict(local,peer,hosts) ||
            !a.Damage.AsSpan(0,shared).SequenceEqual(b.Damage.AsSpan(0,shared));
    }

    // Send only a pause marker for the affected load. No peer can choose
    // a save, force a reload or clear a local disagreement with a packet.
    public State? Outgoing(State? local) => conflict != null && local != null &&
        local.LoadNumber <= conflict.LoadNumber ? conflict : local;

    public bool Blocked(State? local, State? peer, int hosts=1)
    {
        if (local == null) return false;
        if (conflict != null)
        {
            if (local.LoadNumber <= conflict.LoadNumber) return true;
            conflict = lastLocal = lastPeer = null;
        }
        bool reported = peer?.Conflict == true && peer.LoadNumber == local.LoadNumber;
        bool late = Disagree(lastLocal,peer) && lastLocal!.LoadNumber == local.LoadNumber;
        if (local.Conflict || reported || late || DifferentResults(local,peer,hosts) ||
            Disagree(local,peer) || Disagree(local,lastPeer))
        {
            conflict = State.Parse(local.MapKey + " M conflict");
            return true;
        }
        // Retain the preceding action when a delayed final result arrives
        // after the local game already returned to selection or exploration.
        if (local.Battle?.Opening?.Phase == 'a') lastLocal = local;
        if (peer?.Battle?.Opening?.Phase == 'a') lastPeer = peer;
        return false;
    }
}

// Each peer runs an independent game clock. A press may arrive just before the
// same hit on this PC or be delivered with its release in the same TCP burst.
// Only retain edges for one imminent effect of the same skill on the same turn.
internal sealed class CombatInput
{
    const int GraceMs = 120, PulseMs = 24;
    readonly long[] releases = new long[16];
    State? previous, pending, playing;
    ushort previousButtons, pendingButtons;
    long pendingAt;

    public void Reset()
    {
        previous = pending = playing = null;
        previousButtons = pendingButtons = 0;
        Array.Clear(releases);
    }

    public PadState Sample(long now, State local, State peer, PadState pad)
    {
        if (local.Action == null || peer.Action == null || local.Context != peer.Context ||
            local.Battle?.Encounter != peer.Battle?.Encounter ||
            local.Battle != null && !local.Battle.Aligned(peer.Battle!) ||
            local.Action.Phase == "wait" || peer.Action.Phase == "wait")
        {
            Reset();
            return local.Matches(peer) ? pad : default;
        }

        if (playing?.Matches(local) != true) Array.Clear(releases);
        playing = local;
        if (pending != null && (now - pendingAt > GraceMs || !pending.Matches(peer)))
        {
            pendingButtons = 0;
            pending = null;
        }
        ushort pressed = (ushort)(pad.Buttons & ~previousButtons);
        var prior = previous;
        previous = peer;
        previousButtons = pad.Buttons;
        if (!local.Matches(peer))
        {
            Array.Clear(releases);
            var here = local.Action;
            var there = peer.Action;
            if (here.Phase == "act" && there.Phase == "act" && here.Owner == there.Owner &&
                here.Skill != "-" && here.Skill == there.Skill && (long)here.Effect + 1 == there.Effect &&
                (prior?.Matches(local) == true || prior?.Matches(peer) == true))
            {
                // Hold only new face/shoulder taps, never START, menu directions or sticks.
                ushort edges = (ushort)(pressed & 0xf300);
                if (edges != 0)
                {
                    if (pending == null) pendingAt = now;
                    pending = peer;
                    pendingButtons |= edges;
                }
            }
            else
            {
                pending = null;
                pendingButtons = 0;
            }
            return default;
        }

        if (pending?.Matches(local) == true)
        {
            pressed |= pendingButtons;
            pendingButtons = 0;
            pending = null;
        }
        ushort buttons = pad.Buttons;
        for (int i = 8; i < 16; ++i)
        {
            ushort bit = (ushort)(1 << i);
            if ((pressed & bit) != 0) releases[i] = now + PulseMs;
            if (now < releases[i]) buttons |= bit;
        }
        return pad with { Buttons = buttons };
    }
}
