using System.Net.Security;
using System.Security.Cryptography;
using System.Text;

namespace NativeCoop;

// Admission happens after the TLS and name exchanges. A guest can lose
// its private profile while connecting. The host must see every positive
// reply before capturing a checkpoint. No account or path leaves the PC.
internal static class CampaignAdmission
{
    internal static bool Approved(bool isolated,bool[] reports) =>
        isolated && reports.Length is >=1 and <=5 && reports.All(ok=>ok);

    public static async Task Confirm(ICampaignEndpoint game,IEnumerable<SslStream> streams,
        string roster,CancellationToken ct)
    {
        var peers=streams.ToArray();
        if (peers.Length is <1 or >5 || !game.Host && peers.Length!=1 ||
            peers.Any(s=>!s.IsAuthenticated || !s.IsEncrypted || s.IsServer!=game.Host))
            throw new InvalidDataException("Missing private campaign connection");
        var expected=SHA256.HashData(Encoding.ASCII.GetBytes(roster));
        if (game.Host)
        {
            var reports=await Task.WhenAll(peers.Select(async peer=>
            {
                var reply=new byte[1+expected.Length];
                await peer.ReadExactlyAsync(reply,ct);
                return reply[0]==1 && reply.AsSpan(1).SequenceEqual(expected);
            }));
            bool admitted=Approved(game.Isolated,reports);
            byte[] result=[admitted ? (byte)1 : (byte)0];
            await Task.WhenAll(peers.Select(peer=>peer.WriteAsync(result,ct).AsTask()));
            if (admitted) return;
        }
        else
        {
            bool ready=game.Isolated;
            byte[] reply=[ready ? (byte)1 : (byte)0,..expected];
            await peers[0].WriteAsync(reply,ct);
            var result=new byte[1];
            await peers[0].ReadExactlyAsync(result,ct);
            if (ready && result[0]==1) return;
        }
        throw new InvalidDataException("Private profiles or roster unconfirmed");
    }
}
