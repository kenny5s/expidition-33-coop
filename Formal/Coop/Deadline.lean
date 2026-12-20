import Coop.Replica
import Coop.Relay

/-! Proposed gate for consuming the outcome of a simultaneous enemy hit.
A timing forecast is never evidence of an authoritative combat result. -/
namespace Coop.Deadline

inductive Use
  | hit | target | counter | life | status | unknown | boundary
  deriving DecidableEq, Repr

/-- Deltas are exact sequence ticks. A boundary has no observed deadline. -/
structure Edge where
  kind : Use
  ticks : Nat
  hz : Nat
  deriving Repr

structure Budget where
  roundTripMs : Nat
  processingMs : Nat
  skewMs : Nat
  inputLeadMs : Nat
  /-- Upper bound on playback rate in percent of real time. -/
  ratePct : Nat
  deriving Repr

def Budget.settle (b : Budget) := b.roundTripMs + b.processingMs + b.skewMs

def reserve (k : Use) (b : Budget) : Nat :=
  if k = .hit ∨ k = .counter then b.inputLeadMs else 0

def known (e : Edge) := decide (e.kind ≠ .unknown ∧ e.kind ≠ .boundary ∧ 0 < e.hz)

/-- Strict inequality. At a tie the consumer could run before application.
The scale is 1000 ms per second times 100 percent. No rounded timestamps. -/
def before (e : Edge) (elapsedMs leadMs ratePct : Nat) : Bool :=
  decide ((elapsedMs + leadMs) * (e.hz * ratePct) < e.ticks * 100000)

def fits (e : Edge) (b : Budget) : Bool :=
  known e && decide (0 < b.ratePct) && before e b.settle (reserve e.kind b) b.ratePct

def plan (edges : List Edge) (b : Budget) : Bool :=
  !edges.isEmpty && edges.all (fun e => fits e b)

theorem member_fits {edges : List Edge} {b : Budget} (h : plan edges b = true)
    {e : Edge} (mem : e ∈ edges) : fits e b = true := by
  simp only [plan, Bool.and_eq_true, List.all_eq_true] at h
  exact h.2 e mem

theorem no_unknown_slack {e : Edge} {b : Budget} (h : fits e b = true) :
    e.kind ≠ .unknown ∧ e.kind ≠ .boundary ∧ 0 < e.hz ∧ 0 < e.ticks ∧ 0 < b.ratePct := by
  simp [fits, known, before] at h
  obtain ⟨⟨⟨hu, hb, hz⟩, hr⟩, ht⟩ := h
  exact ⟨hu, hb, hz, by omega, hr⟩

/-- If actual resolution and rate stay within the supplied bounds, every
listed consumer is strictly after settlement plus its own input lead. -/
theorem every_use_in_time {edges : List Edge} {b : Budget} (h : plan edges b = true)
    {e : Edge} (mem : e ∈ edges) {elapsed rate : Nat}
    (timeBound : elapsed ≤ b.settle) (rateBound : rate ≤ b.ratePct) :
    before e elapsed (reserve e.kind b) rate = true := by
  have ok := member_fits h mem
  simp only [fits, before, Bool.and_eq_true, decide_eq_true_eq] at ok
  apply decide_eq_true
  exact Nat.lt_of_le_of_lt (Nat.mul_le_mul (Nat.add_le_add_right timeBound _)
    (Nat.mul_le_mul_left e.hz rateBound)) ok.2

theorem any_blocker {edges : List Edge} {b : Budget} {e : Edge} (mem : e ∈ edges)
    (miss : fits e b = false) : plan edges b = false := by
  cases h : plan edges b
  · rfl
  · exact absurd (member_fits h mem) (by simp [miss])

theorem tie_blocked (e : Edge) (b : Budget)
    (tie : (b.settle + reserve e.kind b) * (e.hz * b.ratePct) = e.ticks * 100000) :
    fits e b = false := by simp [fits, before, tie]

-- Synthetic regression cases remain available without a game installation.
example : plan [] ⟨0,0,0,0,100⟩ = false := by decide
example : plan [⟨.hit,600,1000⟩] ⟨100,20,10,80,100⟩ = true ∧
    plan [⟨.target,70,1000⟩,⟨.hit,600,1000⟩] ⟨100,20,10,80,100⟩ = false := by decide

/-- A stable ticket names one beat and the host's pre-hit roster of affected
controller slots. It is frozen before any simultaneous damage or KO. -/
structure Beat where
  epoch : Nat
  scene : Nat
  encounter : Nat
  effect : Nat
  base : Nat
  layout : Layout
  affected : List Nat
  deriving DecidableEq

structure Answer where
  beat : Beat
  slot : Nat
  sender : Side
  deriving DecidableEq

/-- Evidence of receipt, not a second mechanism for applying damage. -/
def covered (b : Beat) (answers : List Answer) : Bool :=
  !b.affected.isEmpty && b.affected.all fun slot =>
    answers.any fun a => decide (a.beat = b ∧ a.slot = slot) && owns b.layout a.sender slot

/-- An active callback, as reported by the host. The runtime chooses the order
and which effects actually fire. An actor can die and revive on one beat. -/
inductive Reaction
  | knockout (actor : Nat)
  | revive (actor : Nat)
  | effect (actor : Nat) (kind : Use)
  deriving DecidableEq

structure Settlement where
  beat : Beat
  hostView : Replica.View
  answers : List Answer
  /-- Outstanding callbacks include queued revival and its downstream effects. -/
  pending : List Reaction
  interrupted : Bool

/-- The host completes one callback. Follow-ups are included in the same
update so a transient empty queue cannot release the next target. -/
def complete (s : Settlement) (children : List Reaction) : Settlement :=
  match s.pending with
  | [] => s
  | _ :: rest => {s with pending := children ++ rest}

/-- This abstract result is supplied by the authenticated host. Every
dependent use waits for a fresh, matching batch. No timeout grants permission. -/
def ready (b : Beat) (g : Replica.Replica) (s : Settlement) : Bool :=
  decide (s.beat = b ∧ g.revision = b.base ∧ g.view.scene = b.scene ∧
    g.view.encounter = b.encounter ∧ s.pending = [] ∧ s.interrupted = false) &&
    covered b s.answers && Replica.canInstall g.view s.hostView

def consume (b : Beat) (g : Replica.Replica) (s : Settlement) : Option Replica.Replica :=
  if ready b g s then some (Replica.applyResult g s.hostView (b.base + 1)) else none

theorem committed {b g s next} (ok : consume b g s = some next) :
    s.beat = b ∧ g.revision = b.base ∧ g.view.scene = b.scene ∧
    g.view.encounter = b.encounter ∧ s.pending = [] ∧ s.interrupted = false ∧
    covered b s.answers = true ∧ Replica.canInstall g.view s.hostView = true ∧
    next.revision = b.base + 1 ∧ next.view.targets = s.hostView.targets := by
  unfold consume at ok
  split at ok
  · rename_i h
    simp only [ready, Bool.and_eq_true, decide_eq_true_eq] at h
    obtain ⟨⟨⟨ticket, rev, scene, battle, pending, active⟩, reports⟩, accepted⟩ := h
    simp only [Option.some.injEq] at ok
    subst next
    have fresh : g.revision < b.base + 1 := by omega
    exact ⟨ticket, rev, scene, battle, pending, active, reports, accepted,
      (Replica.accept_targets _ _ _ accepted fresh).symm⟩
  · contradiction

theorem whole_party {b g s next} (ok : consume b g s = some next)
    {slot : Nat} (affected : slot ∈ b.affected) :
    ∃ a ∈ s.answers, a.beat = b ∧ a.slot = slot ∧ owns b.layout a.sender slot = true := by
  obtain ⟨_, _, _, _, _, _, reports, _⟩ := committed ok
  simp only [covered, Bool.and_eq_true, List.all_eq_true] at reports
  have one := reports.2 slot affected
  simp only [List.any_eq_true, Bool.and_eq_true, decide_eq_true_eq] at one
  obtain ⟨a, mem, ⟨beat, id⟩, owner⟩ := one
  exact ⟨a, mem, beat, id, owner⟩

theorem lifecycle_barrier {b g s next} (ok : consume b g s = some next) :
    s.pending = [] ∧ Replica.Life.queued ∉ g.view.life ∧
    g.view.history = s.hostView.history ∧ next.view.history = g.view.history := by
  obtain ⟨_, _, _, _, pending, _, _, accepted, _⟩ := committed ok
  obtain ⟨_, life, history⟩ := Replica.event_barrier _ _ accepted
  simp only [consume] at ok
  split at ok
  · simp only [Option.some.injEq] at ok
    subst next
    exact ⟨pending, life, history, (Replica.preserve_history _ _ _).1⟩
  · contradiction

theorem once {b g s next} (ok : consume b g s = some next) (other : Settlement) :
    consume b next other = none := by
  obtain ⟨_, _, _, _, _, _, _, _, rev, _⟩ := committed ok
  simp [consume, ready, rev]

/-- A successful prediction alone never releases a dependent use. If the observed
settlement time or peak rate exceeds the bound, hold and recompute. After a
hold, consume still requires the same host and lifecycle checks. -/
def uninterrupted (edges : List Edge) (budget : Budget) (elapsed rate : Nat)
    (b : Beat) (g : Replica.Replica) (s : Settlement) : Option Replica.Replica :=
  if plan edges budget ∧ elapsed ≤ budget.settle ∧ rate ≤ budget.ratePct then
    consume b g s
  else none

theorem no_bypass {edges budget elapsed rate b g s next}
    (ok : uninterrupted edges budget elapsed rate b g s = some next) :
    consume b g s = some next ∧
    ∀ e ∈ edges, before e elapsed (reserve e.kind budget) rate = true := by
  unfold uninterrupted at ok
  split at ok
  · rename_i checks
    exact ⟨ok, fun _ mem => every_use_in_time checks.1 mem checks.2.1 checks.2.2⟩
  · contradiction

theorem cancel_on_interrupt (b g) (s : Settlement) (stop : s.interrupted = true) :
    consume b g s = none := by simp [consume, ready, stop]

theorem pending_blocks (b g) (s : Settlement) (pending : s.pending ≠ []) :
    consume b g s = none := by simp [consume, ready, pending]

theorem cannot_skip_followup {b g} {s : Settlement} {next current rest children}
    (active : s.pending = current :: rest)
    (ok : consume b g (complete s children) = some next) :
    children = [] ∧ rest = [] := by
  have empty := (lifecycle_barrier ok).1
  simpa [complete, active] using empty

section
private def wave : Beat := ⟨1,2,3,4,5,.pair,[0,1]⟩
private def view : Replica.View := ⟨.guest,2,3,false,[.alive,.alive],[],2,[0,1]⟩
private def client : Replica.Replica := ⟨view,5⟩
private def answer : Settlement :=
  ⟨wave, {view with sender := .host}, [⟨wave,0,.host⟩,⟨wave,1,.guest⟩], [], false⟩
private def forecast : Budget := ⟨50,25,5,100,100⟩
private def gap : List Edge := [⟨.target,100,1000⟩, ⟨.hit,500,1000⟩]

example : (uninterrupted gap forecast 80 100 wave client answer).isSome = true := by decide
example : (uninterrupted gap forecast 101 100 wave client answer).isSome = false := by decide
example : (consume wave client {answer with answers := [⟨wave,0,.host⟩,⟨wave,0,.host⟩]}).isSome
    = false := by decide
example : (consume wave client {answer with answers :=
    [⟨wave,0,.host⟩,⟨{wave with effect := 3},1,.guest⟩]}).isSome = false := by decide
example : (consume wave client {answer with hostView :=
    {answer.hostView with history := [.death 1,.revive 1]}}).isSome = false := by decide
example : (consume wave client (complete {answer with pending := [.knockout 1]}
    [.revive 1, .effect 1 .status])).isSome = false := by decide
end

end Coop.Deadline
