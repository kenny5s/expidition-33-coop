using System.Net.Security;

namespace NativeCoop;

// Serial checkpoint phase on each endpoint of a room. Other messages
// use the same streams only after every endpoint finishes this phase.
// A failed or interrupted frame invalidates the entire session.
internal sealed partial class RoomConnection
{
    readonly Dictionary<int,SslStream> streams;
    readonly CampaignLink? guest;
    ICampaignEndpoint? admission;
    readonly Guid session;
    RoomDecision? proposed,published,countered;
    CharacterGrants? nextRoster;
    long serial;
    RoomPhase next;
    int busy;
    bool failed,released,verified;
    public RoomDecision? PendingReaction { get; private set; }
    public CharacterGrants Roster { get; private set; }
    public CampaignRoom? Room { get; }
    public bool Ready => Volatile.Read(ref busy)==0 && released && !failed && proposed==null &&
        PendingReaction==null && (Room?.Ready ?? guest!.Ready);
    public int Epoch => Room?.Epoch ?? guest!.Epoch;

    internal RoomConnection(ICampaignEndpoint game,CharacterGrants roster,Dictionary<int,SslStream> streams,Guid session)
    {
        this.streams=streams;
        this.session=session;
        Roster=roster;
        if (game.Host)
        {
            if (!streams.Keys.Order().SequenceEqual(roster.Clients.Skip(1))) throw new InvalidDataException("Guest set changed");
            Room=new(game,roster,session);
        }
        else
        {
            if (streams.Count!=1 || !streams.ContainsKey(0)) throw new InvalidDataException("Missing host");
            guest=new(game);
        }
        admission=game;
    }

    // The caller compares gameplay evidence with the local game first.
    // A rejected or repeated frame never grants control. Roster changes
    // use a fresh snapshot, while other decisions require the live revision.
    public bool Observe(RoomDecision id,RoomPhase phase)
    {
        if (guest==null || failed || verified || !released || !guest.Ready || session!=id.Session || Epoch!=id.Load ||
            id.Serial!=serial+1 || phase!=next || proposed!=null && proposed!=id) return false;
        if (phase==RoomPhase.Proposed)
        {
            if (PendingReaction is {} opening)
            {
                string prefix=opening.Key.StartsWith("attack/",StringComparison.Ordinal) ? "graded" : "defended";
                if (!id.Key.StartsWith($"{prefix}/{opening.Serial}/",StringComparison.Ordinal)) return false;
            }
            else if (id.Key.StartsWith("defended/",StringComparison.Ordinal) || id.Key.StartsWith("graded/",StringComparison.Ordinal)) return false;
            if (id.Key.StartsWith("roster/",StringComparison.Ordinal)) nextRoster=Roster.Restore(id);
            else if (id.Revision!=Roster.Revision) return false;
            proposed=id;
        }
        if (phase==RoomPhase.Verified) verified=true;
        else next++;
        return true;
    }

    // Seeing the verify request only establishes local readiness. Keep the
    // old HUD and block gameplay until the host has every remote receipt.
    internal bool Publish(RoomDecision id)
    {
        if (guest==null || failed || !verified || proposed!=id || id.Load!=Epoch) return false;
        if (nextRoster!=null) Roster=nextRoster;
        nextRoster=null;
        PendingReaction=id.Key.StartsWith("defend/",StringComparison.Ordinal) || id.Key.StartsWith("attack/",StringComparison.Ordinal) ? id : null;
        published=id;
        serial=id.Serial;
        next=RoomPhase.Proposed;
        proposed=null;
        verified=false;
        return true;
    }

    void Abort()
    {
        failed=true;
        Room?.Stop();
        foreach (var channel in streams.Values) channel.Dispose();
    }

    // Advance before network IO. CampaignLink validates and installs blocks
    // only on the next pass, after the previous read and write have finished.
    public async Task Exchange(long now,CancellationToken ct)
    {
        if (failed || proposed!=null || PendingReaction!=null || Room?.Decisions.Current!=null ||
            Room?.Defense is {Completed:false} || Room?.Attack is {Completed:false} || Interlocked.Exchange(ref busy,1)!=0)
            throw new InvalidOperationException("Stopped or concurrent room transfer");
        try
        {
            using var timeout=CancellationTokenSource.CreateLinkedTokenSource(ct);
            timeout.CancelAfter(TimeSpan.FromSeconds(8));
            var token=timeout.Token;
            token.ThrowIfCancellationRequested();
            released=false;
            if (admission is {} game)
            {
                // Enrollment already matched all ordered names. Include
                // the starting grants and unlocked party in this receipt.
                await CampaignAdmission.Confirm(game,streams.Values,Roster.Snapshot(),token);
                game.Connected();
                admission=null;
            }
            var final=new byte[1];
            if (Room is {} room)
            {
                room.Advance(now,ct);
                var acknowledgments=await Task.WhenAll(streams.Select(async pair=>{
                    var ready=new byte[1];
                    await Task.WhenAll(room.Write(pair.Key,pair.Value,token),room.Read(pair.Key,pair.Value,token));
                    await pair.Value.ReadExactlyAsync(ready,token);
                    if (ready[0]>1) throw new InvalidDataException("Invalid guest status");
                    return ready[0]==1;
                }));
                // A guest that sent its last world acknowledgment can still
                // be waiting for the host header. Keep the next frame type
                // identical on every stream until all have consumed it.
                if (room.Ready && acknowledgments.All(ok=>ok)) final[0]=1;
                await Task.WhenAll(streams.Values.Select(s=>s.WriteAsync(final,token).AsTask()));
            }
            else
            {
                guest!.Advance(now,ct);
                await Task.WhenAll(guest.Write(streams[0],token),guest.Read(streams[0],token));
                await streams[0].WriteAsync(new byte[]{guest.Ready ? (byte)1 : (byte)0},token);
                await streams[0].ReadExactlyAsync(final,token);
                if (final[0]>1 || final[0]==1 && !guest.Ready) throw new InvalidDataException("Premature room release");
            }
            released=final[0]==1;
        }
        catch
        {
            Abort();
            throw;
        }
        finally { Volatile.Write(ref busy,0); }
    }
}
