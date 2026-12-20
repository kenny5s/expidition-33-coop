import Lean.Data.Json

/-! Nine positions, five masks. Two positions with the same mask need not
have the same successor. The initial position and orientation come from the host. -/
namespace Coop.Combat

inductive Mask | agile | balanced | caster | heavy | almighty deriving Repr, DecidableEq, Lean.FromJson

structure Wheel where
  slot : Fin 9
  reversed : Bool := false
  deriving DecidableEq, Repr

def Wheel.mask (w : Wheel) : Mask :=
  match (if w.reversed then 8 - w.slot.val else w.slot.val) with
  | 0 | 1 => .balanced
  | 2 | 3 => .heavy
  | 4 => .almighty
  | 5 | 6 => .caster
  | _ => .agile

def Wheel.spin (w : Wheel) (bySteps : Int) : Wheel :=
  let n := (Int.ofNat w.slot.val + bySteps) % 9
  {w with slot := ⟨n.toNat, by omega⟩}

/-- OverrideCurrentMask uses the first index of the mask in the current list. -/
def Wheel.force (w : Wheel) (m : Mask) : Wheel :=
  let i : Fin 9 := match m with
    | .balanced => if w.reversed then 7 else 0
    | .heavy => if w.reversed then 5 else 2
    | .almighty => 4
    | .caster => if w.reversed then 2 else 5
    | .agile => if w.reversed then 0 else 7
  {w with slot := i}

theorem wheel_force_mask (w : Wheel) (m : Mask) : (w.force m).mask = m := by
  rcases w with ⟨i,rev⟩
  cases rev <;> cases m <;> rfl

theorem wheel_period (w : Wheel) (n : Int) : w.spin (n+9) = w.spin n := by
  simp [Wheel.spin,← Int.add_assoc]

theorem wheel_round_trip (w : Wheel) (n : Int) : (w.spin n).spin (-n) = w := by
  rcases w with ⟨⟨i,hi⟩,rev⟩
  simp [Wheel.spin]
  omega

theorem same_mask_different_next :
    (Wheel.mk 0 false).mask = (Wheel.mk 1 false).mask ∧
    ((Wheel.mk 0 false).spin 1).mask ≠ ((Wheel.mk 1 false).spin 1).mask := by decide

structure MaskSkill where
  required : Mask
  advance : Nat
  /-- Ordinary upgraded damage in percent. Conditional buffs are separate. -/
  boostedDamage : Nat
  deriving Repr, DecidableEq, Lean.FromJson

def MaskSkill.enhanced (s : MaskSkill) (w : Wheel) :=
  w.mask == s.required || w.mask == .almighty

theorem almighty_enhances (s : MaskSkill) (w : Wheel) :
    s.enhanced (w.force .almighty) = true := by simp [MaskSkill.enhanced,wheel_force_mask]

def bloodSwordHP (hp : Nat) := max 1 ((hp+5)/10)

theorem blood_sword_survives (hp : Nat) (alive : hp > 0) :
    1 ≤ bloodSwordHP hp ∧ bloodSwordHP hp ≤ hp := by unfold bloodSwordHP; omega

end Coop.Combat
