import Lean.Data.Json

/-! Verso's meter. The host supplies the point thresholds and ceiling for
this fight. Native rank codes run from 1 (D) through 5 (S). -/
namespace Coop.Combat

inductive Rank | d | c | b | a | s deriving Repr, DecidableEq

def Rank.code : Rank → Nat
  | .d => 1 | .c => 2 | .b => 3 | .a => 4 | .s => 5

def Rank.read : Nat → Option Rank
  | 1 => some .d | 2 => some .c | 3 => some .b | 4 => some .a | 5 => some .s
  | _ => none

theorem Rank.roundTrip (r : Rank) : Rank.read r.code = some r := by cases r <;> rfl

def Rank.step (r : Rank) (up : Bool) : Rank :=
  match r,up with
  | .d,true | .b,false => .c
  | .c,true | .a,false => .b
  | .b,true | .s,false => .a
  | .a,true | .s,true => .s
  | _,_ => .d

def Rank.bonus : Rank → Nat
  | .d => 0 | .c => 25 | .b => 50 | .a => 100 | .s => 200

structure Bands where
  c : Nat
  b : Nat
  a : Nat
  s : Nat
  cap : Nat
  deriving Repr, DecidableEq

def Bands.ordered (t : Bands) : Bool :=
  decide (0 < t.c ∧ t.c < t.b ∧ t.b < t.a ∧ t.a < t.s ∧ t.s ≤ t.cap)

def Bands.start (t : Bands) : Rank → Nat
  | .d => 0 | .c => t.c | .b => t.b | .a => t.a | .s => t.s

def Bands.classify (t : Bands) (points : Nat) : Rank :=
  if points < t.c then .d else if points < t.b then .c else
  if points < t.a then .b else if points < t.s then .a else .s

theorem Bands.exact {t : Bands} (ok : t.ordered = true) (r : Rank) :
    t.classify (t.start r) = r := by
  simp [ordered] at ok
  cases r <;> simp only [classify,start] <;> (repeat' split) <;> first | rfl | omega

structure Meter where
  bands : Bands
  points : Nat
  deriving Repr, DecidableEq

def Meter.valid (m : Meter) := m.bands.ordered && decide (m.points ≤ m.bands.cap)
def Meter.rank (m : Meter) := m.bands.classify m.points
def Meter.gain (m : Meter) (n : Nat) := {m with points := min m.bands.cap (m.points+n)}
def Meter.lose (m : Meter) (n : Nat) := {m with points := m.points-n}
def Meter.select (m : Meter) (r : Rank) := {m with points := m.bands.start r}

/-- Stay in the same band without discarding progress at either limit. -/
def Meter.step (m : Meter) (up : Bool) :=
  let r := m.rank.step up
  if r == m.rank then m else m.select r

theorem Meter.gain_bounds {m : Meter} (ok : m.valid = true) (n : Nat) :
    m.points ≤ (m.gain n).points ∧ (m.gain n).valid = true := by
  simp [valid,gain] at *
  exact ⟨by omega,ok.1,by omega⟩

theorem Meter.loss_bounds {m : Meter} (ok : m.valid = true) (n : Nat) :
    (m.lose n).points ≤ m.points ∧ (m.lose n).valid = true := by
  simp [valid,lose] at *
  exact ⟨ok.1,by omega⟩

theorem Meter.select_rank {m : Meter} (ok : m.valid = true) (r : Rank) :
    (m.select r).rank = r := by
  exact Bands.exact (Bool.and_eq_true _ _ |>.mp ok).1 r

theorem Meter.step_rank {m : Meter} (ok : m.valid = true) (up : Bool) :
    (m.step up).rank = m.rank.step up := by
  simp only [step]
  split
  · rename_i h
    exact (eq_of_beq h).symm
  · exact select_rank ok _

inductive Perk
  | defense | onlyD | critS | burnPower | sealed | surviveA | surviveS
  | minC | noLoss | oneLost | halfLost | powerlessGuard
  | counter | base | aim | parry | dodge | turn | twice | perBurn
  | critical | burning | powerful | powerless
  deriving Repr, DecidableEq, Lean.FromJson

inductive GainKind | base | aim | counter | parry | dodge | turn | skill | bonus
  deriving Repr, DecidableEq

structure Gain where
  kind : GainKind
  amount : Nat
  deriving Repr, DecidableEq

def Meter.damageLoss (m : Meter) (ps : List Perk) (raw : Nat) (powerless : Bool) : Meter :=
  if raw == 0 || ps.contains .noLoss || (powerless && ps.contains .powerlessGuard) then m else
  let n := if ps.contains .oneLost then 1 else if ps.contains .halfLost then raw/2 else raw
  let floor := if ps.contains .minC then min m.points m.bands.c else 0
  {m with points := max floor (m.points-n)}

theorem Meter.loss_never_gains (m : Meter) (ps raw powerless) :
    (m.damageLoss ps raw powerless).points ≤ m.points := by
  unfold damageLoss
  split
  · exact Nat.le_refl _
  · simp only
    split <;> omega

theorem Meter.preserve_C (m : Meter) (ps raw powerless) (perk : ps.contains Perk.minC = true)
    (above : m.bands.c ≤ m.points) :
    m.bands.c ≤ (m.damageLoss ps raw powerless).points := by
  unfold damageLoss
  split
  · exact above
  · simp only
    omega

def Rank.saves (r : Rank) (ps : List Perk) : Bool :=
  (ps.contains .surviveA && r.code ≥ 4) || (ps.contains .surviveS && r == .s)

theorem Rank.low_no_save (r : Rank) (low : r.code < 4) (ps : List Perk) :
    r.saves ps = false := by
  cases r <;> simp [code,saves] at *

end Coop.Combat
