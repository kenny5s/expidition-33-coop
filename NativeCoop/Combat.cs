using RemotePlay;

namespace NativeCoop;

// The result lists grow on the game thread. A proper prefix can catch up.
// A contradictory completed observation cannot, even after a turn change.
internal sealed class CombatAgreement
{
    State? lastLocal, lastPeer;
    State? conflict;
    internal string? FirstConflict { get; private set; }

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

    // Return the earliest differing completed event. Never echo a remote
    // string into the HUD or expose private save or invitation data.
    static string? DifferentResults(State local, State? peer, int hosts)
    {
        if (peer == null || local.MapKey != peer.MapKey) return null;
        static string? Damage(string left,string right,bool final)
        {
            int count=Math.Min(left.Length,right.Length);
            for (int i=0;i<count;i++)
                if (left[i]!=right[i]) return $"{(i%3==2 ? "Critical" : "Damage")} hit {1+i/3}";
            return final && left.Length!=right.Length ? $"Missing hit {1+count/3}" : null;
        }
        // Never treat a buffered world sample from BEFORE this encounter
        // as the peer's final result. Only compare like encounter numbers.
        if (local.Outcome is {} x && peer.Outcome is {} y && x.Encounter==y.Encounter)
            return Damage(x.Damage,y.Damage,true) ??
                (x.LastTurn!=y.LastTurn ? $"Final turns {x.LastTurn}/{y.LastTurn}" :
                 x.Result!=0 && y.Result!=0 && x.Result!=y.Result ? $"Battle result {x.Encounter}" : null);
        if (local.Battle is not {} a || peer.Battle is not {} b ||
            a.Host == b.Host || a.Encounter != b.Encounter) return null;
        if (a.Trial!=b.Trial || a.Enemy!=b.Enemy) return $"Encounter {a.Encounter}";
        if (Damage(a.Damage,b.Damage,false) is {} reason) return reason;
        if (a.Opening?.Phase=='a' && a.SameOpening(b) && a.SameBattle(b) &&
            a.Cue=='s' && b.Cue=='s' && a.Reactions!="-" && b.Reactions!="-" &&
            !a.SameTargets(b)) return $"Defense target turn {local.Round}";
        return HitReceipt.Conflict(local,peer,hosts) ? $"Impact {a.Hit!.Serial}" : null;
    }

    static string? Reaction(State? local,State? peer)
    {
        if (!Disagree(local,peer)) return null;
        var a=local!.Battle!;
        var left=a.Reactions.Split(',');
        var right=peer!.Battle!.Reactions.Split(',');
        int i=0;
        while (i<Math.Min(left.Length,right.Length) && left[i]==right[i]) i++;
        return $"{(a.Cue=='q' ? "QTE" : "Defense")} {i+1} turn {local.Round}";
    }

    // Send only a pause marker for the affected load. No peer can choose
    // a save, force a reload or clear a local disagreement with a packet.
    public State? Outgoing(State? local) => conflict != null && local != null &&
        local.LoadNumber <= conflict.LoadNumber ? conflict : local;

    public bool Blocked(State? local, State? peer, int hosts=1)
    {
        if (local == null) return conflict!=null;
        if (conflict != null)
        {
            if (local.LoadNumber <= conflict.LoadNumber) return true;
            conflict = lastLocal = lastPeer = null;
            FirstConflict=null;
        }
        bool reported = peer?.Conflict == true && peer.LoadNumber == local.LoadNumber;
        FirstConflict=local.Conflict ? "Local bridge stopped" : reported ? "Peer stopped" :
            (lastLocal?.LoadNumber==local.LoadNumber ? Reaction(lastLocal,peer) : null) ??
            Reaction(local,peer) ?? Reaction(local,lastPeer) ?? DifferentResults(local,peer,hosts);
        if (FirstConflict!=null)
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

        if (playing?.Continues(local) != true) Array.Clear(releases);
        playing = local;
        if (pending != null && (now - pendingAt > GraceMs || !pending.Continues(peer)))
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
                (prior?.Matches(local) == true || prior?.Continues(peer) == true))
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
