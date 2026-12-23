using System.Net;
using System.Net.Sockets;
using System.Security.Authentication;
using NativeCoop;

if (args.Contains("--help"))
{
    Console.WriteLine("""
        NativeCoop                         Launch Steam with the in-game multiplayer menu
        NativeCoop play [private Play folder]
        NativeCoop singleplayer <EXPEDITION_N.sav> [Play folder]   Back up one normal Steam slot, then play locally
        NativeCoop campaign host [EXPEDITION_N.sav]    Import a private copy or continue the last campaign
        NativeCoop campaign join                      Use an empty guest profile
        NativeCoop campaign-local host|join|solo      Same campaign options with the installed mod, no global mount
        NativeCoop trial-local host|join              Check a two-PC private campaign and local file metadata
        NativeCoop campaign solo                      Continue your private host campaign alone
        NativeCoop host <game folder> [private IPv4] [port] [--pads 1+1|2+1|1+2]
        NativeCoop join <game folder> [--pads 1+1|2+1|1+2]
        NativeCoop check <game folder> host|join
        NativeCoop check-trial <host trial.txt> <guest trial.txt>   Compare a tower victory and shared reload
        NativeCoop check-loads <host trial.txt> <guest trial.txt>   Compare confirmed campaign downloads offline
        NativeCoop observe <game folder> [seconds]
        NativeCoop compare host <game folder> [private IPv4] [port]
        NativeCoop compare join <game folder>
        Guest test mode for play, campaign join, join or compare join
          Append --latency RTT [--jitter MS] [--seed N] or use --latency DOWN/UP in ms.
          Example: NativeCoop campaign join --latency 120 --jitter 15
          Adds delay to the existing connection. Hosting is unaffected.
        Defaults to loopback port 3334. Join prompts for the private invite.
        Use the same host+guest pad counts on both PCs. Default is 1+1.
        Compare sends game state only. Both players must use the same mode.
        Matching game, local co-op and UE4SS are required. Playing also needs ViGEmBus.
        Use a test checkpoint. F8 toggles input and state synchronization.
        """);
    return 0;
}

using var stop = new CancellationTokenSource();
Console.CancelKeyPress += (_, e) => { e.Cancel = true; stop.Cancel(); };
var ct = stop.Token;
try
{
    if (args is ["check-trial",var hostTrial,var guestTrial])
    {
        TrialCheck.Compare(hostTrial,guestTrial,true);
        Console.WriteLine("Matched tower trial observations through victory, exploration and a shared reload.");
        Console.WriteLine("Confirm the physical PCs, controllers and restored installations separately.");
        return 0;
    }
    if (args is ["check-loads",var hostFile,var guestFile])
    {
        int loads=CampaignReport.CheckLoads(hostFile,guestFile);
        Console.WriteLine($"Matched build, controller layout and {loads} confirmed host checkpoint and index transfer(s).");
        return 0;
    }
    NetworkSimulation? simulation = null;
    int latency = Array.IndexOf(args, "--latency");
    if (latency >= 0)
    {
        simulation = NetworkSimulation.Parse(args[latency..]);
        args = args[..latency];
        if (args is not (["play"] or ["play", _] or ["campaign" or "campaign-local", "join"] or ["join", _, ..] or ["compare", "join", _]))
            throw new ArgumentException("Use --latency after play, campaign join, join or compare join.");
        if (simulation != null) Console.WriteLine($"Guest network simulation enabled. {simulation}");
    }
    if (args.Contains("--jitter") || args.Contains("--seed"))
        throw new ArgumentException("Specify --latency before --jitter or --seed.");
    if (args is ["singleplayer", _] or ["singleplayer", _, _])
    {
        await Launcher.Run(args.Length == 3 ? args[2] : null, ct, "singleplayer", args[1]);
        return 0;
    }
    if (args is ["trial-local", "host" or "join"] or ["trial-local", "host", _])
    {
        await Launcher.Run(null, ct, args[1], args.Length==3 ? args[2] : null, localRuntime:true, trial:true);
        return 0;
    }
    if (args is ["campaign" or "campaign-local", "host" or "join" or "solo"] or ["campaign" or "campaign-local", "host", _])
    {
        await Launcher.Run(null, ct, args[1], args.Length == 3 ? args[2] : null, simulation, localRuntime: args[0] == "campaign-local");
        return 0;
    }
    if (args is [] or ["play"] or ["play", _])
    {
        await Launcher.Run(args.Length == 2 ? args[1] : null, ct, simulation: simulation);
        return 0;
    }
    if (args is ["observe", _] or ["observe", _, _])
    {
        int seconds = args.Length == 3 ? int.Parse(args[2]) : 0;
        if (seconds < 0) throw new ArgumentOutOfRangeException(nameof(seconds));
        var observer = Bridge.Observer(args[1]);
        Console.WriteLine("Read-only local observation. No network or virtual controller. Ctrl+C to stop.");
        long start = Environment.TickCount64, printed = 0;
        string? last = null;
        using var timer = new PeriodicTimer(TimeSpan.FromMilliseconds(20));
        while (await timer.WaitForNextTickAsync(ct))
        {
            long now = Environment.TickCount64;
            if (seconds != 0 && now - start >= seconds * 1000L) break;
            var state = observer.Read(now);
            var status = observer.Status(now);
            if (last == status && (state == null || now - printed < 2000)) continue;
            last = status;
            printed = now;
            var pos = state?.Position is { } p ? $"  XYZ {p[0]:F0} {p[1]:F0} {p[2]:F0}" : "";
            Console.WriteLine($"[{observer.Frame}] {status}{pos}");
        }
        return 0;
    }
    if (args is ["check", var folder, "host" or "join"])
    {
        var (_, digest) = Bridge.FromGame(folder, args[2] == "host");
        Console.WriteLine($"Game and bridge files found. Match this build ID on both PCs: {Convert.ToHexString(digest)}");
        return 0;
    }
    bool compare = args[0] == "compare";
    if (compare) args = args[1..];
    var layout = PadLayout.Pair;
    if (!compare && args is [.., "--pads", var counts])
    {
        layout = PadLayout.Parse(counts);
        args = args[..^2];
    }
    if (args is not (["join", _] or ["host", _] or ["host", _, _] or ["host", _, _, _]))
        throw new ArgumentException("Run NativeCoop --help for usage.");
    bool host = args[0] == "host";
    var (bridge, build) = Bridge.FromGame(args[1], host);
    if (!compare && !OperatingSystem.IsWindows()) throw new PlatformNotSupportedException("XInput requires Windows.");
    using var controllers = compare ? null : new WindowsGame(host, bridge, layout);
    IGame game = controllers is null ? new ComparisonGame(bridge) : controllers;
    if (compare)
    {
        build = ComparisonGame.BuildId(build);
        Console.WriteLine("Read-only comparison. Shares armed game state even in the background. No controllers or corrections.");
    }
    else
    {
        Console.WriteLine($"{layout.Slots(!host)} virtual pad ready. Local controllers: {layout.Slots(host)}.");
        if (layout.Multi)
        {
            string? prompt = null;
            while (controllers!.Check is { Ready: false } check)
            {
                if (prompt != check.Prompt) Console.WriteLine(check.Prompt);
                prompt = check.Prompt;
                await Task.Delay(50, ct);
            }
            Console.WriteLine("All local controllers verified.");
        }
        else if (!host && !controllers!.Check.Ready) Console.WriteLine("Now connect your physical controller as P2.");
    }
    Console.WriteLine("Load matching test checkpoints. F8 on both PCs to start. Ctrl+C to stop.");
    if (host)
    {
        var ip = args.Length > 2 ? IPAddress.Parse(args[2]) : IPAddress.Loopback;
        int port = args.Length > 3 ? int.Parse(args[3]) : 3334;
        using var server = new Server(new(ip, port), layout);
        if (IPAddress.IsLoopback(ip)) Console.WriteLine("Local only. Supply your private LAN or Tailscale IPv4 for another PC.");
        Console.WriteLine($"Private invitation for one trusted friend, valid until exit:\n{server.Invite}");
        while (!ct.IsCancellationRequested)
        {
            try
            {
                using var peer = await server.Accept(build, ct);
                await new Session(true, game, Console.WriteLine).Run(peer, ct);
            }
            catch (Exception error) when (!ct.IsCancellationRequested &&
                error is IOException or SocketException or InvalidDataException or AuthenticationException or
                OperationCanceledException or TimeoutException)
            {
                Console.WriteLine($"{error.Message} Waiting for a new connection.");
            }
        }
    }
    else
    {
        Invite? invite = null;
        while (!ct.IsCancellationRequested)
        {
            Console.Write(invite == null ? "Paste private invitation: " :
                "Enter to retry, paste a new invitation, or type Q to quit: ");
            var line = await Console.In.ReadLineAsync(ct);
            if (line == null || string.Equals(line.Trim(), "q", StringComparison.OrdinalIgnoreCase)) return 0;
            try
            {
                if (invite == null || !string.IsNullOrWhiteSpace(line)) invite = Invite.Parse(line);
                if (invite.Defender != null)
                    throw new FormatException("Join this group-defense invite through Multiplayer > Join in the game menu.");
                if (invite.Layout != layout)
                    throw new FormatException($"Layout mismatch. Restart join with --pads {invite.Layout.Code}.");
                using var peer = await Server.Join(invite, build, ct, Console.WriteLine, simulation: simulation);
                await new Session(false, game, Console.WriteLine).Run(peer, ct);
                break;
            }
            catch (Exception error) when (!ct.IsCancellationRequested && !Console.IsInputRedirected &&
                error is IOException or SocketException or InvalidDataException or AuthenticationException or
                TimeoutException or FormatException)
            {
                Console.Error.WriteLine(error.Message);
                if (error is FormatException or AuthenticationException or InvalidDataException) invite = null;
            }
        }
    }
    return 0;
}
catch (OperationCanceledException) when (ct.IsCancellationRequested) { return 0; }
catch (Exception e)
{
    Console.Error.WriteLine(e.GetBaseException().Message);
    if (args.Length == 0 && !Console.IsInputRedirected)
    {
        Console.Error.WriteLine("See START-HERE.md. Press Enter to close.");
        Console.ReadLine();
    }
    return 1;
}
