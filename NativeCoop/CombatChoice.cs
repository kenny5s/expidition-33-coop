using System.Globalization;

namespace NativeCoop;

// A pick is always P1's decision. The assigned attack pad owns the grade,
// even when it is on the guest. Both still require a host commit.
internal static class CombatChoice
{
    static bool Index(string text,int max,out int n) =>
        int.TryParse(text,NumberStyles.None,CultureInfo.InvariantCulture,out n) &&
        n<=max && (text.Length==1 || text[0]!='0');

    internal static bool Pick(State host,string key)
    {
        if (host.Battle is not {Cue:'t',Seat:1} b || host.Action?.Phase!="choose") return false;
        string prefix=$"pick.{host.MapKey}.{b.Encounter}.{host.Round}.{host.ActingIndex}.";
        if (!key.StartsWith(prefix,StringComparison.Ordinal) ||
            key[prefix.Length..].Split('.') is not [var kind,var name,.. var targets] ||
            !Index(kind,255,out _) || name is "None" || !State.Name(name) ||
            targets.Length is <1 or >32) return false;
        return targets.All(t=>Index(t,b.Kinds.Length,out int i) && i>0 && b.Kinds[i-1]!='x');
    }

    internal static bool Forced(State host,string key)
    {
        if (host.Battle is not {Cue:'-',Hit:null,Opening:null} b ||
            host.Action is not {Phase:"act",Skill:"-"} || host.ActingIndex<1 ||
            b.Kinds[host.ActingIndex-1]!='p' || b.Life[host.ActingIndex-1]!='a') return false;
        string prefix=$"forced.{host.MapKey}.{b.Encounter}.{host.Round}.{host.ActingIndex}.";
        if (!key.StartsWith(prefix,StringComparison.Ordinal)) return false;
        string[] parts=key[prefix.Length..].Split('.');
        if (parts is ["p" or "e",var target])
            return Index(target,b.Kinds.Length,out int i) && i>0 &&
                b.Kinds[i-1]==parts[0][0] && b.Life[i-1]=='a';
        return parts is ["skill",var label,"0" or "1",.. var targets] && State.Name(label) &&
            label!="None" && targets.Length<=32 &&
            targets.All(t=>Index(t,b.Kinds.Length,out int n) && n>0 && b.Kinds[n-1]!='x');
    }

    // A missed prompt has no OnSkillComboAction callback. Only the owner's
    // real end-of-window hook can propose m. Never infer a miss from silence.
    internal static bool History(string prior,string observed,string token)
    {
        if (token.Length<2 || token[0] is not ('p' or 's' or 'f' or 'm') ||
            !Index(token[1..],255,out _)) return false;
        return observed==(token[0]=='m' ? prior : prior=="-" ? token : prior+","+token);
    }

    static bool Grade(PadLayout layout,State host,State guest,string key,out string? suffix)
    {
        suffix=null;
        if (host.Battle is not { Cue:'q', Opening.Phase:'a' } h ||
            guest.Battle is not { Cue:'q', Opening.Phase:'a' } g ||
            h.Seat>layout.Total || h.Seat!=g.Seat || !h.SameOpening(g)) return false;
        string prefix=$"grade.{host.MapKey}.{h.Encounter}.{host.Round}.{h.Opening.Start}.{g.Opening.Start}.{h.Seat}.";
        if (!key.StartsWith(prefix,StringComparison.Ordinal) ||
            key[prefix.Length..].Split('.') is not [var ordinal,var token] ||
            !Index(ordinal,128,out int number) || number==0) return false;
        var (owner,other)=h.Seat<=layout.Host ? (h,g) : (g,h);
        if (!History(other.Reactions,owner.Reactions,token)) return false;
        suffix=$"{h.Opening.Start}.{g.Opening.Start}.{ordinal}.{token}";
        return true;
    }

    // A group jump counter can interrupt the original attack. Require
    // one observed contact per declared living target, on both games.
    // The local bridge also proves a jump window exists for every request.
    static bool Jump(PadLayout layout,State host,State guest,string key,out string? suffix)
    {
        suffix=null;
        if (host.Battle is not { Cue:'g', Opening.Phase:'a' } h ||
            guest.Battle is not { Cue:'g', Opening.Phase:'a' } g ||
            !h.SameOpening(g) || !h.SameCue(g) || h.Seat>layout.Total ||
            h.Acquired!=h.Targets || h.Single!="-" && !h.Targets.Split(',').Contains(h.Single)) return false;
        bool cruler=DefensePlayback.Cruler(host.Action);
        if (cruler && (host.Action!.Effect!=2 || h.Reactions!=string.Join(',',h.Targets.Split(',').Select(i=>"j"+i))))
            return false;
        var declared=h.Targets.Split(',');
        var history=h.Reactions.Split(',');
        if (declared.Length is <2 or >3 || history.Length%declared.Length!=0 ||
            declared.Distinct().Count()!=declared.Length ||
            !declared.All(idx=>Index(idx,h.Life.Length,out int n) && n>0 && h.Life[n-1]=='a')) return false;
        // An opening can contain several complete sets. An earlier evade
        // never certifies a later jumper who was actually hit.
        int beat=history.Length/declared.Length;
        var prefix=$"jump.{host.MapKey}.{h.Encounter}.{host.Round}.{h.Opening.Start}.{g.Opening.Start}.{h.Seat}.{beat}.";
        if (!key.StartsWith(prefix,StringComparison.Ordinal)) return false;
        foreach (var batch in history.Chunk(declared.Length))
            if (batch.Any(x=>x[0] is not ('h' or 'd' or 'p') && !(cruler && x[0]=='j')) ||
                !declared.All(idx=>batch.Count(o=>o[1..]==idx)==1)) return false;
        var results=history[^declared.Length..];
        if (results.Any(o=>o[0]=='p')) return false;
        var requested=key[prefix.Length..];
        int prior=0;
        foreach (string actor in requested.Split('-'))
        {
            if (!Index(actor,h.Life.Length,out int n) || n<=prior || !results.Contains((cruler ? "j" : "d")+actor)) return false;
            prior=n;
        }
        suffix=$"{h.Opening.Start}.{g.Opening.Start}.{beat}.{requested}";
        return true;
    }

    static bool Same(State host,State guest) =>
        host.Battle is {Host:true} h && guest.Battle is {Host:false} g &&
        host.LoadNumber>0 && host.Round>0 && host.Context==guest.Context &&
        host.Action==guest.Action && h.SameBattle(g) && h.SameLife(g) &&
        h.SameTargets(g) && h.Damage==g.Damage && h.Defense==g.Defense &&
        HitReceipt.Aligned(h.Hit,g.Hit);

    internal static bool Agree(PadLayout layout,State host,State guest,string key) =>
        Same(host,guest) && (key.StartsWith("grade.",StringComparison.Ordinal)
            ? Grade(layout,host,guest,key,out _)
            : key.StartsWith("jump.",StringComparison.Ordinal) ? Jump(layout,host,guest,key,out _)
            : host.Battle!.SameCue(guest.Battle!) && (Pick(host,key) || Forced(host,key)));

    internal static string? Prepare(bool localHost,PadLayout layout,State local,State remote,Transition proposal)
    {
        var (host,guest)=localHost ? (local,remote) : (remote,local);
        if (!Same(host,guest)) return null;
        var self=local.Battle!;
        var stamp=$"{local.LoadNumber}.{proposal.Serial}.{self.Revision}";
        if (!localHost && self is {Cue:'t',Seat:1} && Pick(host,proposal.Key)) return $"K{stamp} ";
        if (localHost!=(self.Seat<=layout.Host) && Jump(layout,host,guest,proposal.Key,out var heroes))
            return $"Y{stamp}.{heroes} ";
        if (localHost!=(self.Seat<=layout.Host) && Grade(layout,host,guest,proposal.Key,out var suffix))
            return $"Q{stamp}.{suffix} ";
        return null;
    }
}
