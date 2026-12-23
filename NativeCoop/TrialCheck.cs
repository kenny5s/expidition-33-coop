using System.Globalization;
using System.Text;

namespace NativeCoop;

// Local comparison only. Neither file authorizes a game action. Matching
// reports cannot establish which PCs ran the games or certify hidden state.
internal static class TrialCheck
{
    static bool Digest(string text) => text.Length==64 && text.All(char.IsAsciiHexDigitUpper);
    static bool Number(string text,out int value) =>
        int.TryParse(text,NumberStyles.None,CultureInfo.InvariantCulture,out value) &&
        (text.Length==1 || text[0]!='0');

    sealed record Report(string[] Lines,string[] Loads,string? Session);
    static Report Read(string path,string role)
    {
        using var file=File.OpenRead(CampaignFiles.Ordinary(path));
        if (file.Length is <=0 or >65536) throw new InvalidDataException("Unexpected trial file size");
        byte[] bytes=new byte[file.Length];
        file.ReadExactly(bytes);
        var lines=Encoding.ASCII.GetString(bytes).Replace("\r\n","\n").TrimEnd('\n').Split('\n');
        if (lines.Length<9 || lines[0] is not ("NativeCoop trial 1" or "NativeCoop trial 2") ||
            lines[1]!="ROLE "+role || !lines[2].StartsWith("BUILD ") || !Digest(lines[2][6..]) ||
            lines[3] is not ("PADS 1 1 separate" or "PADS 1 2 separate" or "PADS 2 1 separate" or
                "PADS 1 2 shared" or "PADS 2 1 shared") || lines[7]!="DETAILS recorded")
            throw new InvalidDataException($"Expected a complete {role} trial report");
        string? session=null;
        if (lines[0]=="NativeCoop trial 2")
        {
            if (!lines[8].StartsWith("SESSION ") || !Digest(lines[8][8..]))
                throw new InvalidDataException("Missing lobby tag");
            session=lines[8];
        }
        var loads=lines.Where(s=>s.StartsWith("LOAD ")).ToArray();
        if (loads.Length==0 || !lines[5].StartsWith($"OBSERVED loads {loads.Length} "))
            throw new InvalidDataException("Missing load confirmations");
        for(int i=0;i<loads.Length;i++)
        {
            var fields=loads[i].Split(' ');
            if (fields.Length!=3 || fields[1]!=(i+1).ToString() || !Digest(fields[2]))
                throw new InvalidDataException("Invalid load receipt");
        }
        return new(lines,loads,session);
    }

    public static int Compare(string hostFile,string guestFile,bool full)
    {
        var a=Read(hostFile,"host");
        var b=Read(guestFile,"join");
        if (a.Session!=b.Session || a.Lines[2]!=b.Lines[2] || a.Lines[3]!=b.Lines[3] || !a.Loads.SequenceEqual(b.Loads))
            throw new InvalidDataException("Different sessions, builds, controller layouts or checkpoint receipts");
        if (full)
        {
            if (a.Session==null) throw new InvalidDataException("Use the updated launcher on both PCs for a full trial");
            Validate(a.Lines);
            Validate(b.Lines);
            if (a.Lines.Length!=b.Lines.Length)
                throw new InvalidDataException("The two reports contain different numbers of gameplay records");
            for(int i=9;i<a.Lines.Length;i++)
                if (a.Lines[i]!=b.Lines[i])
                    throw new InvalidDataException($"Gameplay observations differ on report line {i+1}");
            Console.WriteLine($"Host {a.Lines[4]}\nGuest {b.Lines[4]}");
        }
        return a.Loads.Length;
    }

    // Exclude only the role and the independent RTT samples. Include the
    // room assignments so a reused layout with different owners cannot match.
    internal static string LocalResult(string path,bool host,RoomPlan plan,string recorded)
    {
        var report=Read(path,host ? "host" : "join");
        var lines=report.Lines;
        if (plan.Count!=2 || report.Session==null ||
            lines[3]!=$"PADS {plan.Layout.Host} {plan.Layout.Guest} separate" ||
            string.Join('\n',lines)+"\n"!=recorded)
            throw new InvalidDataException("Wrong room or stale trial report.");
        Validate(lines);
        var common=string.Join('\n',lines.Where((_,i)=>i is not (1 or 4)));
        string digest=CampaignReport.Fingerprint(plan.Code+"\n"+common);
        string code=string.Join('-',Enumerable.Range(0,5).Select(i=>digest.Substring(i*4,4)));
        return $"Local {lines[1]} checks passed. {lines[3]}\n{lines[4]}\nTrial comparison code {code}\n"+
            "Compare with the other PC. Confirm physical controllers separately.";
    }

    // A single test route, from first load to a fresh exploration grant
    // after F7. A shorter, legitimate session is simply inconclusive.
    static void Validate(string[] lines)
    {
        if (lines[6]!="CONFLICT none observed") throw new InvalidDataException("Trial recorded a conflict");
        if (lines[4].Split(' ') is not ["RTT","samples",var n,"recent-p90-ms",var recent,"peak-ms",var peak,"stalls",var stalled] ||
            !Number(n,out int samples) || samples==0 || !Number(recent,out int rtt) || !Number(peak,out int max) ||
            max<rtt || !Number(stalled,out _)) throw new InvalidDataException("Missing latency evidence");

        int load=0,arrivals=0,control=0,serial=0,choices=0,turn=0;
        bool travel=false,tower=false,battle=false,pick=false,grade=false,defense=false,victory=false,rewards=false,
            result=false,exit=false,returned=false;
        for(int i=9;i<lines.Length;i++)
        {
            var f=lines[i].Split(' ');
            void Require(bool ok,string reason)
            {
                if (!ok) throw new InvalidDataException($"Line {i+1}. {reason}");
            }
            switch(f)
            {
                case ["LOAD",var number,_]:
                    Require(load==0 || returned && control==1,"Expected the return to exploration before a single host reload");
                    Require(number==(++load).ToString() && load<=2,"Unexpected load");
                    break;
                case ["CONTROL",var number]:
                    Require(load>0 && arrivals==load && number==load.ToString() && control+1==load,"Missing fresh control grant");
                    control=load;
                    break;
                case ["EVENT",var id,var kind,..] when f.Length>=4:
                    Require(load>0 && id==(serial+1).ToString() && Digest(f[^1]),"Skipped or invalid event");
                    serial++;
                    Require(kind=="grade" ? f is [_,_,_,"host" or "guest","p" or "s" or "f" or "m",_] :
                        f.Length==4,"Malformed decision");
                    if (kind=="travel")
                    {
                        const string route="travel.Level_Side_CleasTower@1.Level_Side_CleasTower.Level.SpawnPoint.Generic.Dynamic";
                        Require(load==2 && returned && arrivals==1 && !travel &&
                            f[^1]==CampaignReport.Fingerprint(route),"Unexpected checkpoint travel");
                        travel=true;
                        break;
                    }
                    if (kind=="map")
                    {
                        Require(arrivals+1==load &&
                            f[^1]==CampaignReport.Fingerprint($"map.Level_Side_CleasTower@{load}.arrive"),
                            "Repeated or misplaced tower map arrival");
                        arrivals++;
                        break;
                    }
                    Require(load==1 && !returned && control==1,"Decision outside the first campaign load");
                    switch(kind)
                    {
                        case "tower": Require(!tower,"Repeated tower entry"); tower=true; break;
                        case "battle": Require(tower && !battle,"Expected one tower battle"); battle=true; break;
                        case "pick": Require(battle && !victory && choices>0,"Missing approved turn"); pick=true; break;
                        case "grade":
                            Require(pick && !victory,"QTE outside an approved attack");
                            grade|=f[3]=="guest" && f[4]!="m";
                            break;
                        case "verdict":
                            Require(grade && defense && !victory,"Need a guest QTE and a defense before victory");
                            victory=true;
                            break;
                        case "rewards": Require(victory && !rewards,"Expected victory before rewards"); rewards=true; break;
                        case "result": Require(rewards && !result,"Missing reward notification"); result=true; break;
                        case "towerexit": Require(result && !exit,"Missing result before tower exit"); exit=true; break;
                        case "interact" or "dialogue" or "screen" or "menu" or "action" or "cinema" or "zone": break;
                        case "forced" or "jump": Require(battle && !victory,"Command outside combat"); break;
                        default: throw new InvalidDataException("Unrecognized tower trial event");
                    }
                    break;
                case ["CHOICE","1","1",var round,"equal",var hash]:
                    Require(battle && !victory && Number(round,out int next) && next>turn && Digest(hash),
                        "Missing matching HP, AP or life history at a choice");
                    turn=int.Parse(round,CultureInfo.InvariantCulture);
                    choices++;
                    break;
                case ["DEFENSE","1","1",var round,var pad,"p" or "d" or "h" or "j",var hash]:
                    Require(battle && !victory && Number(round,out int when) && when>0 && when>=turn && Digest(hash) &&
                        (pad is "P1" or "P2" || pad=="P3" && lines[3]!="PADS 1 1 separate"),
                        "Invalid defense observation");
                    defense=true;
                    break;
                case ["RETURN","1","1",var round,"1",var hash]:
                    Require(exit && !returned && Number(round,out int final) && final>=turn && Digest(hash),
                        "Missing victory, final damage or tower exit");
                    returned=true;
                    break;
                default: throw new InvalidDataException($"Invalid or disagreeing trial observation on line {i+1}");
            }
        }
        if (lines[5]!=$"OBSERVED loads {load} verified-through {serial} equal-choices {choices} differing-choices 0")
            throw new InvalidDataException("Trial totals disagree with the detailed observations");
        if (!returned || control!=2)
            throw new InvalidDataException("Incomplete trial. Need victory, tower exit, exploration, a host reload and fresh control");
    }
}
