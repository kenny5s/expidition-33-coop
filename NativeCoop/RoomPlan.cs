namespace NativeCoop;

// One fixed campaign per invite. A..K are controller ports in admission
// order, never names. Every guest has the same local pad count.
internal sealed record RoomPlan
{
    public int Count { get; }
    public PadLayout Layout { get; }
    public int Capacity => Layout.Host+(Count-1)*Layout.Guest;
    public string Owners { get; }
    public bool Locked { get; }
    public string Code => $"{Count}{(Locked?1:0)}{Owners}";
    public RoomPlan(int count,PadLayout layout,bool locked=false,string? owners=null)
    {
        Count=count;
        Layout=layout;
        Locked=locked;
        if (Count is <2 or >6 || layout.Shared) throw new FormatException("Unsupported room layout");
        Owners=owners ?? "A"+string.Concat(Enumerable.Range(0,6).Select(i=>(char)('A'+i%Capacity)));
        if (Owners.Length!=7 || Owners.Any(c=>c<'A' || c>='A'+Capacity))
            throw new FormatException("Invalid room assignments");
    }
    public static RoomPlan Parse(PadLayout layout,string code)
    {
        if (code.Length!=9 || code[0] is <'2' or >'6' || code[1] is not ('0' or '1'))
            throw new FormatException("Invalid room settings");
        return new(code[0]-'0',layout,code[1]=='1',code[2..]);
    }
    public RoomPlan Cycle(ControlRole role)
    {
        char[] current=Owners.ToCharArray();
        current[(int)role]=(char)('A'+(current[(int)role]-'A'+1)%Capacity);
        return new(Count,Layout,Locked,new string(current));
    }
    public ControllerId Owner(ControlRole role)
    {
        int i=Owners[(int)role]-'A';
        return i<Layout.Host ? new(0,i) : new(1+(i-Layout.Host)/Layout.Guest,(i-Layout.Host)%Layout.Guest);
    }

    // P1 on a guest is a virtual copy of the host. It can also play back
    // another guest's approved reactions. No observer's physical pad is
    // assigned to a character on another PC.
    public int Seat(int pc,ControlRole role)
    {
        var id=Owner(role);
        if (id.Pc==0) return id.Port+1;
        return pc==0 || pc==id.Pc ? Layout.Host+id.Port+1 : 1;
    }
    public string Heroes(int pc) => string.Concat(Enum.GetValues<ControlRole>().Skip(1).Select(role=>Seat(pc,role)));

    public static ControlRole? Acting(State? s)
    {
        if (s?.Battle is not {} b) return null;
        // Match battle.lua's Party override for the three separate
        // single-camera windows of Luster's Unleash Fury.
        if (b.Cue=='g' || b.Cue=='s' && s.Action is {Effect:0} action &&
            action.Owner.StartsWith("BP_EnemyBattle_Luster_C.",StringComparison.Ordinal) &&
            action.Skill is "Seq.SEQ_EnemyAttack5_CloseSide_Luster_1" or
                "Seq.SEQ_EnemyAttack5_CloseSide_Luster_2" or "Seq.SEQ_EnemyAttack5_CloseSide_Luster_3")
            return ControlRole.Party;
        if (b.Cue is not ('q' or 's')) return null;
        string name;
        if (b.Cue=='q') name=s.Action!.Owner;
        else
        {
            // BattleResult already verified a single unique living target.
            int i=string.Join(',',b.Single,b.Acquired,b.Targets).Split(',').Where(t=>t!="-")
                .Select(int.Parse).First(k=>b.Kinds[k-1]=='p' && b.Life[k-1]=='a');
            name=s.Text.Split(' ')[4+i].Split(':')[0];
        }
        string hero=name.Split('.')[^1];
        if (!Enum.TryParse<ControlRole>(hero,out var role) || role==ControlRole.Party ||
            role.ToString()!=hero) throw new InvalidDataException("Unrecognized room character");
        return role;
    }
    internal void Assign(CharacterGrants roster)
    {
        foreach(var role in Enum.GetValues<ControlRole>())
        {
            var id=Owner(role);
            if (!roster.Controllers(role).SequenceEqual([id]) && !roster.Assign(0,roster.Revision,role,id))
                throw new InvalidDataException("Missing room controller");
        }
    }
}
