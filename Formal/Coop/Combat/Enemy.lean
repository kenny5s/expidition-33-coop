import Coop.Combat.Timeline

/-! One host-ordered enemy action. Each defense requires an authenticated
answer and a matching native interpretation. A successful button press is
not evidence that the particular attack was parryable. -/
namespace Coop.Combat
open Prompts

inductive Reaction
  | parry (ap : Nat)
  | gradient | jump
  | dodge (perfect : Bool)
  | connect (hit : Hit)
  deriving Repr, DecidableEq

/-- Local elapsed time from the opening edge, in the same integer ticks as
the unmodified span. Never substitute packet arrival or the round trip. -/
structure WindowSample where
  base : Nat
  elapsed : Nat
  deriving Repr, DecidableEq

structure Verdict where
  target : Actor
  input : Input
  reaction : Reaction
  baseGain : Option Nat := none
  timing : Option WindowSample := none
  baseParryAP : Option Nat := none
  deriving Repr, DecidableEq

/-- Validate successes against equipment before replaying any batch effects.
A failure is still possible within a window, e.g. against a special move. -/
def validateDefense (book : Book) (u : Fighter) (v : Verdict) (policy : Option Stacking) :
    Except Err Unit := do
  let kind := match v.reaction with
    | .parry _ => some DefenseKind.parry
    | .dodge _ => some DefenseKind.dodge
    | _ => none
  let some kind := kind | do
    if v.timing.isSome then throw .stale
    return ()
  let axis := if kind == .parry then Axis.parryWindow else Axis.dodgeWindow
  let changed := !(← adjustments book axis u u {mode := .other}).isEmpty
  if changed && v.timing.isNone then throw .missingBranch
  let sample := v.timing.getD ⟨1,0⟩
  let span ← defenseWindow book u kind sample.base policy
  if !inWindow span sample.elapsed then throw .unmatchedPrompt

/-- Final host hit can also mean a failed defense against a special attack. -/
def interpret (enemy : Actor) (v : Verdict) : Except Err (List Event) :=
  let notify := Event.signal v.target enemy
  match v.reaction, v.input with
  | .connect h, _ => .ok [.hit ⟨enemy,v.target,h⟩]
  | .parry ap, .parry => .ok [.effect v.target v.target .ap ap,notify .parry]
  | .dodge perfect, .dodge => .ok ([notify .dodge] ++ if perfect then [notify .perfectDodge] else [])
  | .jump, .jump => .ok [notify .jump]
  | .gradient, .gradient => .ok [notify .gradient]
  | _,_ => .error .unmatchedPrompt

inductive Phase | awaiting | deciding | stopped | finished deriving DecidableEq, Repr

structure Attack where
  arena : Arena
  caster : Actor
  encounter : Nat
  sequence : Nat
  possible : List Actor
  atStart : List Actor
  phase : Phase := .awaiting
  beat : Nat := 0
  history : List (List Verdict) := []
  deriving Repr

def start (a : Arena) (caster enc seq : Nat) (possible : List Actor) : Except Err Attack := do
  if a.pendingAureole || !a.pendingGradient.isEmpty then throw .pending
  let v ← a.get caster
  if !a.valid || !v.alive || v.team != .enemy || v.activeSkill then throw .invalidLife
  if possible.isEmpty || !possible.Nodup then throw .invalidTarget
  for id in possible do
    let u ← a.get id
    if u.team != .expedition then throw .invalidTarget
  return {arena := a.put caster {v with activeSkill := true}, caster, encounter := enc,
          sequence := seq, possible, atStart := a.members .expedition}

def defend (book : Book) (s : Room.State) (log : Log) (t : Attack) (cue : Cue)
    (answers : List Verdict) (fuel : Nat) : Except Err (Log × Attack) := do
  if t.phase != .awaiting || !t.arena.revivals.isEmpty || t.arena.pendingRevives != 0 ||
      t.arena.pendingAureole || !t.arena.pendingGradient.isEmpty then throw .wrongPhase
  let w := cue.expected
  let .defense potential affected := w.prompt | throw .unmatchedPrompt
  if w.encounter != t.encounter || w.sequence != t.sequence || w.beat != t.beat ||
      potential != t.possible || affected != answers.map Verdict.target || !affected.Nodup then
    throw .stale
  let some next := receive s log cue | throw .pending
  let shared := roles s w.prompt == [.party]
  let mut events := []
  for v in answers do
    let u ← t.arena.get v.target
    if !u.alive || u.team != .expedition then throw .invalidTarget
    let role := if shared then Room.Role.party else .hero v.target
    if result s (cue.batch.answers s) role != some v.input then throw .unmatchedPrompt
    if let .parry ap := v.reaction then
      if (hitRules book u).any (fun r => r == .parryBonus || r == .pain) && v.baseParryAP.isNone then
        throw .missingBranch
      if let some base := v.baseParryAP then
        if (← parryCredit book u base) != ap then throw .stale
    else if v.baseParryAP.isSome then throw .stale
    validateDefense book u v t.arena.stacking
    let child ← interpret t.caster v
    events := events ++ child
    let kind := match v.reaction with
      | .parry _ => some GainKind.parry | .dodge _ => some GainKind.dodge | _ => none
    if let some g := kind.filter (fun _ => u.style.meter.isSome) then
      let some n := v.baseGain | throw .missingBranch
      events := events ++ [.gain v.target t.caster ⟨g,n⟩ none]
    else if v.baseGain.isSome then throw .stale
  let a ← resolve book fuel t.arena events
  return (next,{t with arena := a, phase := .deciding, beat := t.beat+1,
                       history := answers :: t.history})

/-- Between beats the caller must supply a branch decision. No default
continuation when the script, target list or next marker is unresolved. -/
def advance (t : Attack) (b : Branch) : Except Err Attack :=
  if t.phase != .deciding then .error .wrongPhase
  else match b with
    | .needHost => .error .missingBranch
    | .interrupt => .ok {t with phase := .stopped}
    | .proceed => .ok {t with phase := .awaiting}

def finishAttack (book : Book) (t : Attack) (fuel : Nat) : Except Err Attack := do
  if t.phase != .deciding && t.phase != .stopped then throw .wrongPhase
  let a ← resolve book fuel t.arena [.finishSkill t.caster, .endTurn t.caster]
  return {t with phase := .finished, arena := a}

/-- One conservative counter policy. The host must explicitly confirm
eligibility, and the turn-start party must have a clean parry history. -/
def allParried (t : Attack) (hero : Actor) : Bool :=
  let attempts := t.history.flatten.filter (·.target == hero)
  !attempts.isEmpty && attempts.all fun v =>
    match v.reaction with | .parry _ => true | _ => false

def counter (t : Attack) (hostEligible : Bool) : Bool :=
  hostEligible && t.phase == .deciding && t.arena.pendingRevives == 0 &&
  (!t.arena.pendingAureole && t.arena.revivals.isEmpty && t.arena.pendingMarks.isEmpty && t.arena.pendingGradient.isEmpty) &&
  t.arena.roster[t.caster]?.any Fighter.alive &&
  !t.atStart.isEmpty && t.atStart.all (fun i =>
    t.arena.roster[i]?.any Fighter.alive && allParried t i)

theorem no_counter_before_revival (t : Attack) (eligible : Bool)
    (pending : t.arena.revivals.isEmpty = false) : counter t eligible = false := by
  simp [counter,pending]

theorem no_counter_before_gradient (t : Attack) (eligible : Bool)
    (pending : t.arena.pendingGradient.isEmpty = false) : counter t eligible = false := by
  simp [counter,pending]

theorem no_counter_before_mark (t : Attack) (eligible : Bool)
    (pending : t.arena.pendingMarks.isEmpty = false) : counter t eligible = false := by
  simp [counter,pending]

theorem no_counter_waiting_for_aureole (t : Attack) (eligible : Bool)
    (pending : t.arena.pendingAureole = true) : counter t eligible = false := by
  simp [counter,pending]

theorem interrupt_stops (t : Attack) (h : t.phase = .deciding) :
    advance t .interrupt = .ok {t with phase := .stopped} ∧
    advance t .needHost = .error .missingBranch := by simp [advance,h]

theorem stopped_no_hit (book s log t cue vs fuel) (h : t.phase = Phase.stopped) :
    defend book s log t cue vs fuel = .error .wrongPhase := by
  simp [defend,h,bind,Except.bind]

theorem counter_requires_party {t ready} (h : counter t ready = true) :
    ready = true ∧ t.phase = .deciding ∧ t.arena.pendingRevives = 0 ∧
    ∀ hero ∈ t.atStart, allParried t hero = true := by
  simp [counter] at h
  exact ⟨h.1.1.1.1.1.1,h.1.1.1.1.1.2,h.1.1.1.1.2,fun i mem => (h.2 i mem).2⟩

end Coop.Combat
