import Lean.Data.Json

/-! Maelle's stance commands, turn-local counters and ally interception.
The host reports the result of a native switch and any redirection. -/
namespace Coop.Combat

inductive Stance | none | offensive | defensive | virtuose deriving Repr, DecidableEq

inductive Technique
  | pierce | keepMark | burnHeal | sharedAP | gradient | parryShield | burn
  deriving Repr, DecidableEq, Lean.FromJson

structure SinceTurn where
  parries : Nat := 0
  hits : Nat := 0
  deriving Repr, DecidableEq

def SinceTurn.payback (t : SinceTurn) (base : Nat) := min 9 (base-t.parries)

def SinceTurn.revengePercent (t : SinceTurn) := 100 + 150*t.hits

theorem payback_bounds (t : SinceTurn) (base) :
    t.payback base ≤ 9 ∧ t.payback base ≤ base := by
  unfold SinceTurn.payback
  omega

theorem parry_discount (t : SinceTurn) :
    ({t with parries := t.parries+1} : SinceTurn).payback 9 = t.payback 9 - 1 := by
  simp only [SinceTurn.payback]
  omega

def Stance.outgoing : Stance → Nat
  | .offensive => 150 | .virtuose => 300 | _ => 100

def Stance.incoming : Stance → Nat
  | .offensive => 150 | .defensive => 50 | _ => 100

/-- A scripted toggle can leave the same stance. Forced entries do not
allow that branch. Whether a refresh notifies listeners is a separate fact. -/
def Stance.accepts (before requested observed : Stance) (toggle : Bool) : Bool :=
  observed == requested || (toggle && before == requested && observed == .none)

theorem forced_stance {prior target actual : Stance}
    (ok : prior.accepts target actual false = true) : actual = target := by
  simpa [Stance.accepts] using ok

theorem no_unrelated_switch {prior target actual : Stance} {toggle : Bool}
    (ok : prior.accepts target actual toggle = true) : actual = target ∨ actual = .none := by
  simp [Stance.accepts] at ok
  grind

def shieldDebit (count : Nat) := min 9 count

theorem shield_accounting (count : Nat) :
    count - shieldDebit count + shieldDebit count = count ∧ shieldDebit count ≤ 9 := by
  unfold shieldDebit
  omega

def burnDebit (count : Nat) := min 10 count

theorem burn_accounting (count : Nat) :
    count - burnDebit count + burnDebit count = count ∧ burnDebit count ≤ 10 := by
  unfold burnDebit
  omega

/-- Some attacks may bypass interception. With a live protector, the host
must identify which of the two recipients actually took this hit. -/
def recipient (intended : Nat) (guard report : Option Nat) : Option Nat := do
  if guard.isNone && report.isNone then return intended
  let some actual := report | none
  if actual == intended || guard == some actual then some actual else none

theorem redirect_authorized {intended actual guard report}
    (ok : recipient intended guard report = some actual) :
    actual = intended ∨ guard = some actual := by
  cases guard <;> cases report <;> simp [recipient] at * <;> grind

theorem protected_waits_for_target (intended guard : Nat) :
    recipient intended (some guard) none = none := rfl

theorem no_interception_after_expiry (intended actual : Nat) (other : actual ≠ intended) :
    recipient intended none (some actual) = none := by simp [recipient,other]

def egideExtension (turns : Nat) := if turns == 0 then 0 else turns+1

theorem shell_cannot_create_egide : egideExtension 0 = 0 := rfl

end Coop.Combat
