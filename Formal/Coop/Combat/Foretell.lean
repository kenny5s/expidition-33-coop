import Lean.Data.Json

/-! Sciel's persistent battle state. Host inputs include effective stack
limits, phase boundaries, shuffle order and card draws. No local RNG. -/
namespace Coop.Combat

inductive Card | fool | justice | chariot | death | tower | empress deriving Repr, DecidableEq

inductive Talent
  | healApply | burnThird | burnOnSpend | markOnSpend | keepStacks
  | doubleCharge | extend | extendOrPower | stopMoon | balance
  | twilightCrit | twilightAim | twilightBurn | dark | keepMark | moonCrit
  | sunMax | healMoon | curse | tower | deathEmpress | justiceChariot | foolTower
  | extraSunAP | baseSpend | aimSpend | burnInstead | moonBurn | rawSunDebit | sunAttack | aimCharges
  | onFourth | consumeAP | sunHit | healTurn
  deriving Repr, DecidableEq, Lean.FromJson

structure Cycle where
  /-- Current effective limit, supplied for this phase. -/
  limit : Nat
  turns : Nat := 0
  /-- Stored damage increase in percentage points. -/
  bonus : Nat := 0
  consumed : Nat := 0
  applied : Nat := 0
  balanced : Bool := false
  /-- The fourth-hit counter advances once per distinct host frame this turn. -/
  hitCount : Nat := 0
  lastFrame : Option Nat := none
  card : Option Card := none
  deriving Repr, DecidableEq

def Cycle.record (c : Cycle) (frame : Nat) : Option (Cycle × Bool) :=
  if c.lastFrame.any (· > frame) then none
  else if c.lastFrame == some frame then some (c,false)
  else some ({c with lastFrame := some frame,hitCount := c.hitCount+1},(c.hitCount+1)%4 == 0)

theorem same_frame_once (c : Cycle) (f : Nat) :
    ({c with lastFrame := some f} : Cycle).record f =
      some ({c with lastFrame := some f},false) := by simp [Cycle.record]

def Cycle.active (c : Cycle) : Bool := c.turns > 0

def Cycle.valid (c : Cycle) : Bool :=
  decide (0 < c.limit ∧ c.limit ≤ 20 ∧ (c.turns = 0 → c.bonus = 0) ∧
    (c.balanced = true → c.turns = 0))

def Cycle.enter (c : Cycle) (sun moon turns limit : Nat) (ts : List Talent) : Option Cycle :=
  if !c.valid || c.active || ts.contains .balance || sun == 0 || moon == 0 || turns == 0 then none
  else
    let next := {c with
        limit,balanced := false,bonus := 25*(sun+moon),
        turns := turns + (if ts.contains .extend then 1 else 0)}
    if next.valid then some next else none

def Cycle.tick (c : Cycle) (afterLimit : Nat) : Option Cycle :=
  if !c.active || !c.valid then none else
    let next := {c with
        turns := c.turns-1,limit := afterLimit,
        bonus := if c.turns == 1 then 0 else c.bonus}
    if next.valid then some next else none

def Cycle.extend (c : Cycle) (amount : Nat) : Cycle :=
  if c.active then {c with turns := c.turns+amount} else c

theorem entered_bonus {c next : Cycle} {sun moon turns limit ts}
    (ok : c.enter sun moon turns limit ts = some next) :
    next.valid = true ∧ next.bonus = 25*(sun+moon) ∧ next.consumed = c.consumed := by
  unfold Cycle.enter at ok
  split at ok
  · contradiction
  · dsimp only at ok
    split at ok <;> split at ok <;> cases ok <;> exact ⟨by assumption,rfl,rfl⟩

theorem no_reentry {c : Cycle} (h : c.active = true) (sun moon turns limit ts) :
    c.enter sun moon turns limit ts = none := by simp [Cycle.enter,h]

theorem no_unpaired_entry (c : Cycle) (n turns limit ts) :
    c.enter n 0 turns limit ts = none ∧ c.enter 0 n turns limit ts = none := by
  simp [Cycle.enter]

theorem expired_bonus {c next : Cycle} {limit} (last : c.turns = 1)
    (tick : c.tick limit = some next) : next.turns = 0 ∧ next.bonus = 0 := by
  simp [Cycle.tick,last,Cycle.active] at tick
  rw [← tick.2.2]
  exact ⟨rfl,rfl⟩

def stackCredit (limit current amount : Nat) : Nat := min amount (limit-current)

theorem stack_bounds {limit current : Nat} (ok : current ≤ limit) (n : Nat) :
    current + stackCredit limit current n ≤ limit ∧ stackCredit limit current n ≤ n := by
  unfold stackCredit
  omega

/-- Removal and credited consumption are distinct. In protected Twilight
a report must specify how much the native callback credited. -/
def settleStacks (current requested : Nat) (keep : Bool) (reported : Option Nat) :
    Option (Nat × Nat) := do
  let possible := min current requested
  if keep && possible > 0 then
    let some n := reported | none
    if n > possible then none else some (current,n)
  else
    if reported.any (· != possible) then none else some (current-possible,possible)

theorem protected_waits {current requested : Nat} (available : current > 0) (want : requested > 0) :
    settleStacks current requested true none = none := by
  have h : min current requested > 0 := by omega
  simp [settleStacks,h]

theorem debit_conserves (current requested : Nat) :
    let n := min current requested
    settleStacks current requested false none = some (current-n,n) ∧ current-n+n = current := by
  simp [settleStacks]
  omega

theorem retained_preserves (n requested reported left paid)
    (ok : settleStacks n requested true reported = some (left,paid)) :
    left = n ∧ paid ≤ min n requested := by
  cases reported <;> simp [settleStacks] at ok <;>
    (repeat' split at ok) <;> simp_all <;> omega

def allowedCard (ts : List Talent) (c : Card) : Bool :=
  (!ts.contains .deathEmpress || c == .death || c == .empress) &&
  (!ts.contains .justiceChariot || c == .justice || c == .chariot) &&
  (!ts.contains .foolTower || c == .fool || c == .tower)

/-- AP is divided equally before the individual recipient caps. The host
supplies the permutation receiving the remainder. -/
def share (total size index : Nat) := total / size + (if index < total % size then 1 else 0)

theorem shares_conserve (total size : Nat) (positive : size > 0) :
    (total % size) * (total / size + 1) + (size - total % size) * (total / size) = total := by
  have h := Nat.mod_lt total positive
  rw [Nat.mul_add, Nat.mul_one, Nat.sub_mul]
  have le := Nat.mul_le_mul_right (total / size) (Nat.le_of_lt h)
  have eq := Nat.mod_add_div total size
  omega

theorem shares_fair (n k i j) : share n k i ≤ share n k j + 1 := by
  unfold share
  split <;> split <;> omega

end Coop.Combat
