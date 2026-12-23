namespace NativeCoop;

// Bind both local cues before replay. Luster has one living defender per
// beat. Cruler's one jump resolves the entire declared Party at once.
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

    internal static bool Cruler(State.BattleAction? action) =>
        action is { Phase:"act", Skill:"Seq.SEQ_Cruler_JumpAOE" } &&
        action.Owner.StartsWith("BP_EnemyBattle_Cruler_C.",StringComparison.Ordinal);

    static bool Party(State s) =>
        s is { Paused:false, Script:null, Battle:{ Cue:'g', Seat:>0, Opening.Phase:'a' } } &&
        Cruler(s.Action);

    public static bool Eligible(State state) => Party(state) ||
        state is { Paused:false, Script:null, Action:{ Phase:"act", Effect:0 } action,
            Battle:{ Cue:'s', Seat:>0, Opening.Phase:'a' } b } &&
        action.Owner.StartsWith("BP_EnemyBattle_Luster_C.",StringComparison.Ordinal) &&
        Beats(action.Skill)>0 && b.Single==b.Acquired && b.Single==b.Targets &&
        int.TryParse(b.Single,out int index) && index>=1 && index<=b.Kinds.Length &&
        b.Kinds[index-1]=='p' && b.Life[index-1]=='a';

    // Never infer a jump from an ordinary dodge. The bridge marks j only
    // after the native jump window and that hero's successful contact.
    static string? Group(State local, State remote, PadLayout layout)
    {
        if (!Party(local) || !Party(remote) || local.LoadNumber==0 || local.Round<=0 ||
            local.Context!=remote.Context || local.Action!.Owner!=remote.Action!.Owner ||
            remote.Action.Effect!=2) return null;
        var a=local.Battle!;
        var b=remote.Battle!;
        if (a.Host==b.Host || a.Seat!=b.Seat || a.Seat>layout.Total || !a.SameBattle(b) ||
            !a.SameOpening(b) || !a.SameTargets(b) || !a.SameLife(b) || a.Defense!=b.Defense ||
            !HitReceipt.Aligned(a.Hit,b.Hit) || a.Targets!=a.Acquired) return null;
        var slots=a.Targets.Split(',');
        if (slots.Length is <2 or >3 || slots.Distinct().Count()!=slots.Length ||
            a.Single!="-" && !slots.Contains(a.Single) ||
            slots.Any(x=>!int.TryParse(x,out int i) || a.Life[i-1]!='a')) return null;
        char code=b.Reactions[0];
        if (code is not ('j' or 'h') || b.Reactions!=string.Join(',',slots.Select(i=>code+i))) return null;
        if (local.Action.Effect==2 && a.Reactions==b.Reactions && a.Damage==b.Damage)
            code='a';
        else if ((a.Seat<=layout.Host)==a.Host || a.Reactions!="-" || local.Action.Effect is not (0 or 1) ||
            (code=='j' ? a.Damage!=b.Damage : b.Damage.Length<=a.Damage.Length ||
                !b.Damage.StartsWith(a.Damage,StringComparison.Ordinal))) return null;
        return $"B{a.Opening!.Start}.{a.Opening.Peer}.{a.Targets}.{a.Seat}.1.{code} W0.0.0 ";
    }

    public static string? Signal(State local,State remote,PadLayout layout)
    {
        if (Party(local) || Party(remote)) return Group(local,remote,layout);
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
