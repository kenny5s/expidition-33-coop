using System.Security.Cryptography;

namespace NativeCoop;

// An optional counter is downstream of gameplay. Each viewer consumes
// its own copy of the presentation plan once. Never issue a game action
// from an animation or sound callback.
// A cue has been dispatched once Due returns it. Confirm each native
// visual and any associated sound separately. A framework can report
// a silent cue's audio as complete when it starts its visual.
[Flags]
internal enum PresentationPart : byte { Picture=1, Sound=2, Both=3 }

internal sealed class PlaybackCursor
{
    readonly Playback[] cues;
    readonly Dictionary<int,PresentationPart> issued=[];
    readonly int deadline;
    int next,completed,clock;
    internal string Identity { get; }

    // Receipt order, lead, recovery and replay speed are viewer-specific.
    // The committed effects and original rhythm must be identical everywhere.
    static string Track(Playback[] cues)
    {
        using var data=new MemoryStream();
        using var writer=new BinaryWriter(data);
        foreach (var cue in cues.OrderBy(c=>c.Event.Serial))
        {
            var e=cue.Event;
            writer.Write(e.Serial);
            writer.Write(e.Beat);
            writer.Write((byte)e.Hero);
            writer.Write((int)e.Kind);
            writer.Write(e.Owner);
            writer.Write(e.AtMs);
        }
        return Convert.ToHexString(SHA256.HashData(data.ToArray()));
    }

    public PlaybackCursor(PlaybackPlan plan)
    {
        cues=[..plan.Cues];
        deadline=plan.CounterMs;
        if (deadline<0 || cues.Any(c=>c.AtMs<0 || c.AtMs>deadline || c.Event.Beat<1 ||
            c.Event.Owner is <0 or >5 || !Enum.IsDefined(c.Event.Kind) || c.Event.Hero==ControlRole.Party ||
            !Enum.IsDefined(c.Event.Hero) || c.Event.AtMs<0 || c.Event.ArrivedMs<0 || c.AtMs<c.Event.ArrivedMs) ||
            !cues.Select(c=>c.Event.Serial).Order().SequenceEqual(Enumerable.Range(1,cues.Length)) ||
            !cues.SequenceEqual(cues.OrderBy(c=>c.AtMs).ThenBy(c=>c.Event.Serial)))
            throw new InvalidDataException("Invalid reaction order or counter deadline");
        Identity=Track(cues);
    }

    public Playback[] Due(int elapsed)
    {
        if (elapsed<clock) return [];
        clock=elapsed;
        int first=next;
        while(next<cues.Length && cues[next].AtMs<=elapsed)
            issued.Add(cues[next++].Event.Serial,0);
        return cues[first..next];
    }

    public bool Confirm(int serial,PresentationPart part,int elapsed)
    {
        if (!issued.TryGetValue(serial,out var before) || elapsed<clock ||
            !Enum.IsDefined(part) || (part & before)!=0) return false;
        clock=elapsed;
        var after=before|part;
        issued[serial]=after;
        if (after==PresentationPart.Both) completed++;
        return true;
    }

    public bool Finished(int elapsed) => completed==cues.Length && elapsed>=deadline && elapsed>=clock;
}

internal sealed class CounterGate
{
    readonly RoomAgreement decisions;
    readonly RoomDecision outcome;
    readonly Dictionary<int,int> deadlines;
    readonly HashSet<int> finished=[];
    internal string Identity { get; }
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
        var tracks=plans.Values.Select(p=>new PlaybackCursor(p).Identity).Distinct().ToArray();
        if (tracks.Length!=1) throw new InvalidDataException("Counter tracks disagree on committed cues");
        Identity=tracks[0];
        if (!beat.ClaimCounter(decisions))
            throw new InvalidOperationException("Invalid or repeated counter plan");
    }

    internal bool Matches(RoomDecision key,RoomAgreement room) =>
        !released && key==outcome && decisions==room && room.Verified(outcome);

    internal bool Finish(int pc,RoomDecision key,int elapsed)
    {
        if (released || !decisions.Verified(outcome) || outcome!=key ||
            !deadlines.TryGetValue(pc,out int minimum) || elapsed<minimum || !finished.Add(pc)) return false;
        last=Math.Max(last,elapsed);
        return true;
    }

    internal bool Skip(RoomDecision key)
    {
        if (!Matches(key,decisions) || finished.Count!=deadlines.Count) return false;
        released=true;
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
