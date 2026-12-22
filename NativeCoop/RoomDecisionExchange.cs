namespace NativeCoop;

internal sealed partial class RoomConnection
{
    // One reader per connection. The game adapter must explicitly check
    // each local phase. Echoes are receipts, never permission to publish.
    public async Task<RoomDecision> Decide(
        Func<RoomDecision,RoomPhase,CancellationToken,Task<bool>> local,CancellationToken ct)
    {
        if (failed || !released || proposed!=null || Interlocked.Exchange(ref busy,1)!=0)
            throw new InvalidOperationException("Room cannot start another decision");
        try
        {
            using var deadline=CancellationTokenSource.CreateLinkedTokenSource(ct);
            deadline.CancelAfter(TimeSpan.FromSeconds(8));
            var token=deadline.Token;
            token.ThrowIfCancellationRequested();
            if (Room is {} room)
            {
                var gate=room.Decisions;
                if (gate.Current is not {} id || gate.Phase!=RoomPhase.Proposed ||
                    id.Load!=room.Epoch || gate.Failed || room.Stopped)
                    throw new InvalidOperationException("No pending room event");
                foreach (RoomPhase phase in Enum.GetValues<RoomPhase>())
                {
                    await Task.WhenAll(streams.Values.Select(s=>RoomChannel.Write(s,id,phase,token)));
                    if (!await local(id,phase,token).WaitAsync(token) || !gate.Accept(0,id,phase))
                        throw new InvalidDataException("Host rejected room event");
                    var receipts=await Task.WhenAll(streams.Select(async pair=>
                        (pair.Key,Received:await RoomChannel.Read(pair.Value,token))));
                    foreach (var (pc,receipt) in receipts)
                        if (receipt!=(id,phase) || !gate.Accept(pc,id,phase))
                            throw new InvalidDataException("Invalid room receipt");
                }
                if (!gate.Verified(id)) throw new InvalidDataException("Missing room receipts");
                if (id.Key.StartsWith("roster/",StringComparison.Ordinal)) room.Rebind(id);
                await Task.WhenAll(streams.Values.Select(s=>
                    RoomChannel.Write(s,id,RoomPhase.Verified,token,release:true)));
                return id;
            }

            var peer=streams[0];
            foreach (RoomPhase phase in Enum.GetValues<RoomPhase>())
            {
                var (id,step)=await RoomChannel.Read(peer,token);
                if (step!=phase || !Observe(id,phase) || !await local(id,phase,token).WaitAsync(token))
                    throw new InvalidDataException("Local game rejected room event");
                await RoomChannel.Write(peer,id,phase,token);
            }
            var (published,_)=await RoomChannel.Read(peer,token,release:true);
            if (!Publish(published)) throw new InvalidDataException("Room release does not match local evidence");
            return published;
        }
        catch
        {
            Abort();
            throw;
        }
        finally { Volatile.Write(ref busy,0); }
    }
}
