using System.Diagnostics;
using System.Net;
using NativeCoop;
using RemotePlay;

// Two OS processes run the shipped lobby, receipt checks, TLS session, pad
// routing and Lua. Replace Unreal objects and hardware with the test fixtures.
internal static class PairedLobby
{
    static Process Guest(string[] options)
    {
        var exe = Environment.ProcessPath!;
        var info = new ProcessStartInfo(exe)
        {
            UseShellExecute=false, CreateNoWindow=true, RedirectStandardInput=true, RedirectStandardOutput=true
        };
        if (Path.GetFileNameWithoutExtension(exe).Equals("dotnet",StringComparison.OrdinalIgnoreCase))
            info.ArgumentList.Add(typeof(PairedLobby).Assembly.Location);
        info.ArgumentList.Add("--paired-guest");
        foreach (string option in options) info.ArgumentList.Add(option);
        return Process.Start(info) ?? throw new InvalidOperationException("Could not launch guest fixture");
    }

    public static async Task Run(bool host, string[] options)
    {
        int pause = 0;
        var settings = options;
        if (options is [.., "--pause", var ms])
        {
            if (!int.TryParse(ms, out pause) || pause is < 600 or > 4000)
                throw new ArgumentException("Use --pause 600 to 4000 at the end of the command.");
            settings = options[..^2];
        }
        var simulation = NetworkSimulation.Parse(settings);
        if (pause > 0 && (simulation == null || simulation.Down + simulation.Up + 2 * simulation.Jitter > 400))
            throw new ArgumentException("Use --pause with a nonzero delay and at most 400 ms RTT including jitter.");
        if (host && simulation != null) Console.WriteLine(simulation);
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(35));
        var token = timeout.Token;
        var vm = BattleTests.Named(host, false);
        // Dispatch UE-style timers on the simulated game thread. A timeout
        // must release playback even if no further packets get through.
        vm.DoString("""
            delayed={}
            function ExecuteWithDelay(ms,callback)
                delayed[#delayed+1]={due=clockMs+ms,run=callback}
            end
            function timers()
                for i=#delayed,1,-1 do
                    if delayed[i].due<=clockMs then table.remove(delayed,i).run() end
                end
            end
            """);
        var first = new PadState(0x100,0,0,0,0,0,0);
        var second = new PadState(0x200,0,0,0,0,0,0);
        var devices = new TestDevices(first);
        await using var lobby = new Lobby(devices, new byte[32], simulation: host ? null : simulation);
        using var child = host ? Guest(options) : null;
        var input = host ? child!.StandardOutput : Console.In;
        var output = host ? child!.StandardInput : Console.Out;
        async Task Send(string text)
        {
            await output.WriteLineAsync(text);
            await output.FlushAsync();
        }
        async Task<string> Receive() => await input.ReadLineAsync(token) ?? throw new EndOfStreamException();
        async Task Select(params string[] actions)
        {
            foreach (string action in actions) await lobby.Choose(action);
        }
        if (host)
        {
            devices.Label = "Ken";
            await Select("multi","host","twoguest","players","names","local1","pasteName","save","back",
                "slots","slot2","slot3","slot3","back","back","open","copy");
            await Send(devices.Invite!.ToString());
        }
        else
        {
            var invite = Invite.Parse(await Receive());
            if (!IPAddress.IsLoopback(invite.Endpoint.Address)) throw new InvalidDataException("Loopback tests only");
            devices.Invite = invite;
            devices.Label = "Will";
            await Select("multi","join","paste","players","names","local1","pasteName","save");
            devices.Label = "Sam";
            await Select("local2","pasteName","save","back","back","connect");
            devices.Player!.Additional = second;
        }
        while (lobby.Page!="paired")
        {
            await lobby.Advance();
            if (lobby.Page is not ("listen" or "dial" or "paired") || child?.HasExited == true)
                throw new IOException($"Pairing stopped. {lobby.Note}");
            await Task.Delay(10,token);
        }
        if (lobby.RosterSettings!="R132/Expedition/Ken/Will/Sam|") throw new InvalidDataException("Roster mismatch");
        var folder = Directory.CreateTempSubdirectory("nativecoop-pair-");
        var mail = new MenuMailbox(folder.FullName);
        try
        {
            var times = new List<long>();
            LinkStatus? prior = null;
            bool expectStall = simulation?.MinimumRtt > 500;
            var player = devices.Player!;
            long nextMail=0,nextFrame=0;
            void Timers()
            {
                vm.Globals["clockMs"]=(double)NetworkSimulation.Now;
                vm.DoString("timers()");
            }
            void Publish()
            {
                mail.Publish(1000,lobby);
                vm.Globals["lobby"] = File.ReadAllText(Path.Combine(folder.FullName,"lobby.txt"));
                nextMail=NetworkSimulation.Now+75;
            }
            async Task Tick()
            {
                try { await Task.Delay(10,token); }
                catch (OperationCanceledException)
                {
                    throw new TimeoutException($"No progress in {lobby.Page}. {lobby.Note}");
                }
                await lobby.Advance();
                if (lobby.Page != "paired") throw new IOException($"Disconnected. {lobby.Note}");
                Timers();
                if (NetworkSimulation.Now>=nextMail) Publish();
                if (NetworkSimulation.Now>=nextFrame)
                {
                    vm.DoString("tick()");
                    player.Scene=BattleTests.Read(vm);
                    nextFrame=NetworkSimulation.Now+50;
                    if (!expectStall && player.Scene.Battle?.Opening?.Phase=='x')
                        throw new InvalidDataException($"Windup expired in {lobby.Note}");
                }
                var sample = lobby.Status;
                if (sample?.RoundTripMs is long rtt && !ReferenceEquals(prior,sample)) times.Add(rtt);
                prior = sample;
                if (expectStall && (player.Outputs != default || player.Update != null))
                    throw new InvalidDataException("Input or state applied during excessive latency");
            }
            foreach (var (kind, script, hint) in new[]
            {
                ('t',"turn()","Sam (P3) chooses"),
                ('q',"hero.CurrentBattleSkill=object(910,'Strike')","Sam (P3) attacks"),
                ('s',"""
                    hero.CurrentBattleSkill=nil hero.IsTurnActive=false boss.IsTurnActive=true
                    pc.AC_jRPG_BattleManager.CurrentTurnCharacter=boss
                    boss.CurrentBattleSkill=object(912,'Counter') aim(ally)
                    ""","Ken (P1) defends"),
                ('g',"groupAim()","Ken (P1) defends all")
            })
            {
                Publish();
                Timers();
                vm.DoString(script + " tick() tick()");
                var observed = BattleTests.Read(vm);
                if (observed.Battle?.Cue!=kind || !vm.DoString("return battle.hint").String.Contains(hint))
                    throw new InvalidDataException($"No matching {kind} HUD");
                player.Scene=observed;
                nextFrame=NetworkSimulation.Now+50;
                if (kind!='t' && observed.Battle?.Opening is not { Phase:'w', Peer:0 })
                    throw new InvalidDataException($"No opening handshake for {kind}");
                if (expectStall)
                {
                    while (lobby.Status?.Phase != "stalled") await Tick();
                    if (kind=='t') continue;
                    while (player.Scene.Battle?.Opening?.Phase!='x') await Tick();
                    if (!vm.DoString("return seq.rate==1").Boolean)
                        throw new InvalidDataException("Stall left an animation slowed");
                    if (lobby.Status?.Phase != "stalled") throw new InvalidDataException("Unstable stall");
                    await Send("stalled");
                    if (await Receive()!="stalled") throw new InvalidDataException("Peer did not stall");
                    if (host) Console.WriteLine("Both peers stalled and restored animation speed. No remote inputs or corrections.");
                    break;
                }
                var expected = kind is 't' or 'q' ? (host ? new Pads(default,second) : default)
                    : (host ? default : new Pads(first));
                // A previous phase can have the same buttons. Exercise the
                // running clocks and wait for fresh samples before advancing.
                int start = times.Count;
                while (times.Count - start < 12 || player.Outputs != expected ||
                    kind!='t' && player.Scene.Battle?.Opening?.Phase!='a' ||
                    lobby.Status?.Phase != "live" || !host && player.Update?.Battle?.Cue!=kind)
                {
                    await Tick();
                }
                await Send(kind.ToString());
                if (await Receive()!=kind.ToString()) throw new InvalidDataException("Unmatched phase");
                if (kind=='q')
                {
                    // The test pipe compares results only after each actual
                    // mailbox/bridge computed its own draw from the TLS lobby.
                    vm.DoString("""
                        if role=="join" then rollHit(as,29,30,6) end
                        shared=rollHit(bs,role=="host" and 1 or 99,50)
                        event("NotifyListeners",shared)
                        """);
                    string value=vm.DoString("return shared.CriticalRoll").Number.ToString("R",System.Globalization.CultureInfo.InvariantCulture);
                    await Send(value);
                    if (await Receive()!=value) throw new InvalidDataException("Independent critical rolls did not agree");
                    int beforeHit=times.Count;
                    while (times.Count-beforeHit<10 || player.Scene?.Battle?.Damage.Length!=3 ||
                        lobby.Status?.Phase!="live" || player.Outputs!=expected ||
                        !host && player.Update?.Battle?.Damage.Length!=3) await Tick();
                    await Send("hit");
                    if (await Receive()!="hit") throw new InvalidDataException("Missing shared hit confirmation");
                    if (host) Console.WriteLine("Both bridges agreed on the critical draw despite different local rolls and guest noise.");
                }
                if (kind=='s')
                {
                    foreach (var (number,mode) in new[] { (1,"hit"), (2,"shield") })
                    {
                        Publish();
                        Timers();
                        // The guest's provisional loss must be replaced through
                        // the game mailbox, never through the test pipe.
                        if (!host && number==1) vm.DoString("testLoss=3.25");
                        vm.DoString($"enemyHit('{mode}') tick() tick()");
                        player.Scene=BattleTests.Read(vm);
                        if (player.Scene.Battle?.Hit is not { Phase:'p' } offer || offer.Serial!=number ||
                            !vm.DoString("return seq.rate==0.01").Boolean)
                            throw new InvalidDataException("Missing single-defense offer");
                        bool gated=false;
                        while (player.Scene.Battle?.Hit?.Phase!='r' || lobby.Status?.Phase!="live" ||
                            player.Outputs!=expected || !host && player.Update?.Battle?.Hit?.Serial!=number)
                        {
                            await Tick();
                            if (lobby.Status?.Phase=="hit" && player.Outputs==default && player.Update==null)
                                gated=true;
                            if (player.Scene.Conflict || lobby.Status?.Phase=="conflict")
                                throw new InvalidDataException("Hit receipt failed to converge");
                        }
                        if (!gated || !vm.DoString("return seq.rate==1").Boolean)
                            throw new InvalidDataException("Missing input gate or playback restoration");
                        var result=player.Scene.Battle!;
                        if (number==1 && (result.Hit?.Outcome==null ||
                            !vm.DoString("return as.CurrentHP==8 and as.CurrentAP==1 and as.CurrentShieldPoints==1").Boolean))
                            throw new InvalidDataException("Missing committed host impact");
                        var digest=$"{result.Hit?.Serial}/{result.Hit?.Outcome}/{result.Damage}/{result.Reactions}/{result.Life}/{result.Events}/{player.Scene.Vitals}/"+
                            vm.DoString("return table.concat({bs.CurrentShieldPoints,hs.CurrentShieldPoints,as.CurrentShieldPoints},',')").String;
                        await Send(digest);
                        if (await Receive()!=digest) throw new InvalidDataException("Different post-commit combat states");
                    }
                    // The next skill is a fresh opening.
                    vm.DoString("boss.CurrentActionEffectNumber=0");
                    if (host) Console.WriteLine("Guest HP 6.75 settled to 8, both ordered impacts and shield states match after release.");
                }
                if (host) Console.WriteLine($"Paired {kind}: {hint}, {lobby.Note}" +
                    (kind=='t' ? "" : " (opening confirmed)"));
            }
            if (!expectStall)
            {
                times.Sort();
                // Windows TickCount64 can quantize an interval by a system tick.
                if (times[0] + 16 < simulation?.MinimumRtt)
                    throw new InvalidDataException($"Observed {times[0]} ms below configured RTT floor");
                string report = $"RTT over {times.Count} samples (ms)  min {times[0]}  median {times[times.Count/2]}  " +
                    $"p95 {times[(times.Count*95-1)/100]}  max {times[^1]}";
                if (host)
                {
                    Console.WriteLine($"Host  {report}");
                    Console.WriteLine($"Guest {await Receive()}");
                }
                else await Send(report);
                if (pause > 0)
                {
                    // Both sides have already seen the group defender's held
                    // input routed to the guest. No controller is disconnected.
                    if (!host) simulation!.Pause(pause);
                    while (lobby.Status?.Phase != "stalled" || player.Outputs != default || player.Update != null)
                        await Tick();
                    await Send("released");
                    if (await Receive() != "released") throw new InvalidDataException("Peer failed to release");
                    while (lobby.Status?.Phase != "live" || player.Outputs != (host ? default : new Pads(first)) ||
                           !host && player.Update?.Battle?.Cue != 'g') await Tick();
                    await Send("recovered");
                    if (await Receive() != "recovered") throw new InvalidDataException("Peer failed to recover");
                    if (host) Console.WriteLine($"Both peers released controls during the {pause} ms interruption and resumed without reconnecting.");
                }
                // Contradict one completed defense on purpose. A subsequent
                // normal-looking turn must not silently re-enable the relay.
                vm.DoString(host ? "receive(hs,false,false,true)" : "receive(hs,true,false,false)");
                while (lobby.Status?.Phase!="conflict" || player.Outputs!=default || player.Update!=null)
                    await Tick();
                var firstConflict=lobby.Status.FirstConflict;
                if (firstConflict==null || !lobby.Note.Contains(firstConflict))
                    throw new InvalidDataException("Missing terminal conflict detail");
                await Send("conflict");
                if (await Receive()!="conflict") throw new InvalidDataException("Peer missed conflict");
                vm.DoString("boss.CurrentBattleSkill=nil turn() tick()");
                player.Scene=BattleTests.Read(vm);
                for (int i=0;i<8;i++) await Tick();
                if (lobby.Status?.Phase!="conflict" || lobby.Status.FirstConflict!=firstConflict ||
                    player.Outputs!=default || player.Update!=null)
                    throw new InvalidDataException("A new turn cleared conflicting results");
                vm.DoString("beforeLoad() afterLoad() tick() tick()");
                player.Scene=BattleTests.Read(vm);
                if (player.Scene.LoadNumber!=1) throw new InvalidDataException("Missing reload marker");
                while (lobby.Status?.Phase!="live" || player.Outputs!=(host ? new Pads(default,second) : default) ||
                    !host && player.Update?.LoadNumber!=1) await Tick();
                if (lobby.Status.FirstConflict!=null || lobby.RosterSettings!="R132/Expedition/Ken/Will/Sam|")
                    throw new InvalidDataException("Reload did not restore roster and clear stale decisions");
                await Send("reloaded");
                if (await Receive()!="reloaded") throw new InvalidDataException("Peer missed reload");
                if (host) Console.WriteLine("Parry versus hit suspended both peers through the next turn. Matching reload restored play.");
                // Reproduce the live split with no active opening. One game
                // can finish while the other is still resolving its turns.
                vm.DoString(host ? "notify(bs,4,true)" : "notify(bs,4,false)");
                while (lobby.Status?.Phase!="conflict" || player.Outputs!=default || player.Update!=null)
                    await Tick();
                await Send("critical");
                if (await Receive()!="critical") throw new InvalidDataException("Peer missed critical split");
                vm.DoString(host ? "pc.AC_jRPG_BattleManager.TurnCount=21" : "pc.AC_jRPG_BattleManager.TurnCount=17");
                vm.DoString("tick() pc.fight=false tick()");
                player.Scene=BattleTests.Read(vm);
                if (player.Scene.Outcome?.LastTurn!=(host ? 21 : 17)) throw new InvalidDataException("Lost combat outcome");
                for (int i=0;i<8;i++) await Tick();
                if (lobby.Status?.Phase!="conflict" || player.Outputs!=default || player.Update!=null || lobby.WindupSettings!="")
                    throw new InvalidDataException("Exploration cleared a critical mismatch");
                await Send("world");
                if (await Receive()!="world") throw new InvalidDataException("Peer missed post-battle check");
                if (host) Console.WriteLine("Critical versus ordinary hit stayed blocked after 21 versus 17 turns.");
            }
            if (host)
            {
                await child!.WaitForExitAsync(token);
                if (child.ExitCode!=0) throw new InvalidOperationException("Guest failed");
                Console.WriteLine("Two-process lobby passed with simulated actors and controllers.");
            }
        }
        finally
        {
            File.Delete(Path.Combine(folder.FullName,"lobby.txt"));
            folder.Delete();
        }
    }
}
