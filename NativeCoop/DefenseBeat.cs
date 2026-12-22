namespace NativeCoop;

internal enum DefenseInput : byte { Parry, Dodge, Gradient, Jump, Failed, Expired }

internal readonly record struct BeatResponse(RoomDecision Opening,ControllerId Pad,ControlRole Role,
    int LocalMs,DefenseInput Input);

// A defense beat is judged on each owner's local clock. Arrival at the
// server is deliberately absent from the validity test. This is a single
// writer owned by the host. Peer identity is supplied by the connection.
internal sealed class DefenseBeat
{
    readonly CharacterGrants roster;
    readonly RoomAgreement agreement;
    readonly Dictionary<(ControlRole,ControllerId),BeatResponse> reports=new();
    readonly Dictionary<ControlRole,BeatResponse> winners=new();
    readonly ControlRole[] roles;
    readonly int start,end;
    RoomDecision? resolved;
    bool spent,counterClaimed;
    public RoomDecision Opening { get; }
    public bool Multi { get; }
    public ControlRole[] Roles => [..roles];
    public RoomDecision? Outcome => resolved;
    public bool Completed => spent;
    public bool Settled => !spent && resolved is {} d && agreement.Verified(d);
    public ControlView[] Hud => roles.Select(roster.Hud).ToArray();

    public DefenseBeat(CharacterGrants roster,RoomAgreement agreement,int load,int encounter,int action,int beat,
        ControlRole[] targets,ControlRole[] affected,int start,int end)
    {
        this.roster=roster;
        this.agreement=agreement;
        this.start=start;
        this.end=end;
        var all=targets.Distinct().ToArray();
        var subset=affected.Distinct().ToArray();
        if (!roster.Playing || encounter<1 || action<1 || beat<1 || start<0 || start>=end ||
            subset.Length==0 || all.Any(h=>!roster.Party.Contains(h)) || subset.Except(all).Any())
            throw new ArgumentException("Invalid defense context");
        Multi=all.Length>1;
        roles=Multi && !roster.Individual ? [ControlRole.Party] : subset;
        if (roles.Any(r=>roster.Controllers(r).Length==0))
            throw new InvalidOperationException("Missing defense assignment");
        string Set(ControlRole[] set) => string.Join(',',set);
        Opening=agreement.Offer(load,$"defend/{encounter}/{action}/{beat}/{Set(all)}/{Set(subset)}/{Set(roles)}/{start}/{end}");
    }

    public bool Submit(int pc,BeatResponse report)
    {
        var role=report.Role;
        if (spent || agreement.Failed || Opening!=report.Opening || !roles.Contains(role) ||
            !roster.Accept(pc,Opening.Revision,role,report.Pad)) return false;
        var key=(role,report.Pad);
        if (reports.TryGetValue(key,out var first))
        {
            if (first!=report) agreement.Stop();
            return false;
        }
        if (resolved!=null || !agreement.Verified(Opening) || winners.ContainsKey(role) ||
            !Enum.IsDefined(report.Input) || (report.Input==DefenseInput.Expired ? report.LocalMs<end :
            report.LocalMs<start || report.LocalMs>=end)) return false;
        reports.Add(key,report);
        bool success=report.Input is not (DefenseInput.Failed or DefenseInput.Expired);
        if (success || roster.Controllers(role).All(p=>reports.ContainsKey((role,p))))
            winners.Add(role,report);
        if (winners.Count==roles.Length)
        {
            string row(ControlRole r)
            {
                var answer=winners[r];
                return $"{r}:{answer.Pad}:{answer.LocalMs}:{answer.Input}";
            }
            resolved=agreement.Offer(Opening.Load,$"defended/{Opening.Serial}/"+string.Join('/',roles.Select(row)));
        }
        return true;
    }

    // Consume the result once. Jump follow-ups and damage share this gate.
    // The native combat rule still decides whether a counter was earned.
    public BeatResponse[]? Commit(int sender)
    {
        if (sender!=0 || !Settled) return null;
        spent=true;
        return roles.Select(role=>winners[role]).ToArray();
    }

    internal bool ClaimCounter(RoomAgreement owner)
    {
        if (counterClaimed || !spent || owner!=agreement || resolved is not {} key || !owner.Verified(key))
            return false;
        counterClaimed=true;
        return true;
    }
}
