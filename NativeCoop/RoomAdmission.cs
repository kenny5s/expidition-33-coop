using System.Net.Security;
using System.Security.Cryptography;
using System.Text;

namespace NativeCoop;

// Additional room admission after the pinned TLS invitation handshake.
// The optional passphrase stays out of invitations, roster labels and logs.
// A different build ID prevents a pair client interpreting the first room
// message as an ordinary controller or campaign frame.
internal static class RoomAdmission
{
    public static byte[] Build(byte[] campaignBuild) => SHA256.HashData((byte[])[.. "room-1"u8,..campaignBuild]);
    static byte[] Encode(string? password)
    {
        if (password==null) return [0];
        var encoding=new UTF8Encoding(false,true);
        int size=encoding.GetByteCount(password);
        if (size is <1 or >128) throw new ArgumentException("Use a room passphrase of 1-128 bytes");
        var message=new byte[size+1];
        message[0]=(byte)size;
        encoding.GetBytes(password,message.AsSpan(1));
        return message;
    }

    public static async Task<bool> Accept(SslStream stream,string? expected,CancellationToken ct)
    {
        byte[] wanted=Encode(expected), given=new byte[129];
        try
        {
            await stream.ReadExactlyAsync(given.AsMemory(0,1),ct);
            if (given[0]>128) throw new InvalidDataException("Bad room admission");
            await stream.ReadExactlyAsync(given.AsMemory(1,given[0]),ct);
            bool ok=CryptographicOperations.FixedTimeEquals(wanted,given.AsSpan(0,given[0]+1));
            await stream.WriteAsync(new byte[]{ok ? (byte)1 : (byte)0},ct);
            return ok;
        }
        finally
        {
            CryptographicOperations.ZeroMemory(wanted);
            CryptographicOperations.ZeroMemory(given);
        }
    }

    public static async Task<bool> Join(SslStream stream,string? password,CancellationToken ct)
    {
        var credentials=Encode(password);
        try { await stream.WriteAsync(credentials,ct); }
        finally { CryptographicOperations.ZeroMemory(credentials); }
        byte[] reply=new byte[1];
        await stream.ReadExactlyAsync(reply,ct);
        return reply[0]==1;
    }
}
