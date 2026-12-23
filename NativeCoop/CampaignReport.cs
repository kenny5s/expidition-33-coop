using System.Text;

namespace NativeCoop;

// Bounded local evidence, collected inside Session's lock. No network IO,
// raw game snapshots, file paths, player labels or invite data in the file.
internal sealed class CampaignReport(bool host,byte[] build,PadLayout layout)
{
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
            Note($"EVENT {serial} {kind}");
        }
        if (!synced) return;
        if (approved && a.Position!=null)
        {
            if (grants!=loaded) { grants=loaded; Note($"CONTROL {loaded}"); }
            if (!returnSeen && a.Outcome is {Result:>0} o && b.Outcome==o)
            {
                returnSeen=true;
                Note($"RETURN {loaded} {o.Encounter} {o.LastTurn} {o.Result}");
            }
        }
        if (a.Battle is not {} battle || b.Battle==null) return;
        if (battle.Cue is 's' or 'g' && battle.Reactions!="-" && battle.SameCue(b.Battle))
        {
            string cue=$"{loaded} {battle.Encounter} {a.Round} {battle.Seat} {battle.Reactions}";
            if (cue!=lastDefense)
            {
                lastDefense=cue;
                Note($"DEFENSE {loaded} {battle.Encounter} {a.Round} P{battle.Seat} {battle.Reactions[0]}");
            }
        }
        var turn=(loaded,battle.Encounter,a.Round);
        if (!approved || a.Action?.Phase!="choose" || turn==lastTurn) return;
        lastTurn=turn;
        // State.Matches alone permits numeric drift. Compare HP and AP
        // for the complete sorted roster at each granted choice.
        bool exact=battle.Damage==b.Battle.Damage && battle.SameLife(b.Battle) &&
            Vitals(a).SequenceEqual(Vitals(b));
        if (exact) matched++; else disagreements++;
        Note($"CHOICE {loaded} {battle.Encounter} {a.Round} {(exact?"equal":"different")}");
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
        "NativeCoop trial 1",host ? "ROLE host" : "ROLE join",
        "BUILD "+Convert.ToHexString(build),
        $"PADS {layout.Host} {layout.Guest} {(layout.Shared?"shared":"separate")}",
        $"RTT samples {samples} recent-p90-ms {timing.P90} peak-ms {peak} stalls {stalls}",
        $"OBSERVED loads {loaded} verified-through {verified} equal-choices {matched} differing-choices {disagreements}",
        $"CONFLICT {firstConflict??"none observed"}",truncated ? "DETAILS truncated" : "DETAILS recorded"
    }.Concat(rows))+"\n";

    // Offline comparison of player-supplied reports. It only covers the
    // observed loads. It cannot establish authenticity or physical PCs.
    internal static int CheckLoads(string hostFile,string guestFile)
    {
        static string[] Read(string path,string role)
        {
            using var file=File.OpenRead(CampaignFiles.Ordinary(path));
            if (file.Length is <=0 or >65536) throw new InvalidDataException("Unexpected trial file size");
            byte[] bytes=new byte[file.Length];
            file.ReadExactly(bytes);
            var lines=Encoding.ASCII.GetString(bytes).Replace("\r\n","\n").Split('\n');
            if (lines.Length<10 || lines[0]!="NativeCoop trial 1" || lines[1]!="ROLE "+role ||
                !lines[2].StartsWith("BUILD ") || lines[2].Length!=70 || !lines[2][6..].All(char.IsAsciiHexDigitUpper) ||
                !lines[3].StartsWith("PADS ") || lines[7]!="DETAILS recorded")
                throw new InvalidDataException($"Expected a complete {role} trial report");
            var receipts=lines.Where(s=>s.StartsWith("LOAD ")).ToArray();
            if (receipts.Length==0 || !lines[5].StartsWith($"OBSERVED loads {receipts.Length} "))
                throw new InvalidDataException("Missing load confirmations");
            for(int i=0;i<receipts.Length;i++)
            {
                var fields=receipts[i].Split(' ');
                if (fields.Length!=3 || fields[1]!=(i+1).ToString() || fields[2].Length!=64 ||
                    !fields[2].All(char.IsAsciiHexDigitUpper)) throw new InvalidDataException("Invalid load receipt");
            }
            return [lines[2],lines[3],..receipts];
        }
        var left=Read(hostFile,"host");
        if (!left.SequenceEqual(Read(guestFile,"join")))
            throw new InvalidDataException("Different builds, controller layouts or checkpoint receipts");
        return left.Length-2;
    }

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
