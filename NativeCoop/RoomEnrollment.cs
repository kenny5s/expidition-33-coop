using System.Net.Security;
using System.Text;

namespace NativeCoop;

// Names describe controller ports, never identities. The host assigns one
// PC number to each admitted stream and waits for exact roster echoes before
// starting the checkpoint transfer. This protocol is separate from R2.
internal sealed class RoomEnrollment
{
    readonly string[][] labels;
    readonly string title;
    readonly int capacity;
    Dictionary<int,SslStream>? streams;
    public int Pc { get; }
    public string Title => title;
    public string Seed => session.ToString("N")[..8].ToUpperInvariant();
    public int Count => labels.Length;
    public string[] Names(int pc) => [..labels[pc]];

    readonly Guid session;
    RoomEnrollment(Guid session,string title,int capacity,int pc,string[][] names)
    {
        if (session==Guid.Empty || !Roster.Valid(title) || names.Length is <2 or >6 || pc<0 || pc>=names.Length ||
            capacity is <2 or >24 || names.Sum(row=>row.Length)>capacity ||
            names.Any(row=>row.Length is <1 or >4 || !row.All(Roster.Valid)))
            throw new InvalidDataException("Invalid room size or player list");
        this.title=title;
        this.session=session;
        this.capacity=capacity;
        Pc=pc;
        labels=names;
    }

    public RoomConnection Start(ICampaignEndpoint game,bool availableOnly,ControlRole[] unlocked,RoomPlan? plan=null)
    {
        if (game.Host!=(Pc==0)) throw new InvalidOperationException("Wrong campaign role");
        var channels=Interlocked.Exchange(ref streams,null) ??
            throw new InvalidOperationException("Enrollment has already been consumed");
        var roster=new CharacterGrants(title,capacity,availableOnly,unlocked);
        for(int pc=0;pc<Count;pc++)
        {
            if (pc>0 && !roster.Connect(pc)) throw new InvalidDataException("Duplicate peer");
            for(int port=0;port<labels[pc].Length;port++)
                if (!roster.PressY(pc,port) || !roster.EnterName(pc,port,labels[pc][port]))
                    throw new InvalidDataException("Controller registration refused");
        }
        if (plan!=null)
        {
            if (Count!=plan.Count || capacity!=plan.Capacity ||
                Enumerable.Range(0,Count).Any(i=>labels[i].Length!=plan.Layout.Count(i==0)))
                throw new InvalidDataException("Controller count differs from invitation");
            plan.Assign(roster);
        }
        if (!roster.Start(0)) throw new InvalidDataException("Incomplete enrollment");
        return new RoomConnection(game,roster,channels,session);
    }

    static byte[] Local(string[] names)
    {
        if (names.Length is <1 or >4 || !names.All(Roster.Valid)) throw new InvalidDataException("Invalid pad names");
        byte[] body=Encoding.ASCII.GetBytes(string.Join('/',names));
        return [(byte)body.Length,..body];
    }

    static async Task<string[]> ReadNames(SslStream stream,CancellationToken ct)
    {
        var header=new byte[1];
        await stream.ReadExactlyAsync(header,ct);
        if (header[0] is <1 or >51) throw new InvalidDataException("Invalid name list length");
        byte[] data=new byte[header[0]];
        await stream.ReadExactlyAsync(data,ct);
        var names=Encoding.ASCII.GetString(data).Split('/');
        if (!Local(names).AsSpan(1).SequenceEqual(data)) throw new InvalidDataException("Invalid pad list");
        return names;
    }

    byte[] Body(int pc) => [(byte)pc,(byte)capacity,(byte)Count,..session.ToByteArray(),..Local([title]),..labels.SelectMany(Local)];

    internal static async Task<RoomEnrollment> Host(IReadOnlyDictionary<int,SslStream> channels,
        string title,int capacity,string[] local,CancellationToken ct)
    {
        var peers=channels.OrderBy(kv=>kv.Key).ToArray();
        if (peers.Length is <1 or >5 || !peers.Select(kv=>kv.Key).SequenceEqual(Enumerable.Range(1,peers.Length)) ||
            peers.Any(kv=>!kv.Value.IsServer || !kv.Value.IsAuthenticated || !kv.Value.IsEncrypted) ||
            peers.Select(kv=>kv.Value).Distinct().Count()!=peers.Length)
            throw new InvalidDataException("Room requires distinct admitted connections");
        var pads=local.ToArray();
        using var deadline=CancellationTokenSource.CreateLinkedTokenSource(ct);
        deadline.CancelAfter(TimeSpan.FromSeconds(12));
        var token=deadline.Token;
        var remote=await Task.WhenAll(peers.Select(kv=>ReadNames(kv.Value,token)));
        var joined=new RoomEnrollment(Guid.NewGuid(),title,capacity,0,[pads,..remote]);
        await Task.WhenAll(peers.Select(async pair=>{
            var expected=joined.Body(pair.Key);
            await pair.Value.WriteAsync(expected,token);
            var echoed=new byte[expected.Length];
            await pair.Value.ReadExactlyAsync(echoed,token);
            if (!expected.SequenceEqual(echoed)) throw new InvalidDataException("Inconsistent room roster");
        }));
        // A guest cannot infer room admission from receiving its own list.
        await Task.WhenAll(peers.Select(kv=>kv.Value.WriteAsync(new byte[]{1},token).AsTask()));
        joined.streams=peers.ToDictionary();
        return joined;
    }

    internal static async Task<RoomEnrollment> Join(SslStream stream,string[] local,CancellationToken ct)
    {
        if (stream.IsServer || !stream.IsAuthenticated || !stream.IsEncrypted)
            throw new InvalidDataException("Expected an admitted host");
        var pads=local.ToArray();
        using var deadline=CancellationTokenSource.CreateLinkedTokenSource(ct);
        deadline.CancelAfter(TimeSpan.FromSeconds(15));
        var token=deadline.Token;
        await stream.WriteAsync(Local(pads),token);
        // Early arrivals wait for the last invitee. Keep the short deadline
        // for the actual roster body and echo once the host starts it.
        deadline.CancelAfter(TimeSpan.FromMinutes(10));
        var header=new byte[19];
        await stream.ReadExactlyAsync(header.AsMemory(0,1),token);
        deadline.CancelAfter(TimeSpan.FromSeconds(15));
        await stream.ReadExactlyAsync(header.AsMemory(1),token);
        int pc=header[0], capacity=header[1], count=header[2];
        if (count is <2 or >6 || pc<1 || pc>=count) throw new InvalidDataException("Invalid peer slot");
        if (await ReadNames(stream,token) is not [var title]) throw new InvalidDataException("Expected a room title");
        var list=new string[count][];
        for(int i=0;i<count;i++) list[i]=await ReadNames(stream,token);
        var joined=new RoomEnrollment(new Guid(header.AsSpan(3)),title,capacity,pc,list);
        if (!pads.SequenceEqual(list[pc])) throw new InvalidDataException("The host changed your controllers");
        await stream.WriteAsync(joined.Body(pc),token);
        await stream.ReadExactlyAsync(header.AsMemory(0,1),token);
        if (header[0]!=1) throw new InvalidDataException("Room admission was not confirmed");
        joined.streams=new(){[0]=stream};
        return joined;
    }
}
