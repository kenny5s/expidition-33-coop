import Coop.Combat.HitPassives

/-! The target's ActivateBuff builds a distinct Action_AddBuff for each
accepted roll. Listeners run even after a veto. A nested action is pushed
before its listeners and removed before the component attempts activation. -/
namespace Coop.Combat.BuffOrder

def dispellable : Status → Bool
  | .slow | .defenseless | .powerless | .burning | .curse | .frozen | .inverted | .mark
  | .charm | .bound | .silenced | .exhaust | .blight | .stunned | .dizzy | .barbapapa => true
  | _ => false

def sourceClass : Rule → Option Status
  | .autoDispel | .spendAP => none
  | .burn => some .burning
  | .doubleMark | .markBurn => some .mark
  | .longerBreak => some .stunned
  | .defenseless => some .defenseless
  | .powerful => some .powerful
  | .powerless => some .powerless
  | .precision => some .precision
  | .shell => some .shell
  | .slow => some .slow
  | .speed => some .rush

def replacementClass : Rule → Option Status
  | .markBurn => some .burning
  | .defenseless => some .greaterDefenseless
  | .powerful => some .greaterPowerful
  | .powerless => some .greaterPowerless
  | .precision => some .greaterPrecision
  | .shell => some .greaterShell
  | .slow => some .greaterSlow
  | .speed => some .greaterRush
  | _ => none

theorem different_replacement (r : Rule) (s : Status) (spawns : replacementClass r = some s) :
    sourceClass r ≠ some s := by
  cases r <;> simp [replacementClass] at spawns <;> subst s <;> decide

structure Proposal where
  src : Actor
  dst : Actor
  effect : Condition
  stack : Bool := false
  signals : List Signal := []
  deriving Repr, DecidableEq

/-- The component verdict is distinct from the outer Success pin. -/
inductive Result | resisted | prevented | rejected | admitted
  deriving Repr, DecidableEq

abbrev Listener := Actor × Nat

structure Report where
  serial : Nat
  parent : Option Nat := none
  src : Actor
  dst : Actor
  effect : Condition
  result : Result
  /-- Subsequence of BattleListeners that can affect this exact class. -/
  order : List Listener := []
  castOK : Option Bool := none
  selectedDuration : Option Nat := none
  breakReference : Option Bool := none
  deriving Repr, DecidableEq

structure Pending where
  proposal : Proposal
  report : Report
  prevented : Bool := false
  child : Option Proposal := none
  deriving Repr, DecidableEq

def longerAxis : Status → Option Axis
  | .powerful => some .powerfulTurns
  | .rush => some .rushTurns
  | .shell => some .shellTurns
  | _ => none

def extension (r : Combat.Rule) (tag : Status) : Option Nat := do
  let axis ← longerAxis tag
  let m ← r.modifiers.find? (·.axis == axis)
  return m.delta.toNat

def listens (p : Proposal) (who : Actor) (r : Combat.Rule) : Bool :=
  match r.intercept with
  | some x =>
    match sourceClass x with
    | some tag => who == p.src && p.effect.tag == tag
    | none => who == p.dst && dispellable p.effect.tag
  | none => who == p.src && (extension r p.effect.tag).isSome

def audience (book : Book) (p : Proposal) (who : Actor) (u : Fighter) : List Listener :=
  u.equipped.filterMap fun id =>
    if (book[id]?.join).any (listens p who) then some (who,id) else none

def participants (book : Book) (p : Proposal) (u v : Fighter) : List Listener :=
  audience book p p.src u ++ (if p.src == p.dst then [] else audience book p p.dst v)

/-- Different owners may interleave. Within one owner the host-supplied
equipped order must agree, and a report cannot add or omit a listener. -/
def exactOrder (p : Proposal) (expected actual : List Listener) : Bool :=
  actual.length == expected.length && actual.all (fun x => x.1 == p.src || x.1 == p.dst) &&
  [p.src,p.dst].all fun i => actual.filter (·.1 == i) == expected.filter (·.1 == i)

theorem complete_audience (p : Proposal) (expected actual : List Listener)
    (ok : exactOrder p expected actual = true) :
    actual.length = expected.length ∧
    ∀ i ∈ [p.src,p.dst], actual.filter (·.1 == i) = expected.filter (·.1 == i) := by
  simp only [exactOrder,Bool.and_eq_true,List.all_eq_true] at ok
  exact ⟨eq_of_beq ok.1.1,fun i h => eq_of_beq (ok.2 i h)⟩

def parentOf (pending : List Pending) (dst : Actor) : Option Nat :=
  (pending.find? (·.proposal.dst == dst)).map (·.report.serial)

theorem same_target_parent (top : Pending) (rest : List Pending) :
    parentOf (top :: rest) top.proposal.dst = some top.report.serial := by
  simp [parentOf]

def accepts (r : Report) (p : Proposal) (serial : Nat) (parent : Option Nat)
    (listeners : List Listener) : Bool :=
  r.serial == serial && r.parent == parent && r.src == p.src && r.dst == p.dst &&
  r.effect == p.effect &&
  (if r.result == .resisted then r.order.isEmpty else exactOrder p listeners r.order)

/-- A consumed charge need not remove the status. Reasons 2 and 6 and
zero input damage never reach SetHitCountToRemoveMark. -/
def markDebit (h : Hit) (keep : Bool) : Except Err Bool := do
  let some fact := h.markCheck | throw .missingBranch
  match fact with
  | .noBroadcast => return false
  | .broadcast nonzero ignored =>
    let some reason := h.reason | throw .missingBranch
    if !nonzero || reason == 2 || reason == 6 then return false
    if keep && !ignored then throw .stale
    return !ignored

def takeMark (u : Fighter) (h : Hit) (keep : Bool) : Except Err Fighter := do
  if !u.has .doubleMark then
    if h.markCheck.isSome then throw .stale
    return if h.removedMark == some true then u.remove .mark else u
  let debit ← markDebit h keep
  let count := u.stacks .doubleMark
  if count != 1 && count != 2 then throw .stale
  if h.removedMark.any (· != (debit && count == 1)) then throw .stale
  if !debit then return u
  if count == 1 then return u.remove .mark
  return {u with statuses := u.statuses.map fun c =>
    if c.tag == .doubleMark then {c with stacks := 1} else c}

end Coop.Combat.BuffOrder
