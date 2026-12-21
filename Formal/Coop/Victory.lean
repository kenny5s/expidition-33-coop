import Coop.Transitions

namespace Coop.Victory
open Transitions

/-- Projection of the accepted engine state at a private campaign boundary.
Damage includes ordered reason bytes and critical flags, not damage amounts. -/
structure Evidence where
  world : String
  encounter : Nat
  turn : Nat
  damage : String
  result : Nat
  deriving DecidableEq, Repr

def key (e : Evidence) : String :=
  s!"verdict.{e.world}.{e.encounter}.{e.turn}.1"

def agree (host localHeld peerHeld : Bool) (k : String) (a b : Evidence) : Bool :=
  decide (localHeld = true ∧ (host = true → peerHeld = true) ∧ a.result = 1 ∧ a = b ∧ k = key a)

/-- The host might already be on the real panel by the time its commit
reaches the guest. Both still need the same confirmed outcome. -/
def authorize (host fresh localHeld peerHeld : Bool) (a b : Report)
    (x y : Evidence) : Command :=
  if agree host localHeld peerHeld a.key x y then issue host fresh a b else .wait

theorem host_release (fresh h g : Bool) (a b : Report) (x y : Evidence)
    (ok : authorize true fresh h g a b x y = .commit) :
    h = true ∧ g = true ∧ x.result = 1 ∧ x = y ∧ a.key = key x ∧
    fresh = true ∧ a.serial = b.serial ∧ a.key = b.key ∧
    a.phase = .prepared ∧ b.phase = .prepared := by
  unfold authorize at ok
  split at ok
  · rename_i same
    simp [agree] at same
    exact ⟨same.1,same.2.1,same.2.2.1,same.2.2.2.1,same.2.2.2.2,
      commit_requires_both_prepared a b fresh ok⟩
  · contradiction

theorem guest_release (fresh h g : Bool) (a b : Report) (x y : Evidence)
    (ok : authorize false fresh g h a b x y = .apply) :
    g = true ∧ x.result = 1 ∧ x = y ∧ a.key = key x ∧
    fresh = true ∧ a.serial = b.serial ∧ a.key = b.key ∧
    a.phase = .prepared ∧ b.phase = .committed := by
  unfold authorize at ok
  split at ok
  · rename_i same
    simp [agree] at same
    exact ⟨same.1,same.2.1,same.2.2.1,same.2.2.2,guest_requires_host_commit a b fresh ok⟩
  · contradiction

/-- Re-read immediately before releasing local game time. No native
death, resurrection, damage or reward function is replayed. -/
def canRelease (result pending : Nat) (same held rolled : Bool) : Bool :=
  decide (result = 1 ∧ pending = 0 ∧ same = true ∧ held = true ∧ rolled = false)

structure Engine where
  result : Nat
  pending : Nat
  same : Bool
  held : Bool
  rolled : Bool
  deriving DecidableEq, Repr

def release (e : Engine) (host : Bool) (a : Report)
    (serial first now ticket : Nat) (cmd : Command) : Bool :=
  canRelease e.result e.pending e.same e.held e.rolled &&
    (deliver host a serial first now ticket cmd).2 == 1

theorem local_safety (e : Engine) (host : Bool) (a : Report)
    (s f n t : Nat) (cmd : Command) (ok : release e host a s f n t cmd = true) :
    e.result = 1 ∧ e.pending = 0 ∧ e.same = true ∧ e.held = true ∧ e.rolled = false ∧
    a.serial = s ∧ current f n t = true ∧ a.phase = .prepared ∧
    cmd = (if host then .commit else .apply) := by
  simp only [release, Bool.and_eq_true, beq_iff_eq, canRelease, decide_eq_true_eq] at ok
  obtain ⟨⟨win,noRevive,same,held,clean⟩,sent⟩ := ok
  refine ⟨win,noRevive,same,held,clean,?_⟩
  unfold deliver at sent
  split at sent
  · rename_i good
    refine ⟨good.1,good.2,?_⟩
    cases h : a.phase <;> cases cmd <;> cases host <;> simp_all [consume]
  · contradiction

/-- Even a synchronous reward callback cannot create authorization after
the fact. The theorem concerns admission and says nothing about undoing
side effects that were already run by the engine. -/
theorem bypass_stops (e : Engine) (host : Bool) (a : Report)
    (s f n t : Nat) (cmd : Command)
    (bad : e.pending > 0 ∨ e.rolled = true ∨ e.held = false ∨ e.result ≠ 1) :
    release e host a s f n t cmd = false := by
  cases ok : release e host a s f n t cmd with
  | false => rfl
  | true =>
    obtain ⟨won,none,_,held,clean,_⟩ := local_safety e host a s f n t cmd ok
    simp_all

/-- A tower battle resumes its original dialogue. A second list of rows
must never be interpreted as the closing line. -/
structure ClosingLine where
  sameDialogue : Bool
  sameWidget : Bool
  waiting : Bool
  rows : Nat
  deriving DecidableEq

def finish (line : ClosingLine) (hostExploring fresh : Bool) (guest host : Report)
    (x y : Evidence) (serial first now ticket : Nat) : Interaction.Effect :=
  let eligible := decide (hostExploring = true ∧ x = y ∧ x.result > 0 ∧ line.waiting = true ∧ line.rows = 0)
  Interaction.resume .execute eligible (line.sameDialogue && line.sameWidget) false guest
    serial first now ticket (issue false fresh guest host)

theorem finish_only_after_host (line : ClosingLine) (world fresh : Bool)
    (g h : Report) (x y : Evidence) (s f n t : Nat)
    (ok : finish line world fresh g h x y s f n t = .action) :
    world = true ∧ x = y ∧ x.result > 0 ∧ line.waiting = true ∧ line.rows = 0 ∧
    line.sameDialogue = true ∧ line.sameWidget = true ∧
    fresh = true ∧ g.serial = h.serial ∧ g.key = h.key ∧
    g.phase = .prepared ∧ h.phase = .committed := by
  unfold finish at ok
  obtain ⟨_,eligible,same,_,_,_,cmd⟩ := Interaction.dispatch_requires_authority _ _ _ _ _ _ _ _ _ _ ok
  simp only [decide_eq_true_eq] at eligible
  simp only [Bool.and_eq_true] at same
  obtain ⟨exploring,equal,confirmed,waiting,empty⟩ := eligible
  exact ⟨exploring,equal,confirmed,waiting,empty,same.1,same.2,guest_requires_host_commit g h fresh cmd⟩

end Coop.Victory
