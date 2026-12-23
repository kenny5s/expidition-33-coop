using NativeCoop;
using RemotePlay;
using System.Net;
using MoonSharp.Interpreter;

internal static class MultiPadTests
{
    static readonly PadState A = new(0x1000, 10, 33, -12000, 156, 32000, 1);
    static readonly PadState B = new(0x2000, 244, 18, 21000, -305, 1, -12345);
    static readonly PadState LB = new(0x100, 0, 0, 0, 0, 0, 0);
    static readonly PadState Start = new(0x10, 0, 0, 0, 0, 0, 0);
    static readonly State World = State.Parse("Zone W Hero 1 2 3 0 0 0 0 0");
    static State Hit(int i) => State.Parse($"Arena B 1 act:Boss:Slash:{i} Boss:200:0:1:10 Hero:20:4:0:40");

    internal static async Task Run(Action<bool, string> check)
    {
        var vm = new Script();
        string dir = AppContext.BaseDirectory;
        vm.Globals["menu"] = vm.DoString(File.ReadAllText(Path.Combine(dir, "Bridge", "menu.lua")));
        vm.DoString(File.ReadAllText(Path.Combine(dir, "BridgeFixture.lua")));
        vm.DoString(File.ReadAllText(Path.Combine(dir, "MenuFixture.lua")));
        var mailbox = new MenuMailbox(dir);
        vm.Globals["launchId"] = mailbox.Id;
        foreach (var (page, row, label, action) in new[]
        {
            ("pads",3,"Share Reactions","shared"), ("shared",1,"Host P1 and P2","sharehost"),
            ("shared",2,"Guest P2 and P3","shareguest"), ("heroes",3,"Role Options","policy"),
            ("policy",1,"Toggle Available Only","restrict"), ("policy",2,"Check Pads","test"),
            ("home", 2, "Multiplayer", "multi"), ("main", 1, "Host", "host"),
            ("layout", 1, "Host 1   Guest 1", "pair"), ("layout", 2, "Host 2   Guest 1", "twohost"),
            ("layout", 3, "Host 1   Guest 2", "twoguest"), ("layout", 4, "Back", "back"),
            ("p1", 1, "Open Lobby", "open"), ("main", 2, "Join", "join"),
            ("p1", 3, "Group Defense", "defense"), ("defense", 1, "One Defender", "one"),
            ("defense", 2, "Individual", "individual"), ("duo", 1, "Player 1", "seat1"),
            ("duo", 2, "Player 2", "seat2"), ("trio", 3, "Player 3", "seat3"),
            ("invite", 1, "Paste Invite", "paste"), ("p2", 1, "Connect", "connect"),
            ("p2", 2, "Players", "players"), ("p2", 3, "Paste Invite", "paste"), ("p2", 4, "Back", "back"),
            ("p1", 2, "Players", "players"), ("players", 2, "Party Slots", "slots"), ("guests", 2, "Check Pads", "test"),
            ("names", 3, "Lobby Name", "title"), ("slots", 1, "Cycle Slot 1", "slot1"),
            ("edit", 1, "Controller Keypad", "keys"), ("keys", 1, "A - I", "range0"), ("range0", 1, "ABC", "set0"),
            ("set0", 1, "A", "key0"), ("set8", 3, "Space", "key2"), ("more", 4, "Done", "done")
        })
        {
            vm.Globals["ack"] = mailbox.Ack;
            string line;
            try { line = vm.Call(vm.Globals["clickRow"], page, row, label).String; }
            catch (ScriptRuntimeException ex) { throw new Exception($"{page} / {label}: {ex.DecoratedMessage}", ex); }
            check(mailbox.Accept(1000, page, line) == action, $"Unreal menu fixture {page} / {label} reaches companion");
        }
        void Invalid(Action action, string name)
        {
            try { action(); }
            catch (Exception e) when (e is FormatException or InvalidDataException or InvalidOperationException or EndOfStreamException)
            { check(true, name); return; }
            throw new Exception("Accepted " + name);
        }
        foreach (var code in new[] { "0+2", "2+0", "2+2", "3+1", "1+3", "01+1", "-1+2", "1+2+3" })
            Invalid(() => PadLayout.Parse(code), $"reject unsupported layout {code}");
        foreach (var layout in new[]{PadLayout.SharedHost,PadLayout.SharedGuest})
        {
            bool host=layout.Host==2;
            vm.Globals["packed"]=$"1000 {mailbox.Id} 1 campaignhost host D2.{layout.Host}.3.0 S12345678 W0.0.0 R+!123/Party/Alex/Alex/Alex|Live\n";
            vm.Globals["partner"]=layout.Partner;
            check(vm.DoString("""
                lobby=packed
                local a=menu.read("").defense
                return a.availableOnly and a.names[2]=="Alex" and a.partner==partner and
                    a.sharedName=="P2 Alex + P"..partner.." Alex"
                """).Boolean,"combined HUD names both distinct local seats even with identical labels");
            var backend=new TestBackend(host ? 1 : 0);
            using var set=new ControllerSet(backend,layout,host);
            check(backend.Reserved==(host ? 6 : 3) && !set.Poll().Check.Ready,
                $"{layout.Code} reserves peer and virtual P2 in XInput order without claiming the physical helper");
            backend.Mask=15;
            backend.Inputs[1]=A;
            set.Poll();
            backend.Inputs[layout.Partner-1]=LB;
            backend.Inputs[3]=LB;
            set.Poll();
            backend.Inputs[layout.Partner-1]=default;
            backend.Inputs[3]=default;
            var ready=set.Poll();
            check(ready.Check.Ready && ready.Local==default,"both physical controllers confirm without echoing virtual P2");
            backend.Inputs[layout.Partner-1]=A;
            backend.Inputs[3]=B;
            var both=set.Poll().Local;
            check(both==(host ? new Pads(A,B) : new Pads(B,A)),"P2 name follows physical slot four");
            string header=host ? "!H" : "!G";
            var cue=State.Parse($"Zone@1 B 1 act:Boss:Wave:0 {header}:1:30:epp:aaa:000:2,3:2,3:-:-:g2:-:a11.12 Boss:30:1:0:1 Lune:60:2:1:2 Verso:70:3:1:1");
            var shared=new SharedReaction();
            PadState Submit(Pads values,bool agreed=true,State? state=null)
            {
                var report=shared.Sample(layout,host,state??cue,values,agreed);
                set.Shared(report);
                return backend.Outputs[1];
            }
            check(Submit(both)==default && Submit(default)==default &&
                Submit(new(A)).Buttons==A.Buttons && Submit(new(default,B)).Buttons==B.Buttons &&
                Submit(both)==new PadState(0x3000,244,33,0,0,0,0),"either local pad can act once armed, with no movement axes");
            check(Submit(new(Start,Start))==default && Submit(both,false)==default && Submit(both)==default &&
                Submit(default)==default && Submit(both,true,World)==default,"shared inputs cannot send START, survive stalls or navigate");
            var qte=State.Parse($"Zone@1 B 1 act:Verso:Recovery:0 {header}:1:32:ep:aa:00:1:-:-:-:q2:-:a11.12 Boss:30:1:0:1 Verso:70:3:1:1");
            var solo=State.Parse($"Zone@1 B 1 act:Boss:Strike:0 {header}:1:34:ep:aa:00:2:2:2:-:s2:-:a15.16 Boss:30:1:0:1 Verso:70:3:1:1");
            var individual=State.Parse(cue.Text.Replace("g2:-:a11.12","i2:-"));
            foreach (var claim in new[]{cue,qte,solo,individual})
            {
                check(Submit(both,true,claim)==default && Submit(default,true,claim)==default &&
                    Submit(both,true,claim).Buttons==0x3000,"every fresh P2 opening requires release before joining "+claim.Battle!.Cue);
                check(shared.Sample(layout,!host,claim,both,true)==default,"a different computer cannot contribute to shared P2");
            }
            check(Submit(default,true,State.Parse(cue.Text.Replace("g2:","g1:")))==default &&
                Submit(both,true,State.Parse(cue.Text.Replace("g2:","g1:")))==default,"exclusive role grants no joint controls");
            backend.Mask=7;
            check(set.Poll().Check is {Ready:false,Revision:1},"spare physical port loss revokes the combined stream");
            var room=new Roster(layout,true,true).Bind([ControlRole.Verso,ControlRole.Lune],2);
            check(room.Controllers(ControlRole.Party).Count()==2 && room.Controllers(ControlRole.Lune).Count()==2 &&
                room.Controllers(ControlRole.Party).All(p=>p.Pc==(host?0:1)),"both grants stay on the selected computer");
            var invite5=new Invite(new(IPAddress.Loopback,3334),new byte[32],new byte[32],layout,2);
            check(Invite.Parse(invite5.ToString()).Layout==layout,"joint reaction invite round-trips");
            Invalid(()=>Invite.Parse(invite5.ToString().Replace("e33-v5","e33-v4")),"joint layout cannot be downgraded");
            Invalid(()=>Invite.Parse(invite5.ToString().Replace(layout.Code,"2+1")),"ordinary counts cannot claim joint mode");
        }
        var timing = new DefenseTiming();
        for (var ack = 100; ack <= 400; ack += 100) timing.Record(ack + 160, ack);
        check(timing.LeadMs == 80, "head start uses recent one-way estimates");
        timing.Record(890,400);
        check(timing.LeadMs == 80, "a repeated echo cannot change the lead");
        timing.Record(900,500);
        check(timing.LeadMs == 120, "head start is bounded under jitter");
        timing.Record(1400,600);
        check(timing.LeadMs == 0, "stalls invalidate old head starts");
        await using (var menu = new Lobby(new TestDevices(A), new byte[32]))
        {
            await menu.Choose("multi"); await menu.Choose("host"); await menu.Choose("pair");
            check(menu.Defender == 1 && menu.Note.Contains("P1"), "menu defaults to a single P1 defender");
            await menu.Choose("defense"); await menu.Choose("one"); await menu.Choose("seat3");
            check(menu.Page == "duo" && menu.Defender == 1, "no P3 selection in a two-player lobby");
            await menu.Choose("back"); await menu.Choose("individual");
            check(menu.Page == "p1" && menu.Defender == 0, "individual mode disables group defense");
            await menu.Choose("defense"); await menu.Choose("one"); await menu.Choose("seat2");
            check(menu.Page == "p1" && menu.Defender == 2, "menu designates a guest defender");
        }
        var example = new Invite(new(IPAddress.Loopback,3334),new byte[32],new byte[32],PadLayout.Pair,2);
        Invalid(() => Invite.Parse(example.ToString().Replace("/1+1/2/", "/1+1/3/")), "reject P3 for two seats");
        Invalid(() => Invite.Parse(example.ToString().Replace("/1+1/2/", "/1+1/02/")), "reject noncanonical defender");
        check(Invite.Parse((example with { Defender = 0 }).ToString()).Defender == 0, "individual mode round trip");
        foreach (var layout in new[] { PadLayout.Pair, PadLayout.TwoHost, PadLayout.TwoGuest })
        {
            int all = (1 << layout.Total) - 1;
            check((layout.Mask(true) & layout.Mask(false)) == 0 && (layout.Mask(true) | layout.Mask(false)) == all,
                $"{layout.Code} ownership is disjoint and complete");
            foreach (bool host in new[] { true, false })
            {
                var local = layout.Mask(host);
                var remote = layout.Mask(!host);
                var backend = new TestBackend(local);
                using (var set = new ControllerSet(backend, layout, host))
                {
                    check(backend.Reserved == remote && backend.Mask == all, $"{layout.Code} host={host} reserves only the peer");
                    int i = layout.First(host);
                    int j = layout.First(!host);
                    backend.Inputs[j] = Start;
                    backend.Inputs[i] = LB;
                    check(set.Poll().Check.Ready == !layout.Multi, "held LB at setup does not confirm a new layout");
                    backend.Inputs[i] = default;
                    set.Poll();
                    for (int n = 0; n < layout.Count(host); n++)
                    {
                        backend.Inputs[i+n] = LB;
                        set.Poll();
                        backend.Inputs[i+n] = default;
                        var step = set.Poll().Check;
                        check(step.Ready == (!layout.Multi || n+1 == layout.Count(host)), "every physical pad confirms independently");
                    }
                    backend.Inputs[i] = A;
                    if (layout.Count(host) == 2) backend.Inputs[i+1] = B;
                    var sample = set.Poll();
                    check(sample.Local == new Pads(A, layout.Count(host) == 2 ? B : default) && sample.Check.Ready,
                        "read the local range in player order without virtual feedback");
                    set.Submit(new(B, layout.Count(!host) == 2 ? A : default));
                    check(backend.Outputs[j] == B && (layout.Count(!host) != 2 || backend.Outputs[j+1] == A),
                        "remote reports land on the reserved player numbers");
                    set.Submit(default);
                    check(backend.Outputs.All(x => x == default), "neutral submit releases every remote pad");
                    backend.Mask &= ~(1 << i);
                    var missing = set.Poll().Check;
                    backend.Mask = all;
                    var back = set.Poll().Check;
                    check(!missing.Ready && back.Ready == !layout.Multi && back.Revision == 1 && backend.Reserved == remote,
                        "hot-plug keeps reservations and requires fresh three-player confirmation");
                }
                check(backend.Disposed, "all reservations released on exit");
            }
        }

        var failing = new TestBackend(1) { FailOn = 2 };
        Invalid(() => new ControllerSet(failing, PadLayout.TwoGuest, true), "second device reservation can fail safely");
        check(failing.Disposed && failing.Reserved == 0, "partial setup releases first pad");
        check(!ControllerSet.CanStart(PadLayout.TwoGuest, true, 3) &&
              !ControllerSet.CanStart(PadLayout.TwoHost, false, 2) &&
              !ControllerSet.CanStart(PadLayout.TwoHost, true, 11), "reject collisions and extra physical devices");

        var frame = new Packet(420, 150, new Pads(A, B), World, 2, 3);
        var bytes = frame.Encode(2);
        var decoded = await Packet.Read(new MemoryStream(bytes), default, 2);
        check(decoded.State?.Text == World.Text && decoded with { State = World } == frame,
            "v3 two complete reports share one clock and state");
        static void Decode(byte[] buf, int count = 2) => Packet.Read(new MemoryStream(buf), default, count).GetAwaiter().GetResult();
        Invalid(() => Decode(bytes, 1), "reject sender claiming the other player's slot");
        Invalid(() => Decode(bytes[..^1]), "reject truncated v3 payload");
        Invalid(() => frame.Encode(1), "cannot silently truncate a second player");
        foreach (var (offset, value) in new (int, byte)[] { (18, 0), (18, 3), (19, 2), (19, 0), (41, 4) })
        {
            var bad = bytes.ToArray();
            bad[offset] = value;
            Invalid(() => Decode(bad), $"reject invalid report header or second-pad buttons at byte {offset}");
        }
        bytes[0] = 12;
        bytes[1] = 0;
        Invalid(() => Decode(bytes), "reject declared size shorter than expected reports");

        var game = new Fake(Hit(1), default) { Layout = PadLayout.TwoHost };
        var session = new Session(false, game, _ => { });
        session.Step(1000, new(100, 980, default, Hit(1)));
        session.Step(1010, new(110, 990, new Pads(A, LB), Hit(2)));
        session.Step(1015, new(115, 995, new Pads(default, LB), Hit(2)));
        game.Scene = Hit(2);
        int before = game.Corrections;
        session.Step(1040, new(140, 1020, new Pads(default, LB), Hit(2)));
        check(game.Outputs == new Pads(A with { LT = 0, RT = 0, LX = 0, LY = 0, RX = 0, RY = 0 }, LB)
            && game.Corrections == before+1, "overlapping parries stay independent with one correction");
        session.Step(1066, new(166, 1046, new Pads(default, LB), Hit(2)));
        check(game.Outputs == new Pads(default, LB), "first player's tap expires without dropping second player's hold");
        session.Step(1070, new(170, 1050, new Pads(B, LB), Hit(3)));
        session.Step(1076, new(176, 1056, default, null, 1, 0, false));
        check(!game.Check.Ready && game.Outputs == default && game.Update == null, "disconnect mid-parry disarms both players");
        game.Check = new(true, 0);
        game.Scene = Hit(3);
        session.Step(1085, new(185, 1065, default, Hit(3), 1, 0));
        check(game.Update != null && game.Outputs == default, "no stale tap after reconfirmation");
        session.Step(1095, new(195, 1075, new Pads(A, B), Hit(3), 1, 0));
        session.Step(1350);
        check(game.Outputs == default && game.Update == null, "stalled link clears both remote controllers");
        Invalid(() => session.Step(1360, new(200, 1290, default, Hit(3), 0, 0)), "reject a previous device revision");

        var leadHost = new Fake(World, Start) { Layout = PadLayout.TwoGuest };
        var priority = new Session(true, leadHost, _ => { });
        priority.Step(1000, new(100, 990, new Pads(Start, A), World));
        check(leadHost.Outputs == new Pads(default, A), "simultaneous START gives host priority without losing other inputs");
        var guest = new Fake(World, Start) { Layout = PadLayout.TwoGuest };
        new Session(false, guest, _ => { }).Step(1000, new(100, 990, Start, World));
        check(guest.Output == Start, "guest receives the host START press");

        using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(20));
        var ct = deadline.Token;
        byte[] build = new byte[32];
        using var server = new Server(new(IPAddress.Loopback, 0), PadLayout.TwoHost);
        string invite = server.Invite.ToString();
        Invalid(() => Invite.Parse(invite.Replace("2+1", "2+2")), "reject over-capacity invitation");
        Invalid(() => Invite.Parse(invite.Replace("2+1", "1+1")), "two-player invitations remain v2");
        Invalid(() => Invite.Parse(invite.Replace("e33-v3", "e33-v2")), "reject a v3 layout in a v2 invite");
        var accept = server.Accept(build, ct);
        var join = Server.Join(Invite.Parse(invite.Replace("2+1", "1+2")), build, ct);
        try { await Task.WhenAll(accept, join); }
        catch (InvalidDataException) { }
        check(accept.IsFaulted && join.IsFaulted, "a valid invite with altered counts fails the handshake on both sides");
        using (var group = new Server(new(IPAddress.Loopback, 0), PadLayout.Pair, 1))
        {
            var host = group.Accept(build, ct);
            var altered = Server.Join(group.Invite with { Defender = 2 }, build, ct);
            try { await Task.WhenAll(host, altered); }
            catch (InvalidDataException) { }
            check(host.IsFaulted && altered.IsFaulted, "both peers reject an edited group defender during handshake");
        }

        foreach (var layout in new[] { PadLayout.TwoHost, PadLayout.TwoGuest })
        {
            var hd = new TestDevices(A);
            var gd = new TestDevices(B);
            await using var h = new Lobby(hd, build);
            await using var g = new Lobby(gd, build);
            await h.Choose("multi");
            await h.Choose("host");
            await h.Choose(layout == PadLayout.TwoHost ? "twohost" : "twoguest");
            await h.Choose("defense"); await h.Choose("one"); await h.Choose("seat3");
            var hp = hd.Player!;
            hp.Check = new(false, 0, "Press LB");
            await h.Choose("open");
            check(h.Page == "p1" && h.Note == "Press LB", "no lobby until host pads are verified");
            hp.Check = new(true, 0);
            await h.Choose("open");
            await h.Choose("copy");
            gd.Invite = Invite.Parse(hd.Invite!.ToString());
            await g.Choose("multi");
            await g.Choose("join");
            await g.Choose("paste");
            var gp = gd.Player!;
            check(gp.Layout == layout && hp.Layout == layout && g.Page == "p2", $"{layout.Code} guest reserves the advertised layout");
            gp.Check = new(false, 0, "Press LB");
            await g.Choose("connect");
            check(g.Page == "p2", "no connection until all guest pads are verified");
            gp.Check = new(true, 0);
            gd.Invite = hd.Invite! with { Layout = PadLayout.Pair };
            await g.Choose("paste");
            await g.Choose("connect");
            check(g.Page == "p2" && g.Note == "Paste an invite first", "rejected replacement clears the previous invite");
            gd.Invite = Invite.Parse(hd.Invite!.ToString());
            await g.Choose("paste");
            if (layout.Host == 2) hp.Additional = LB;
            if (layout.Guest == 2) gp.Additional = LB;
            await g.Choose("connect");
            async Task Until(Func<bool> condition, string name)
            {
                while (!condition())
                {
                    await h.Advance();
                    await g.Advance();
                    await Task.Delay(10, ct);
                }
                check(true, layout.Code + " " + name);
            }
            await Until(() => h.Page == "paired" && g.Page == "paired", "connects over loopback TLS");
            check(h.Defender == 3 && g.Defender == 3 && g.DefenseSettings == $"D3.{layout.Host}.3.0 ",
                "guest receives P3 selection and designated device gets no delay");
            hp.Scene = gp.Scene = World;
            var sentByHost = new Pads(A, hp.Additional);
            var sentByGuest = new Pads(B, gp.Additional);
            await Until(() => hp.Outputs == sentByGuest && gp.Outputs == sentByHost && gp.Update != null, "relays every analog axis and button in order");
            hp.Check = new(false, 1, "Reconnect");
            await Until(() => !gp.Check.Ready && hp.Outputs == default && gp.Outputs == default, "both sides release and recheck after loss");
            hp.Check = new(true, 1);
            await Until(() => h.Note.Contains("peer controllers"), "one-sided reconfirmation leaves relay suspended");
            gp.Check = new(true, 0);
            await Until(() => hp.Outputs == sentByGuest && gp.Outputs == sentByHost, "both confirmations restore original player numbers");
            gp.Scene = null;
            await Until(() => hp.Outputs == default && gp.Outputs == default, "losing focus or disarming clears every virtual pad");
            await g.Choose("back");
            await h.Choose("back");
            check(gp.Disposed && hp.Disposed, "disconnect disposes both reservations");
        }
    }

    sealed class TestBackend(int connected) : IPadBackend
    {
        public int Mask = connected, Reserved;
        public int FailOn = -1;
        public bool Disposed;
        public PadState[] Inputs = new PadState[4], Outputs = new PadState[4];
        public PadState? Read(int index) => (Mask & (1 << index)) != 0 ? Inputs[index] : null;
        public void Reserve(int index)
        {
            if (index == FailOn || (Mask & (1 << index)) != 0) throw new InvalidOperationException();
            Reserved |= 1 << index;
            Mask |= 1 << index;
        }
        public void Write(int index, PadState pad)
        {
            if ((Reserved & (1 << index)) == 0) throw new Exception("Attempt to submit to a physical pad");
            Outputs[index] = pad;
        }
        public void Dispose() { Mask &= ~Reserved; Reserved = 0; Disposed = true; }
    }
}
