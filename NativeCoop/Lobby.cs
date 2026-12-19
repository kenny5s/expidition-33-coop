using System.Net;
using System.Net.NetworkInformation;
using System.Net.Security;
using System.Net.Sockets;
using System.Security.Authentication;
using System.Text;

namespace NativeCoop;

// A single writer on each side. There is no invite, user-supplied text or
// network-supplied command in either file, including after a crash.
internal sealed class MenuMailbox(string folder)
{
    internal string Id { get; } = Guid.NewGuid().ToString("N");
    internal int Ack { get; private set; }

    internal string? Read(long now, string page)
    {
        try
        {
            using var stream = new FileStream(Path.Combine(folder, "choice.txt"), FileMode.Open,
                FileAccess.Read, FileShare.ReadWrite);
            if (stream.Length is < 1 or > 128) return null;
            Span<byte> bytes = stackalloc byte[(int)stream.Length];
            stream.ReadExactly(bytes);
            return Accept(now, page, Encoding.ASCII.GetString(bytes));
        }
        catch (IOException) { return null; }
    }

    internal string? Accept(long now, string page, string line)
    {
        if (!line.EndsWith('\n')) return null;
        string[] p = line[..^1].Split(' ');
        if (p.Length != 5 || !long.TryParse(p[0], out var stamp) || stamp < now - 2 || stamp > now + 2 ||
            p[1] != Id || p[2] != (Ack + 1).ToString() || p[3] != page || !Allowed(page, p[4])) return null;
        Ack++;
        return p[4];
    }

    internal static bool Allowed(string page, string action) => (page, action) switch
    {
        ("home", "single" or "multi") or ("single", "back") => true,
        ("main", "host" or "join" or "controllers" or "back") or ("pads", "p1" or "p2" or "back") => true,
        ("p1", "open" or "test" or "back") or ("p2", "paste" or "test" or "back") => true,
        ("listen", "copy" or "test" or "back") or ("dial" or "paired", "back") => true,
        _ => false
    };

    internal void Publish(long now, Lobby lobby)
    {
        string text = $"{now} {Id} {Ack} {lobby.Page} {lobby.Role} {lobby.Note}\n";
        File.WriteAllText(Path.Combine(folder, "lobby.txt"), text, Encoding.ASCII);
    }
}

internal interface ILobbyDevices
{
    IPlayer Reserve(bool host);
    string Pads { get; }
    IPEndPoint Bind();
    void Copy(Invite invitation);
    Invite Paste();
}

internal sealed class LobbyDevices(Bridge bridge) : ILobbyDevices
{
    public IPlayer Reserve(bool host) => new WindowsGame(host, bridge);
    public string Pads => $"P1  {Slot(0)}     /     P2  {Slot(1)}";
    static string Slot(uint i) => WindowsGame.Connected(i) ? "Connected" : "Free";
    public void Copy(Invite invite) => InvitationClipboard.Copy(invite);
    public Invite Paste() => InvitationClipboard.Paste();

    public IPEndPoint Bind()
    {
        var addresses = NetworkInterface.GetAllNetworkInterfaces()
            .Where(n => n.OperationalStatus == OperationalStatus.Up &&
                (n.Name.Contains("Tailscale", StringComparison.OrdinalIgnoreCase) ||
                 n.Description.Contains("Tailscale", StringComparison.OrdinalIgnoreCase)))
            .SelectMany(n => n.GetIPProperties().UnicastAddresses)
            .Select(a => a.Address).Where(ip => ip.GetAddressBytes() is [100, >= 64 and <= 127, _, _])
            .Distinct().ToArray();
        if (addresses.Length != 1) throw new InvalidOperationException("Connect Tailscale first");
        return new(addresses[0], 3334);
    }
}

// Advance the lobby on the companion thread. Network and gamepad I/O during
// play stays on the session tasks. Await their exit before releasing a pad.
internal sealed class Lobby(ILobbyDevices devices, byte[] build) : IAsyncDisposable
{
    IPlayer? player;
    Server? server;
    CancellationTokenSource? stop;
    Task<SslStream>? handshake;
    SslStream? peer;
    Task? play;
    volatile LinkStatus? link;
    long testing, until;
    string? message;
    public string Page { get; private set; } = "home";
    public string Role { get; private set; } = "idle";

    public string Note
    {
        get
        {
            var now = Environment.TickCount64;
            if (message != null && now < until) return message;
            if (Page == "pads") return devices.Pads;
            if (player == null) return "-";
            if (!player.Ready) return Role == "host" ? "Reconnect P1" : "Virtual P1 ready. Connect your pad as P2";
            if (now < testing) return player.PadActive ? "Input detected" : "Move a stick to test your pad";
            return Page switch
            {
                "p1" => "Host  /  P1 ready    P2 virtual",
                "p2" => "Guest  /  P2 ready    P1 virtual",
                "listen" => "Waiting for guest",
                "dial" => "Joining...",
                "paired" => ConnectionNote(link),
                _ => "-"
            };
        }
    }

    internal static string ConnectionNote(LinkStatus? sample)
    {
        string phase = sample?.Phase switch
        {
            "stalled" => "Link stalled",
            "live" => "Live",
            "paused" => "Paused or loading",
            "peer" => "Waiting for peer",
            "mismatch" => "Paused  /  Check both games",
            "standby" => "Connected  /  Match test checkpoints",
            _ => "Connected"
        };
        return sample?.RoundTripMs is long rtt ? $"{phase}    {rtt} ms RTT" : phase;
    }

    void Show(string note)
    {
        message = note;
        until = Environment.TickCount64 + 3800;
    }

    public async Task Choose(string action)
    {
        if (!MenuMailbox.Allowed(Page, action)) return;
        message = null;
        testing = 0;
        switch (action)
        {
            case "single": Page = "single"; return;
            case "multi": Page = "main"; return;
            case "controllers": Page = "pads"; return;
            case "back":
                await CloseLink();
                player?.Dispose();
                player = null;
                Role = "idle";
                Page = Page is "single" or "main" ? "home" : "main";
                return;
            case "host" or "join" or "p1" or "p2":
                bool host = action is "host" or "p1";
                try
                {
                    player = devices.Reserve(host);
                    Role = host ? "host" : "join";
                    Page = host ? "p1" : "p2";
                }
                catch (InvalidOperationException e) { Show(e.Message); }
                catch (Exception e) when (e.GetType().Namespace?.StartsWith("Nefarius.") == true)
                { Show("Check the ViGEmBus driver"); }
                return;
        }
        if (player?.Ready != true) return;
        try
        {
            switch (action)
            {
                case "test": testing = Environment.TickCount64 + 6000; break;
                case "open":
                    server = new Server(devices.Bind());
                    stop = new();
                    handshake = server.Accept(build, stop.Token);
                    Page = "listen";
                    break;
                case "copy":
                    devices.Copy(server!.Invite);
                    Show("Invite copied. Share privately");
                    break;
                case "paste":
                    var invite = devices.Paste();
                    stop = new();
                    handshake = Server.Join(invite, build, stop.Token);
                    Page = "dial";
                    break;
            }
        }
        catch (FormatException) { Show("Copy the complete private invite first"); }
        catch (InvalidOperationException e) { Show(e.Message); }
        catch (SocketException) { Show("Could not listen on Tailscale port 3334"); }
    }

    public async Task Advance()
    {
        if (handshake?.IsCompleted != true && play?.IsCompleted != true) return;
        try
        {
            if (handshake != null)
            {
                peer = await handshake;
                handshake = null;
                Page = "paired";
                message = null;
                testing = 0;
                play = new Session(Role == "host", player!, _ => { }, s => link = s).Run(peer, stop!.Token);
                return;
            }
            await play!;
        }
        catch (Exception e) when (e is IOException or SocketException or AuthenticationException or
            InvalidDataException or TimeoutException or OperationCanceledException)
        {
            Show(e switch
            {
                InvalidDataException => "Check both game and co-op builds",
                AuthenticationException => "Invitation rejected",
                TimeoutException => "Timed out. Check Tailscale and host",
                _ => "Connection closed"
            });
            if (server != null && handshake != null)
            {
                // An incomplete TCP probe must not invalidate the host invitation.
                handshake = server.Accept(build, stop!.Token);
                return;
            }
        }
        await CloseLink();
        Page = Role == "host" ? "p1" : "p2";
    }

    async Task CloseLink()
    {
        if (stop == null) return;
        await stop.CancelAsync();
        try
        {
            if (handshake != null) (await handshake).Dispose();
            if (play != null) await play;
        }
        catch (Exception e) when (e is IOException or SocketException or OperationCanceledException or
            TimeoutException or AuthenticationException or InvalidDataException) { }
        finally
        {
            peer?.Dispose();
            server?.Dispose();
            stop.Dispose();
            peer = null;
            server = null;
            handshake = null;
            play = null;
            stop = null;
            link = null;
        }
    }

    public async ValueTask DisposeAsync()
    {
        try { await CloseLink(); }
        finally { player?.Dispose(); }
    }
}
