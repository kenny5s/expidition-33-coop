using System.Text;
using System.Security.Cryptography;

namespace NativeCoop;

// Bounded local evidence, collected inside Session's lock. No network IO,
// raw game snapshots, file paths, player labels or invite data in the file.
internal sealed class CampaignReport(bool host,byte[] build,PadLayout layout,byte[] sessionPin)
{
    // Each lobby uses a fresh certificate. Record a separate comparison
    // tag so two runs with the same save cannot be mistaken for one run.
    readonly string session=Convert.ToHexString(SHA256.HashData((byte[])[.. "trial-v2"u8,..sessionPin]));
    internal static string Fingerprint(string s) => Convert.ToHexString(SHA256.HashData(Encoding.ASCII.GetBytes(s)));
    readonly List<string> rows=[];
    readonly ReactionTrack timing=new();
    int loaded,verified,grants,matched,disagreements,stalls;
    (int Load,int Battle,int Round) lastTurn;
    string? firstConflict;
    string? lastPhase,lastDefense;
    bool returnSeen,truncated;
    long peak;
    int samples;

    void Note(string line)
    {
        if (rows.Count<512) rows.Add(line);
        else truncated=true;
    }

    internal void Loaded(int epoch,string digest)
    {
        if (epoch==loaded+1 && digest.Length==64 && digest.All(char.IsAsciiHexDigitUpper))
        {
            loaded=epoch;
            returnSeen=false;
            Note($"LOAD {epoch} {digest}");
        }
        else firstConflict??="load sequence";
    }

    internal void Observe(LinkStatus link,State? a,State? b,bool synced,bool approved,int serial,bool incoming)
    {
        if (incoming && link.RoundTripMs is >=0 and <=int.MaxValue)
        {
            timing.Observe((int)link.RoundTripMs.Value);
            peak=Math.Max(peak,link.RoundTripMs.Value);
            samples++;
        }
        if (link.Phase=="stalled" && lastPhase!="stalled") stalls++;
        lastPhase=link.Phase;
        if (link.FirstConflict!=null || link.Phase is "conflict" or "scriptError")
            firstConflict??=$"after load {loaded} and event {verified}";
        if (loaded==0 || a==null || b==null) return;
        if (serial>verified && a.Script is {Phase:'v'} t && t.Serial==serial &&
            b.Script is {Phase:'v'} p && p.Serial==serial && p.Key==t.Key)
        {
            verified=serial;
            var fields=t.Key.Split('.');
            string kind=fields[0];
            // Only numeric controller positions and known grade codes.
            if (kind=="grade" && fields.Length==9 && int.TryParse(fields[6],out int seat) &&
                seat>=1 && seat<=layout.Total && fields[8].Length>0 && fields[8][0] is 'p' or 's' or 'f' or 'm')
                kind+=$" {(seat<=layout.Host?"host":"guest")} {fields[8][0]}";
            Note($"EVENT {serial} {kind} {Fingerprint(t.Key)}");
        }
        // Agreement on a reaction is observable during the hit barrier,
        // before normal inputs resume. A fast camera can disappear on the
        // host before the guest's release comes back over the network.
        // Never treat this observation as a control grant or a settled HP.
        if (a.Battle is {Cue:'s' or 'g',Reactions:not "-",Opening:not null} contact &&
            a.LoadNumber==loaded && a.Round>0 && HitReceipt.SameContext(a,b))
        {
            string cue=$"{loaded} {contact.Encounter} {a.Round} {contact.Opening.Start} {contact.Seat} {contact.Reactions}";
            if (cue!=lastDefense)
            {
                lastDefense=cue;
                string detail=string.Join('|',a.Action!.Owner,a.Action.Skill,contact.Targets,contact.Reactions);
                Note($"DEFENSE {loaded} {contact.Encounter} {a.Round} P{contact.Seat} {contact.Reactions.Split(',')[^1][0]} {Fingerprint(detail)}");
            }
        }
        if (!synced) return;
        if (approved && a.Position!=null)
        {
            if (grants!=loaded) { grants=loaded; Note($"CONTROL {loaded}"); }
            if (!returnSeen && a.Outcome is {Result:>0} o && b.Outcome==o)
            {
                returnSeen=true;
                Note($"RETURN {loaded} {o.Encounter} {o.LastTurn} {o.Result} {Fingerprint(o.Damage)}");
            }
        }
        if (a.Battle is not {} battle || b.Battle==null) return;
        var turn=(loaded,battle.Encounter,a.Round);
        if (!approved || a.Action?.Phase!="choose" || turn==lastTurn) return;
        lastTurn=turn;
        // State.Matches alone permits numeric drift. Compare HP and AP
        // for the complete sorted roster at each granted choice.
        bool exact=battle.Damage==b.Battle.Damage && battle.SameLife(b.Battle) &&
            Vitals(a).SequenceEqual(Vitals(b));
        if (exact) matched++; else disagreements++;
        string stats=string.Join('|',a.Context,a.Action.Owner,battle.Damage,battle.Life,battle.Events,
            string.Join(' ',Vitals(a).Select(v=>$"{v.Item1}:{v.Item2}:{v.Item3}")));
        Note($"CHOICE {loaded} {battle.Encounter} {a.Round} {(exact?"equal":"different")} {Fingerprint(stats)}");
    }

    static IEnumerable<(string,string,string)> Vitals(State s)
    {
        foreach(var actor in s.Text.Split(' ').Skip(5))
        {
            var f=actor.Split(':');
            yield return (f[0],f[1],f[2]);
        }
    }

    internal string Text() => string.Join('\n',new[]{
        "NativeCoop trial 2",host ? "ROLE host" : "ROLE join",
        "BUILD "+Convert.ToHexString(build),
        $"PADS {layout.Host} {layout.Guest} {(layout.Shared?"shared":"separate")}",
        $"RTT samples {samples} recent-p90-ms {timing.P90} peak-ms {peak} stalls {stalls}",
        $"OBSERVED loads {loaded} verified-through {verified} equal-choices {matched} differing-choices {disagreements}",
        $"CONFLICT {firstConflict??"none observed"}",truncated ? "DETAILS truncated" : "DETAILS recorded",
        "SESSION "+session
    }.Concat(rows))+"\n";

    internal static int CheckLoads(string hostFile,string guestFile) =>
        TrialCheck.Compare(hostFile,guestFile,false);

    internal void Save(string userDir)
    {
        try
        {
            var file=Path.Combine(CampaignFiles.Ordinary(userDir),"trial.txt");
            using var output=new FileStream(file,FileMode.CreateNew,FileAccess.Write,FileShare.None);
            output.Write(Encoding.ASCII.GetBytes(Text()));
            Console.WriteLine($"Local session report in {file}");
        }
        catch(Exception ex) when(ex is IOException or UnauthorizedAccessException or InvalidDataException)
        {
            Console.WriteLine("Local session report unavailable. Existing files were preserved.");
        }
    }
}
