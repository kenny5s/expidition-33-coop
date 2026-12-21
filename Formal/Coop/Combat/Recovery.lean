import Coop.Combat.BuffDispatch

namespace Coop.Combat

def LifeRule.revival : LifeRule → Option Op
  | .reviveRegen => some .regen
  | .revivePower => some .powerful
  | .reviveShell => some .shell
  | .reviveRush => some .rush
  | _ => none

def LifeRule.lastStand : LifeRule → Option Op
  | .soloPower => some .powerful
  | .soloShell => some .shell
  | .soloRush => some .rush
  | _ => none

/-- Multiplier and comparison constant, both in hundredths. The comparison
uses GetInputDamages before mitigation, not the eventual HP loss. -/
def LifeRule.drain : LifeRule → Option (Nat × Nat)
  | .drainHigh => some (80,50)
  | .drainMedium => some (60,40)
  | .drainLow => some (40,20)
  | _ => none

structure DelayedStatus where
  serial : Nat
  actor : Actor
  passive : Nat
  deriving Repr, DecidableEq

namespace Recovery

abbrev Listener := Actor × Nat

/-- The host supplies the HealReason, broadcast order, and each listener's
CheckCanRecoverHP result. A secondary RecoverHP uses reason 2. -/
structure Report where
  src : Actor
  dst : Actor
  reason : Nat
  order : List (Listener × Bool)
  deriving Repr

def exact (expected actual : List Listener) : Bool :=
  actual.length == expected.length && expected.all fun x =>
    actual.filter (·.1 == x.1) == expected.filter (·.1 == x.1)

theorem preserves_local_order {expected actual : List Listener}
    (ok : exact expected actual = true) (x : Listener) (present : x ∈ expected) :
    actual.filter (·.1 == x.1) = expected.filter (·.1 == x.1) := by
  simp only [exact,Bool.and_eq_true,List.all_eq_true] at ok
  exact eq_of_beq (ok.2 x present)

def audience (book : Book) (roster : Array Fighter) (src dst : Actor)
    (team : Team) (reason : Nat) : List Listener :=
  if reason == 2 then [] else
    (List.range roster.size).flatMap fun j =>
      if j == dst then [] else
      match roster[j]? with
      | none => []
      | some u => (lifeRules book u).filterMap fun (id,rule) =>
        if (rule == .sharing && team == .expedition) || (rule == .care && src == j)
        then some (j,id) else none

theorem secondary_cannot_recurse (book roster src dst team) :
    audience book roster src dst team 2 = [] := rfl

def crosses (before after maximum : Nat) : Bool :=
  10 * before > 3 * maximum && 10 * after ≤ 3 * maximum

theorem cannot_retrigger_below (before after maximum : Nat)
    (low : 10 * before ≤ 3 * maximum) : crosses before after maximum = false := by
  simp [crosses, Nat.not_lt.mpr low]

end Recovery
end Coop.Combat
