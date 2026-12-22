namespace NativeCoop;

// Each reviewed Luster beat is for one living hero. Other moves keep
// ordinary pad routing. Both local game copies bind their own cue first.
internal static class DefensePlayback
{
    static int Beats(string skill) => skill switch
    {
        "Seq.SEQ_EnemyAttack5_CloseSide_Luster_1" or
        "Seq.SEQ_EnemyAttack5_CloseSide_Luster_2" or
        "Seq.SEQ_EnemyAttack5_CloseSide_Luster_3" => 1,
        "Seq.SEQ_LusterMeleeCombo_Simple" => 2,
        "Seq.SEQ_LusterMeleeCombo" => 3,
        _ => 0
    };

    public static bool Eligible(State state) =>
        state is { Paused:false, Script:null, Action:{ Phase:"act", Effect:0 } action,
            Battle:{ Cue:'s', Seat:>0, Opening.Phase:'a' } b } &&
        action.Owner.StartsWith("BP_EnemyBattle_Luster_C.",StringComparison.Ordinal) &&
        Beats(action.Skill)>0 && b.Single==b.Acquired && b.Single==b.Targets &&
        int.TryParse(b.Single,out int index) && index>=1 && index<=b.Kinds.Length &&
        b.Kinds[index-1]=='p' && b.Life[index-1]=='a';

    public static string? Signal(State local,State remote,PadLayout layout)
    {
        if (!Eligible(local) || !Eligible(remote) || local.Context!=remote.Context ||
            local.Action!=remote.Action) return null;
        var a=local.Battle!;
        var b=remote.Battle!;
        if (a.Host==b.Host || a.Seat!=b.Seat || a.Seat>layout.Total || !a.SameBattle(b) ||
            !a.SameOpening(b) || !a.SameTargets(b) || !a.SameLife(b)) return null;
        var opening=a.Opening!;
        bool owner=(a.Seat<=layout.Host)==a.Host;
        string[] prior=a.Reactions=="-" ? [] : a.Reactions.Split(',');
        string[] observed=b.Reactions=="-" ? [] : b.Reactions.Split(',');
        int beat=observed.Length;
        if (beat==0 || beat>Beats(local.Action!.Skill) || observed.Any(x=>x.Length<2 || x[1..]!=b.Single))
            return null;
        char outcome=observed[^1][0];
        if (outcome is 'p' or 'd')
        {
            if (!HitReceipt.Aligned(a.Hit,b.Hit) || a.Damage!=b.Damage) return null;
            // Both sides must observe the same native reaction before resuming.
            if (a.Reactions==b.Reactions) return Order('a');
        }
        else if (outcome=='h')
        {
            // Let the other game reach the contact. Its own native receipt
            // still has to go through the ordinary host commit protocol.
            if (b.Hit is not {Phase:'p'} h || h.Serial!=(a.Hit?.Serial??0)+1 ||
                a.Hit?.Waiting==true || b.Damage.Length!=a.Damage.Length+3 ||
                !b.Damage.StartsWith(a.Damage,StringComparison.Ordinal) ||
                h.Evidence.Split(',') is not [_,_,var target,..] || target!=a.Single) return null;
        }
        else return null;
        if (owner || prior.Length+1!=beat || !prior.SequenceEqual(observed.Take(beat-1))) return null;
        return Order(outcome);

        string Order(char code) =>
            $"B{opening.Start}.{opening.Peer}.{a.Single}.{a.Seat}.{beat}.{code} W0.0.0 ";
    }
}
