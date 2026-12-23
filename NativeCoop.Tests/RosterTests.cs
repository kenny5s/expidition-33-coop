using System.Text;
using NativeCoop;

internal static class RosterTests
{
    public static async Task Run(Action<bool,string> check, Action<Action,string> bad)
    {
        var p1=new ControllerId(0,0);
        var p2=new ControllerId(1,0);
        var p3=new ControllerId(1,1);
        var party=ControlRole.Party;
        var verso=ControlRole.Verso;
        var lune=ControlRole.Lune;
        var locked=ControlRole.Sciel;
        var grants=new CharacterGrants("Coop",3,true,[verso,lune]);
        check(grants.Connect(1) && grants.PressY(0,0) && !grants.Start(0) && !grants.EnterName(1,0,"Alex") &&
            grants.EnterName(0,0,"Alex") && grants.PressY(1,0) && grants.EnterName(1,0,"Alex") &&
            grants.PressY(1,1) && !grants.PressY(0,1) && grants.EnterName(1,1,"Alex"),
            "Y reserves capacity, only the local port can set its own name and duplicate names remain distinct");
        check(grants.Controllers(party).SequenceEqual([p1]) && !grants.Assign(0,grants.Revision,locked,p2) &&
            grants.SetParty(0,grants.Revision,verso,lune) && grants.Assign(0,grants.Revision,lune,p1) &&
            grants.Assign(0,grants.Revision,verso,p1) && !grants.Assign(0,grants.Revision,party,p1,p2) &&
            !grants.Assign(1,grants.Revision,verso,p2) && grants.Start(0),"host P1 defaults to Party, locked roles and cross-PC sharing refused");
        var old=grants.Hud(verso);
        check(grants.Accept(0,old.Revision,verso,p1) && !grants.Accept(1,old.Revision,verso,p1) &&
            grants.Assign(0,old.Revision,verso,p2,p3) && !grants.Accept(0,old.Revision,verso,p1) &&
            !grants.Accept(1,old.Revision,verso,p2) && !grants.Assign(0,old.Revision,verso,p1) &&
            grants.Assign(0,grants.Revision,party,p3,p2) && grants.Assign(0,grants.Revision,locked,p3) &&
            grants.Controllers(locked).Length==0,"atomic mid-game reassignment invalidates stale input, locked assignments stay dormant");
        grants.ObserveLatency(1,126);
        var edited=grants.Hud(verso);
        var snapshot=grants.Snapshot();
        var update=new RoomDecision(Guid.NewGuid(),1,grants.Revision+1,2,snapshot);
        var mirr=grants.Restore(update);
        check(mirr.Revision==update.Revision && mirr.Controllers(verso).SequenceEqual([p2,p3]) &&
            mirr.Hud(verso).Latencies==edited.Latencies && mirr.Controllers(locked).Length==0,
            "roster transfer preserves both ports, the measured latency and inactive reserves");
        bad(()=>mirr.Restore(update),"a verified assignment cannot be installed twice");
        bad(()=>grants.Restore(update with {Key=snapshot.Replace("000030","000011")}),
            "reject one role shared across host and guest ports");
        bad(()=>grants.Restore(update with {Key=snapshot.Replace("000031","000033")}),
            "reject an unregistered port in a room snapshot");
        bad(()=>grants.Restore(update with {Key=snapshot.Replace("~0,126","~0,126,199")}),
            "reject an additional viewer latency without the corresponding admitted computer");
        bad(()=>grants.Restore(update with {Key=snapshot.Replace("/53/","/55/")}),
            "reject duplicate heroes in the host party");
        check(grants.Hud(verso)==edited && mirr.SetParty(0,mirr.Revision,locked) &&
            mirr.Controllers(locked).SequenceEqual([p3]),"role decoding never edits the old view and a newly available role wakes on its reserved port");
        check(edited.Owner=="Verso / Alex (PC2/P1) + Alex (PC2/P2)" && edited.Latencies=="PC1 0 ms / PC2 126 ms" &&
            grants.Accept(1,edited.Revision,verso,p2) && grants.Accept(1,edited.Revision,party,p3) &&
            grants.SetParty(0,edited.Revision,lune,verso,locked) && grants.Accept(1,grants.Revision,locked,p3) &&
            grants.Controllers(grants.Party[1]).SequenceEqual([p2,p3]),"HUD, grants and latency after reorder and unlocking a reserve");
        long beforeLoss=grants.Revision;
        check(grants.Drop(1,1) && !grants.Accept(1,beforeLoss,party,p2) && !grants.Accept(1,grants.Revision,party,p3) &&
            grants.Accept(1,grants.Revision,party,p2) && grants.Hud(party).Owner=="Party / Alex (PC2/P1)" &&
            grants.Hud(locked).Owner.EndsWith("Unassigned") && grants.Drop(1) && grants.Controllers(party).Length==0,
            "losing a pad and disconnecting its computer remove all affected grants and labels");
        var reserve=new CharacterGrants("Lobby",2,false,[lune]);
        check(reserve.PressY(0,0) && reserve.EnterName(0,0,"Zo") && reserve.Assign(0,reserve.Revision,locked,p1) &&
            reserve.Controllers(locked).Length==0,"host may allow locked characters at setup without activating them");
        foreach (var layout in new[]{ PadLayout.Pair, PadLayout.TwoHost, PadLayout.TwoGuest })
        {
            var converted=new Roster(layout,true).Bind([verso,lune,locked],layout.Total);
            check(converted.Controllers(verso).SequenceEqual([p1]) &&
                converted.Controllers(lune).Single()==(layout.Host==1 ? p2 : new ControllerId(0,1)) &&
                converted.Controllers(party).Single()==new ControllerId(1,layout.Guest-1),
                $"{layout.Code} positions become persistent hero and Party grants");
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
        host.Open(0);
        foreach (string step in new[]{"heroes","nextHero","nextHero","nextHero","nextHero","nextPad","nextPad"})
            host.Choose(step,()=>"");
        check(host.Note.Contains("Verso") && host.Note.Contains("P2"),"host can reserve Verso for P2 from the Players page");
        guest.Accept(host.Encode()[1..]);
        check(guest.Prefix==host.Prefix && guest.Prefix.StartsWith("R121.000020/") &&
            host.Bind([verso,lune],1).Controllers(verso).Single()==p2 &&
            guest.Bind([lune,verso],1).Controllers(verso).Single()==p2,"the lobby sends explicit hero grants independently of positions");
        var limited=new Roster(PadLayout.Pair,true,true);
        var observer=new Roster(PadLayout.Pair,false,true);
        limited.Open(0);
        foreach (var step in new[]{"heroes","nextPad","policy","restrict","back","nextPad"}) limited.Choose(step,()=>"");
        observer.Accept(limited.Encode()[1..]);
        check(limited.AvailableOnly && observer.AvailableOnly && limited.Heroes=="000000" &&
            observer.Prefix==limited.Prefix && observer.Prefix.StartsWith("R!121/") &&
            observer.ForSession(new("000020",2,3,7)).StartsWith("R!121.000020@3.7/"),
            "available-only policy disables lobby reservations and survives live edits");
        bad(()=>guest.Accept(limited.Encode()[1..]),"independent saves have no locked-character policy");
        bad(()=>limited.Accept("R2|-|121!|-|Bob"u8.ToArray()),"guest cannot set host policy");
        bad(()=>observer.Accept("R2|Room|121.000010!|01234567|Bob"u8.ToArray()),"restricted host cannot preassign a locked hero");
        limited.Choose("policy",()=>"");
        limited.Choose("restrict",()=>"");
        observer.Accept(limited.Encode()[1..]);
        check(!observer.AvailableOnly && observer.Heroes=="100000","host can restore unrestricted roles before opening");
        bad(()=>guest.Accept("R2|Room|121.000030|00000000|Bob"u8.ToArray()),"unknown controller in a named role");
        bad(()=>guest.Accept("R2|Room|121.1200|00000000|Bob"u8.ToArray()),"partial character grants");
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
