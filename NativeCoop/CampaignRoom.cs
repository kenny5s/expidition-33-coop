namespace NativeCoop;

// One host game and one independently paced link per authenticated guest.
// Only the coordinator touches the real host. Share the original capture
// even if a faster machine has already loaded and started autosaving.
internal sealed class CampaignRoom
{
    sealed class Source(CampaignRoom room) : ICampaignGame
    {
        int requested, began;
        public bool Host => true;
        public bool Requested => room.begun>requested;
        public Task<Checkpoint> Capture(CancellationToken ct)
        {
            if (room.Epoch!=requested+1 || room.capture==null)
                throw new InvalidOperationException("Stale capture");
            requested++;
            return room.capture;
        }
        public void Begin(int epoch,Checkpoint? received)
        {
            if (received!=null || epoch!=requested || epoch!=began+1) throw new InvalidDataException("Wrong room load");
            began=epoch;
        }
        // The host's completion bit is also the guests' release signal.
        // Do not acknowledge an early loader while another PC is loading.
        public bool Loaded(int epoch) => room.loaded==epoch && room.links.Values.All(l=>l.PeerLoaded(epoch));
    }

    readonly ICampaignGame game;
    readonly CharacterGrants roster;
    readonly Dictionary<int,CampaignLink> links;
    Task<Checkpoint>? capture;
    int begun, loaded;
    long revision,started;
    bool SameMembers => links.Count+1==roster.ClientCount && links.Keys.All(roster.HasClient);
    public RoomAgreement Decisions { get; }
    public DefenseBeat? Defense { get; private set; }
    public AttackPrompt? Attack { get; private set; }
    public AttackPrompt BeginAttack(int encounter,int action,int ordinal,ControlRole actor,
        string skill,byte track,int opens,int closes)
    {
        var next=(Epoch,encounter,action);
        if (!Ready || next.CompareTo(sequence)<0 ||
            (next!=sequence ? ordinal!=1 : ordinal!=lastBeat+1 || Attack==null ||
                Attack.Opening.Revision!=revision || Attack.Actor!=actor || Attack.Skill!=skill))
            throw new InvalidOperationException("Stale or changed attack sequence");
        Attack=new(roster,Decisions,Epoch,encounter,action,ordinal,actor,skill,track,opens,closes);
        Defense=null;
        sequence=next;
        lastBeat=ordinal;
        return Attack;
    }
    (int Epoch,int Encounter,int Action) sequence;
    int lastBeat;
    ControlRole[] declared=[];
    public DefenseBeat BeginDefense(int encounter,int action,int beat,ControlRole[] targets,
        ControlRole[] affected,int opens,int closes)
    {
        if (!Ready) throw new InvalidOperationException("Room not ready for defense");
        var next=(Epoch,encounter,action);
        if (next.CompareTo(sequence)<0 ||
            (next!=sequence ? beat!=1 : beat!=lastBeat+1 || Defense==null || Defense.Opening.Revision!=revision ||
                !targets.SequenceEqual(declared)))
            throw new InvalidOperationException("Stale or changed defense sequence");
        Defense=new(roster,Decisions,Epoch,encounter,action,beat,targets,affected,opens,closes);
        sequence=next;
        Attack=null;
        lastBeat=beat;
        declared=[..targets];
        return Defense;
    }
    public int Epoch { get; private set; }
    public bool Stopped { get; private set; }
    public bool Ready => !Stopped && !Decisions.Failed && Decisions.Current==null && Decisions.Retiring==null && Defense is not {Completed:false} &&
        Attack is not {Completed:false} &&
        revision==roster.Revision && loaded!=0 && loaded==Epoch &&
        links.Values.All(link=>link.Epoch==Epoch && link.Ready);
    public CampaignRoom(ICampaignGame game,CharacterGrants roster,Guid? session=null)
    {
        if (!game.Host || !roster.Playing || roster.Clients.Length is <2 or >6)
            throw new InvalidOperationException("Start requires the final authenticated room");
        this.game=game;
        this.roster=roster;
        Decisions=new(roster,session);
        revision=roster.Revision;
        links=roster.Clients.Where(p=>p!=0).ToDictionary(p=>p,_=>new CampaignLink(new Source(this)));
    }

    // Call after authentication and roster exchange. A membership change
    // cancels this run. An edit with all clients present requires fresh
    // agreement before any input resumes.
    public void Rebind(RoomDecision decision)
    {
        if (Stopped || decision.Load!=Epoch || !roster.MatchesBinding(decision.Key) || !Decisions.Verified(decision) ||
            !SameMembers ||
            loaded==0 || loaded!=Epoch || links.Values.Any(l=>!l.Ready))
            throw new InvalidOperationException("Room requires a fresh load");
        revision=decision.Revision;
    }

    internal ICampaignTransfer Pair()
    {
        if (links.Count!=1 || !links.ContainsKey(1)) throw new InvalidOperationException("Expected a two-PC campaign");
        return new PairTransfer(this,links[1]);
    }

    sealed class PairTransfer(CampaignRoom room,CampaignLink link) : ICampaignTransfer
    {
        public bool Ready => room.Ready;
        public bool Sending => link.Sending;
        public (int Load,string Digest) Receipt => link.Receipt;
        public string Status => room.begun<room.Epoch ? "Reading host checkpoint" : link.Status;
        public Task Read(Stream stream,CancellationToken ct) => room.Read(1,stream,ct);
        public Task Write(Stream stream,CancellationToken ct) => room.Write(1,stream,ct);
        public void Advance(long now,CancellationToken ct) => room.Advance(now,ct);
    }

    internal CampaignLink Transfer(int pc) => Link(pc);

    public void Stop() { Stopped=true; Decisions.Stop(); }
    public Task Read(int pc,Stream stream,CancellationToken ct) => Link(pc).Read(stream,ct);
    public Task Write(int pc,Stream stream,CancellationToken ct) => Link(pc).Write(stream,ct);
    CampaignLink Link(int pc) => !Stopped && links.TryGetValue(pc,out var link) ? link :
        throw new InvalidOperationException("Inactive connection");

    public void Advance(long now,CancellationToken ct)
    {
        try
        {
            if (Stopped || Decisions.Failed || (Decisions.Current is {} d && d.Revision!=roster.Revision) ||
                (Attack is {Completed:false} prompt && prompt.Opening.Revision!=roster.Revision) ||
                (Defense is {Completed:false} beat && beat.Opening.Revision!=roster.Revision) ||
                !SameMembers)
                throw new InvalidOperationException("Room membership changed");
            if (revision!=roster.Revision && (Epoch==0 || begun!=Epoch || links.Values.Any(l=>!l.Ready)))
                throw new InvalidOperationException("Roster changed during checkpoint transfer");
            if ((Epoch==0 || Ready) && game.Requested)
            {
                Epoch=checked(Epoch+1);
                // A verified counter or a late receipt from the previous
                // map must expire before any new snapshot is captured.
                Decisions.BeginLoad(Epoch);
                started=now;
                capture=game.Capture(ct);
            }
            if (begun<Epoch && now-started>120000) throw new TimeoutException("Timed out capturing the host checkpoint");
            if (begun<Epoch && capture is { IsCompleted:true })
            {
                capture.GetAwaiter().GetResult().Validate();
                game.Begin(Epoch,null);
                begun=Epoch;
            }
            if (begun>loaded && game.Loaded(begun)) loaded=begun;
            foreach (var link in links.Values) link.Advance(now,ct);
            if (begun==Epoch && links.Values.All(l=>l.Epoch==Epoch)) capture=null;
        }
        catch { Stop(); throw; }
    }
}
