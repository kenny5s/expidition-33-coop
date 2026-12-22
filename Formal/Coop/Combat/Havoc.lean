import Coop.Combat.Listeners
import Coop.Rolls

/-! Critical Havoc on build 23765773. The caller provides the actual listener
instance, invocation order and field values at entry. The native engine can
still sample an unused random value before inspecting the preset flag. -/
namespace Coop.Combat.Havoc

structure Damage where
  source : Nat
  editState : Nat
  preset : Bool
  deriving DecidableEq, Repr

structure Result where
  slot : Listeners.Slot
  requested : Bool
  preset : Bool
  deriving DecidableEq, Repr

/-- ProcessAttackElement consumes the charge even on a rejected setter.
The Blueprint supports just four edit states. Do not predict other states. -/
def process (slot : Listeners.Slot) (d : Damage) : Option Result :=
  if slot.kind != .critical || d.editState >= 4 then none else
  let force := d.source == slot.actor && slot.memory.armed
  let memory := if force then {slot.memory with armed := false} else slot.memory
  some ⟨{slot with memory},force,d.preset || (force && d.editState == 2)⟩

theorem callback (slot : Listeners.Slot) (d : Damage) (r : Result)
    (ok : process slot d = some r) :
    Listeners.step .critical slot.memory {owner := slot.actor} (.element d.source) =
      some (r.slot.memory, if r.requested then [.forceCritical] else []) := by
  unfold process at ok
  split at ok <;> try contradiction
  cases ok
  change (if d.source == slot.actor && slot.memory.armed then
      some ({slot.memory with armed := false},[Listeners.Request.forceCritical]) else some (slot.memory,[])) = _
  split <;> simp_all

/-- Only use this prediction if the observed flag still matches after
affinities and the other damage listeners. Presets bypass the threshold
comparison. The shared stream counts only actual threshold comparisons. -/
def compareRoll (r : Result) (observed : Bool) (seed : Nat) (history : List String)
    (key : String) (threshold scale : Nat) : Option (Bool × List String) :=
  if observed != r.preset then none
  else if r.preset then some (true,history)
  else if scale == 0 || threshold > 100*scale || history.length >= 4096 ||
      seed >= Rolls.modulus then none
  else some (Rolls.critical (Rolls.sample seed history key) threshold scale,history ++ [key])

theorem armed_by_kill (m : Listeners.Memory) (actor : Nat) :
    Listeners.step .critical m {owner := actor} .kill = some ({m with armed := true},[]) := by
  rfl

theorem charged_owner (actor : Nat) (m : Listeners.Memory) (preset : Bool) :
    process ⟨actor,.critical,{m with armed := true}⟩ ⟨actor,2,preset⟩ =
      some ⟨⟨actor,.critical,{m with armed := false}⟩,true,true⟩ := by
  simp [process]

theorem locked_owner (actor : Nat) (m : Listeners.Memory) (preset : Bool) :
    process ⟨actor,.critical,{m with armed := true}⟩ ⟨actor,3,preset⟩ =
      some ⟨⟨actor,.critical,{m with armed := false}⟩,true,preset⟩ := by
  simp [process]

theorem other_preserves (actor source : Nat) (m : Listeners.Memory) (preset : Bool)
    (other : source ≠ actor) :
    process ⟨actor,.critical,m⟩ ⟨source,2,preset⟩ =
      some ⟨⟨actor,.critical,m⟩,false,preset⟩ := by
  simp [process,other]

theorem preset_skips_draw (r : Result) (preset : r.preset = true)
    (seed history key threshold scale) :
    compareRoll r true seed history key threshold scale = some (true,history) := by
  simp [compareRoll,preset]

theorem intervening_change_holds (r : Result) (seed history key threshold scale) :
    compareRoll r (!r.preset) seed history key threshold scale = none := by
  cases h : r.preset <;> simp [compareRoll,h]

end Coop.Combat.Havoc
