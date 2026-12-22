using System.Diagnostics;
using System.Text.Json;
using Microsoft.Win32;

namespace NativeCoop;

internal static class Launcher
{
    internal static ProcessStartInfo OverlayCommand(string action, string view, string? userDir = null)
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

    static async Task Overlay(string action, string view, string? userDir = null)
    {
        using var process = Process.Start(OverlayCommand(action, view, userDir)) ?? throw new InvalidOperationException("Cannot start Overlay.ps1");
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

    public static async Task Run(string? path, CancellationToken ct, string? role = null, string? source = null,
        NetworkSimulation? simulation = null)
    {
        if (!OperatingSystem.IsWindows()) throw new PlatformNotSupportedException("The Steam launcher requires Windows.");
        var view = Path.GetFullPath(path ?? Path.Combine(AppContext.BaseDirectory, "Play"));
        using var instance = new Semaphore(1, 1, @"Local\NativeCoop-Launcher");
        if (!instance.WaitOne(0)) throw new InvalidOperationException("A launcher is already open.");
        try
        {
            if (!Directory.Exists(view) && path == null) await Overlay("Prepare", view);
            var marker = Path.Combine(view, "NativeCoop.view.json");
            if (!File.Exists(marker)) throw new InvalidDataException("Expected a private Play folder. See START-HERE.md.");
            using var info = JsonDocument.Parse(File.ReadAllText(marker));
            var root = info.RootElement;
            var (bridge, build) = Bridge.FromGame(view, root.GetProperty("role").GetString() == "host");
            CheckScripts(bridge.Folder);
            string steam = root.GetProperty("game").GetString()!;
            var mounted = Path.Combine(steam, "Sandfall", "Binaries", "Win64", "ue4ss",
                $"NativeCoop-{root.GetProperty("id").GetString()}.view");
            bool existing = File.Exists(mounted);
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
            await Overlay("Mount", view);
            try
            {
                if (solo)
                {
                    // No lobby, private -UserDir, remote inputs or checkpoint transfer.
                    Console.WriteLine("Singleplayer uses your normal Steam saves. Load the slot you backed up. Leave this window open.");
                    await Overlay("Launch", view);
                    using var soloGame = Process.GetProcessesByName("SandFall-Win64-Shipping").Single();
                    await soloGame.WaitForExitAsync(ct);
                    return;
                }
                if (campaign is {Solo:true})
                {
                    Console.WriteLine("Playing a private campaign alone. Steam saves stay separate. Keep this window open.");
                    mailbox.PublishSolo(DateTimeOffset.UtcNow.ToUnixTimeSeconds());
                    await Overlay("Launch",view,campaign.UserDir);
                    using var privateGame=Process.GetProcessesByName("SandFall-Win64-Shipping").Single();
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
                await using var lobby = new Lobby(new LobbyDevices(bridge), build, campaign, simulation);
                mailbox.Publish(DateTimeOffset.UtcNow.ToUnixTimeSeconds(), lobby);
                await Overlay("Launch", view, campaign?.UserDir);
                using var game = Process.GetProcessesByName("SandFall-Win64-Shipping").Single();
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
            }
            finally
            {
                if (!existing)
                {
                    // Do not tear down a live game's view or a user's pre-existing mount.
                    if (await WaitForShutdown(Listed))
                        await Overlay("Unmount", view);
                    else Console.WriteLine("Game or Steam launcher is still open. After exit run Overlay.ps1 Unmount for " + view);
                }
            }
        }
        finally { instance.Release(); }
    }
}
