import Coop.Campaign

/-! The runtime's partial, nonlethal snapshot. Unreal owns the event log.
Only the game can produce a death or resurrection notification. -/
namespace Coop.Replica

inductive Life | alive | dead | queued | dummy deriving DecidableEq, Repr
inductive Event | death (id : Nat) | revive (id : Nat) deriving DecidableEq, Repr

structure View where
  sender : Side
  /-- Equivalence class of map, load, turn, typed roster and action. -/
  scene : Nat
  encounter : Nat
  waiting : Bool
  life : List Life
  history : List Event
  /-- Each target group preserves its length, team and life states. -/
  shape : Nat
  targets : List Nat

def canInstall (client server : View) : Bool := decide (
  client.sender = .guest ∧ server.sender = .host ∧ client.scene = server.scene ∧
  client.encounter = server.encounter ∧ client.waiting = false ∧ server.waiting = false ∧
  client.life = server.life ∧ Life.queued ∉ client.life ∧ client.history = server.history ∧
  client.shape = server.shape)

theorem event_barrier (client server : View) (ok : canInstall client server = true) :
    client.life = server.life ∧ Life.queued ∉ client.life ∧ client.history = server.history := by
  simp [canInstall] at ok
  grind

theorem authority (client server : View) (ok : canInstall client server = true) :
    client.sender = .guest ∧ server.sender = .host ∧ client.scene = server.scene ∧
    client.encounter = server.encounter ∧ client.shape = server.shape := by
  simp [canInstall] at ok
  grind

theorem instant_revive (client server : View) (actor : Nat)
    (h : server.history = client.history ++ [.death actor, .revive actor]) :
    canInstall client server = false := by
  cases ok : canInstall client server
  · rfl
  have same := (event_barrier client server ok).2.2
  rw [h] at same
  have impossible := congrArg List.length same
  simp at impossible

-- Positive fractions are represented by their integer millionths on the wire.
def repairHP (life : Life) (here there : Nat) : Nat :=
  if life = .alive ∧ here > 0 ∧ there > 0 then there else here

theorem no_life_transition (life here there) :
    repairHP life here there = 0 ↔ here = 0 := by
  unfold repairHP
  split <;> omega

theorem nonliving_unchanged (life here there) (h : life ≠ .alive) :
    repairHP life here there = here := by simp [repairHP,h]

structure Replica where
  view : View
  revision : Nat

def applyResult (g : Replica) (s : View) (revision : Nat) : Replica :=
  if canInstall g.view s ∧ g.revision < revision then
    ⟨{g.view with targets := s.targets}, revision⟩
  else g

theorem preserve_history (g s n) :
    (applyResult g s n).view.history = g.view.history ∧
    (applyResult g s n).view.life = g.view.life := by
  unfold applyResult
  split <;> simp

theorem accept_targets (g s n) (ok : canInstall g.view s = true) (fresh : g.revision < n) :
    (applyResult g s n).view.targets = s.targets ∧ (applyResult g s n).revision = n := by
  simp [applyResult,ok,fresh]

theorem no_replay (g s n) (stale : n ≤ g.revision) :
    applyResult g s n = g := by simp [applyResult, Nat.not_lt.mpr stale]

end Coop.Replica
