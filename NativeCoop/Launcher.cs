using System.Diagnostics;
using System.Text.Json;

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
        foreach (var script in new[] { "main.lua", "sync.lua", "probe.lua", "menu.lua", "campaign.lua", "battle.lua", "combat_trace.lua" })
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

    public static async Task Run(string? path, CancellationToken ct, string? role = null, string? source = null)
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
            CampaignGame? campaign = role == null ? null : await CampaignGame.Create(bridge.Folder, mailbox.Id, role, source, ct);
            if (campaign != null) build = CampaignGame.BuildId(build);
            await Overlay("Mount", view);
            try
            {
                await using var lobby = new Lobby(new LobbyDevices(bridge), build, campaign);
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
