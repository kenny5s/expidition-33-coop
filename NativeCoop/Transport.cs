using System.Buffers.Binary;
using System.Net;
using System.Net.Security;
using System.Net.Sockets;
using System.Security.Authentication;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using RemotePlay;

namespace NativeCoop;

internal sealed record Invite(IPEndPoint Endpoint, byte[] Pin, byte[] Secret, PadLayout Layout, int? Defender = null, RoomPlan? Room = null)
{
    // v4 menu lobbies bind the choice to the handshake. Zero means individual.
    // Manual v2/v3 sessions keep their original controller assignments.
    string Prefix => Room!=null ? $"e33-v6/{Layout.Code}/{Room.Code}" : Layout.Shared ? $"e33-v5/{Layout.Code}/{Defender}" : Defender != null ? $"e33-v4/{Layout.Code}/{Defender}" :
        Layout.Multi ? $"e33-v3/{Layout.Code}" : "e33-v2";
    public override string ToString() => $"{Prefix}/{Endpoint}/{Convert.ToHexString(Pin)}/{Convert.ToHexString(Secret)}";

    public static Invite Parse(string text)
    {
        var fields = text.Trim().Split('/');
        var layout = PadLayout.Pair;
        int? defender = null;
        RoomPlan? room=null;
        if (fields.Length==6 && fields[0]=="e33-v6")
        {
            layout=PadLayout.Parse(fields[1]);
            room=RoomPlan.Parse(layout,fields[2]);
            defender=room.Seat(0,ControlRole.Party);
            fields=fields[2..];
        }
        else if (fields.Length == 6 && fields[0] is "e33-v4" or "e33-v5")
        {
            layout = fields[0]=="e33-v5" ? PadLayout.SharedLayout(fields[1]) : PadLayout.Parse(fields[1]);
            if (fields[2].Length != 1 || fields[2][0] < '0' || fields[2][0] > '0' + layout.Total)
                throw new FormatException("Invalid group defender.");
            defender = fields[2][0] - '0';
            fields = fields[2..];
        }
        else if (fields.Length == 5 && fields[0] == "e33-v3")
        {
            layout = PadLayout.Parse(fields[1]);
            if (!layout.Multi) throw new FormatException("Two-player invites use e33-v2.");
            fields = fields[1..];
        }
        if (fields.Length != 4 || (defender == null && !layout.Multi && fields[0] != "e33-v2") ||
            !IPEndPoint.TryParse(fields[1], out var address) || address.Port == 0 ||
            !PrivateAddress(address.Address) || fields[2].Length != 64 || fields[3].Length != 64)
            throw new FormatException("Expected a private e33-v2, v3, v4, v5 or v6 invite. Update both companions and bridges together.");
        return new(address, Convert.FromHexString(fields[2]), Convert.FromHexString(fields[3]), layout, defender, room);
    }

    public ReadOnlySpan<byte> Protocol => Room!=null ? "E336"u8 : Layout.Shared ? "E335"u8 : Defender != null ? "E334"u8 : Layout.Multi ? "E333"u8 : "E332"u8;
    public byte[] Options => Room!=null ? Encoding.ASCII.GetBytes(Layout.Code+Room.Code) : Defender is int seat
        ? [(byte)Layout.Host, (byte)Layout.Guest, checked((byte)seat)]
        : Layout.Multi ? [(byte)Layout.Host, (byte)Layout.Guest] : [];

    public static bool PrivateAddress(IPAddress ip) =>
        ip.GetAddressBytes() is [127 or 10, _, _, _] or [192, 168, _, _] or [172, >= 16 and <= 31, _, _]
            or [100, >= 64 and <= 127, _, _]; // Includes Tailscale IPv4.
}

internal sealed class Server : IDisposable
{
    readonly TcpListener listener;
    readonly X509Certificate2 certificate;
    public Invite Invite { get; }

    public Server(IPEndPoint bind, PadLayout? layout = null, int? defender = null, RoomPlan? room=null)
    {
        if (room!=null)
        {
            layout=room.Layout;
            defender=room.Seat(0,ControlRole.Party);
        }
        if (layout?.Shared==true && defender==null) throw new InvalidOperationException("Shared pads require a campaign.");
        if (defender < 0 || defender > (layout ?? PadLayout.Pair).Total) throw new ArgumentOutOfRangeException(nameof(defender));
        if (!Invite.PrivateAddress(bind.Address)) throw new ArgumentException("Bind to one private IPv4 address.");
        using var key = ECDsa.Create(ECCurve.NamedCurves.nistP256);
        var request = new CertificateRequest("CN=NativeCoop", key, HashAlgorithmName.SHA256);
        using var cert = request.CreateSelfSigned(DateTimeOffset.UtcNow.AddMinutes(-5), DateTimeOffset.UtcNow.AddDays(1));
        // Schannel needs a key it can open for the lifetime of the listener.
        certificate = X509CertificateLoader.LoadPkcs12(cert.Export(X509ContentType.Pfx), null);
        listener = new(bind);
        listener.Start(room?.Count ?? 2);
        Invite = new((IPEndPoint)listener.LocalEndpoint, certificate.GetCertHash(HashAlgorithmName.SHA256),
            RandomNumberGenerator.GetBytes(32), layout ?? PadLayout.Pair, defender,room);
    }

    public async Task<SslStream> Accept(byte[] build, CancellationToken ct)
    {
        var client = await listener.AcceptTcpClientAsync(ct);
        client.NoDelay = true;
        var tls = new SslStream(client.GetStream());
        using var timer = CancellationTokenSource.CreateLinkedTokenSource(ct);
        timer.CancelAfter(TimeSpan.FromSeconds(8));
        try
        {
            await tls.AuthenticateAsServerAsync(new SslServerAuthenticationOptions
            {
                ServerCertificate = certificate, AllowRenegotiation = false
            }, timer.Token);
            byte[] hello = new byte[68];
            await tls.ReadExactlyAsync(hello, timer.Token);
            if (!hello.AsSpan(0, 4).SequenceEqual(Invite.Protocol) ||
                !CryptographicOperations.FixedTimeEquals(Invite.Secret, hello.AsSpan(4, 32)))
                throw new AuthenticationException("Incorrect invitation");
            bool match = hello.AsSpan(36).SequenceEqual(build);
            if (Invite.Options is { Length: > 0 } expected)
            {
                var counts = new byte[expected.Length];
                await tls.ReadExactlyAsync(counts, timer.Token);
                match &= counts.AsSpan().SequenceEqual(expected);
            }
            await tls.WriteAsync(new byte[] { match ? (byte)1 : (byte)0 }, timer.Token);
            if (!match) throw new InvalidDataException("Controller layout, session mode, game or bridge mismatch.");
            return tls;
        }
        catch
        {
            tls.Dispose();
            throw;
        }
    }

    public static async Task<SslStream> Join(Invite invite, byte[] build, CancellationToken ct,
        Action<string>? progress = null, int timeoutMs = 10000, NetworkSimulation? simulation = null)
    {
        var client = new TcpClient { NoDelay = true };
        Stream? transport = null;
        using var timer = CancellationTokenSource.CreateLinkedTokenSource(ct);
        timer.CancelAfter(timeoutMs);
        string stage = "connecting to the host over TCP";
        try
        {
            await client.ConnectAsync(invite.Endpoint, timer.Token);
            stage = "waiting for the host to complete TLS setup";
            progress?.Invoke("TCP connected. Waiting for the secure connection.");
            transport = client.GetStream();
            if (simulation != null) transport = new LatencyStream(transport, simulation);
            var tls = new SslStream(transport, false, (_, remote, _, _) =>
                remote != null && CryptographicOperations.FixedTimeEquals(invite.Pin, remote.GetCertHash(HashAlgorithmName.SHA256)));
            await tls.AuthenticateAsClientAsync(new SslClientAuthenticationOptions
            {
                TargetHost = "NativeCoop", AllowRenegotiation = false
            }, timer.Token);
            stage = "waiting for the host to confirm the invitation and build";
            progress?.Invoke("Secure connection ready. Checking invitation and build.");
            byte[] hello = [.. invite.Protocol, .. invite.Secret, .. build, .. invite.Options];
            await tls.WriteAsync(hello, timer.Token);
            byte[] result = new byte[1];
            await tls.ReadExactlyAsync(result, timer.Token);
            if (result[0] != 1) throw new InvalidDataException("Controller layout, session mode, game or bridge mismatch.");
            progress?.Invoke("Joined. The host accepted the invitation and build.");
            return tls;
        }
        catch (OperationCanceledException) when (!ct.IsCancellationRequested && timer.IsCancellationRequested)
        {
            transport?.Dispose();
            client.Dispose();
            throw new TimeoutException($"Timed out {stage}.");
        }
        catch
        {
            transport?.Dispose();
            client.Dispose();
            throw;
        }
    }

    public void Dispose()
    {
        listener.Stop();
        certificate.Dispose();
    }
}

// v2 keeps the original single-pad frame. v3 declares the total payload
// length, report count, readiness and both device revisions on every frame.
// Zero expected reports selects v2. In v3 only the negotiated count is valid.
internal sealed record Packet(long Tick, long Echo, Pads Pads, State? State,
    uint Revision = 0, uint Seen = 0, bool Ready = true, int Grant = 0, int RoleRevision = 0)
{
    const int Base = 18, V3 = Base + 10;

    internal bool Unchanged(Packet last) =>
        Tick-last.Tick<40 && Pads==last.Pads && Revision==last.Revision && Seen==last.Seen &&
        Ready==last.Ready && Grant==last.Grant && RoleRevision==last.RoleRevision && State?.Wire==last.State?.Wire;

    public byte[] Encode(int count = 0, bool campaign = false)
    {
        if (count is < 0 or > 2 || count < 2 && Pads.Second != default)
            throw new InvalidDataException("Wrong report count");
        int offset = (count == 0 ? Base : V3) + (campaign ? 8 : 0);
        int bytes = Math.Max(1, count) * PadState.Size;
        if (!campaign && State?.Script!=null) throw new InvalidDataException("Transition outside campaign");
        int size = State?.Wire.Length ?? 0;
        var buf = new byte[offset + bytes + size];
        BinaryPrimitives.WriteUInt16LittleEndian(buf, (ushort)(count == 0 ? size : bytes + size));
        BinaryPrimitives.WriteInt64LittleEndian(buf.AsSpan(2), Tick);
        BinaryPrimitives.WriteInt64LittleEndian(buf.AsSpan(10), Echo);
        if (Grant < 0 || Grant != 0 && (!campaign || !Ready || State is not {ControlRevision:>0,Script:null}))
            throw new InvalidDataException("Invalid campaign turn approval");
        if (RoleRevision<0 || !campaign && RoleRevision!=0) throw new InvalidDataException("Invalid role revision");
        if (campaign)
        {
            BinaryPrimitives.WriteInt32LittleEndian(buf.AsSpan(offset-8), RoleRevision);
            BinaryPrimitives.WriteInt32LittleEndian(buf.AsSpan(offset-4), Grant);
        }
        if (count > 0)
        {
            buf[18] = (byte)count;
            buf[19] = Ready ? (byte)1 : (byte)0;
            BinaryPrimitives.WriteUInt32LittleEndian(buf.AsSpan(20), Revision);
            BinaryPrimitives.WriteUInt32LittleEndian(buf.AsSpan(24), Seen);
        }
        for (int i = 0; i < Math.Max(count, 1); ++i)
        {
            var pad = Pads[i];
            var report = buf.AsSpan(offset + i * PadState.Size, PadState.Size);
            BinaryPrimitives.WriteUInt16LittleEndian(report, pad.Buttons);
            report[2] = pad.LT;
            report[3] = pad.RT;
            BinaryPrimitives.WriteInt16LittleEndian(report[4..], pad.LX);
            BinaryPrimitives.WriteInt16LittleEndian(report[6..], pad.LY);
            BinaryPrimitives.WriteInt16LittleEndian(report[8..], pad.RX);
            BinaryPrimitives.WriteInt16LittleEndian(report[10..], pad.RY);
        }
        if (State != null) Encoding.ASCII.GetBytes(State.Wire, buf.AsSpan(offset + bytes));
        return buf;
    }

    public static async Task<Packet> Read(Stream stream, CancellationToken ct, int count = 0, bool campaign = false)
    {
        if (count is < 0 or > 2) throw new InvalidDataException("Invalid pad count");
        int offset = (count == 0 ? Base : V3) + (campaign ? 8 : 0);
        int bytes = Math.Max(count, 1) * PadState.Size;
        byte[] buf = new byte[offset + bytes];
        await stream.ReadExactlyAsync(buf.AsMemory(0, offset), ct);
        int size = BinaryPrimitives.ReadUInt16LittleEndian(buf);
        uint revision = 0, seen = 0;
        bool ready = true;
        if (count != 0)
        {
            if (buf[18] != count || buf[19] > 1) throw new InvalidDataException("Unexpected pad layout or flags");
            size -= bytes;
            revision = BinaryPrimitives.ReadUInt32LittleEndian(buf.AsSpan(20));
            seen = BinaryPrimitives.ReadUInt32LittleEndian(buf.AsSpan(24));
            ready = buf[19] == 1;
        }
        if (size is < 0 or > NativeCoop.State.MaxSize) throw new InvalidDataException("Invalid frame length");
        await stream.ReadExactlyAsync(buf.AsMemory(offset), ct);
        var pads = new Pads(PadState.Decode(buf.AsSpan(offset, PadState.Size)),
            count == 2 ? PadState.Decode(buf.AsSpan(offset + PadState.Size, PadState.Size)) : default);
        if (!ready && (size != 0 || pads != default)) throw new InvalidDataException("Unconfirmed controller input");
        byte[] data = new byte[size];
        if (size != 0) await stream.ReadExactlyAsync(data, ct);
        var state = size == 0 ? null : NativeCoop.State.Parse(Encoding.ASCII.GetString(data));
        if (!campaign && state?.Script!=null) throw new InvalidDataException("Transition outside campaign");
        int roles = campaign ? BinaryPrimitives.ReadInt32LittleEndian(buf.AsSpan(offset-8)) : 0;
        if (roles<0) throw new InvalidDataException("Invalid role revision");
        int grant = campaign ? BinaryPrimitives.ReadInt32LittleEndian(buf.AsSpan(offset-4)) : 0;
        if (grant < 0 || grant != 0 && state is not {ControlRevision:>0,Script:null})
            throw new InvalidDataException("Invalid campaign turn approval");
        return new(BinaryPrimitives.ReadInt64LittleEndian(buf.AsSpan(2)),
            BinaryPrimitives.ReadInt64LittleEndian(buf.AsSpan(10)), pads, state, revision, seen, ready, grant, roles);
    }
}
