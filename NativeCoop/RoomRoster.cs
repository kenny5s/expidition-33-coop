using System.Globalization;

namespace NativeCoop;

internal sealed partial class CharacterGrants
{
    // Names and PC identities are immutable after enrollment. A role is a
    // mask of up to four ports on one of the six authenticated computers.
    static int Bit(ControllerId pad) => 1 << (pad.Pc*4+pad.Port);
    static string Mask(IEnumerable<ControllerId> pads) => pads.Sum(Bit).ToString("X6");
    string Binding => string.Join('/',"roster",Mask(names.Keys),
        string.Concat(unlocked.Order().Select(h=>(int)h)),
        string.Concat(party.Select(h=>(int)h)),Individual?"1":"0",
        string.Join(',',Enum.GetValues<ControlRole>().Select(r=>Mask(grants.GetValueOrDefault(r)??[]))));

    internal string Snapshot() => Binding+"~"+string.Join(',',Clients.Select(pc=>
        latency[pc]?.ToString(CultureInfo.InvariantCulture)??"-"));

    internal bool MatchesBinding(string key) => key.StartsWith(Binding+"~",StringComparison.Ordinal);

    // Construct a candidate off to the side. Only the verified phase can
    // replace the current HUD and controller map. No new port may appear.
    internal CharacterGrants Restore(RoomDecision decision)
    {
        static InvalidDataException Invalid() => new("Inconsistent room assignments");
        string[] parts=decision.Key.Split('~');
        if (!Playing || decision.Revision<=Revision || parts.Length!=2) throw Invalid();
        var fields=parts[0].Split('/');
        if (fields.Length!=6 || fields[0]!="roster") throw Invalid();
        ControlRole[] Heroes(string digits)
        {
            if (digits.Length>6 || digits.Any(c=>c<'1' || c>'6') || digits.Distinct().Count()!=digits.Length)
                throw Invalid();
            return digits.Select(c=>(ControlRole)(c-'0')).ToArray();
        }
        var available=Heroes(fields[2]);
        var order=Heroes(fields[3]);
        if (order.Except(available).Any() || unlocked.Except(available).Any()) throw Invalid();
        var next=new CharacterGrants(Title,capacity,availableOnly,available)
        {
            Revision=decision.Revision,Playing=true,Individual=fields[4]=="1",party=order
        };
        var rtts=parts[1].Split(',');
        if (rtts.Length!=ClientCount || rtts[0]!="0") throw Invalid();
        foreach(var (pc,str) in Clients.Zip(rtts))
        {
            if (str=="-") next.latency[pc]=null;
            else if (int.TryParse(str,NumberStyles.None,CultureInfo.InvariantCulture,out int ms)) next.latency[pc]=ms;
            else throw Invalid();
        }
        ControllerId[] Pads(string value)
        {
            if (value.Length!=6 || !int.TryParse(value,NumberStyles.AllowHexSpecifier,CultureInfo.InvariantCulture,out int mask))
                throw Invalid();
            var ports=names.Keys.Where(p=>(Bit(p)&mask)!=0).ToArray();
            if (Mask(ports)!=value) throw Invalid();
            return ports;
        }
        foreach (var port in Pads(fields[1])) next.names.Add(port,names[port]);
        var roles=fields[5].Split(',');
        var all=Enum.GetValues<ControlRole>();
        if (roles.Length!=all.Length) throw Invalid();
        foreach (var role in all)
        {
            var ports=Pads(roles[(int)role]);
            if (ports.Length==0) continue;
            if (ports.Any(p=>p.Pc!=ports[0].Pc || !next.names.ContainsKey(p))) throw Invalid();
            next.grants[role]=[..ports];
        }
        if (next.Snapshot()!=decision.Key) throw Invalid();
        return next;
    }
}
