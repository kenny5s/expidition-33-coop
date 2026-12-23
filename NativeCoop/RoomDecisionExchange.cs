namespace NativeCoop;

internal sealed partial class RoomConnection
{
    // One reader per connection. The game adapter must explicitly check
    // each local phase. Echoes are receipts, never permission to publish.
    public Task<RoomDecision> Decide(
        Func<RoomDecision,RoomPhase,CancellationToken,Task<bool>> local,CancellationToken ct) =>
        DecideCore(local,null,ct);

    async Task<RoomDecision> DecideCore(
        Func<RoomDecision,RoomPhase,CancellationToken,Task<bool>> local,
        RoomScript? script,CancellationToken ct)
    {
        if (failed || !released || proposed!=null || Interlocked.Exchange(ref busy,1)!=0)
            throw new InvalidOperationException("Room cannot start another decision");
        try
        {
            using var deadline=CancellationTokenSource.CreateLinkedTokenSource(ct);
            deadline.CancelAfter(TimeSpan.FromSeconds(8));
            var token=deadline.Token;
            token.ThrowIfCancellationRequested();
            if (script!=null)
            {
                var key=script.Prepare(Room!=null,checked(scriptSerial+1),Epoch);
                Room?.Decisions.Offer(Epoch,key);
            }
            if (Room is {} room)
            {
                var gate=room.Decisions;
                if (gate.Current is not {} id || gate.Phase!=RoomPhase.Proposed ||
                    id.Load!=room.Epoch || gate.Failed || room.Stopped)
                    throw new InvalidOperationException("No pending room event");
                if (id.Key.StartsWith("script/",StringComparison.Ordinal)!=(script!=null))
                    throw new InvalidDataException("Missing matching room adapter");
                foreach (RoomPhase phase in Enum.GetValues<RoomPhase>())
                {
                    // A guest must never run its continuation before the
                    // host game has actually reported the corresponding phase.
                    if (!await local(id,phase,token).WaitAsync(token) || !gate.Accept(0,id,phase))
                        throw new InvalidDataException("Host rejected room event");
                    await Task.WhenAll(streams.Values.Select(s=>RoomChannel.Write(s,id,phase,token)));
                    var receipts=await Task.WhenAll(streams.Select(async pair=>
                        (pair.Key,Received:await RoomChannel.Read(pair.Value,token))));
                    foreach (var (pc,receipt) in receipts)
                        if (receipt!=(id,phase) || !gate.Accept(pc,id,phase))
                            throw new InvalidDataException("Invalid room receipt");
                }
                if (script==null ? !gate.Verified(id) : gate.Retiring!=id || gate.Failed)
                    throw new InvalidDataException("Missing room receipts");
                if (script!=null)
                {
                    await script.Retire(id,token);
                    await Task.WhenAll(streams.Values.Select(async stream=>{
                        await RoomChannel.Write(stream,id,RoomPhase.Verified,token,retire:true);
                        var reply=await RoomChannel.Read(stream,token,retire:true);
                        if (reply.Id!=id) throw new InvalidDataException("Missing script retirement");
                    }));
                    gate.RetireScript(id);
                    if (!gate.Verified(id) || room.Stopped) throw new InvalidDataException("Room changed during retirement");
                }
                if (id.Key.StartsWith("roster/",StringComparison.Ordinal)) room.Rebind(id);
                await Task.WhenAll(streams.Values.Select(s=>
                    RoomChannel.Write(s,id,RoomPhase.Verified,token,release:true)));
                if (script!=null) scriptSerial++;
                return id;
            }

            var peer=streams[0];
            foreach (RoomPhase phase in Enum.GetValues<RoomPhase>())
            {
                var (id,step)=await RoomChannel.Read(peer,token);
                if (step!=phase || id.Key.StartsWith("script/",StringComparison.Ordinal)!=(script!=null) ||
                    !Observe(id,phase) || !await local(id,phase,token).WaitAsync(token))
                    throw new InvalidDataException("Local game rejected room event");
                await RoomChannel.Write(peer,id,phase,token);
            }
            if (script!=null)
            {
                var order=await RoomChannel.Read(peer,token,retire:true);
                if (!verified || proposed!=order.Id) throw new InvalidDataException("Early script retirement");
                await script.Retire(order.Id,token);
                await RoomChannel.Write(peer,order.Id,RoomPhase.Verified,token,retire:true);
            }
            var (published,_)=await RoomChannel.Read(peer,token,release:true);
            if (!Publish(published)) throw new InvalidDataException("Room release does not match local evidence");
            if (script!=null) scriptSerial++;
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
