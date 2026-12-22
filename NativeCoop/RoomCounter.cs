using System.Buffers.Binary;

namespace NativeCoop;

internal sealed partial class RoomConnection
{
    // End of a committed defense with a native counter candidate. Each
    // adapter owns only its clock. Never accept a callback for a different
    // outcome or release before the final guest finishes its own track.
    public async Task<bool> PresentCounter(RoomDecision outcome,PlaybackPlan plan,
        Func<PlaybackCursor,CancellationToken,Task<int>> present,
        CounterGate? hostGate,bool earned,CancellationToken ct)
    {
        if (!Ready || outcome.Load!=Epoch || outcome.Revision!=Roster.Revision || outcome.Session!=session ||
            outcome==countered || !outcome.Key.StartsWith("defended/",StringComparison.Ordinal) ||
            (Room is {} host ? hostGate?.Matches(outcome,host.Decisions)!=true :
                hostGate!=null || earned || published!=outcome) || Interlocked.Exchange(ref busy,1)!=0)
            throw new InvalidOperationException("No current counter to present");
        try
        {
            using var timeout=CancellationTokenSource.CreateLinkedTokenSource(ct);
            timeout.CancelAfter(TimeSpan.FromSeconds(8)+TimeSpan.FromMilliseconds(plan.CounterMs));
            var token=timeout.Token;
            token.ThrowIfCancellationRequested();
            var cursor=new PlaybackCursor(plan);
            int elapsed=await present(cursor,token).WaitAsync(token);
            if (!cursor.Finished(elapsed) || outcome.Revision!=Roster.Revision || outcome.Load!=Epoch)
                throw new InvalidDataException("Incomplete or stale local playback");
            var ack=outcome with {Key=$"shown/{cursor.Identity}/{outcome.Key}"};
            var go=outcome with {Key="counter/"+outcome.Key};
            var stop=outcome with {Key="skip/"+outcome.Key};
            if (Room is {} room)
            {
                var gate=hostGate!;
                if (gate.Identity!=cursor.Identity || !gate.Finish(0,outcome,elapsed)) throw new InvalidDataException("Early host completion");
                var results=await Task.WhenAll(streams.Select(async pair=>{
                    var receipt=await RoomChannel.Read(pair.Value,token);
                    if (receipt!=(ack,RoomPhase.Verified)) throw new InvalidDataException("Wrong presentation receipt");
                    byte[] frame=new byte[4];
                    await pair.Value.ReadExactlyAsync(frame,token);
                    return (pair.Key,Elapsed:BinaryPrimitives.ReadInt32LittleEndian(frame));
                }));
                foreach (var result in results)
                    if (!gate.Finish(result.Key,outcome,result.Elapsed))
                        throw new InvalidDataException("Invalid viewer completion");
                // All elapsed times are durations relative to the same attack.
                // A remote duration is never used as a local wall-clock instant.
                int finished=Math.Max(elapsed,results.Max(r=>r.Elapsed));
                if (!gate.Matches(outcome,room.Decisions) || !(earned ? gate.Release(0,true,finished) : gate.Skip(outcome)))
                    throw new InvalidDataException("Counter lost the agreed defense");
                await Task.WhenAll(streams.Values.Select(s=>
                    RoomChannel.Write(s,earned?go:stop,RoomPhase.Verified,token,release:true)));
            }
            else
            {
                var peer=streams[0];
                await RoomChannel.Write(peer,ack,RoomPhase.Verified,token);
                var frame=new byte[4];
                BinaryPrimitives.WriteInt32LittleEndian(frame,elapsed);
                await peer.WriteAsync(frame,token);
                var (release,_)=await RoomChannel.Read(peer,token,release:true);
                if (release!=go && release!=stop || Roster.Revision!=outcome.Revision)
                    throw new InvalidDataException("Unexpected counter release");
                earned=release==go;
            }
            countered=outcome;
            return earned;
        }
        catch
        {
            Abort();
            throw;
        }
        finally { Volatile.Write(ref busy,0); }
    }
}
