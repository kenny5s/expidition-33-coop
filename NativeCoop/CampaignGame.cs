using System.Security.Cryptography;
using System.Text;
using Microsoft.Win32;

namespace NativeCoop;

// A campaign always boots with a fresh, private -UserDir. There is no overlay
// on the normal save tree, even while Steam synchronizes on launch and exit.
internal sealed class CampaignGame : ICampaignEndpoint
{
    readonly string folder, id, saved, profile, role, account, root;
    string? detectedProfile;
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
    public bool Solo { get; private init; }
    internal string? Backup { get; private init; }

    // Keep legacy clients and save sessions separate even with identical script builds.
    public static byte[] BuildId(byte[] build) => SHA256.HashData((byte[])[.. "campaign-4"u8, .. build]);

    public static async Task<CampaignGame> Create(string folder, string id, string role, string? source,
        CancellationToken ct)
    {
        if (!OperatingSystem.IsWindows()) throw new PlatformNotSupportedException();
        object? raw = Registry.GetValue(@"HKEY_CURRENT_USER\Software\Valve\Steam\ActiveProcess", "ActiveUser", null);
        string? account = raw is int active && active != 0 ?
            (76561197960265728L + unchecked((uint)active)).ToString() : null;
        var root = Path.Combine(AppContext.BaseDirectory, "Campaigns");
        var normal = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Sandfall");
        if (root.StartsWith(normal + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException("Extract the launcher outside the game's user profile.");
        return await Prepare(root, folder, id, account, role, source, ct);
    }

    static bool Account(string? value) => value is { Length: 17 } && value.All(char.IsAsciiDigit);

    internal static async Task<CampaignGame> Prepare(string root, string folder, string id, string? account,
        string role, string? source, CancellationToken ct)
    {
        bool solo=role=="solo";
        if (solo && source!=null) throw new InvalidDataException("Private solo continues a confirmed host campaign only.");
        if (solo) role="host";
        if (role is not ("host" or "join") || account != null && !Account(account) ||
            !Guid.TryParseExact(id, "N", out _) || (role == "join" && source != null))
            throw new InvalidDataException("Invalid campaign setup.");
        CampaignFiles.Ordinary(Path.GetDirectoryName(root)!);
        Directory.CreateDirectory(root);
        CampaignFiles.Ordinary(root);
        // Steam sometimes leaves ActiveUser at zero. A host can nominate a
        // profile, but may not connect until Unreal independently confirms it.
        // Guests discover their profile exclusively in the new private run.
        bool verifyProfile = account == null;
        if (verifyProfile && role == "host")
        {
            if (source != null) account = Path.GetFileName(Path.GetDirectoryName(Path.GetFullPath(source)));
            else
            {
                var candidates = Directory.EnumerateFiles(root, "last-*.txt")
                    .Select(p => Path.GetFileNameWithoutExtension(p)[5..]).Where(Account).Take(2).ToArray();
                if (candidates.Length != 1)
                    throw new InvalidDataException("Steam did not identify one campaign. Select a slot explicitly.");
                account = candidates[0];
            }
            if (!Account(account)) throw new InvalidDataException("Select a slot in a Steam profile.");
        }
        account ??= "";
        int slot = -1;
        Checkpoint? snapshot = null;
        string? backup=null;
        string mode=solo ? "solo" : "multi";
        if (role == "host")
        {
            string priorMode="solo";
            if (source == null)
            {
                string last = Path.Combine(root, "last-" + account + ".txt");
                if (!File.Exists(last)) throw new InvalidDataException("No previous campaign. Choose a save to start a private copy.");
                var parts = File.ReadAllText(CampaignFiles.Ordinary(last)).Split(' ');
                if (parts.Length != 2 || !Guid.TryParseExact(parts[0], "N", out var previous) || !int.TryParse(parts[1], out slot))
                    throw new InvalidDataException("Bad campaign reference.");
                string prior=CampaignFiles.Ordinary(Path.Combine(root,"host-"+previous.ToString("N")));
                priorMode=CampaignArchive.ModeOf(prior,account,slot);
                source = Path.Combine(prior, "Saved", "SaveGames", account, Checkpoint.FileName(slot));
            }
            var file = CampaignFiles.Ordinary(source);
            slot = Enumerable.Range(0, Checkpoint.MaxSlot+1).FirstOrDefault(
                i => string.Equals(Path.GetFileName(file), Checkpoint.FileName(i), StringComparison.OrdinalIgnoreCase), -1);
            if (slot < 0 || Path.GetFileName(Path.GetDirectoryName(file)) != account)
                throw new InvalidDataException("Select an EXPEDITION_N.sav from the active Steam account.");
            var run=Directory.GetParent(Path.GetDirectoryName(file)!)?.Parent?.Parent;
            if (run?.Parent?.Name=="Campaigns" && run.Name.StartsWith("host-",StringComparison.Ordinal))
                priorMode=CampaignArchive.ModeOf(run.FullName,account,slot);
            snapshot = await CampaignFiles.Stable(Path.GetDirectoryName(file)!, slot, ct);
            if (mode!=priorMode) backup=CampaignArchive.Preserve(root,priorMode,account,snapshot);
        }
        ct.ThrowIfCancellationRequested();
        var game = new CampaignGame(root, folder, id, account, role, slot)
            {Solo=solo,Backup=backup};
        if (Directory.Exists(game.UserDir)) throw new InvalidDataException("Campaign directory already exists.");
        Directory.CreateDirectory(game.profile);
        CampaignFiles.Ordinary(game.profile);
        if (snapshot != null)
        {
            CampaignFiles.Install(game.profile, snapshot);
            CampaignFiles.Publish(game.UserDir,CampaignArchive.Marker,Encoding.ASCII.GetBytes($"{mode} {account} {slot}"));
        }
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

    public bool Isolated => ReadStatus() == "isolated 0" && ConfirmProfile();

    // Steam can switch accounts between launcher setup and the title screen.
    // Even a nonzero ActiveUser is only a hint. Check the directory Unreal
    // actually initialized, and pin it for the lifetime of this session.
    bool ConfirmProfile()
    {
        try
        {
            var profiles = CampaignFiles.Ordinary(Path.Combine(saved,"SaveGames"));
            var found = Directory.EnumerateDirectories(profiles)
                .Where(p => Account(Path.GetFileName(p))).Take(2).ToArray();
            if (found.Length != 1 || account.Length!=0 && Path.GetFileName(found[0]) != account) return false;
            var actual = CampaignFiles.Ordinary(found[0]);
            var marker = CampaignFiles.Ordinary(Path.Combine(actual,"EnhancedInputUserSettings.sav"));
            if (new FileInfo(marker).Length == 0) return false;
            var prior = Interlocked.CompareExchange(ref detectedProfile,actual,null);
            return prior == null || prior == actual;
        }
        catch (Exception e) when (e is IOException or InvalidDataException or UnauthorizedAccessException)
        { return false; }
    }

    // Called only after both the authenticated handshake and the roster
    // exchange succeed. Opening a listener cannot start a save transfer.
    public void Connected()
    {
        if (Solo || started || !Isolated) throw new InvalidDataException("Campaign profile unavailable at session start.");
        if (!Host) return;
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
        if (!Host || Solo || !started || !ConfirmProfile())
            throw new InvalidDataException("Host campaign not confirmed for sharing.");
        Interlocked.Exchange(ref request, 0);
        return CampaignFiles.Stable(profile, hostSlot, ct);
    }

    public void Begin(int n, Checkpoint? received)
    {
        if (n != epoch + 1 || Host != (received == null) || epoch == 0 && !Isolated || Solo && n!=1)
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
        if (n!=epoch || n<=0) return false;
        if (Environment.TickCount64 < poll) return false;
        poll = Environment.TickCount64 + 50;
        string status = ReadStatus();
        if (status == $"failed {n}" || status == $"failed {n-1}") throw new InvalidDataException("The game rejected this checkpoint.");
        if (pending != null)
        {
            if (status != $"ready {n}") return false;
            // The game thread confirmed the profile and an idle save manager.
            // Never issue the engine call until both private files are verified.
            if (!ConfirmProfile() || detectedProfile == null)
                throw new InvalidDataException("Guest profile changed during download.");
            CampaignFiles.Install(detectedProfile, pending);
            Order("load", n, pending.Slot);
            pending = null;
            return false;
        }
        if (status != $"loaded {n}") return false;
        if (!ConfirmProfile()) throw new InvalidDataException("Profile changed during campaign load.");
        if (Host && n == 1)
            CampaignFiles.Publish(root, "last-" + account + ".txt", Encoding.ASCII.GetBytes($"{id} {hostSlot}"));
        return true;
    }
}
