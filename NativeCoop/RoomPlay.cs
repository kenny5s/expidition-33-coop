using System.Buffers.Binary;
using System.Net.Security;
using System.Threading.Channels;

namespace NativeCoop;

// The pulse travels on the same ordered TLS stream as its host sample.
// Guest clocks are independent. Display each PC's RTT to the host.
internal sealed class RoomPulse(int count)
{
    internal byte Flags { get; private set; }
    internal string Latency { get; private set; }="";
    public byte[] Make(byte flags,RoomView[] views)
    {
        var data=new byte[1+2*(count-1)];
        data[0]=flags;
        foreach(var view in views)
            BinaryPrimitives.WriteUInt16LittleEndian(data.AsSpan(1+2*(view.Pc-1)),
                (ushort)Math.Clamp(view.Status.RoundTripMs ?? 65535,0,65535));
        Accept(data);
        return data;
    }
    public void Accept(byte[] data)
    {
        if (data.Length!=1+2*(count-1) || data[0]>15) throw new InvalidDataException("Bad room status");
        Flags=data[0];
        Latency="RTT  "+string.Join("  ",Enumerable.Range(1,count-1).Select(pc=>{
            int rtt=BinaryPrimitives.ReadUInt16LittleEndian(data.AsSpan(1+2*(pc-1)));
            return $"PC{pc+1} "+(rtt==65535 ? "-" : $"{rtt}ms");
        }));
    }
    public async Task<byte[]> Read(Stream stream,CancellationToken ct)
    {
        var data=new byte[1+2*(count-1)];
        await stream.ReadExactlyAsync(data,ct);
        return data;
    }
}

internal sealed partial class RoomConnection
{
    volatile string status="Confirming private saves",ownerLabel="";
    volatile bool playing;
    RoomPulse? pulse;
    public string PlayStatus => status;
    public string OwnerLabel => ownerLabel;
    public string Latency => pulse?.Latency ?? "";
    public bool Playing => playing;

    internal async Task Play(RoomPlan plan,RoomEnrollment room,IPlayer player,
        Action<LinkStatus> monitor,CampaignReport report,CancellationToken ct)
    {
        if (admission==null || failed || Interlocked.Exchange(ref busy,1)!=0)
            throw new InvalidOperationException("Room is already running");
        try
        {
            pulse=new(plan.Count);
            using var timer=CancellationTokenSource.CreateLinkedTokenSource(ct);
            timer.CancelAfter(TimeSpan.FromSeconds(10));
            await CampaignAdmission.Confirm(admission,streams.Values,session.ToString("N")+plan.Code+
                plan.Layout.Code+Roster.Snapshot(),timer.Token);
            admission.Connected();
            admission=null;
            void Publish(LinkStatus link,State? local)
            {
                playing=Room?.Ready ?? guest!.Ready;
                status=playing ? "" : guest?.Status ?? (Epoch==0 ? "Reading host checkpoint" :
                    "Sharing checkpoint / waiting for every PC");
                var role=RoomPlan.Acting(local);
                ownerLabel=role is {} r ? Roster.Hud(r).Owner : "";
                monitor(link);
            }
            if (guest!=null)
            {
                var follower=new Session(false,player,_=>{},s=>Publish(s,latest),guest,
                    plan.Seat(room.Pc,ControlRole.Party),report:report,pulse:pulse,observe:s=>latest=s);
                await follower.Run(streams[0],ct);
            }
            else await Lead(plan,player,Publish,report,ct);
        }
        finally
        {
            playing=false;
            Abort();
            Volatile.Write(ref busy,0);
        }
    }

    State? latest;
    // Full duplex per link. Reading and validation are separate so a
    // slow stream cannot acquire a second vote by sending more packets.
    sealed class Peer
    {
        public readonly SslStream Stream;
        public readonly CampaignLink Link;
        public readonly RoomView View;
        public readonly Session Validator;
        public long Last;
        public State? State;
        public readonly Channel<Packet> Inbox=Channel.CreateBounded<Packet>(
            new BoundedChannelOptions(8){SingleReader=true,SingleWriter=true});
        public Peer(int pc,SslStream stream,CampaignLink link,RoomPlan plan,Action recheck)
        {
            Stream=stream;
            Link=link;
            View=new(pc,plan,recheck);
            Validator=new Session(true,View,_=>{},s=>View.Status=s,link,plan.Seat(pc,ControlRole.Party));
            Last=Environment.TickCount64;
        }
        public async Task Receive(CancellationToken token)
        {
            while(true)
            {
                await Link.Read(Stream,token);
                var packet=await Packet.Read(Stream,token,View.Layout.Guest,true);
                await Inbox.Writer.WriteAsync(packet,token);
            }
        }
        Packet? sent;
        byte lastFlags;
        public async Task Send(Packet packet,byte[] pulse,CancellationToken token)
        {
            if (!Link.Sending && sent!=null && lastFlags==pulse[0] && packet.Unchanged(sent)) return;
            sent=packet;
            lastFlags=pulse[0];
            await Link.Write(Stream,token);
            await Stream.WriteAsync(pulse,token);
            await Stream.WriteAsync(packet.Encode(View.Layout.Host,true),token);
        }
    }

    async Task Lead(RoomPlan plan,IPlayer player,Action<LinkStatus,State?> publish,CampaignReport report,CancellationToken ct)
    {
        var host=Room!;
        var peers=streams.OrderBy(k=>k.Key).Select(k=>new Peer(k.Key,k.Value,host.Transfer(k.Key),plan,player.Recheck)).ToArray();
        var views=peers.Select(p=>p.View).ToArray();
        var gate=new RoomGate(plan,views);
        using var end=CancellationTokenSource.CreateLinkedTokenSource(ct);
        var token=end.Token;
        int loaded=0;
        async Task Tick()
        {
            using var timer=new PeriodicTimer(TimeSpan.FromMilliseconds(8));
            long last=0;
            while(await timer.WaitForNextTickAsync(token))
            {
                long now=Environment.TickCount64;
                if (now<=last) continue;
                last=now;
                host.Advance(now,token);
                if (host.Ready && loaded!=host.Epoch)
                {
                    var receipt=peers[0].Link.Receipt;
                    if (peers.Any(p=>p.Link.Receipt!=receipt)) throw new InvalidDataException("Different room snapshots");
                    loaded=host.Epoch;
                    report.Loaded(loaded,receipt.Digest);
                }
                var sample=player.Capture(now);
                var local=host.Ready && sample.Check.Ready ? sample.State : null;
                if (local!=null && local.LoadNumber!=host.Epoch) local=null;
                var batches=new List<Packet>[peers.Length];
                for(int i=0;i<peers.Length;i++)
                {
                    var peer=peers[i];
                    var batch=batches[i]=new();
                    while(peer.Inbox.Reader.TryRead(out var next))
                    {
                        if (next.State is {} scene)
                        {
                            if (scene.LoadNumber>host.Epoch) throw new InvalidDataException("Unexpected room load");
                            if (scene.LoadNumber<host.Epoch) next=next with {State=null,Pads=default,Grant=0};
                            else if (RoomPlan.Acting(scene) is {} role && scene.Battle!.Seat!=plan.Seat(peer.View.Pc,role))
                                throw new InvalidDataException("Guest controller differs from room grant");
                        }
                        batch.Add(next);
                        peer.State=next.State;
                        peer.Last=now;
                    }
                    if (now-peer.Last>8000) throw new TimeoutException("Room member timed out");
                }
                var guests=peers.Select(p=>p.State).ToArray();
                var actor=RoomPlan.Acting(local);
                int source=actor==null ? 0 : plan.Owner(actor.Value).Pc;
                var owner=source>0 ? guests[source-1] : null;
                var frames=new Packet[peers.Length];
                for(int i=0;i<peers.Length;i++)
                {
                    views[i].Sample(local,owner,sample.Pads,sample.Check);
                    frames[i]=peers[i].Validator.Frame(now,batches[i]);
                }
                var link=gate.Decide(local,guests);
                bool live=host.Ready && link.Phase is "live" or "shared";
                bool grants=host.Ready && frames.All(f=>f.Grant>0);
                bool control=(gate.Flags&RoomGate.Control)!=0;
                var response=source==0 || !live ? default : views[source-1].Response;
                player.Apply(response,null);
                var pulseData=pulse!.Make(gate.Flags,views);
                report.Observe(link,local,guests[Math.Max(1,source)-1],live,control,peers.Min(p=>p.Validator.Verified),
                    batches.Any(q=>q.Count>0));
                publish(link,local);
                using var deadline=CancellationTokenSource.CreateLinkedTokenSource(token);
                deadline.CancelAfter(TimeSpan.FromSeconds(2));
                var writes=Task.WhenAll(peers.Select((peer,i)=>{
                    var frame=frames[i];
                    var pads=live && (actor!=null || control) ? frame.Pads : default;
                    if (live && actor is {} role && source!=0 && source!=peer.View.Pc)
                        pads=new(response[plan.Owner(role).Port]);
                    if (gate.Failed) frame=frame with {State=null};
                    return peer.Send(frame with {Pads=pads,Grant=grants && !gate.Failed ? frame.Grant : 0},pulseData,deadline.Token);
                }));
                // A full socket buffer must not hold the last controller
                // input or keep advertising an expired game command.
                if (!writes.IsCompleted)
                {
                    try { await writes.WaitAsync(TimeSpan.FromMilliseconds(250)); }
                    catch (TimeoutException)
                    {
                        player.Apply(default,null);
                        publish(new("stalled",null),null);
                        await writes;
                    }
                }
                else await writes;
            }
        }
        var jobs=peers.Select(p=>p.Receive(token)).Append(Tick()).ToArray();
        var first=await Task.WhenAny(jobs);
        await end.CancelAsync();
        try { await Task.WhenAll(jobs); }
        catch { await first; }
        finally { player.Apply(default,null); }
    }
}
