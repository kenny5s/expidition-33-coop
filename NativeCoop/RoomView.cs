namespace NativeCoop;

// A host-side validator has no access to virtual pads or a writable
// bridge. The coordinator samples the actual player exactly once and
// intersects the commands from all views before publishing anything.
internal sealed class RoomView(int pc,RoomPlan plan,Action recheck) : IPlayer
{
    internal int Pc => pc;
    public PadLayout Layout => plan.Layout;
    public PadCheck Check { get; private set; }
    public string ActivePads => "";
    public int NameButtons => 0;
    public void Recheck() => recheck();
    public void Dispose() { }
    State? state;
    Pads pads;
    internal Pads Response { get; private set; }
    internal LinkStatus Status { get; set; }=new("waiting",null);
    public (State?,Pads,PadCheck) Capture(long now) => (state,pads,Check);
    public void Apply(Pads input,State? correction) => Response=input;

    // Lua has one physical windup and impact ticket per game. Retain the
    // actual guest revision seen at each unanimous binding. Never borrow
    // a later revision, even if the skill and actor have not changed.
    sealed record Binding(string Map,int Encounter,int Start,int Anchor,int Guest,int Seat,int LocalSeat);
    Binding? opening,impact;
    (int Serial,string Key,string Projected)? script;

    public void BindOpening(State host,int anchor,State guest)
    {
        var h=host.Battle!;
        var g=guest.Battle!;
        opening=new(host.MapKey,h.Encounter,h.Opening!.Start,anchor,g.Opening!.Start,h.Seat,g.Seat);
    }

    public void BindImpact(State host,int anchor,State guest)
    {
        var h=host.Battle!;
        var g=guest.Battle!;
        impact=new(host.MapKey,h.Encounter,h.Hit!.Start,anchor,g.Hit!.Start,h.Seat,g.Seat);
    }

    static Binding Require(Binding? ticket,State local,int start,int anchor) =>
        ticket!=null && ticket.Map==local.MapKey && ticket.Encounter==local.Battle!.Encounter &&
        ticket.Start==start && ticket.Anchor==anchor ? ticket :
            throw new InvalidDataException("Room ticket outside the agreed observation");

    // The observer sees P1 replay a remote PC's confirmed response. The
    // actual owner sees its physical slot. Serial, grade, target, life,
    // damage, and application phase always come from the original sample.
    internal State? Project(State? local,State? owner)
    {
        if (local==null) return null;
        var b=local.Battle;
        var role=RoomPlan.Acting(local);
        int seat=role==null ? 0 : plan.Seat(pc,role.Value);
        var head=local.Script;
        if (head!=null && (head.Key.StartsWith("grade.",StringComparison.Ordinal) ||
                          head.Key.StartsWith("jump.",StringComparison.Ordinal)))
        {
            if (script?.Serial!=head.Serial)
            {
                var f=head.Key.Split('.');
                var w=opening ?? throw new InvalidDataException("Unbound reaction");
                if (f.Length!=9 || f[1]!=w.Map || f[2]!=w.Encounter.ToString() ||
                    f[4]!=w.Start.ToString() || f[5]!=w.Anchor.ToString() || f[6]!=w.Seat.ToString() ||
                    head.Phase!='p') throw new InvalidDataException("Reaction outside room opening");
                f[5]=w.Guest.ToString();
                f[6]=w.LocalSeat.ToString();
                script=(head.Serial,head.Key,string.Join('.',f));
            }
            var id=script.Value;
            if (id.Key!=head.Key) throw new InvalidDataException("Room reaction changed");
            head=head with { Key=id.Projected };
        }
        if (b==null) return head==local.Script ? local : State.Parse(local.Text+"|"+head!.Wire);
        if (!b.Host || b.Cue=='i' || role!=null && b.Seat!=plan.Seat(0,role.Value))
            throw new InvalidDataException("Local controller differs from room grant");
        string[] words=local.Text.Split(' ');
        var trial=words[4].Split('^',2);
        var header=trial[0].Split('~',2);
        var fields=header[0].Split(':');
        if (role!=null) fields[10]=$"{b.Cue}{seat}";
        if (b.Opening is {Peer:>0} windup)
        {
            var w=Require(opening,local,windup.Start,windup.Peer);
            if (w.Seat!=b.Seat || w.LocalSeat!=seat) throw new InvalidDataException("Changed opening controller");
            fields[12]=$"{windup.Phase}{windup.Start}.{w.Guest}";
            // The host also waits for the commit before playing a guest
            // grade. Only forward a native grade already bound by its owner.
            if (b.Cue=='q' && b.Seat!=seat && head is {Phase:'p' or 'c'} &&
                head.Key.StartsWith("grade.",StringComparison.Ordinal))
            {
                if (owner?.Script?.Serial!=head.Serial || owner.Script.Key!=local.Script!.Key ||
                    !CombatChoice.Agree(Layout,local,owner,owner.Script.Key))
                    throw new InvalidDataException("Missing owner grade");
                fields[11]=owner.Battle!.Reactions;
            }
        }
        if (b.Hit is {Peer:>0} hit)
        {
            var ticket=Require(impact,local,hit.Start,hit.Peer);
            var receipt=header[1].Split(',');
            receipt[3]=ticket.Guest.ToString();
            if (hit.Outcome!=null)
            {
                var result=hit.Outcome.Split('.',3);
                if (result[1]!=ticket.Seat.ToString()) throw new InvalidDataException("Wrong impact seat");
                receipt[^1]=$"{result[0]}.{ticket.LocalSeat}.{result[2]}";
            }
            header[1]=string.Join(',',receipt);
        }
        header[0]=string.Join(':',fields);
        trial[0]=string.Join('~',header);
        words[4]=string.Join('^',trial);
        return State.Parse(string.Join(' ',words)+(head==null ? "" : "|"+head.Wire));
    }

    internal void Sample(State? local,State? owner,Pads buttons,PadCheck check)
    {
        Check=check;
        state=Project(local,owner);
        pads=buttons;
        Response=default;
    }
}
