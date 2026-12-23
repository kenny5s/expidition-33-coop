namespace NativeCoop;

internal enum AttackGrade : byte { Failed, Success, Perfect, Expired }
internal readonly record struct AttackResponse(RoomDecision Opening,ControllerId Pad,int LocalMs,AttackGrade Grade);

// One owner game judges the prompt. Neither the host nor another observer
// can turn silence into expiry. An explicit end-of-window event is required.
internal sealed class AttackPrompt
{
    readonly CharacterGrants roster;
    readonly RoomAgreement gate;
    readonly int start,end;
    readonly Dictionary<ControllerId,AttackResponse> reports=[];
    AttackResponse? accepted;
    public RoomDecision Opening { get; }
    public ControlRole Actor { get; }
    public string Skill { get; }
    public RoomDecision? Outcome { get; private set; }
    public bool Completed { get; private set; }

    internal AttackPrompt(CharacterGrants roster,RoomAgreement gate,int load,int encounter,int action,
        int ordinal,ControlRole actor,string skill,byte track,int opens,int closes)
    {
        if (!roster.Party.Contains(actor) || roster.Controllers(actor).Length==0 ||
            !State.Name(skill) || skill is "-" or "None" || encounter<=0 || action<=0 ||
            ordinal is <1 or >128 || opens<0 || closes<=opens)
            throw new InvalidDataException("Invalid attack prompt");
        this.roster=roster;
        this.gate=gate;
        (Actor,Skill,start,end)=(actor,skill,opens,closes);
        Opening=gate.Offer(load,$"attack/{encounter}/{action}/{ordinal}/{actor}/{skill}/{track}/{opens}/{closes}");
    }

    internal static bool Timely(AttackGrade grade,int time,int opens,int closes) =>
        Enum.IsDefined(grade) && opens>=0 && opens<closes &&
        (grade==AttackGrade.Expired ? time>=closes : time>=opens && time<closes);

    public bool Submit(int pc,AttackResponse answer)
    {
        if (Completed || answer.Opening!=Opening || gate.Failed ||
            !roster.Accept(pc,Opening.Revision,Actor,answer.Pad)) return false;
        if (reports.TryGetValue(answer.Pad,out var prior))
        {
            if (answer!=prior) gate.Stop();
            return false;
        }
        if (!gate.Verified(Opening) || !Timely(answer.Grade,answer.LocalMs,start,end)) return false;
        reports.Add(answer.Pad,answer);
        if (answer.Grade==AttackGrade.Expired && roster.Controllers(Actor).Any(p=>!reports.ContainsKey(p)))
            return true;
        accepted=answer;
        Outcome=gate.Offer(Opening.Load,$"graded/{Opening.Serial}/{answer.Pad}/{answer.LocalMs}/{answer.Grade}");
        return true;
    }

    // Gameplay effects are downstream of verification on every stream.
    public AttackResponse? Commit(int sender)
    {
        if (sender!=0 || Completed || Outcome is not {} id || !gate.Verified(id)) return null;
        Completed=true;
        return accepted;
    }
}
