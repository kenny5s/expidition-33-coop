import Coop.Resolution

/-! A small, explicit dependency witness for two death passives, not a damage
formula for the entire game. The caller supplies the native notification
order, actual damage after modifiers and whether the hit consumes a shield. -/
namespace Coop.Survival
open Prompts

structure Ally where
  hp : Nat
  maxHP : Nat
  shields : Nat
  deriving DecidableEq, Repr

inductive Passive | healingDeath | shieldingDeath deriving DecidableEq, Repr

def onDeath (p : Passive) (a : Ally) : Ally :=
  if a.hp = 0 then a else
    match p with
    | .healingDeath => {a with hp := a.maxHP}
    | .shieldingDeath => {a with shields := a.shields + 3}

def hit (a : Ally) (damage : Nat) (shieldable : Bool) : Ally :=
  if a.hp = 0 ∨ damage = 0 then a
  else if shieldable ∧ 0 < a.shields then {a with shields := a.shields - 1}
  else {a with hp := a.hp - damage}

inductive Event
  | queued
  | notified (passive : Passive)
  | strike (damage : Nat) (shieldable : Bool)
  deriving DecidableEq, Repr

def applyEvent (a : Ally) : Event → Ally
  | .queued => a
  | .notified p => onDeath p a
  | .strike n shieldable => hit a n shieldable

theorem no_resurrection {a : Ally} (dead : a.hp = 0) (p : Passive) :
    onDeath p a = a := by simp [onDeath,dead]

theorem healing_saves (a : Ally) (n : Nat)
    (alive : a.hp > 0) (unshielded : a.shields = 0) (lethal : a.hp ≤ n)
    (survivable : n < a.maxHP) :
    (hit a n true).hp = 0 ∧ 0 < (hit (onDeath .healingDeath a) n true).hp := by
  have positive : n ≠ 0 := by omega
  have hp : a.hp ≠ 0 := by omega
  have maxHP : a.maxHP ≠ 0 := by omega
  simp [onDeath,hit,unshielded,hp,positive,maxHP]
  omega

theorem shielding_saves (a : Ally) (n : Nat)
    (alive : a.hp > 0) (unshielded : a.shields = 0) (lethal : a.hp ≤ n) :
    (hit a n true).hp = 0 ∧ (hit (onDeath .shieldingDeath a) n true).hp = a.hp ∧
    (hit (onDeath .shieldingDeath a) n true).shields = 2 := by
  have positive : n ≠ 0 := by omega
  have hp : a.hp ≠ 0 := by omega
  simp [onDeath,hit,unshielded,hp,positive,Nat.sub_eq_zero_of_le lethal]

theorem queued_too_late (a : Ally) (n : Nat) (p : Passive)
    (alive : a.hp > 0) (unshielded : a.shields = 0) (lethal : a.hp ≤ n) :
    ([Event.queued, .strike n true, .notified p].foldl applyEvent a).hp = 0 := by
  have dead := (shielding_saves a n alive unshielded lethal).1
  change (onDeath p (hit a n true)).hp = 0
  rw [no_resurrection dead,dead]

/-- An outstanding native callback blocks both QTE and defense settlement. -/
theorem pending_blocks (s l sender elapsed) (b : Batch) (p : Deadline.Reaction)
    (pending : p ∈ b.pending) : commit s l b sender elapsed = none := by
  have nonempty : b.pending ≠ [] := List.ne_nil_of_mem pending
  simp [commit,releasable,nonempty]

end Coop.Survival
