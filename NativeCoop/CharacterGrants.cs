namespace NativeCoop;

// Room.Pad is a controller port on an authenticated computer. Ports
// survive renames and party changes, and are never compared by label.
internal readonly record struct ControllerId(int Pc, int Port)
{
    public override string ToString() => $"PC{Pc+1}/P{Port+1}";
}

internal enum ControlRole : byte { Party, Gustave, Maelle, Lune, Sciel, Verso, Monoco }

internal sealed record ControlView(long Revision, string Room, string Owner, string Latencies);

internal sealed partial class CharacterGrants
{
    readonly Dictionary<ControllerId,string?> names = new();
    readonly Dictionary<ControlRole,HashSet<ControllerId>> grants = new();
    readonly Dictionary<int,int?> latency = new() { [0] = 0 };
    readonly HashSet<ControlRole> unlocked;
    readonly bool availableOnly;
    readonly int capacity;
    ControlRole[] party = [];
    public string Title { get; }
    public long Revision { get; private set; }
    public bool Playing { get; private set; }
    public int[] Clients => latency.Keys.Order().ToArray();
    internal int ClientCount => latency.Count;
    internal bool HasClient(int pc) => latency.ContainsKey(pc);
    public int SeatCount => names.Count;
    public bool Individual { get; private set; }
    public ControlRole[] Party => [..party];

    public CharacterGrants(string title, int capacity, bool availableOnly, IEnumerable<ControlRole> unlocked)
    {
        if (!Roster.Valid(title) || capacity is < 1 or > 24) throw new ArgumentException("Invalid room");
        Title=title;
        this.capacity=capacity;
        this.availableOnly=availableOnly;
        this.unlocked=unlocked.ToHashSet();
        if (!this.unlocked.All(Hero)) throw new ArgumentException("Invalid hero");
    }

    static bool Hero(ControlRole r) => r!=ControlRole.Party && Enum.IsDefined(r);
    bool Changed() { Revision=checked(Revision+1); return true; }
    public bool Connect(int pc) => !Playing && pc is >=1 and <6 && latency.TryAdd(pc,null) && Changed();
    public bool ObserveLatency(int pc,int ms)
    {
        if (pc==0 || !latency.ContainsKey(pc) || ms<0) return false;
        latency[pc]=ms;
        return true;
    }

    public bool PressY(int pc,int port) => !Playing && port is >=0 and <4 && latency.ContainsKey(pc) &&
        names.Count<capacity && names.TryAdd(new(pc,port),null) && Changed();

    public bool EnterName(int pc,int port,string label)
    {
        var id=new ControllerId(pc,port);
        if (Playing || !names.TryGetValue(id,out var current) || current!=null || !Roster.Valid(label)) return false;
        names[id]=label;
        if (id==new ControllerId(0,0) && !grants.ContainsKey(ControlRole.Party)) grants[ControlRole.Party]=[id];
        return Changed();
    }

    public bool Start(int sender)
    {
        if (sender!=0 || Playing || names.Count==0 || names.Values.Any(n=>n==null)) return false;
        Playing=true;
        return Changed();
    }

    public bool SetDefense(int sender,bool individual,long revision)
    {
        if (sender!=0 || revision!=Revision || Individual==individual) return false;
        Individual=individual;
        return Changed();
    }

    // Replace all controllers for one role atomically. Only the host may
    // transfer a character to a different PC. A guest edits its own set.
    public bool Assign(int sender,long revision,ControlRole role,params ControllerId[] pads)
    {
        if (revision!=Revision || !latency.ContainsKey(sender) || !Enum.IsDefined(role) ||
            (!Playing && availableOnly && role!=ControlRole.Party && !unlocked.Contains(role)) ||
            pads.Length>4 || pads.Distinct().Count()!=pads.Length ||
            pads.Any(p=>names.GetValueOrDefault(p)==null || p.Pc!=pads[0].Pc)) return false;
        grants.TryGetValue(role,out var before);
        if (sender!=0 && (before?.Any(p=>p.Pc!=sender)==true || pads.Any(p=>p.Pc!=sender))) return false;
        if (before?.SetEquals(pads) ?? pads.Length==0) return false;
        if (pads.Length==0) grants.Remove(role);
        else grants[role]=[..pads];
        return Changed();
    }

    public bool SetParty(int sender,long revision,params ControlRole[] order)
    {
        if (sender!=0 || revision!=Revision || order.Length is <1 or >6 || !order.All(Hero) ||
            order.Distinct().Count()!=order.Length || party.SequenceEqual(order) ||
            !Playing && order.Any(h=>!unlocked.Contains(h))) return false;
        party=[..order];
        unlocked.UnionWith(order);
        return Changed();
    }

    public ControllerId[] Controllers(ControlRole role)
    {
        if (role!=ControlRole.Party && !unlocked.Contains(role) || !grants.TryGetValue(role,out var pads)) return [];
        return pads.OrderBy(x=>x.Port).ToArray();
    }

    public bool Accept(int sender,long revision,ControlRole role,ControllerId pad) =>
        Playing && revision==Revision && pad.Pc==sender && Controllers(role).Contains(pad);

    public ControlView Hud(ControlRole role)
    {
        string owner=string.Join(" + ",Controllers(role).Select(p=>$"{names[p]} ({p})"));
        return new(Revision,Title,$"{role} / {(owner.Length==0 ? "Unassigned" : owner)}",
            string.Join(" / ",Clients.Select(i=>$"PC{i+1} {(latency[i] is int n ? n+" ms" : "pending")}")));
    }

    public bool Drop(int pc,int? port=null)
    {
        if (!latency.ContainsKey(pc) || port==null && pc==0) return false;
        var lost=names.Keys.Where(k=>k.Pc==pc && (port==null || k.Port==port)).ToArray();
        if (port==null) latency.Remove(pc);
        else if (lost.Length==0) return false;
        foreach (var pad in lost) names.Remove(pad);
        foreach (var (role,pads) in grants.ToArray())
        {
            pads.ExceptWith(lost);
            if (pads.Count==0) grants.Remove(role);
        }
        return Changed();
    }
}
