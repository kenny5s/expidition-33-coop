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
            ("home", 2, "Multiplayer", "multi"), ("main", 1, "Host", "host"),
            ("layout", 1, "Host 1   Guest 1", "pair"), ("layout", 2, "Host 2   Guest 1", "twohost"),
            ("layout", 3, "Host 1   Guest 2", "twoguest"), ("layout", 4, "Back", "back"),
            ("p1", 1, "Open Lobby", "open"), ("main", 2, "Join", "join"),
            ("invite", 1, "Paste Invite", "paste"), ("p2", 1, "Connect", "connect"),
            ("p2", 2, "Check Pads", "test"), ("p2", 3, "Paste Invite", "paste"), ("p2", 4, "Back", "back")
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

        foreach (var layout in new[] { PadLayout.TwoHost, PadLayout.TwoGuest })
        {
            var hd = new TestDevices(A);
            var gd = new TestDevices(B);
            await using var h = new Lobby(hd, build);
            await using var g = new Lobby(gd, build);
            await h.Choose("multi");
            await h.Choose("host");
            await h.Choose(layout == PadLayout.TwoHost ? "twohost" : "twoguest");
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
