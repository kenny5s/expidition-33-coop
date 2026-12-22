import Coop.CombatChoice
import Coop.Relay

namespace Coop.Kismet
open CombatChoice

/-! A control-flow slice of two synchronous Blueprint call chains.
A call gets a fresh execution-flow stack. Returning discards the callee's
pending flow entries. No asynchronous, latent or nested delegate semantics
are assumed here. Unrelated branches may take either edge on every visit. -/

inductive Turn where
  | regular | heroes | enemies | forcedOnly | forcedThenChoose
  deriving DecidableEq, Repr

inductive Scene where
  | pick (allowed : Bool)
  | attack (grade : Grade)
  | effect (windowOpen : Bool)
  | turn (kind : Turn)
  | deferred (auto : Bool)
  | tick (due : Bool)
  deriving DecidableEq, Repr

inductive Event where
  | validate | request | targets | execute | confirmed
  | attempt | closeWindow | setSuccess | askPerfect | setPerfect
  | successFalse | perfectFalse | successTrue | perfectFromTest
  | remember | notify | interrupt
  | readTimeline | diagnostic | activate
  | checkAuto | randomHero | randomEnemy | autoAttack | checkForced | forceSkill | choose
  | readTeam | consumeQueue | clock | dispatch | removeKey | queueNext
  deriving DecidableEq, Repr

open Event

def expected : Scene → List Event
  | .pick false => [validate]
  | .pick true => [validate, request, targets, execute, confirmed]
  | .effect false => [activate]
  | .effect true => [diagnostic, activate]
  | .turn .regular => [checkAuto, checkForced, choose]
  | .turn .heroes => [checkAuto, readTeam, randomHero, targets, autoAttack]
  | .turn .enemies => [checkAuto, readTeam, randomEnemy, targets, autoAttack]
  | .deferred true => [checkAuto, readTeam, checkForced]
  | .deferred false => [checkAuto, checkForced]
  | .tick false => [clock]
  | .tick true => [clock, dispatch, removeKey, queueNext]
  | .turn .forcedOnly => [checkAuto, checkForced, consumeQueue, targets, forceSkill]
  | .turn .forcedThenChoose => [checkAuto, checkForced, consumeQueue, targets, forceSkill, choose]
  | .attack .expired => [readTimeline]
  | .attack .failedPress => [readTimeline, attempt, closeWindow, successFalse, perfectFalse,
                             remember, notify, interrupt]
  | .attack .success => [readTimeline, attempt, setSuccess, askPerfect, successTrue, perfectFromTest, remember, notify]
  | .attack .perfect => [readTimeline, attempt, setSuccess, askPerfect, setPerfect, successTrue, perfectFromTest,
                         remember, notify]

inductive Test where
  | either | rejected | input | fresh | successful | perfect | windowOpen
  | auto | otherThanTeamOne | otherThanTeamTwo | forced | allowChoice
  | due | present
  deriving DecidableEq, Repr

-- The selected follower timeline is fresh and uninterrupted. A failed
-- press closes the window before TryActivate. Expiry supplies no input.
def test (scene : Scene) : Test → Option Bool
  | .either => none
  | .rejected => some (scene == .pick false)
  | .input => some (scene != .attack .expired)
  | .fresh => some true
  | .successful => some (scene == .attack .success || scene == .attack .perfect)
  | .perfect => some (scene == .attack .perfect)
  | .windowOpen => some (scene == .effect true)
  | .auto => some (scene == .turn .heroes || scene == .turn .enemies || scene == .deferred true)
  | .otherThanTeamOne => some (scene != .turn .heroes)
  | .otherThanTeamTwo => some (scene != .turn .enemies)
  | .forced => some (scene == .turn .forcedOnly || scene == .turn .forcedThenChoose)
  | .allowChoice => some (scene != .turn .forcedOnly && scene != .deferred true && scene != .deferred false)
  | .due => some (scene == .tick true)
  | .present => some true

inductive Op where
  | jump (dst : Nat)
  | push (dst next : Nat)
  | pop
  | branch (cond : Test) (yes no : Nat)
  | popUnless (cond : Test) (next : Nat)
  | emit (event : Event) (next : Nat)
  | invoke (event : Event) (callee next : Nat)
  | ret
  deriving DecidableEq, Repr

structure Point where
  pc : Nat
  stack : List Nat
  caller : Option (Nat × List Nat)
  trace : List Event
  deriving DecidableEq, Repr

def start : Point := ⟨0, [], none, []⟩

def popped (s : Point) : Option Point :=
  match s.stack with
  | [] => none
  | i :: rest => some { s with pc := i, stack := rest }

def alternatives (t : Option Bool) (yes : Point) (no : Option Point) : Option (List Point) :=
  match t with
  | some true => some [yes]
  | some false => no.map (fun x => [x])
  | none => no.map (fun x => [yes,x])

-- none is an invalid execution, some [] is a normal top-level return.
def next (program : List Op) (scene : Scene) (s : Point) : Option (List Point) := do
  match ← program[s.pc]? with
  | .jump i => return [{ s with pc := i }]
  | .push i n => return [{ s with pc := n, stack := i :: s.stack }]
  | .pop => return [← popped s]
  | .branch t y n => alternatives (test scene t) { s with pc := y } (some { s with pc := n })
  | .popUnless t y => alternatives (test scene t) { s with pc := y } (popped s)
  | .emit e i => return [{ s with pc := i, trace := s.trace ++ [e] }]
  | .invoke e i n =>
    if s.caller.isSome then none
    else return [⟨i, [], some (n,s.stack), s.trace ++ [e]⟩]
  | .ret =>
    match s.caller with
    | none => return []
    | some (n,stack) => return [⟨n,stack,none,s.trace⟩]

def returns (program : List Op) (s : Point) : Bool :=
  decide (program[s.pc]? = some .ret ∧ s.caller = none)

-- The witness is untrusted. Check closure even at loop back-edges.
-- A native refusal before the first monitored effect may return early.
def early : Scene → Bool
  | .pick _ | .attack _ => true
  | _ => false

def valid (program : List Op) (scene : Scene) (s : Point) : Bool :=
  s.trace.isPrefixOf (expected scene) &&
  (!returns program s || (early scene && s.trace.isEmpty) || s.trace == expected scene)

def closed (program : List Op) (scene : Scene) (cover : List Point) : Bool :=
  cover.contains start && cover.all fun s =>
    valid program scene s && (next program scene s).any (fun xs => xs.all cover.contains)

inductive Reach (program : List Op) (scene : Scene) : Point → Prop where
  | init : Reach program scene start
  | step {a b xs} : Reach program scene a → next program scene a = some xs →
      b ∈ xs → Reach program scene b

theorem invariant {p : List Op} {c : Scene} {cover : List Point}
    (ok : closed p c cover = true) {s : Point} (run : Reach p c s) :
    s ∈ cover ∧ valid p c s = true ∧ (next p c s).isSome = true := by
  simp only [closed, Bool.and_eq_true, List.contains_iff_mem, List.all_eq_true] at ok
  have visited : s ∈ cover := by
    induction run with
    | init => exact ok.1
    | @step a b xs _ step mem ih =>
      have edges := (ok.2 a ih).2
      rw [step] at edges
      have all : xs.all cover.contains = true := edges
      exact List.contains_iff_mem.mp (List.all_eq_true.mp all b mem)
  have facts := ok.2 s visited
  refine ⟨visited,facts.1,?_⟩
  cases h : next p c s <;> simp_all

-- An independent concrete path must reach a complete return. Merely
-- proving that no execution can make progress would otherwise pass.
def follows (p : List Op) (c : Scene) (s : Point) : List Point → Bool
  | [] => returns p s && s.trace == expected c
  | x :: xs => (next p c s).any (fun ys => ys.contains x) && follows p c x xs

theorem witness {p : List Op} {c : Scene} {s : Point} {path : List Point}
    (fromStart : Reach p c s) (ok : follows p c s path = true) :
    ∃ t, Reach p c t ∧ returns p t = true ∧ t.trace = expected c := by
  induction path generalizing s with
  | nil =>
    simp [follows] at ok
    exact ⟨s,fromStart,ok⟩
  | cons x xs ih =>
    simp only [follows, Bool.and_eq_true] at ok
    cases h : next p c s with
    | none => simp [h] at ok
    | some ys =>
      have member : x ∈ ys := by simpa [h] using ok.1
      exact ih (.step fromStart h member) ok.2

def selection (side fresh same nativeValid : Bool) (a b : Transitions.Report)
    (serial first now stamp : Nat) : Scene :=
  .pick (nativeValid && fire side fresh same a b serial first now stamp)

theorem execute_requires_verification (side fresh same nativeValid : Bool)
    (a b : Transitions.Report) (serial first now stamp : Nat)
    (p : List Op) (cover : List Point) (s : Point)
    (ok : closed p (selection side fresh same nativeValid a b serial first now stamp) cover = true)
    (run : Reach p (selection side fresh same nativeValid a b serial first now stamp) s)
    (effect : execute ∈ s.trace ∨ request ∈ s.trace ∨ targets ∈ s.trace ∨ confirmed ∈ s.trace) :
    nativeValid = true ∧ same = true ∧ a.serial = serial ∧ Transitions.current first now stamp = true ∧
    fresh = true ∧ a.serial = b.serial ∧ a.key = b.key ∧
    ((side = true ∧ a.phase = .committed ∧ b.phase = .applied) ∨
     (side = false ∧ a.phase = .applied ∧ b.phase = .verified)) := by
  have h := (invariant ok run).2.1
  simp only [valid, Bool.and_eq_true, List.isPrefixOf_iff_prefix] at h
  have grant : (nativeValid && fire side fresh same a b serial first now stamp) = true := by
    cases denied : nativeValid && fire side fresh same a b serial first now stamp with
    | true => rfl
    | false =>
      have small := h.1.subset
      simp [selection, denied, expected] at small
      rcases effect with he|he|he|he <;> have contra := small he <;> simp at contra
  rw [Bool.and_eq_true] at grant
  exact ⟨grant.1, verified_only side fresh same a b serial first now stamp grant.2⟩

theorem no_follower_press (p : List Op) (cover : List Point) (s : Point)
    (ok : closed p (.attack .expired) cover = true)
    (run : Reach p (.attack .expired) s) :
    attempt ∉ s.trace ∧ notify ∉ s.trace ∧ interrupt ∉ s.trace := by
  have h := (invariant ok run).2.1
  simp only [valid, Bool.and_eq_true, List.isPrefixOf_iff_prefix] at h
  have sub := h.1.subset
  refine ⟨?_,?_,?_⟩ <;> intro mem <;> have contra := sub mem <;> simp [expected] at contra

-- This is a counterexample to relying on a live prompt as a veto. It
-- assumes AssertMessage returns normally and the character is valid.
theorem open_window_can_activate {p : List Op} {path : List Point}
    (ok : follows p (.effect true) start path = true) :
    ∃ t, Reach p (.effect true) t ∧ returns p t = true ∧ t.trace = [diagnostic, activate] :=
  witness .init ok

theorem bypasses_confirmation {p : List Op} {path : List Point} {kind : Turn}
    (forced : kind ≠ .regular) (ok : follows p (.turn kind) start path = true) :
    ∃ s, Reach p (.turn kind) s ∧ returns p s = true ∧ validate ∉ s.trace ∧
      (autoAttack ∈ s.trace ∨ forceSkill ∈ s.trace) := by
  obtain ⟨s, reach, done, events⟩ := witness .init ok
  refine ⟨s, reach, done, ?_⟩
  cases kind <;> simp_all [expected]

theorem returned_grade {p : List Op} {cover : List Point} {s : Point} {grade : Grade}
    (ok : closed p (.attack grade) cover = true) (run : Reach p (.attack grade) s)
    (done : returns p s = true) (seen : notify ∈ s.trace) :
    (setPerfect ∈ s.trace ↔ grade = .perfect) ∧
    (interrupt ∈ s.trace ↔ grade = .failedPress) ∧ s.trace.count notify = 1 := by
  have full := (invariant ok run).2.1
  have ne : s.trace ≠ [] := by intro h; simp [h] at seen
  simp [valid, done, ne, early] at full
  have path : s.trace = expected (.attack grade) := full.2
  cases grade <;> simp [path, expected] at seen ⊢ <;> decide

-- The first pass neutralizes Team, hides the queued skill only during
-- the empty check, then forces PreventPlayerChoice. The second pass can
-- expose the original branches only after verifying the same decision.
def deferred : Turn → Scene
  | .heroes | .enemies => .deferred true
  | _ => .deferred false

def guardedTurn (kind : Turn) (side fresh same : Bool) (a b : Transitions.Report)
    (serial first now stamp : Nat) : Scene :=
  if kind == .regular || fire side fresh same a b serial first now stamp then .turn kind
  else deferred kind

theorem forced_requires_verification (kind : Turn) (side fresh same : Bool)
    (a b : Transitions.Report) (serial first now stamp : Nat) (p : List Op) (cover : List Point) (s : Point)
    (ok : closed p (guardedTurn kind side fresh same a b serial first now stamp) cover = true)
    (run : Reach p (guardedTurn kind side fresh same a b serial first now stamp) s)
    (effect : randomHero ∈ s.trace ∨ randomEnemy ∈ s.trace ∨ targets ∈ s.trace ∨
      autoAttack ∈ s.trace ∨ consumeQueue ∈ s.trace ∨ forceSkill ∈ s.trace ∨ (kind ≠ .regular ∧ choose ∈ s.trace)) :
    same = true ∧ a.serial = serial ∧ Transitions.current first now stamp = true ∧ fresh = true ∧
    a.serial = b.serial ∧ a.key = b.key ∧
    ((side = true ∧ a.phase = .committed ∧ b.phase = .applied) ∨
     (side = false ∧ a.phase = .applied ∧ b.phase = .verified)) := by
  apply verified_only side fresh same a b serial first now stamp
  have h := (invariant ok run).2.1
  simp only [valid, Bool.and_eq_true, List.isPrefixOf_iff_prefix] at h
  have sub := h.1.subset
  cases denied : fire side fresh same a b serial first now stamp with
  | true => rfl
  | false =>
    rcases effect with he|he|he|he|he|he|⟨hk,he⟩ <;> have contra := sub he <;>
      cases kind <;> simp [guardedTurn, denied, deferred, expected] at contra <;> contradiction

def forcedRank (word count : Nat) : Nat := 1 + word % count

theorem rank_in_pool (word count : Nat) (populated : 0 < count) :
    1 ≤ forcedRank word count ∧ forcedRank word count ≤ count := by
  have h := Nat.mod_lt word populated
  unfold forcedRank
  omega

-- The two native draws may choose different indices in local arrays.
theorem constant_pool (target length i j : Nat) (a : i < length) (b : j < length) :
    (List.replicate length target)[i]? = some target ∧
    (List.replicate length target)[j]? = some target := by
  simp [a, b]

-- Integer milliseconds. The bridge also checks the floating-point
-- read-back against the actual deadline, including time zero.
def visibleTime (waiting : Bool) (time deadline : Int) : Int :=
  if waiting && time ≥ deadline then deadline - 1 else time

theorem visible_due (waiting : Bool) (time deadline : Int) :
    visibleTime waiting time deadline ≥ deadline ↔ waiting = false ∧ time ≥ deadline := by
  cases waiting <;> simp [visibleTime]
  split <;> omega

theorem held_keeps_key (p : List Op) (cover : List Point) (s : Point)
    (ok : closed p (.tick false) cover = true) (run : Reach p (.tick false) s) :
    dispatch ∉ s.trace ∧ removeKey ∉ s.trace ∧ queueNext ∉ s.trace := by
  have h := (invariant ok run).2.1
  simp only [valid, Bool.and_eq_true, List.isPrefixOf_iff_prefix] at h
  have sub := h.1.subset
  refine ⟨?_,?_,?_⟩ <;> intro mem <;> have contra := sub mem <;> simp [expected] at contra

-- A custom timer advances independently of the sequence time returned
-- to TickBattleSequenceTimeline. Even an already due timer is not evidence
-- that the owner reported a result. Keep the map gated across that tick.
def promptClocks (now due time deadline : Int) (waiting : Bool) : Bool × Scene :=
  (decide (0 ≤ due ∧ due ≤ now), .tick (decide (visibleTime waiting time deadline ≥ deadline)))

theorem timer_independent (now due time deadline : Int) (waiting : Bool) :
    (promptClocks now due time deadline waiting).1 = true ↔ 0 ≤ due ∧ due ≤ now := by
  simp [promptClocks]

theorem timer_cannot_spend_key (now due time deadline : Int)
    (p : List Op) (cover : List Point) (s : Point)
    (ok : closed p (.tick false) cover = true)
    (run : Reach p (promptClocks now due time deadline true).2 s) :
    dispatch ∉ s.trace ∧ removeKey ∉ s.trace ∧ queueNext ∉ s.trace := by
  have blocked : ¬ visibleTime true time deadline ≥ deadline := by simp [visible_due]
  simp only [promptClocks, decide_eq_false blocked] at run
  exact held_keeps_key p cover s ok run

-- An anticipation key can be due before the first player-action sample.
-- The local active bit represents acceptance of decision 2 for this pair.
-- Only after the original skill and track match can this tick start a QTE.
open Relay.Windup in
def firstPrompt (a b : Ticket) (same observed : Bool) (time deadline : Int) : Scene :=
  let waiting := !(same && observed && decision a b == 2)
  .tick (decide (visibleTime waiting time deadline ≥ deadline))

open Relay.Windup in
theorem first_prompt_requires_both (a b : Ticket) (same observed : Bool) (time deadline : Int)
    (p : List Op) (cover : List Point) (s : Point)
    (held : closed p (.tick false) cover = true)
    (run : Reach p (firstPrompt a b same observed time deadline) s)
    (event : dispatch ∈ s.trace ∨ removeKey ∈ s.trace ∨ queueNext ∈ s.trace) :
    same = true ∧ observed = true ∧ time ≥ deadline ∧
    a.phase = .waiting ∧ b.phase ≠ .missed ∧ a.peer = b.start ∧ b.peer = a.start := by
  unfold firstPrompt at run
  dsimp only at run
  by_cases due : visibleTime (!(same && observed && decision a b == 2)) time deadline ≥ deadline
  · have facts := (visible_due _ _ _).mp due
    have ready : (same = true ∧ observed = true) ∧ decision a b = 2 := by
      simpa using facts.1
    exact ⟨ready.1.1, ready.1.2, facts.2, grant_requires_both a b ready.2⟩
  · rw [decide_eq_false due] at run
    obtain ⟨h₁,h₂,h₃⟩ := held_keeps_key p cover s held run
    rcases event with h | h | h <;> contradiction

-- For an effect key that depends on this window, the original timestamp
-- becomes visible only after the grade continuation succeeds.
def guardedTick (side fresh same applied : Bool) (a b : Transitions.Report)
    (serial first now stamp : Nat) (time deadline : Int) : Scene :=
  let waiting := !(applied && fire side fresh same a b serial first now stamp)
  .tick (decide (visibleTime waiting time deadline ≥ deadline))

theorem dependent_key_requires_grade (side fresh same applied : Bool)
    (a b : Transitions.Report) (serial first now stamp : Nat) (time deadline : Int)
    (p : List Op) (cover : List Point) (s : Point)
    (held : closed p (.tick false) cover = true)
    (run : Reach p (guardedTick side fresh same applied a b serial first now stamp time deadline) s)
    (event : dispatch ∈ s.trace ∨ removeKey ∈ s.trace ∨ queueNext ∈ s.trace) :
    applied = true ∧ time ≥ deadline ∧ same = true ∧ a.serial = serial ∧
    Transitions.current first now stamp = true ∧ fresh = true ∧ a.serial = b.serial ∧ a.key = b.key ∧
    ((side = true ∧ a.phase = .committed ∧ b.phase = .applied) ∨
     (side = false ∧ a.phase = .applied ∧ b.phase = .verified)) := by
  unfold guardedTick at run
  dsimp only at run
  by_cases due : visibleTime (!(applied && fire side fresh same a b serial first now stamp))
      time deadline ≥ deadline
  · have facts := (visible_due _ _ _).mp due
    have ready : applied = true ∧ fire side fresh same a b serial first now stamp = true := by
      simpa using facts.1
    exact ⟨ready.1, facts.2, verified_only side fresh same a b serial first now stamp ready.2⟩
  · rw [decide_eq_false due] at run
    obtain ⟨h₁,h₂,h₃⟩ := held_keeps_key p cover s held run
    rcases event with h | h | h <;> contradiction

end Coop.Kismet
