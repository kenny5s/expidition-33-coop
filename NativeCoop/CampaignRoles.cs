namespace NativeCoop;

// One host gesture changes one role on the shared Team overview. Carry
// the exact preceding assignments so a stale view cannot change authority.
// 1..6 follow ControlRole, 7 is Party. Zero follows a slot or defends
// individually. The roster itself lives for one authenticated session.
internal sealed record CampaignRoles(string Heroes,int Party,int Revision=0,int Changed=0)
{
    internal string Snapshot => Heroes+Party;

    internal CampaignRoles? Edit(PadLayout? layout,State host,State guest,Transition proposal)
    {
        if (layout==null || host.Sample<=0 || guest.Sample<=0 || host.MapKey!=guest.MapKey ||
            host.LoadNumber<=0 || host.Outcome!=guest.Outcome || host.Screen!="inventory.1" ||
            guest.Screen!=host.Screen || Revision>=int.MaxValue-1) return null;
        string prefix=$"menu.{host.MapKey}.roles.{Revision+1}.{Snapshot}.";
        if (!proposal.Key.StartsWith(prefix,StringComparison.Ordinal) ||
            proposal.Key[prefix.Length..] is not [>= '1' and <= '7' and var role]) return null;
        int i=role-'1';
        int next=(Snapshot[i]-'0'+1)%(layout.Total+1);
        if (i==6) return new(Heroes,next,Revision+1,7);
        var updated=Heroes.ToCharArray();
        updated[i]=(char)('0'+next);
        return new(new string(updated),Party,Revision+1,i+1);
    }
}
