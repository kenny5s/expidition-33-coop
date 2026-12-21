using System.Diagnostics;
using System.Net;
using NativeCoop;
using RemotePlay;

// Two OS processes run the shipped lobby, receipt checks, TLS session, pad
// routing and Lua. Replace Unreal objects and hardware with the test fixtures.
internal static class PairedLobby
{
    static Process Guest()
    {
        var exe = Environment.ProcessPath!;
        var info = new ProcessStartInfo(exe)
        {
            UseShellExecute=false, CreateNoWindow=true, RedirectStandardInput=true, RedirectStandardOutput=true
        };
        if (Path.GetFileNameWithoutExtension(exe).Equals("dotnet",StringComparison.OrdinalIgnoreCase))
            info.ArgumentList.Add(typeof(PairedLobby).Assembly.Location);
        info.ArgumentList.Add("--paired-guest");
        return Process.Start(info) ?? throw new InvalidOperationException("Could not launch guest fixture");
    }

    public static async Task Run(bool host)
    {
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(35));
        var token = timeout.Token;
        var vm = BattleTests.Named(host, false);
        var first = new PadState(0x100,0,0,0,0,0,0);
        var second = new PadState(0x200,0,0,0,0,0,0);
        var devices = new TestDevices(first);
        await using var lobby = new Lobby(devices, new byte[32]);
        using var child = host ? Guest() : null;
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
            await Task.Delay(10,token);
        }
        if (lobby.RosterSettings!="R132/Expedition/Ken/Will/Sam|") throw new InvalidDataException("Roster mismatch");
        var folder = Directory.CreateTempSubdirectory("nativecoop-pair-");
        var mail = new MenuMailbox(folder.FullName);
        try
        {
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
                mail.Publish(1000,lobby);
                vm.Globals["lobby"] = File.ReadAllText(Path.Combine(folder.FullName,"lobby.txt"));
                vm.DoString(script + " tick() tick()");
                var observed = BattleTests.Read(vm);
                if (observed.Battle?.Cue!=kind || !vm.DoString("return battle.hint").String.Contains(hint))
                    throw new InvalidDataException($"No matching {kind} HUD");
                var player=devices.Player!;
                player.Scene=observed;
                var expected = kind is 't' or 'q' ? (host ? new Pads(default,second) : default)
                    : (host ? default : new Pads(first));
                while (player.Outputs != expected || !lobby.Note.StartsWith("Live") ||
                    !lobby.Note.Contains("ms RTT") || !host && player.Update?.Battle?.Cue!=kind)
                {
                    await Task.Delay(10,token);
                    vm.DoString("tick()");
                    player.Scene=BattleTests.Read(vm);
                }
                await Send(kind.ToString());
                if (await Receive()!=kind.ToString()) throw new InvalidDataException("Unmatched phase");
                if (host) Console.WriteLine($"Paired {kind}: {hint}, {lobby.Note}");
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
