namespace NativeCoop;

// One host command per poll. Pair validators never write to the real game.
// Every view refers to a different authenticated stream. Preparation of a
// guest-owned QTE or defense is distinct from committing that decision.
internal sealed class RoomGate(RoomPlan plan,RoomView[] views)
{
    internal const byte Control=1, Open=2, Resume=4, Stop=8;
    int opening,beat;
    string? map;
    int encounter;
    internal byte Flags { get; private set; }
    internal int Source { get; private set; }
    internal bool Failed { get; private set; }

    public LinkStatus Decide(State? local,State?[] guests)
    {
        Flags=0;
        var role=RoomPlan.Acting(local);
        Source=role==null ? 0 : plan.Owner(role.Value).Pc;
        int anchor=Math.Max(1,Source)-1;
        var chosen=views[anchor].Status;
        var conflict=views.Select(v=>v.Status).FirstOrDefault(s=>s.Phase is "conflict" or "scriptError");
        if (Failed || conflict!=null)
        {
            Failed=true;
            Flags=Stop;
            return new("conflict",null,FirstConflict:conflict?.FirstConflict ?? "Room stopped");
        }
        var wait=views.Select(v=>v.Status).FirstOrDefault(s=>s.Phase is not ("live" or "shared"));
        var status=(wait ?? chosen) with {Permission=null,Windup=null,Roles=null,
            RoundTripMs=views.Max(v=>v.Status.RoundTripMs),LeadMs=views.Max(v=>v.Status.LeadMs)};
        if (local==null || views.Any(v=>v.Status.RoundTripMs==null || v.Status.Phase is
            "stalled" or "waiting" or "controllers" or "verify" or "standby" or "peer"))
            return status;

        string? permit=chosen.Permission,signal=chosen.Windup;
        if (!string.IsNullOrEmpty(permit))
        {
            // Only the designated owner can ask the host to prepare a
            // reaction. Its actual commit still requires every matching p.
            if (permit[0] is 'Q' or 'Y')
            {
                if (Source==0) return status;
            }
            else if (views.Any(v=>v.Status.Permission!=permit)) return status;
            if (permit[0]=='X' && permit.EndsWith(".c ",StringComparison.Ordinal) &&
                local.Script is {Phase:'p'} t && !t.Key.StartsWith("grade.") && !t.Key.StartsWith("jump."))
            {
                // The tower host can be choosing while another PC is
                // still constructing the battle. Keep its queue held.
                if (t.Key.StartsWith("battle.",StringComparison.Ordinal) &&
                    guests.Any(g=>g?.Round!=local.Round || g.Action!=local.Action)) return status;
                if (guests.Any(g=>g==null || !RoomEvidence.Prepared(local,g)))
                {
                    Failed=true;
                    Flags=Stop;
                    return new("conflict",null,FirstConflict:$"Room evidence differs at event {t.Serial}");
                }
            }
            if (permit[0] is 'L' or 'U') Flags|=Control;
            return status with {Permission=permit};
        }

        var b=local.Battle;
        if (b==null || map!=local.MapKey || encounter!=b.Encounter || opening!=b.Opening?.Start)
        {
            map=local.MapKey;
            encounter=b?.Encounter ?? 0;
            opening=b?.Opening?.Start ?? 0;
            beat=0;
        }
        if (b?.Opening is {Phase:'a'}) Flags|=Open;
        if (b?.Opening is {Phase:'w'} w && signal?.StartsWith('W')==true)
        {
            int decision=w.Peer==0 ? 1 : 2;
            if (views.Any(v=>v.Status.Windup?.EndsWith($".{decision} ",StringComparison.Ordinal)!=true)) return status;
            if (decision==1)
            {
                int stamp=guests[anchor]!.Battle!.Opening!.Start;
                for(int i=0;i<views.Length;i++) views[i].BindOpening(local,stamp,guests[i]!);
            }
            else Flags|=Open;
            return status with {Windup=signal};
        }
        if (b?.Hit is {Phase:'p'} hit && signal?.StartsWith('I')==true)
        {
            int stamp=guests[anchor]!.Battle!.Hit!.Start;
            var amount=guests[anchor]!.Battle!.Hit!.Outcome?.Split('.',3);
            for(int i=0;i<views.Length;i++)
            {
                if (views[i].Status.Windup?.StartsWith('I')!=true ||
                    guests[i]?.Battle?.Hit is not {Phase:'a'} g || g.Serial!=hit.Serial) return status;
                var value=g.Outcome?.Split('.',3);
                if (amount?[0]!=value?[0] || amount?[2]!=value?[2])
                    throw new InvalidDataException("Conflicting room impact");
            }
            for(int i=0;i<views.Length;i++) views[i].BindImpact(local,stamp,guests[i]!);
            return status with {Windup=signal};
        }
        if (signal?.StartsWith('B')==true)
        {
            if (!signal.EndsWith(".a W0.0.0 ",StringComparison.Ordinal))
                return Source==0 ? status : status with {Windup=signal};
            if (views.All(v=>v.Status.Windup?.EndsWith(".a W0.0.0 ",StringComparison.Ordinal)==true))
                beat=b!.Reactions.Split(',').Length;
        }
        if (beat>0 && b?.Reactions!="-" && b?.Reactions.Split(',').Length==beat)
        {
            Flags|=Resume;
            return status with {Windup=signal};
        }
        return status;
    }

    internal static LinkStatus Guest(LinkStatus status,byte flags)
    {
        if ((flags&Stop)!=0) return new("conflict",null,FirstConflict:"Room stopped");
        if (status.Permission?.StartsWith('U')==true && (flags&Control)==0)
            status=status with {Permission=null,Phase="approval"};
        string? signal=status.Windup;
        if (signal!=null && (signal.StartsWith('W') && signal.EndsWith(".2 ",StringComparison.Ordinal) &&
            (flags&Open)==0 || signal.StartsWith('B') && signal.EndsWith(".a W0.0.0 ",StringComparison.Ordinal) &&
            (flags&Resume)==0)) status=status with {Windup=null};
        return status;
    }
}
