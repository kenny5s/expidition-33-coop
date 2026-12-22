namespace NativeCoop;

// An optional counter is downstream of gameplay. Each viewer consumes
// its own copy of the presentation plan once. Never issue a game action
// from an animation or sound callback.
internal sealed class PlaybackCursor(PlaybackPlan plan)
{
    readonly Playback[] cues=[..plan.Cues];
    int next;
    public Playback[] Due(int elapsed)
    {
        int first=next;
        while(next<cues.Length && cues[next].AtMs<=elapsed) next++;
        return cues[first..next];
    }
    public bool Finished(int elapsed) => next==cues.Length && elapsed>=plan.CounterMs;
}

internal sealed class CounterGate
{
    readonly RoomAgreement decisions;
    readonly RoomDecision outcome;
    readonly Dictionary<int,int> deadlines;
    readonly HashSet<int> finished=[];
    bool released;
    int last;

    internal CounterGate(CharacterGrants roster,RoomAgreement decisions,DefenseBeat beat,
        IReadOnlyDictionary<int,PlaybackPlan> plans)
    {
        if (!beat.Completed || beat.Outcome is not {} key || !decisions.Verified(key) ||
            roster.Revision!=key.Revision || !roster.Clients.SequenceEqual(plans.Keys.Order()))
            throw new InvalidOperationException("Need a committed outcome and one track per PC");
        this.decisions=decisions;
        outcome=key;
        deadlines=plans.ToDictionary(p=>p.Key,p=>p.Value.CounterMs);
        if (deadlines.Values.Any(t=>t<0) || !beat.ClaimCounter(decisions))
            throw new InvalidOperationException("Invalid or repeated counter plan");
    }

    public bool Finish(int pc,RoomDecision key,int elapsed)
    {
        if (released || !decisions.Verified(outcome) || outcome!=key ||
            !deadlines.TryGetValue(pc,out int minimum) || elapsed<minimum || !finished.Add(pc)) return false;
        last=Math.Max(last,elapsed);
        return true;
    }

    public bool Release(int sender,bool nativeCounterEarned,int elapsed)
    {
        if (released || sender!=0 || !nativeCounterEarned || !decisions.Verified(outcome) ||
            finished.Count!=deadlines.Count || elapsed<last) return false;
        released=true;
        return true;
    }
}
