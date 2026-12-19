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

internal sealed record Invite(IPEndPoint Endpoint, byte[] Pin, byte[] Secret)
{
    public override string ToString() => $"e33-v2/{Endpoint}/{Convert.ToHexString(Pin)}/{Convert.ToHexString(Secret)}";

    public static Invite Parse(string text)
    {
        var fields = text.Trim().Split('/');
        if (fields.Length != 4 || fields[0] != "e33-v2" ||
            !IPEndPoint.TryParse(fields[1], out var address) || address.Port == 0 ||
            !PrivateAddress(address.Address) || fields[2].Length != 64 || fields[3].Length != 64)
            throw new FormatException("Expected a private e33-v2 invite. Update both companions and bridges together.");
        return new(address, Convert.FromHexString(fields[2]), Convert.FromHexString(fields[3]));
    }

    public static bool PrivateAddress(IPAddress ip) =>
        ip.GetAddressBytes() is [127 or 10, _, _, _] or [192, 168, _, _] or [172, >= 16 and <= 31, _, _]
            or [100, >= 64 and <= 127, _, _]; // Includes Tailscale IPv4.
}

internal sealed class Server : IDisposable
{
    readonly TcpListener listener;
    readonly X509Certificate2 certificate;
    public Invite Invite { get; }

    public Server(IPEndPoint bind)
    {
        if (!Invite.PrivateAddress(bind.Address)) throw new ArgumentException("Bind to one private IPv4 address.");
        using var key = ECDsa.Create(ECCurve.NamedCurves.nistP256);
        var request = new CertificateRequest("CN=NativeCoop", key, HashAlgorithmName.SHA256);
        using var cert = request.CreateSelfSigned(DateTimeOffset.UtcNow.AddMinutes(-5), DateTimeOffset.UtcNow.AddDays(1));
        // Schannel needs a key it can open for the lifetime of the listener.
        certificate = X509CertificateLoader.LoadPkcs12(cert.Export(X509ContentType.Pfx), null);
        listener = new(bind);
        listener.Start(2);
        Invite = new((IPEndPoint)listener.LocalEndpoint, certificate.GetCertHash(HashAlgorithmName.SHA256),
            RandomNumberGenerator.GetBytes(32));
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
            if (!hello.AsSpan(0, 4).SequenceEqual("E332"u8) ||
                !CryptographicOperations.FixedTimeEquals(Invite.Secret, hello.AsSpan(4, 32)))
                throw new AuthenticationException("Incorrect invitation");
            bool match = hello.AsSpan(36).SequenceEqual(build);
            await tls.WriteAsync(new byte[] { match ? (byte)1 : (byte)0 }, timer.Token);
            if (!match) throw new InvalidDataException("Session mode, game, co-op mod or bridge version mismatch.");
            return tls;
        }
        catch
        {
            tls.Dispose();
            throw;
        }
    }

    public static async Task<SslStream> Join(Invite invite, byte[] build, CancellationToken ct,
        Action<string>? progress = null, int timeoutMs = 10000)
    {
        var client = new TcpClient { NoDelay = true };
        using var timer = CancellationTokenSource.CreateLinkedTokenSource(ct);
        timer.CancelAfter(timeoutMs);
        string stage = "connecting to the host over TCP";
        try
        {
            await client.ConnectAsync(invite.Endpoint, timer.Token);
            stage = "waiting for the host to complete TLS setup";
            progress?.Invoke("TCP connected. Waiting for the secure connection.");
            var tls = new SslStream(client.GetStream(), false, (_, remote, _, _) =>
                remote != null && CryptographicOperations.FixedTimeEquals(invite.Pin, remote.GetCertHash(HashAlgorithmName.SHA256)));
            await tls.AuthenticateAsClientAsync(new SslClientAuthenticationOptions
            {
                TargetHost = "NativeCoop", AllowRenegotiation = false
            }, timer.Token);
            stage = "waiting for the host to confirm the invitation and build";
            progress?.Invoke("Secure connection ready. Checking invitation and build.");
            await tls.WriteAsync((byte[])[.. "E332"u8, .. invite.Secret, .. build], timer.Token);
            byte[] result = new byte[1];
            await tls.ReadExactlyAsync(result, timer.Token);
            if (result[0] != 1) throw new InvalidDataException("Session mode, game, co-op mod or bridge version mismatch.");
            progress?.Invoke("Joined. The host accepted the invitation and build.");
            return tls;
        }
        catch (OperationCanceledException) when (!ct.IsCancellationRequested && timer.IsCancellationRequested)
        {
            client.Dispose();
            throw new TimeoutException($"Timed out {stage}.");
        }
        catch
        {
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

// The gamepad layout is shared with the original RemotePlay bridge. Sequence numbers
// identify the sender's sample. Echoing the last received tick bounds lag without clock sync.
internal sealed record Packet(long Tick, long Echo, PadState Pad, State? State)
{
    const int Header = 2 + 16 + PadState.Size;
    public byte[] Encode()
    {
        var buf = new byte[Header + (State?.Text.Length ?? 0)];
        BinaryPrimitives.WriteUInt16LittleEndian(buf, (ushort)(buf.Length - Header));
        BinaryPrimitives.WriteInt64LittleEndian(buf.AsSpan(2), Tick);
        BinaryPrimitives.WriteInt64LittleEndian(buf.AsSpan(10), Echo);
        var report = buf.AsSpan(18);
        BinaryPrimitives.WriteUInt16LittleEndian(report, Pad.Buttons);
        report[2] = Pad.LT;
        report[3] = Pad.RT;
        BinaryPrimitives.WriteInt16LittleEndian(report[4..], Pad.LX);
        BinaryPrimitives.WriteInt16LittleEndian(report[6..], Pad.LY);
        BinaryPrimitives.WriteInt16LittleEndian(report[8..], Pad.RX);
        BinaryPrimitives.WriteInt16LittleEndian(report[10..], Pad.RY);
        if (State != null) Encoding.ASCII.GetBytes(State.Text, buf.AsSpan(Header));
        return buf;
    }

    public static async Task<Packet> Read(Stream stream, CancellationToken ct)
    {
        byte[] buf = new byte[Header];
        await stream.ReadExactlyAsync(buf, ct);
        int size = BinaryPrimitives.ReadUInt16LittleEndian(buf);
        if (size > NativeCoop.State.MaxSize) throw new InvalidDataException("State too large");
        var pad = PadState.Decode(buf.AsSpan(18));
        byte[] data = new byte[size];
        if (size != 0) await stream.ReadExactlyAsync(data, ct);
        return new(BinaryPrimitives.ReadInt64LittleEndian(buf.AsSpan(2)),
            BinaryPrimitives.ReadInt64LittleEndian(buf.AsSpan(10)), pad,
            size == 0 ? null : NativeCoop.State.Parse(Encoding.ASCII.GetString(data)));
    }
}
