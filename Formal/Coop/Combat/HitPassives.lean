import Coop.Combat.Modifiers

/-! Ordered listeners of ProcessDealtRawDamages and ProcessReceivedRawDamages.
Keep native type-2 factors distinct from type-3 bonuses. Both are emitted as
evidence. The host has already incorporated them into the final HP debit. -/
namespace Coop.Combat

inductive DamageSide | dealt | received deriving Repr, DecidableEq

def HitRule.listens (side : DamageSide) : HitRule → Bool
  | .opening | .parade => true
  | .frozenWard | .defensiveMode | .parryBonus | .pain | .randomDefense | .weakening => side == .received
  | .cheater | .initiative => false
  | _ => side == .dealt

inductive RawChange
  | factor (numerator denominator : Nat)
  | bonus (percent : Nat)
  | spendAP (count : Nat)
  | gainAP (count : Nat)
  | gauge (hundredths : Nat)
  | strip (own : Bool) (count : Nat)
  | spendBurn (count : Nat)
  | burn (duration : Nat)
  | heal (percent : Nat)
  | preserveMark
  | breakTarget
  | play
  deriving Repr, DecidableEq

/-- Counter updates depend on the game frame, including the unusual order
of Frenzy Attack, which reads its old count before incrementing. -/
def FrameSeries.advance (s : FrameSeries) (frame : Nat) : Except Err FrameSeries := do
  if s.last.any (· > frame) then throw .stale
  if s.last == some frame then return s
  return ⟨some (s.first.getD frame),some frame,s.count+1⟩

theorem no_frame_recount (s : FrameSeries) (frame : Nat) (same : s.last = some frame) :
    s.advance frame = .ok s := by simp [FrameSeries.advance,same,pure,Except.pure,bind,Except.bind]

def frameChange (s : FrameSeries) (frame : Nat) (base : Bool) :
    Except Err (FrameSeries × List RawChange) := do
  let t ← s.advance frame
  if t.first == some frame then return (t,[])
  -- Kismet MultiplyMultiply_FloatFloat is Power, unlike Multiply_DoubleDouble.
  -- Keep the nominal factor exact. The final floating-point debit stays native.
  let exponent := t.count-1
  let factor := if base then RawChange.factor (100*(s.count+1)) 100
                else .factor (11^exponent) (10^exponent)
  return (t,[factor])

theorem third_skill_frame :
    frameChange ⟨some 1,some 2,2⟩ 3 false =
      .ok (⟨some 1,some 3,3⟩,[.factor 121 100]) := by rfl

/-- The first frame never earns the second-hit bonus even for several targets. -/
theorem first_frame_neutral (n : Nat) (base) :
    frameChange {} n base = .ok (⟨some n,some n,1⟩,[]) := by
  simp [frameChange,FrameSeries.advance,bind,Except.bind,pure,Except.pure]

def consumeStacks (count : Nat) : List RawChange :=
  if count == 0 then [] else
    let n := min 100 count
    [.factor (100+10*n) 100,.spendBurn n]

theorem burn_multiplier_before_consumption (count : Nat) (positive : count ≠ 0) :
    ∃ n, n ≤ count ∧ n ≤ 100 ∧ consumeStacks count = [.factor (100+10*n) 100,.spendBurn n] := by
  exact ⟨min 100 count,Nat.min_le_right _ _,Nat.min_le_left _ _,by simp [consumeStacks,positive]⟩

def nextShot (n selected : Nat) : List RawChange :=
  [.factor selected 100] ++ (if n == 10 then [.gainAP 2] else [])

theorem tenth_shot_credit (selected) :
    nextShot 10 selected = [.factor selected 100,.gainAP 2] := by rfl
theorem after_ten {n : Nat} (selected) (late : 10 < n) :
    nextShot n selected = [.factor selected 100] := by simp [nextShot,Nat.ne_of_gt late]

def defensivePayment (shields ap : Nat) (changed : Option Bool) : Except Err (List RawChange) := do
  if shields > 0 || ap == 0 then
    if changed == some true then throw .stale
    return []
  let some paid := changed | throw .missingBranch
  return if paid then [.spendAP 1,.factor 70 100] else []

theorem no_unpaid_reduction (shields ap : Nat) :
    defensivePayment shields ap (some false) = .ok [] := by
  by_cases free : (shields > 0 || ap == 0) = true <;>
    simp [defensivePayment,free,pure,Except.pure,bind,Except.bind]

private def require {α : Type} : Option α → Except Err α
  | some x => .ok x
  | none => .error .missingBranch

/-- u is always the wearer, v the other fighter. Explicit reason codes
are those in the selected Blueprint path, not the skill's display type. -/
def rawChanges (rule : HitRule) (side : DamageSide) (u v : Fighter) (h : Hit) :
    Except Err (RawHistory × List RawChange) := do
  if !rule.listens side then throw .stale
  let history := u.raw
  let unchanged := fun (xs : List RawChange) => (history,xs)
  match rule with
  | .initiative | .cheater => throw .stale
  | .steal => return unchanged []
  | .gradientCounter =>
    let reason ← require h.reason
    return unchanged (if [10,5,9,11,8].contains reason then [.gauge 5] else [])
  | .frozenWard => return unchanged (if u.has .frozen then [.factor 0 100] else [])
  | .cleaBuff => return unchanged [.bonus (25*u.stacks .clea)]
  | .healerBuff => return unchanged [.factor 150 100]
  | .opening =>
    if side == .dealt then
      return ({history with openedOut := true},if history.openedOut then [] else [.factor 150 100])
    return ({history with openedIn := true},if history.openedIn then [] else [.factor 150 100])
  | .alternating =>
    let crit ← require h.criticalHit
    return ({history with nextNonCrit := crit},if history.nextNonCrit && !crit then [.bonus 100] else [])
  | .firstExposed =>
    if history.exposed || v.shields > 0 then return unchanged []
    return ({history with exposed := true},[.bonus 50])
  | .fullEnergy =>
    return unchanged (if u.ap > 0 then [.spendAP 1,.bonus 20] else [])
  | .defensiveMode => return unchanged (← defensivePayment u.shields u.ap h.defensePaid)
  | .excessAP =>
    return unchanged (if history.consumedAP > 0 then [.factor (100+50*history.consumedAP) 100] else [])
  | .sacrifice =>
    if (← require h.reason) != 4 || u.shields == 0 then return unchanged []
    return unchanged [.strip true u.shields,.bonus (100*u.shields)]
  | .stripMark =>
    return unchanged (if v.shields > 0 && v.has .mark then [.strip false v.shields] else [])
  | .burnMark =>
    let reason ← require h.reason
    if reason == 2 || v.shields > 0 || !v.has .mark then return unchanged []
    return unchanged [.burn (if ← require h.burningMarkAccepted then 3 else 0)]
  | .consume =>
    return unchanged (if (← require h.reason) == 4 then consumeStacks (v.stacks .burning) else [])
  | .shieldAffinity => return unchanged (if u.shields > 0 then [.bonus 30] else [])
  | .weakening => return unchanged (if v.has .mark then [.factor 70 100] else [])
  | .parade =>
    if side == .received then return ({history with parries := 0},[])
    return unchanged (if history.parries > 0 then [.bonus (5*history.parries)] else [])
  | .parryBonus => return unchanged [.factor 200 100]
  | .pain => return unchanged (if (← require h.reason) == 1 then [.gainAP 1] else [])
  | .roulette =>
    let low ← require h.roulette
    return unchanged [.factor (if low then 50 else 200) 100]
  | .randomDefense =>
    let (n,reciprocal) ← require h.randomDefense
    if n < 50 || n > 100 then throw .stale
    return unchanged [if reciprocal then .factor 100 n else .factor n 100]
  | .gradientPlus =>
    let reason ← require h.reason
    return unchanged (if (history.gradient && reason == 1) || reason == 8 then [.factor 150 100] else [])
  | .doubleGradient =>
    return unchanged (if history.gradient then [.factor 200 100] else [])
  | .faster => return unchanged [.factor 50 100]
  | .stunReplay =>
    let reason ← require h.reason
    if !v.has .stunned || (reason != 1 && reason != 4) then return unchanged []
    return unchanged (if ← require h.forceReplay then [.play] else [])
  | .lightCrit =>
    let light := (← require h.baseElement) == 7
    if !light || !(← require h.criticalHit) then return unchanged []
    return unchanged [.burn (← require h.lightCritTurns)]
  | .lightFire =>
    let roll ← require h.lightRoll
    if (← require h.baseElement) != 7 || !roll then return unchanged []
    return unchanged [.burn (← require h.lightFireTurns)]
  | .lightHeal =>
    let light := (← require h.baseElement) == 7
    return unchanged (if light && (← require h.reason) == 1 then [.heal 3] else [])
  | .sniper =>
    if (← require h.reason) != 3 || !history.sniper then return unchanged []
    let broke ← require h.sniperBreak
    return ({history with sniper := false},[.bonus 200] ++ if broke then [.breakTarget] else [])
  | .triggerHappy =>
    if (← require h.reason) != 3 then return unchanged []
    let n := history.shots+1
    let selected ← require h.shotFactor
    if selected != 100 && selected != 300 then throw .stale
    return ({history with shots := n},nextShot n selected)
  | .versatile =>
    let reason ← require h.reason
    return ({history with versatile := history.versatile || reason == 3},
      if reason == 4 && history.versatile then [.bonus 50] else [])
  | .successive =>
    if ![1,4].contains (← require h.reason) then return unchanged []
    let (t,xs) ← frameChange history.mixedSeries (← require h.frame) false
    return ({history with mixedSeries := t},xs)
  | .frenzyBase =>
    if (← require h.reason) != 4 then return unchanged []
    let (t,xs) ← frameChange history.baseSeries (← require h.frame) true
    return ({history with baseSeries := t},xs)
  | .keepMark | .frenzy =>
    if (← require h.reason) != 1 then return unchanged []
    let (t,xs) ← frameChange history.skillSeries (← require h.frame) false
    if rule == .keepMark then
      -- Distinct listeners must not count the same frame twice.
      if !xs.isEmpty && (h.removedMark == some true ||
          h.markCheck == some (.broadcast true false)) then throw .stale
      return ({history with skillSeries := t},if xs.isEmpty then [] else [.preserveMark])
    return ({history with skillSeries := t},xs)

def parryCredit (book : Book) (u : Fighter) (base : Nat) : Except Err Nat := do
  let rules := hitRules book u
  if rules.contains .pain && rules.contains .parryBonus then throw .missingBranch
  return if rules.contains .pain then 0 else if rules.contains .parryBonus then base+1 else base

end Coop.Combat
