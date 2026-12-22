namespace NativeCoop;

// One ordered stream per room. The link supplies pc, never the payload.
// A ready receipt for one serial, load or roster cannot count for another.
internal readonly record struct RoomDecision(Guid Session,int Load,long Revision,long Serial,string Key);
internal enum RoomPhase { Proposed, Applied, Verified }

internal sealed class RoomAgreement(CharacterGrants roster,Guid? room=null)
{
    readonly Guid session=room??Guid.NewGuid();
    readonly HashSet<int> arrivals=[];
    long serial;
    int load;
    int[] members=[];
    RoomDecision? active;
    public RoomPhase Phase { get; private set; }
    public bool Failed { get; private set; }
    public RoomDecision? Current => active;
    public RoomDecision? Last { get; private set; }

    internal void BeginLoad(int epoch)
    {
        if (Failed || active!=null || epoch<=load)
            throw new InvalidOperationException("Previous room decision still active or load is stale");
        load=epoch;
        Last=null;
        arrivals.Clear();
    }

    public RoomDecision Offer(int epoch,string key)
    {
        if (Failed || !roster.Playing || active!=null || epoch<=0 || epoch<load ||
            string.IsNullOrWhiteSpace(key) || key.Length>1024)
            throw new InvalidOperationException("Unavailable room decision");
        load=epoch;
        members=roster.Clients;
        arrivals.Clear();
        Phase=RoomPhase.Proposed;
        active=new RoomDecision(session,epoch,roster.Revision,checked(++serial),key);
        return active.Value;
    }

    public void Stop() { Failed=true; arrivals.Clear(); }
    public bool Accept(int pc,RoomDecision id,RoomPhase phase)
    {
        if (Failed || active is not {} expected || !members.Contains(pc)) return false;
        if (expected.Revision!=roster.Revision) { Stop(); return false; }
        if (id.Session!=session || id.Load!=load || id.Serial!=serial || id.Revision!=expected.Revision) return false;
        if (id.Key!=expected.Key) { Stop(); return false; }
        if (phase!=Phase || !arrivals.Add(pc)) return false;
        if (arrivals.Count==members.Length)
        {
            arrivals.Clear();
            if (Phase==RoomPhase.Verified) { Last=expected; active=null; }
            else Phase++;
        }
        return true;
    }

    public bool Verified(RoomDecision id) => !Failed && active==null && Last==id && id.Revision==roster.Revision;
}
