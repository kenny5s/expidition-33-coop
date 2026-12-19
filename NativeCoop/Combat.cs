using RemotePlay;

namespace NativeCoop;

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
