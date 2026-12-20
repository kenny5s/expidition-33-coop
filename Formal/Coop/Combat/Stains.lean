import Lean.Data.Json

/-! Lune's queue and persistent effects. Stains are kept in receipt order.
All draws, including ties, come from the ordered host replay. -/
namespace Coop.Combat

inductive Stain | earth | fire | ice | lightning | light | dark deriving Repr, DecidableEq

def elements : List Stain := [.ice,.fire,.lightning,.earth]

def genesisReady (xs : List Stain) : Bool :=
  xs.length == 4 && (elements.filter (fun s => !xs.contains s)).length ≤ xs.count .light

theorem genesis_needs_four {xs} (ok : genesisReady xs = true) : xs.length = 4 := by
  simp [genesisReady] at ok
  exact ok.1

theorem genesis_light_budget {xs} (ok : genesisReady xs = true) :
    (elements.filter (fun s => !xs.contains s)).length ≤ xs.count .light := by
  simp [genesisReady] at ok
  simpa using ok.2

def dominant (xs : List Stain) (s : Stain) : Bool :=
  if xs.isEmpty then s == .fire
  else xs.contains s && xs.all fun t => xs.count t ≤ xs.count s

theorem dominant_max {xs s} (ok : dominant xs s = true) (t : Stain) (member : t ∈ xs) :
    xs.count t ≤ xs.count s := by
  unfold dominant at ok
  split at ok
  · rename_i empty
    simp at empty
    simp [empty] at member
  · simp at ok
    exact ok.2 t member

/-- A full queue needs an observed slot to flush. Flushing never emits
a consumption callback. -/
def appendStain (xs : List Stain) (s : Stain) (slot : Option Nat) : Option (List Stain) :=
  match slot with
  | none => if xs.length < 4 then some (xs ++ [s]) else none
  | some i => if xs.length == 4 && i < 4 then some (xs.eraseIdx i ++ [s]) else none

theorem queue_bound {xs s slot ys} (ok : appendStain xs s slot = some ys) :
    ys.length ≤ 4 ∧ ys.getLast? = some s := by
  cases slot <;> simp [appendStain] at ok <;> rcases ok with ⟨h,rfl⟩ <;>
    simp [List.length_eraseIdx] <;> grind

def mayhemPercent : Nat → Option Nat
  | 1 => some 115 | 2 => some 150 | 3 => some 200 | 4 => some 300 | _ => none

def thunderCount (successes : Nat) := 2 + 2 * min successes 2

theorem thunder_range (q : Nat) : 2 ≤ thunderCount q ∧ thunderCount q ≤ 6 := by
  unfold thunderCount
  omega

/-- A critical bonus strike never rolls another bonus. -/
def bonusStrike (connected critical : Option Bool) : Option Bool :=
  match connected,critical with
  | some true,some c => some c
  | some false,some true => none
  | some false,_ => some false
  | _,_ => none

theorem bonus_needs_critical {contact crit} (ok : bonusStrike contact crit = some true) :
    contact = some true ∧ crit = some true := by
  cases contact <;> cases crit <;> simp [bonusStrike] at * <;>
    split at ok <;> simp_all

structure StainHistory where
  ordinary : Nat := 0
  boosted : Nat := 0
  eachAtStart : Bool := false
  deriving DecidableEq, Repr

def StainHistory.play (h : StainHistory) (charged mayhem : Bool) : StainHistory :=
  {h with
    ordinary := if charged || mayhem then 0 else h.ordinary+1
    boosted := if charged then min 5 (h.boosted+1) else 0}

theorem streak_cap (h : StainHistory) (b m : Bool) :
    (h.play b m).boosted ≤ 5 ∧ (h.play b m).ordinary * (h.play b m).boosted = 0 := by
  cases b <;> simp [StainHistory.play] <;> omega

theorem mayhem_resets (h : StainHistory) (b) : (h.play b true).ordinary = 0 := by
  simp [StainHistory.play]

inductive Spell | typhoon | quake | storm | rage deriving Repr, DecidableEq
inductive Moment | start | finish | reaction deriving Repr, DecidableEq

structure FieldEffect where
  id : Nat
  source : Nat
  holder : Nat
  kind : Spell
  enhanced : Bool
  remaining : Option Nat
  serial : Nat := 0
  pending : Nat := 0
  deriving Repr, DecidableEq

def Spell.duration (kind : Spell) (boost : Bool) : Option Nat :=
  match kind with
  | .storm => some 3
  | .rage => none
  | .typhoon | .quake => some (if boost then 5 else 3)

def FieldEffect.accepts (f : FieldEffect) (m : Moment) (serial : Nat) : Bool :=
  serial == f.serial && f.remaining != some 0 &&
    (if f.kind == .storm then (m == .finish && f.pending == 0) || (m == .reaction && f.pending > 0) else m == .start)

def FieldEffect.advance (f : FieldEffect) (m : Moment) : Option FieldEffect :=
  let next := {f with serial := f.serial+1}
  if m == .reaction then some {next with pending := f.pending-1} else
    match f.remaining with
    | none => some next
    | some n => if n ≤ 1 then none else some {next with remaining := some (n-1)}

theorem pulse_once {f g : FieldEffect} {m} (ok : f.advance m = some g) (m' : Moment) :
    g.accepts m' f.serial = false := by
  unfold FieldEffect.advance at ok
  dsimp only at ok
  split at ok
  · cases ok
    simp [FieldEffect.accepts]
  · split at ok
    · cases ok
      simp [FieldEffect.accepts]
    · split at ok <;> cases ok <;> simp [FieldEffect.accepts]

theorem no_unearned_reaction (f : FieldEffect) (n : Nat) (empty : f.pending = 0) :
    f.accepts .reaction n = false := by
  simp [FieldEffect.accepts,empty]

theorem last_pulse_expires (f : FieldEffect) (m) (last : f.remaining = some 1)
    (tick : m ≠ .reaction) : f.advance m = none := by
  simp [FieldEffect.advance,last,tick]

theorem response_preserves_duration {f g : FieldEffect} (ok : f.advance .reaction = some g) :
    g.remaining = f.remaining := by
  simp [FieldEffect.advance] at ok
  rw [← ok]

end Coop.Combat
