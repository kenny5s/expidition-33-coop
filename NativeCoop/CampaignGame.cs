using System.Security.Cryptography;
using System.Text;
using Microsoft.Win32;

namespace NativeCoop;

// A campaign always boots with a fresh, private -UserDir. There is no overlay
// on the normal save tree, even while Steam synchronizes on launch and exit.
internal sealed class CampaignGame : ICampaignGame
{
    readonly string folder, id, saved, profile, role, account, root;
    readonly int hostSlot;
    int epoch;
    int request;
    Checkpoint? pending;
    bool nativeReload, started;
    long poll;
    public bool Host => role == "host";
    public string UserDir { get; }
    public string Page => Host ? "campaignhost" : "campaignjoin";
    public bool Started => started;

    // Keep legacy clients and save sessions separate even with identical script builds.
    public static byte[] BuildId(byte[] build) => SHA256.HashData((byte[])[.. "campaign-1"u8, .. build]);

    public static async Task<CampaignGame> Create(string folder, string id, string role, string? source,
        CancellationToken ct)
    {
        if (!OperatingSystem.IsWindows()) throw new PlatformNotSupportedException();
        object? raw = Registry.GetValue(@"HKEY_CURRENT_USER\Software\Valve\Steam\ActiveProcess", "ActiveUser", null);
        if (raw is not int active || active == 0) throw new InvalidOperationException("Sign in to Steam before opening a campaign.");
        var account = (76561197960265728L + unchecked((uint)active)).ToString();
        var root = Path.Combine(AppContext.BaseDirectory, "Campaigns");
        var normal = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Sandfall");
        if (root.StartsWith(normal + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException("Extract the launcher outside the game's user profile.");
        return await Prepare(root, folder, id, account, role, source, ct);
    }

    internal static async Task<CampaignGame> Prepare(string root, string folder, string id, string account,
        string role, string? source, CancellationToken ct)
    {
        if (role is not ("host" or "join") || account.Length != 17 || !account.All(char.IsAsciiDigit) ||
            !Guid.TryParseExact(id, "N", out _) || (role == "join" && source != null))
            throw new InvalidDataException("Invalid campaign setup.");
        CampaignFiles.Ordinary(Path.GetDirectoryName(root)!);
        Directory.CreateDirectory(root);
        CampaignFiles.Ordinary(root);
        int slot = -1;
        Checkpoint? snapshot = null;
        if (role == "host")
        {
            if (source == null)
            {
                string last = Path.Combine(root, "last-" + account + ".txt");
                if (!File.Exists(last)) throw new InvalidDataException("No previous campaign. Choose a save to start a private copy.");
                var parts = File.ReadAllText(CampaignFiles.Ordinary(last)).Split(' ');
                if (parts.Length != 2 || !Guid.TryParseExact(parts[0], "N", out var previous) || !int.TryParse(parts[1], out slot))
                    throw new InvalidDataException("Bad campaign reference.");
                source = Path.Combine(root, "host-" + previous.ToString("N"), "Saved", "SaveGames", account, Checkpoint.FileName(slot));
            }
            var file = CampaignFiles.Ordinary(source);
            slot = Enumerable.Range(0, Checkpoint.MaxSlot+1).FirstOrDefault(
                i => string.Equals(Path.GetFileName(file), Checkpoint.FileName(i), StringComparison.OrdinalIgnoreCase), -1);
            if (slot < 0 || Path.GetFileName(Path.GetDirectoryName(file)) != account)
                throw new InvalidDataException("Select an EXPEDITION_N.sav from the active Steam account.");
            snapshot = await CampaignFiles.Stable(Path.GetDirectoryName(file)!, slot, ct);
        }
        var game = new CampaignGame(root, folder, id, account, role, slot);
        if (Directory.Exists(game.UserDir)) throw new InvalidDataException("Campaign directory already exists.");
        Directory.CreateDirectory(game.profile);
        CampaignFiles.Ordinary(game.profile);
        if (snapshot != null) CampaignFiles.Install(game.profile, snapshot);
        CampaignFiles.Publish(game.saved, $"NativeCoop-{id}.marker", Encoding.ASCII.GetBytes(id));
        game.Order("probe", 0, 0);
        Console.WriteLine($"Private {role} saves in {game.UserDir}. Keep this folder private.");
        return game;
    }

    CampaignGame(string root, string folder, string id, string account, string role, int slot)
    {
        this.root = root;
        this.folder = folder;
        this.account = account;
        this.id = id;
        this.role = role;
        hostSlot = slot;
        UserDir = Path.Combine(root, role + "-" + id);
        saved = Path.Combine(UserDir, "Saved");
        profile = Path.Combine(saved, "SaveGames", account);
    }

    void Order(string action, int n, int slot) => CampaignFiles.Publish(folder, "campaign.txt",
        Encoding.ASCII.GetBytes($"{id} {role} {action} {n} {slot}\n"));

    string ReadStatus()
    {
        try
        {
            using var stream = File.Open(Path.Combine(folder, "campaign-status.txt"), FileMode.Open, FileAccess.Read, FileShare.ReadWrite);
            if (stream.Length is < 1 or > 128) return "";
            Span<byte> data = stackalloc byte[(int)stream.Length];
            stream.ReadExactly(data);
            string status = Encoding.ASCII.GetString(data);
            if (!status.StartsWith(id + " ") || !status.EndsWith("\n")) return "";
            return status[(id.Length+1)..^1];
        }
        catch (IOException) { return ""; }
    }

    public bool Isolated => ReadStatus() == "isolated 0";

    public void Request()
    {
        if (!Host || started || !Isolated) throw new InvalidOperationException("Waiting for private game folder");
        started = true;
        Volatile.Write(ref request, 1);
    }

    public bool Requested
    {
        get
        {
            if (!Host) return false;
            if (Volatile.Read(ref request) != 0) return true;
            if (epoch == 0 || Environment.TickCount64 < poll) return false;
            poll = Environment.TickCount64 + 50;
            string status = ReadStatus();
            if (status == $"failed {epoch}") throw new InvalidDataException("The game rejected this checkpoint.");
            nativeReload = status == $"native {epoch}";
            return nativeReload || status == $"reload {epoch}";
        }
    }

    public Task<Checkpoint> Capture(CancellationToken ct)
    {
        if (!Host) throw new InvalidOperationException();
        Interlocked.Exchange(ref request, 0);
        return CampaignFiles.Stable(profile, hostSlot, ct);
    }

    public void Begin(int n, Checkpoint? received)
    {
        if (n != epoch + 1 || Host != (received == null) || epoch == 0 && !Isolated)
            throw new InvalidDataException("Campaign isolation or load order check failed.");
        pending = received;
        started = true;
        epoch = n;
        poll = 0;
        Order(nativeReload ? "follow" : received != null ? "prepare" : "load", n, received?.Slot ?? hostSlot);
        nativeReload = false;
    }

    public bool Loaded(int n)
    {
        if (Environment.TickCount64 < poll) return false;
        poll = Environment.TickCount64 + 50;
        string status = ReadStatus();
        if (status == $"failed {n}" || status == $"failed {n-1}") throw new InvalidDataException("The game rejected this checkpoint.");
        if (pending != null)
        {
            if (status != $"ready {n}") return false;
            // The game thread confirmed the profile and an idle save manager.
            // Never issue the engine call until both private files are verified.
            CampaignFiles.Install(profile, pending);
            Order("load", n, pending.Slot);
            pending = null;
            return false;
        }
        if (status != $"loaded {n}") return false;
        if (Host && n == 1)
            CampaignFiles.Publish(root, "last-" + account + ".txt", Encoding.ASCII.GetBytes($"{id} {hostSlot}"));
        return true;
    }
}
