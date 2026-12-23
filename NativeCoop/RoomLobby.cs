using System.Net.Security;
using System.Net.Sockets;
using System.Security.Authentication;

namespace NativeCoop;

// All authenticated streams belong to this lobby. Once enrollment closes
// there are no replacements, including during a reload or a stalled cue.
internal sealed class RoomLobby(RoomPlan plan) : IDisposable
{
    readonly Dictionary<int,SslStream> peers=[];
    RoomEnrollment? enrollment;
    RoomConnection? session;
    int joined;
    internal RoomPlan Plan => plan;
    internal int Pc => enrollment!.Pc;
    public int Joined => Volatile.Read(ref joined);
    public int Defender => plan.Seat(Pc,ControlRole.Party);
    public string Seed => enrollment!.Seed;
    public string Prefix { get; private set; }="";
    public string Names { get; private set; }="";
    public string Status => session?.PlayStatus ?? "Waiting for players";
    public string Latency => session?.Latency ?? "";
    public string Owner => session?.OwnerLabel ?? "";
    public bool Ready => session?.Playing==true;

    public async Task Host(Server server,byte[] build,Roster roster,string? password,CancellationToken ct)
    {
        if (server.Invite.Room!=plan || plan.Locked!=(password!=null)) throw new InvalidDataException("Wrong room");
        var version=RoomAdmission.Build(build);
        using var wait=CancellationTokenSource.CreateLinkedTokenSource(ct);
        wait.CancelAfter(TimeSpan.FromMinutes(10));
        while(peers.Count<plan.Count-1)
        {
            wait.Token.ThrowIfCancellationRequested();
            SslStream? peer=null;
            try
            {
                peer=await server.Accept(version,wait.Token);
                using var deadline=CancellationTokenSource.CreateLinkedTokenSource(wait.Token);
                deadline.CancelAfter(TimeSpan.FromSeconds(8));
                if (!await RoomAdmission.Accept(peer,password,deadline.Token)) continue;
                peers.Add(peers.Count+1,peer);
                peer=null;
                Volatile.Write(ref joined,peers.Count);
            }
            catch (Exception e) when (e is IOException or InvalidDataException or SocketException
                or AuthenticationException or OperationCanceledException && !wait.IsCancellationRequested)
            {
                // A failed invitation, password or TCP probe gets no slot.
            }
            finally { peer?.Dispose(); }
        }
        enrollment=await RoomEnrollment.Host(peers,roster.Title,plan.Capacity,roster.LocalNames,ct);
    }

    public async Task Join(Invite invite,byte[] build,Roster roster,string? password,NetworkSimulation? delay,
        CancellationToken ct)
    {
        if (invite.Room!=plan || plan.Locked!=(password!=null)) throw new InvalidDataException("Wrong room");
        var peer=await Server.Join(invite,RoomAdmission.Build(build),ct,simulation:delay);
        peers.Add(0,peer);
        using var deadline=CancellationTokenSource.CreateLinkedTokenSource(ct);
        deadline.CancelAfter(TimeSpan.FromSeconds(10));
        if (!await RoomAdmission.Join(peer,password,deadline.Token))
            throw new AuthenticationException("Room passphrase rejected");
        enrollment=await RoomEnrollment.Join(peer,roster.LocalNames,ct);
    }

    public Task Start(ICampaignEndpoint game,IPlayer player,Action<LinkStatus> monitor,
        CampaignReport report,CancellationToken ct)
    {
        var room=enrollment ?? throw new InvalidDataException("Missing enrollment");
        if (player.Layout!=plan.Layout) throw new InvalidDataException("Unexpected room controllers");
        session=room.Start(game,false,Enum.GetValues<ControlRole>().Skip(1).ToArray(),plan);
        var labels=Enumerable.Range(0,room.Count).Select(i=>room.Names(i)).ToArray();
        Names=string.Join(" / ",labels.Select((row,i)=>$"PC{i+1} {string.Join('+',row)}"));
        var seats=labels[0].Concat(Pc==0 ? Enumerable.Range(1,plan.Layout.Guest).Select(n=>$"Remote{n}") : labels[Pc]);
        Prefix=$"R=111.{plan.Heroes(Pc)}/{room.Title}/{string.Join('/',seats)}|";
        return session.Play(plan,room,player,monitor,report,ct);
    }

    public void Dispose()
    {
        foreach(var peer in peers.Values) peer.Dispose();
        peers.Clear();
    }
}
