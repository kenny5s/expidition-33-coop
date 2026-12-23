using System.Diagnostics;
using System.Text.Json;
using Microsoft.Win32;

namespace NativeCoop;

internal static class Launcher
{
    internal static ProcessStartInfo OverlayCommand(string action, string view, string? userDir = null, bool localRuntime = false)
    {
        var shell = Path.Combine(Environment.SystemDirectory, "WindowsPowerShell", "v1.0", "powershell.exe");
        var script = Path.Combine(AppContext.BaseDirectory, "Overlay.ps1");
        var start = new ProcessStartInfo(shell)
        {
            UseShellExecute = false, CreateNoWindow = true, WindowStyle = ProcessWindowStyle.Hidden,
            WorkingDirectory = AppContext.BaseDirectory, RedirectStandardOutput = true, RedirectStandardError = true
        };
        // A parent running pwsh can supply incompatible PowerShell 7 modules.
        // The overlay only needs modules bundled with this Windows PowerShell.
        start.Environment["PSModulePath"] = Path.Combine(Path.GetDirectoryName(shell)!, "Modules");
        foreach (var arg in new[] { "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "RemoteSigned",
                     "-File", script, action, "-View", view })
            start.ArgumentList.Add(arg);
        if (localRuntime) start.ArgumentList.Add("-LocalRuntime");
        if (action == "Prepare")
        {
            // The static role is used only by the legacy command line.
            start.ArgumentList.Add("-Role");
            start.ArgumentList.Add("join");
        }
        if (userDir != null)
        {
            if (action != "Launch") throw new InvalidOperationException("Only a launch accepts a private profile.");
            start.ArgumentList.Add("-UserDir");
            start.ArgumentList.Add(userDir);
        }
        return start;
    }

    static async Task Overlay(string action, string view, string? userDir = null, bool localRuntime = false)
    {
        using var process = Process.Start(OverlayCommand(action, view, userDir, localRuntime)) ?? throw new InvalidOperationException("Cannot start Overlay.ps1");
        var output = process.StandardOutput.ReadToEndAsync();
        var error = process.StandardError.ReadToEndAsync();
        await process.WaitForExitAsync();
        Console.Write(await output);
        if (process.ExitCode != 0) throw new InvalidOperationException($"{action} failed. {await error}");
    }

    static void CheckScripts(string folder)
    {
        foreach (var script in new[] { "main.lua", "sync.lua", "probe.lua", "menu.lua", "campaign.lua", "battle.lua", "rolls.lua", "combat_trace.lua", "encounter.lua", "inventory.lua", "transitions.lua", "jump.lua" })
        {
            string source = Path.Combine(AppContext.BaseDirectory, "Bridge", script);
            string target = Path.Combine(folder, "Scripts", script);
            if (!File.Exists(target) || !File.ReadAllBytes(source).SequenceEqual(File.ReadAllBytes(target)))
                throw new InvalidDataException("Old bridge. Prepare Play in a fresh package folder. Keep your old folder until unmounted.");
        }
    }

    static bool Listed(string name)
    {
        var processes = Process.GetProcessesByName(name);
        foreach (var process in processes) process.Dispose();
        return processes.Length != 0;
    }

    // The selected slot identifies what to protect. Only the game writes to
    // the normal profile, and there is no import or copy-back on exit.
    internal static async Task<string> BackupSingleplayer(string normal, string parent,
        string source, string? activeAccount, CancellationToken ct)
    {
        normal = CampaignFiles.Ordinary(normal);
        parent = CampaignFiles.Ordinary(parent);
        var file = CampaignFiles.Ordinary(source);
        var profile = Path.GetDirectoryName(file)!;
        var account = Path.GetFileName(profile);
        int slot = Enumerable.Range(0, Checkpoint.MaxSlot + 1).FirstOrDefault(
            i => string.Equals(Path.GetFileName(file), Checkpoint.FileName(i), StringComparison.OrdinalIgnoreCase), -1);
        if (slot < 0 || account.Length != 17 || !account.All(char.IsAsciiDigit) ||
            !string.Equals(Path.GetDirectoryName(profile), normal, StringComparison.OrdinalIgnoreCase) ||
            (activeAccount != null && account != activeAccount))
            throw new InvalidDataException("Choose the active Steam profile's normal EXPEDITION_N.sav.");
        if (parent.Equals(normal, StringComparison.OrdinalIgnoreCase) ||
            parent.StartsWith(normal + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException("Keep the launcher outside SaveGames.");

        var checkpoint = await CampaignFiles.Stable(profile, slot, ct);
        var root = Directory.CreateDirectory(Path.Combine(parent, "SingleplayerBackups")).FullName;
        CampaignFiles.Ordinary(root);
        var run = Path.Combine(root, $"{DateTime.UtcNow:yyyyMMdd-HHmmss}Z-{Guid.NewGuid():N}");
        var backup = Directory.CreateDirectory(Path.Combine(run, account)).FullName;
        CampaignFiles.Install(backup, checkpoint);
        return backup;
    }

    // Windows can still list a process briefly after HasExited. Overlay.ps1
    // checks both names again before it permits the elevated unmount.
    internal static async Task<bool> WaitForShutdown(Func<string, bool> listed, int intervalMs = 500)
    {
        for (int i = 0; ; i++)
        {
            if (!listed("SandFall-Win64-Shipping") && !listed("Expedition33_Steam")) return true;
            if (i == 20) return false;
            await Task.Delay(intervalMs);
        }
    }

    internal static ProcessStartInfo RuntimeCommand(string view, string userDir)
    {
        string root = Path.GetDirectoryName(view)!;
        var profile = new DirectoryInfo(userDir);
        if (!Path.GetFileName(view).Equals("LocalPlay", StringComparison.OrdinalIgnoreCase) ||
            !string.Equals(profile.Parent?.FullName, Path.Combine(root, "Campaigns"), StringComparison.OrdinalIgnoreCase) ||
            !(profile.Name.StartsWith("host-", StringComparison.Ordinal) || profile.Name.StartsWith("join-", StringComparison.Ordinal)) ||
            !Guid.TryParseExact(profile.Name[5..], "N", out _))
            throw new InvalidDataException("Expected a private campaign profile beside LocalPlay.");
        CampaignFiles.Ordinary(Path.Combine(userDir, "Saved"));
        var exe = CampaignFiles.Ordinary(Path.Combine(view, "Sandfall", "Binaries", "Win64", "SandFall-Win64-Shipping.exe"));
        var start = new ProcessStartInfo(exe) { UseShellExecute = false, WorkingDirectory = profile.FullName };
        // Unreal parses the switch itself. Quote just the value, as in the dual-game launch.
        start.Arguments = $"-UserDir=\"{profile.FullName}\" -multiprocess";
        start.Environment["SteamAppId"] = start.Environment["SteamGameId"] = "1903340";
        return start;
    }

    static async Task<Process> OpenGame(string view, string? userDir, bool localRuntime, CancellationToken ct)
    {
        if (!localRuntime)
        {
            await Overlay("Launch", view, userDir);
            return Process.GetProcessesByName("SandFall-Win64-Shipping").Single();
        }
        if (!Listed("steam")) throw new InvalidOperationException("Sign in to Steam first.");
        if (Listed("SandFall-Win64-Shipping") || Listed("Expedition33_Steam") || userDir == null)
            throw new InvalidOperationException("Close other games and use a private campaign profile.");
        var start = RuntimeCommand(view, userDir);
        CampaignFiles.Publish(userDir, "steam_appid.txt", "1903340"u8);
        string state = Path.Combine(Path.GetDirectoryName(start.FileName)!, "ue4ss", "Mods", "NativeCoop", "state.txt");
        var before = File.GetLastWriteTimeUtc(state);
        ct.ThrowIfCancellationRequested();
        var game = Process.Start(start) ?? throw new InvalidOperationException("Cannot start the private game.");
        try
        {
            for (int i = 0; i < 180; i++)
            {
                await Task.Delay(500, ct);
                if (game.HasExited) throw new InvalidOperationException("Private game closed before the bridge connected.");
                if (File.GetLastWriteTimeUtc(state) <= before) continue;
                if (!string.Equals(game.MainModule?.FileName, start.FileName, StringComparison.OrdinalIgnoreCase))
                    throw new InvalidOperationException("Unexpected game process. Close the game.");
                Console.WriteLine("Private bridge connected. Steam's installation view is unchanged.");
                return game;
            }
            throw new TimeoutException("No private bridge after 90 seconds. Close the game and check the private UE4SS.log.");
        }
        catch { game.Dispose(); throw; }
    }

    public static async Task Run(string? path, CancellationToken ct, string? role = null, string? source = null,
        NetworkSimulation? simulation = null, bool localRuntime = false, bool trial = false)
    {
        if (!OperatingSystem.IsWindows()) throw new PlatformNotSupportedException("The Steam launcher requires Windows.");
        if (trial && (!localRuntime || role is not ("host" or "join") || simulation!=null))
            throw new InvalidOperationException("Use a private two-PC trial without simulated latency.");
        if (localRuntime && (path != null || role is not ("host" or "join" or "solo")))
            throw new InvalidOperationException("The private runtime is for campaigns only.");
        var view = Path.GetFullPath(path ?? Path.Combine(AppContext.BaseDirectory, localRuntime ? "LocalPlay" : "Play"));
        using var instance = new Semaphore(1, 1, @"Local\NativeCoop-Launcher");
        if (!instance.WaitOne(0)) throw new InvalidOperationException("A launcher is already open.");
        TrialAudit? audit=null;
        string? runFolder=null;
        bool exitedNormally=false;
        bool detached=false;
        bool cleanup = false;
        try
        {
            if (!Directory.Exists(view) && path == null) await Overlay("Prepare", view, localRuntime: localRuntime);
            var marker = Path.Combine(view, "NativeCoop.view.json");
            if (!File.Exists(marker)) throw new InvalidDataException("Expected a private Play folder. See START-HERE.md.");
            using var info = JsonDocument.Parse(File.ReadAllText(marker));
            var root = info.RootElement;
            if (localRuntime)
            {
                if (trial)
                {
                    if (root.GetProperty("kind").GetString()!="NativeCoop-Local-1" ||
                        !view.Equals(root.GetProperty("view").GetString(),StringComparison.OrdinalIgnoreCase))
                        throw new InvalidDataException("Wrong local runtime.");
                    string gameRoot=CampaignFiles.Ordinary(root.GetProperty("game").GetString()!);
                    CampaignFiles.Ordinary(Path.Combine(gameRoot,"Expedition33_Steam.exe"));
                    Console.WriteLine("Trial checks compare Steam installation and normal save metadata locally.");
                    audit=new TrialAudit(gameRoot,Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                        "Sandfall","Saved","SaveGames"),view);
                }
                await Overlay("Mount", view, localRuntime: true);
                cleanup = true;
            }
            var (bridge, build) = Bridge.FromGame(view, root.GetProperty("role").GetString() == "host", localRuntime);
            CheckScripts(bridge.Folder);
            var mailbox = new MenuMailbox(bridge.Folder);
            bool solo = role == "singleplayer";
            if (solo)
            {
                if (Listed("SandFall-Win64-Shipping") || Listed("Expedition33_Steam"))
                    throw new InvalidOperationException("Close the game before backing up your save.");
                object? raw = Registry.GetValue(@"HKEY_CURRENT_USER\Software\Valve\Steam\ActiveProcess", "ActiveUser", null);
                string? account = raw is int n && n != 0 ? (76561197960265728L + unchecked((uint)n)).ToString() : null;
                if (account == null) Console.WriteLine("Steam did not report an account. Check the selected slot in the game before playing.");
                var normal = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                    "Sandfall", "Saved", "SaveGames");
                var backup = await BackupSingleplayer(normal, Path.GetDirectoryName(view)!, source!, account, ct);
                Console.WriteLine($"Verified backup of {Path.GetFileName(source)} and its index in {backup}");
            }
            if (role!=null && !solo && (Listed("SandFall-Win64-Shipping") || Listed("Expedition33_Steam")))
                throw new InvalidOperationException("Close the game before copying a campaign.");
            CampaignGame? campaign = role == null || solo ? null : await CampaignGame.Create(bridge.Folder, mailbox.Id, role, source, ct);
            if (campaign is { Host:true, Solo:false })
                Console.WriteLine("Keep the invitation private. Joining downloads the selected host save and its index, which may include other slot metadata.");
            if (campaign?.Backup is {} saved)
                Console.WriteLine($"Verified mode-change backup in {saved}");
            if (campaign != null) build = CampaignGame.BuildId(build);
            if (!localRuntime)
            {
                string steam = root.GetProperty("game").GetString()!;
                var mounted = Path.Combine(steam, "Sandfall", "Binaries", "Win64", "ue4ss",
                    $"NativeCoop-{root.GetProperty("id").GetString()}.view");
                bool existing = File.Exists(mounted);
                await Overlay("Mount", view);
                cleanup = !existing;
            }
            if (solo)
            {
                // No lobby, private -UserDir, remote inputs or checkpoint transfer.
                Console.WriteLine("Singleplayer uses your normal Steam saves. Load the slot you backed up. Leave this window open.");
                using var soloGame = await OpenGame(view, null, false, ct);
                await soloGame.WaitForExitAsync(ct);
                return;
            }
            if (campaign is {Solo:true})
            {
                Console.WriteLine("Playing a private campaign alone. Steam saves stay separate. Keep this window open.");
                mailbox.PublishSolo(DateTimeOffset.UtcNow.ToUnixTimeSeconds());
                using var privateGame = await OpenGame(view, campaign.UserDir, localRuntime, ct);
                long deadline=Environment.TickCount64+120000;
                bool loaded=false;
                while (!privateGame.HasExited && !loaded)
                {
                    if (Environment.TickCount64>=deadline)
                        throw new TimeoutException("Private solo load unconfirmed. Close the game. Your previous campaign is still current.");
                    await Task.Delay(100,ct);
                    mailbox.PublishSolo(DateTimeOffset.UtcNow.ToUnixTimeSeconds());
                    if (!campaign.Started && campaign.Isolated) campaign.Begin(1,null);
                    if (campaign.Started) loaded=campaign.Loaded(1);
                }
                if (!loaded) throw new InvalidDataException("Game closed before confirming the private campaign.");
                Console.WriteLine("Private campaign loaded. Choose campaign host or campaign solo to continue this run.");
                await privateGame.WaitForExitAsync(ct);
                return;
            }
            runFolder=campaign?.UserDir;
            await using var lobby = new Lobby(new LobbyDevices(bridge), build, campaign, simulation, trial:audit);
            mailbox.Publish(DateTimeOffset.UtcNow.ToUnixTimeSeconds(), lobby);
            using var game = await OpenGame(view, campaign?.UserDir, localRuntime, ct);
            Console.WriteLine("Select Singleplayer or Multiplayer in the game. Leave this window open.");
            using var timer = new PeriodicTimer(TimeSpan.FromMilliseconds(75));
            while (!game.HasExited && await timer.WaitForNextTickAsync(ct))
            {
                long now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
                if (mailbox.Read(now, lobby.Page) is string action) await lobby.Choose(action);
                await lobby.Advance();
                try { mailbox.Publish(now, lobby); }
                catch (IOException) { /* Lua reader briefly has the file open. */ }
            }
            if (trial) exitedNormally=game.HasExited && game.ExitCode==0;
        }
        finally
        {
            try
            {
                if (cleanup)
                {
                    // Do not tear down a live game's view or a user's pre-existing mount.
                    if (await WaitForShutdown(Listed))
                    {
                        await Overlay("Unmount", view, localRuntime: localRuntime);
                        detached=true;
                    }
                    else if (localRuntime) Console.WriteLine(@"After game exit run .\Overlay.ps1 Unmount -LocalRuntime -View .\LocalPlay");
                    else Console.WriteLine("Game or Steam launcher is still open. After exit run Overlay.ps1 Unmount for " + view);
                }
            }
            finally { instance.Release(); }
        }
        if (audit!=null)
        {
            if (!detached || runFolder==null) throw new InvalidDataException("Incomplete trial cleanup.");
            Console.WriteLine(audit.Result(runFolder,role=="host",exitedNormally));
        }
    }
}
