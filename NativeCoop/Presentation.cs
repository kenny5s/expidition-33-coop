namespace NativeCoop;

// No gameplay objects or callbacks. These records describe sounds and
// visuals for already resolved events on one spectator's local clock.
internal enum Feedback { Dodge, Parry, Jump, Hit, Shield, Heal, Death, Revive }
internal readonly record struct Reaction(int Serial,int Beat,ControlRole Hero,Feedback Kind,
    int Owner,int AtMs,int ArrivedMs);
internal readonly record struct Playback(Reaction Event,int AtMs,bool Deferred);
internal sealed record PlaybackPlan(int LeadMs,int RecoveryMs,int CounterMs,Playback[] Cues);

internal sealed class ReactionTrack
{
    readonly Queue<int> samples=new();
    public void Observe(int rtt)
    {
        if (rtt<0) throw new ArgumentOutOfRangeException(nameof(rtt));
        if (samples.Count>=32) samples.Dequeue();
        samples.Enqueue(rtt);
    }
    public int P90 => samples.Count==0 ? 0 : samples.Order().ElementAt((samples.Count*9+9)/10-1);
    public int Jitter => samples.Count==0 ? 0 : P90-samples.Order().ElementAt((samples.Count-1)/2);
}

// The estimate is frozen before opening. Late arrivals only move the
// unplayed suffix of the corresponding hero into the recovery phase.
internal sealed class Presentation
{
    readonly HashSet<ControlRole> deferred=[];
    readonly Dictionary<int,Reaction> delivered=[];
    readonly List<(Reaction Event,bool Deferred)> beats=[];
    readonly int viewer,forecast,lead;
    int lastReceipt;
    PlaybackPlan? plan;
    public Presentation(int viewer,bool responding,ReactionTrack timing)
    {
        if (viewer is <0 or >5) throw new ArgumentOutOfRangeException(nameof(viewer));
        this.viewer=viewer;
        forecast=timing.P90/2;
        lead=responding || forecast<16 ? 0 : Math.Min(120,forecast);
    }

    public bool Record(Reaction cue)
    {
        if (delivered.TryGetValue(cue.Serial,out var prior))
        {
            if (prior!=cue) throw new InvalidDataException("Contradictory reaction");
            return false;
        }
        if (plan!=null || cue.Serial!=beats.Count+1 || cue.Beat<1 || cue.AtMs<0 || cue.ArrivedMs<0 ||
            !Enum.IsDefined(cue.Kind) || cue.Hero==ControlRole.Party || !Enum.IsDefined(cue.Hero) ||
            cue.Owner is <0 or >5 || (cue.Owner==viewer && cue.ArrivedMs>cue.AtMs)) throw new InvalidDataException("Unknown or out-of-order reaction");
        if (beats.Count!=0)
        {
            var previous=beats[^1].Event;
            if (cue.Beat<previous.Beat || cue.AtMs<previous.AtMs ||
                (cue.Beat==previous.Beat && cue.AtMs!=previous.AtMs))
                throw new InvalidDataException("Different beat timing");
        }
        if (cue.Owner!=viewer && (forecast>120 || cue.ArrivedMs>checked(cue.AtMs+lead))) deferred.Add(cue.Hero);
        delivered.Add(cue.Serial,cue);
        beats.Add((cue,deferred.Contains(cue.Hero)));
        lastReceipt=Math.Max(lastReceipt,cue.ArrivedMs);
        return true;
    }

    public PlaybackPlan? Finish(int expected,int windowMs,int recoveryMs,int? fitMs,bool inputOpen)
    {
        if (inputOpen || beats.Count!=expected) return null;
        if (plan!=null) return plan;
        if (windowMs<=0 || recoveryMs<0 || fitMs<=0 || beats.Any(b=>b.Event.AtMs>windowMs))
            throw new ArgumentException("Invalid recovery timing");
        checked
        {
            int recovery=Math.Max(recoveryMs,Math.Min(2*recoveryMs,forecast));
            int start=Math.Max(windowMs+lead+recovery,lastReceipt);
            int duration=beats.Any(b=>b.Deferred) ? Math.Min(windowMs,fitMs??windowMs) : 0;
            Playback Map((Reaction Event,bool Deferred) b)
            {
                int offset=b.Event.AtMs;
                int at=b.Deferred ? start+(int)((long)offset*duration/windowMs) : offset+lead;
                return new Playback(b.Event,at,b.Deferred);
            }
            return plan=new(lead,recovery,start+duration,beats.Select(Map)
                .OrderBy(b=>b.AtMs).ThenBy(b=>b.Event.Serial).ToArray());
        }
    }
}
