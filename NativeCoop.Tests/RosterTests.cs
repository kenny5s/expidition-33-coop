using System.Text;
using NativeCoop;

internal static class RosterTests
{
    public static async Task Run(Action<bool,string> check, Action<Action,string> bad)
    {
        foreach (var layout in new[]{ PadLayout.Pair, PadLayout.TwoHost, PadLayout.TwoGuest })
        {
            var hd = new TestDevices(default);
            var gd = new TestDevices(default);
            await using var h = new Lobby(hd, new byte[32]);
            await using var g = new Lobby(gd, new byte[32]);
            async Task Select(Lobby lobby, params string[] actions)
            {
                foreach (var a in actions) await lobby.Choose(a);
            }
            await Select(h,"multi","host",layout.Multi ? layout.Host==2 ? "twohost" : "twoguest" : "pair","players");
            hd.Player!.NameButtons = 1 << layout.Host;
            await h.Advance();
            check(h.Page == "players", "virtual Y never opens the name editor");
            hd.Player.NameButtons = 1;
            await h.Advance();
            check(h.Page == "edit" && h.Note.StartsWith("P1"), "Y identifies the local controller");
            await Select(h,"keys","range0","set0","key0","more","done","save");
            check(h.Page=="names" && h.Note.Contains("P1 A"), "controller keypad saves a name");
            hd.Label="Night Run";
            await Select(h,"title","pasteName","save","back","slots","slot1");
            check(h.Note.Contains("Slot 1  P2"),"host cycles the first party position");
            await Select(h,"back","back","open","copy");
            gd.Invite = hd.Invite;
            await Select(g,"multi","join","paste","players","slots");
            check(g.Page=="guests", "guest cannot edit host assignments");
            await Select(g,"names","title");
            check(g.Page=="names","guest cannot rename the room");
            gd.Label="bad|input";
            await Select(g,"local1","pasteName","save");
            check(g.Page=="edit" && !g.Note.Contains("bad"),"unsafe text cannot enter a label");
            gd.Label = "Will";
            await Select(g,"pasteName","save");
            if (layout.Guest==2)
            {
                gd.Label="Sam";
                await Select(g,"local2","pasteName","save");
            }
            await Select(g,"back","back","connect");
            using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(10));
            while (h.Page!="paired" || g.Page!="paired")
            {
                await h.Advance(); await g.Advance();
                await Task.Delay(10,timeout.Token);
            }
            string slots = layout.Multi ? "223" : "221";
            string names = layout.Host==2 ? "A/P2/Will" : layout.Guest==2 ? "A/Will/Sam" : "A/Will";
            check(h.RosterSettings==$"R{slots}/Night Run/{names}|" && h.RosterSettings==g.RosterSettings,
                $"{layout.Code} both TLS lobbies agree on names and ownership before gameplay");
            check(h.SeedSettings.Length==10 && h.SeedSettings==g.SeedSettings &&
                !h.Note.Contains(h.SeedSettings.Trim()), $"{layout.Code} host seed shared in the roster and hidden from labels");
        }
        var host = new Roster(PadLayout.Pair,true);
        var guest = new Roster(PadLayout.Pair,false);
        bad(()=>host.Accept("R2|Room|121|-|Bob"u8.ToArray()), "guest cannot override assignments on the wire");
        bad(()=>guest.Accept("R2|Room|131|00000000|Bob"u8.ToArray()), "unknown controller rejected");
        bad(()=>guest.Accept("R2|Room|121|01234567|Bob|Eve"u8.ToArray()), "extra names rejected");
        bad(()=>host.Accept(Encoding.ASCII.GetBytes("R2|-|-|-|Bad\nLine")), "reject mailbox injection");
        bad(()=>guest.Accept("R1|Room|121|Bob"u8.ToArray()), "reject pre-seed roster");
        bad(()=>host.Accept("R2|-|-|DEADBEEF|Bob"u8.ToArray()), "guest cannot choose the battle seed");
        foreach (var seed in new[] {"-","1","000000000","0000000G","abcd1234"})
            bad(()=>guest.Accept(Encoding.ASCII.GetBytes($"R2|Room|121|{seed}|Bob")), "reject malformed roll seed "+seed);
    }
}
