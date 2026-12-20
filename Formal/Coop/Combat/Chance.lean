import Coop.Combat.Modifiers

/-! Match each draw to one callback. The owner of the shared replay supplies
observations in game order. No client samples independent randomness. -/
namespace Coop.Combat

inductive DrawResult
  /-- A normalized draw on [0,1], represented exactly as a ratio. -/
  | sample (numerator denominator : Nat)
  /-- A native branch with no reliable published probability. -/
  | fired (success : Bool)
  | position (slot : Fin 9)
  deriving Repr, DecidableEq

structure DrawReport where
  serial : Nat
  source : Actor
  target : Actor
  passive : Nat
  result : DrawResult
  deriving Repr, DecidableEq

def DrawReport.matches (d : DrawReport) (n src target id : Nat) : Bool :=
  d.serial == n && d.source == src && d.target == target && d.passive == id

theorem no_reused_draw (d : DrawReport) (i t p) :
    d.matches (d.serial + 1) i t p = false := by simp [DrawReport.matches]

inductive DrawDecision
  | skip
  | apply (amount : Nat)
  | deferMark
  | land (slot : Fin 9)
  deriving Repr, DecidableEq

/-- The status-shot parent compares inclusively, the dodge parent strictly.
For Free Aim the activation script overwrites class defaults with balance
rows. A delayed Mark must wait for its own continuation. -/
def decideDraw (kind : DrawKind) (amount : Nat) (result : DrawResult) :
    Except Err DrawDecision := do
  let fire := fun (ok : Bool) => if ok then DrawDecision.apply amount else .skip
  match kind,result with
  | .shot,.sample n d | .evade,.sample n d | .weakPoint,.sample n d =>
    if d == 0 || d < n then throw .stale
    if kind == .shot then return fire (decide (4*n ≤ d))
    if kind == .evade then return fire (decide (4*n < d))
    return fire (decide (10*n < 3*d))
  | .native,.fired ok | .whilePowerful,.fired ok => return fire ok
  | .aim20,.sample n d | .aim33,.sample n d | .aimMark,.sample n d =>
    if d == 0 || d < n then throw .stale
    let percent := if kind == .aim33 then 33 else 20
    if 100*n > percent*d then return .skip
    return if kind == .aimMark then .deferMark else .apply amount
  | .delayedMark,.fired ok => return if ok then .deferMark else .skip
  | .slot,.position slot => return .land slot
  | _,_ => throw .stale

theorem different_quarter_boundaries (amount : Nat) :
    decideDraw .shot amount (.sample 1 4) = .ok (.apply amount) ∧
    decideDraw .evade amount (.sample 1 4) = .ok .skip := by exact ⟨rfl,rfl⟩

theorem free_aim_cutoff (n : Nat) :
    decideDraw .aim20 n (.sample 1 5) = .ok (.apply n) ∧
    decideDraw .aim20 n (.sample 21 100) = .ok .skip := by exact ⟨rfl,rfl⟩

theorem no_immediate_mark (n) :
    decideDraw .delayedMark n (.fired true) = .ok .deferMark := rfl

end Coop.Combat
