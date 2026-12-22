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

/-- Common precondition for an enemy beat and its counter. In particular,
an active caster with deferred death cannot take another beat by default.
This guard does not infer that the game cancels every such move. -/
def Attack.ready (t : Attack) : Bool :=
  outcome t.arena == .fighting && t.arena.delayed.isEmpty &&
    t.arena.roster[t.caster]?.any (fun u => u.alive && u.activeSkill && u.team == .enemy)

def start (a : Arena) (caster enc seq : Nat) (possible : List Actor) : Except Err Attack := do
  if outcome a != .fighting || !a.delayed.isEmpty then throw .pending
  let v ← a.get caster
  if !a.valid || !v.alive || v.team != .enemy || v.activeSkill then throw .invalidLife
  if possible.isEmpty || !possible.Nodup then throw .invalidTarget
  for id in possible do
    let u ← a.get id
    if u.team != .expedition then throw .invalidTarget
  return {arena := a.put caster {v with activeSkill := true}, caster, encounter := enc,
          sequence := seq, possible, atStart := a.members .expedition}

def defenseWindowLog (s : Room.State) (log : Log) (t : Attack) (cue : Cue)
    (answers : List Verdict) : Except Err Log :=
  if t.phase != .awaiting || !t.ready then .error .wrongPhase else
  let w := cue.expected
  match w.prompt with
  | .defense potential affected =>
    if w.encounter != t.encounter || w.sequence != t.sequence || w.beat != t.beat ||
        potential != t.possible || affected != answers.map Verdict.target || !affected.Nodup then
      .error .stale
    else match receive s log cue with
      | some next => .ok next
      | none => .error .pending
  | _ => .error .unmatchedPrompt

theorem defense_received {s log t cue answers next}
    (ok : defenseWindowLog s log t cue answers = .ok next) :
    receive s log cue = some next := by
  cases w : cue.expected.prompt <;> cases h : receive s log cue <;>
    simp only [defenseWindowLog,w,h] at ok <;> split at ok <;> try contradiction
  all_goals split at ok <;> try contradiction
  cases ok
  rfl

private def defenseEvents (book : Book) (s : Room.State) (t : Attack) (cue : Cue)
    (answers : List Verdict) : Except Err (List Event) := do
  let shared := roles s cue.expected.prompt == [.party]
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
  return events

/-- Compile the authenticated window once. Both ordinary defense and the
single-hit replay use these same ownership, timing and targeting checks. -/
def defenseProgram (book : Book) (s : Room.State) (log : Log) (t : Attack) (cue : Cue)
    (answers : List Verdict) : Except Err (Log × List Event) := do
  let next ← defenseWindowLog s log t cue answers
  return (next, ← defenseEvents book s t cue answers)

theorem program_received {book s log t cue answers next events}
    (ok : defenseProgram book s log t cue answers = .ok (next,events)) :
    receive s log cue = some next := by
  cases h : defenseWindowLog s log t cue answers <;>
    cases g : defenseEvents book s t cue answers <;>
    simp [defenseProgram,h,g,bind,Except.bind,pure,Except.pure] at ok
  exact ok.1 ▸ defense_received h

def defend (book : Book) (s : Room.State) (log : Log) (t : Attack) (cue : Cue)
    (answers : List Verdict) (fuel : Nat) : Except Err (Log × Attack) := do
  let (next,events) ← defenseProgram book s log t cue answers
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
    | .proceed => if t.ready then .ok {t with phase := .awaiting} else .error .pending

theorem proceed_requires_live_caster {t next} (ok : advance t .proceed = .ok next) :
    outcome t.arena = .fighting ∧ t.arena.delayed = [] ∧
    ∃ u, t.arena.roster[t.caster]? = some u ∧ u.alive = true ∧ u.activeSkill = true ∧
      u.team = .enemy := by
  simp only [advance] at ok
  split at ok <;> try contradiction
  split at ok <;> try contradiction
  have ready : t.ready = true := by assumption
  cases h : t.arena.roster[t.caster]? <;> simp [Attack.ready,h] at ready ⊢
  exact ⟨ready.1.1,ready.1.2,ready.2.1.1,ready.2.1.2,ready.2.2⟩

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
  t.ready &&
  !t.atStart.isEmpty && t.atStart.all (fun i =>
    t.arena.roster[i]?.any Fighter.alive && allParried t i)

theorem no_counter_while_waiting (t : Attack) (eligible : Bool)
    (pending : outcome t.arena = .wait) : counter t eligible = false := by
  simp [counter,Attack.ready,pending]

theorem no_counter_before_revival (t : Attack) (eligible : Bool)
    (pending : t.arena.revivals.isEmpty = false) : counter t eligible = false := by
  exact no_counter_while_waiting t eligible (revival_queue_blocks _ pending)

theorem no_counter_before_gradient (t : Attack) (eligible : Bool)
    (pending : t.arena.pendingGradient.isEmpty = false) : counter t eligible = false := by
  exact no_counter_while_waiting t eligible (gradient_dependency_blocks _ pending)

theorem no_counter_before_mark (t : Attack) (eligible : Bool)
    (pending : t.arena.pendingMarks.isEmpty = false) : counter t eligible = false := by
  exact no_counter_while_waiting t eligible (delayed_mark_blocks _ pending)

theorem no_counter_waiting_for_aureole (t : Attack) (eligible : Bool)
    (pending : t.arena.pendingAureole = true) : counter t eligible = false := by
  exact no_counter_while_waiting t eligible (aureole_blocks _ pending)

theorem interrupt_stops (t : Attack) (h : t.phase = .deciding) :
    advance t .interrupt = .ok {t with phase := .stopped} ∧
    advance t .needHost = .error .missingBranch := by simp [advance,h]

theorem stopped_no_hit (book s log t cue vs fuel) (h : t.phase = Phase.stopped) :
    defend book s log t cue vs fuel = .error .wrongPhase := by
  simp [defend,defenseProgram,defenseWindowLog,h,bind,Except.bind]

theorem counter_requires_party {t ready} (h : counter t ready = true) :
    ready = true ∧ t.phase = .deciding ∧ t.arena.pendingRevives = 0 ∧
    ∀ hero ∈ t.atStart, allParried t hero = true := by
  simp [counter] at h
  exact ⟨h.1.1.1.1.1,h.1.1.1.1.2,h.1.1.1.2,fun i mem => (h.2 i mem).2⟩

end Coop.Combat
