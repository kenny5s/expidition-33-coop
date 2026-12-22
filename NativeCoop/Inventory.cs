using System.Globalization;

namespace NativeCoop;

// Only an ordinal and a host revision cross the game command boundary.
// Each game must independently derive the ordered list and focused item.
internal static class Inventory
{
    const string Prefix="inventory.1.";
    internal static bool Panel(string? screen) =>
        screen?.StartsWith(Prefix,StringComparison.Ordinal)==true;

    static bool Number(string text,out int n) => int.TryParse(text,NumberStyles.None,
        CultureInfo.InvariantCulture,out n) && n>0 && text[0]!='0';

    internal static bool Valid(string screen) =>
        screen=="inventory.1.items" ||
        screen.Split('.') is ["inventory","1","row",var revision,var ordinal,var count,var list,"0" or "1",var id] &&
        Number(revision,out _) && Number(ordinal,out int i) && Number(count,out int n) && i<=n && n<=4096 &&
        list.Length==16 && list.All(char.IsAsciiHexDigitUpper) &&
        id.Length is >0 and <=80 && id!="None" && State.Name(id);

    internal static bool Agree(State host,State guest,Transition head)
    {
        string start=$"menu.{host.MapKey}.";
        if (host.MapKey!=guest.MapKey || host.Outcome!=guest.Outcome ||
            !head.Key.StartsWith(start,StringComparison.Ordinal)) return false;
        var action=head.Key[start.Length..];
        if (action=="items") return host.Screen=="inventory.1.items" &&
            guest.Screen is "inventory.1" or "inventory.1.items";
        if (host.Screen!=guest.Screen || !Panel(host.Screen)) return false;
        var detail=host.Screen![Prefix.Length..];
        return detail.StartsWith("row.",StringComparison.Ordinal) &&
            (action==detail || action=="back."+detail ||
             action=="edit."+detail && detail.Split('.')[5]=="1");
    }

    internal static string? Prepare(State guest,State host,Transition head)
    {
        if (host.MapKey!=guest.MapKey || host.Outcome!=guest.Outcome || head.Phase!='p' ||
            guest.Sample<=0 || host.Sample<=0 || !Panel(host.Screen)) return null;
        string ticket=$"N{guest.LoadNumber}.{head.Serial}.{guest.Sample}.";
        string start=$"menu.{host.MapKey}.";
        if (head.Key==start+"items" && Agree(host,guest,head))
            return ticket+"i.0.0 ";
        if (!Panel(guest.Screen) || host.Screen!.Split('.') is not
            ["inventory","1","row",var revision,var index,_,_,var enabled,_]) return null;
        string detail=host.Screen[Prefix.Length..];
        if (head.Key==start+detail) return ticket+$"r.{revision}.{index} ";
        if (guest.Screen!=host.Screen) return null;
        if (head.Key==start+"back."+detail) return ticket+$"b.{revision}.{index} ";
        if (head.Key==start+"edit."+detail && enabled=="1") return ticket+$"e.{revision}.{index} ";
        return null;
    }
}
