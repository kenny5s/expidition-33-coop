import Coop.Resolution

/-! Live controller ownership, latency and delayed presentation. Display
times are local monotonic milliseconds. No animation path issues inputs. -/
namespace Coop.Prompts
open Room

inductive Activity
  | idle
  | turn (actor : Hero)
  | cue (p : Prompt)
  deriving DecidableEq, Repr

def visibleRoles (s : State) : Activity → List Role
  | .idle => []
  | .turn h => [.hero h]
  | .cue p => roles s p

structure HUD where
  groupAttack : Bool
  owners : List (Role × List Seat)
  latency : List (PC × Option Nat)
  deriving DecidableEq, Repr

/-- None is visibly pending or unavailable. The caller supplies fresh samples. -/
def hud (s : State) (a : Activity) (ms : PC → Option Nat) : HUD :=
  { groupAttack := match a with | .cue p => p.group | _ => false
    owners := (visibleRoles s a).map fun r => (r, controllers s r)
    latency := s.clients.map fun pc => (pc, ms pc) }

theorem every_pc (s a ms) :
    ((hud s a ms).latency.map Prod.fst) = s.clients := by simp [hud,Function.comp_def]

theorem correct_latency (s a ms pc sample) :
    (pc,sample) ∈ (hud s a ms).latency ↔ pc ∈ s.clients ∧ ms pc = sample := by
  simp [hud]
  grind

theorem exact_owners (s a ms role owners) :
    (role,owners) ∈ (hud s a ms).owners ↔
    role ∈ visibleRoles s a ∧ controllers s role = owners := by simp [hud]; grind

theorem accepted_visible {s b t r} (ok : submit s b r = some t) (ms) :
    ∃ seats, (r.role,seats) ∈ (hud s (.cue b.id.window.prompt) ms).owners ∧
      ∃ x ∈ seats, x.pad = r.pad ∧ x.name.isSome = true := by
  have h := (accepted ok).2.1
  simp only [permitted,decide_eq_true_eq] at h
  have access := h.2.2.2.1
  have known := access
  simp [controls, named] at known
  obtain ⟨x,mem,pad,named⟩ := known.2
  exact ⟨_, (exact_owners ..).mpr ⟨h.2.2.1,rfl⟩, x,
    (displayed_iff ..).mpr ⟨mem,by rw [pad]; exact access⟩,pad,named⟩

/-- One-way estimate from a recent p90 RTT. The same rule covers both
defense and attack QTEs. Every PC with a live local owner has zero delay. -/
def headStart (p90 : Nat) : Nat :=
  if p90 / 2 < 16 then 0 else min 120 (p90 / 2)

def offset (s : State) (p : Prompt) (viewer : PC) (p90 : Nat) : Nat :=
  if ∃ r ∈ roles s p, ∃ x ∈ controllers s r, x.pad.pc = viewer
    then 0 else headStart p90

theorem bounded (s p viewer p90) : offset s p viewer p90 ≤ 120 := by
  unfold offset headStart
  split
  · omega
  · split <;> omega

theorem no_owner_delay {s b t r} (ok : submit s b r = some t) (p90) :
    offset s b.id.window.prompt r.sender p90 = 0 := by
  obtain ⟨owners,row,x,mem,eq,_⟩ := accepted_visible ok (fun _ => none)
  obtain ⟨role,rfl⟩ := (exact_owners ..).mp row
  have h := (accepted ok).2.1
  simp only [permitted,decide_eq_true_eq] at h
  exact if_pos ⟨_,role,x,mem,eq ▸ h.2.1.symm⟩

/-- The local defense/attack clock alone decides success. Delivery changes
when the observer sees it. Once a cue is late, the rest of this controller's
track stays deferred. Each new sequence starts with a fresh track. -/
structure Track where
  deferred : Bool := false
  live : List Nat := []
  replay : List Nat := []
  deriving DecidableEq, Repr

def showBeat (t : Track) (beat arrived deadline : Nat) : Track :=
  if t.deferred ∨ deadline < arrived then
    {t with deferred := true, replay := t.replay ++ [beat]}
  else {t with live := t.live ++ [beat]}

theorem suffix_only (t : Track) (held : t.deferred = true) (beat arrival deadline : Nat) :
    (showBeat t beat arrival deadline).deferred = true ∧
    (showBeat t beat arrival deadline).live = t.live ∧
    (showBeat t beat arrival deadline).replay = t.replay ++ [beat] := by
  simp [showBeat,held]

theorem no_lost_beat (t : Track) (beat arrival deadline : Nat) :
    (showBeat t beat arrival deadline).live.length +
      (showBeat t beat arrival deadline).replay.length = t.live.length + t.replay.length + 1 := by
  unfold showBeat
  split <;> simp <;> omega

/-- An agreed slowdown may double the recovery duration. The actual last
receipt still bounds the first presentation time from below. -/
def recovery (base forecast : Nat) := max base (min (2*base) forecast)
def playbackStart (base forecast actual : Nat) := max (recovery base forecast) actual

inductive Speed | original | fit (limitMs : Nat) deriving DecidableEq, Repr

def duration (normal : Nat) : Speed → Nat
  | .original => normal
  | .fit limit => min normal limit

/-- Every character on a given beat shares its original offset. The engine
uses short cues when high compression cannot fit a full animation. -/
def scaled (normal : Nat) (speed : Speed) (atMs : Nat) : Nat :=
  atMs * duration normal speed / normal

/-- Keep every remote reaction on an affected beat together, including
those received before a late teammate. The cut is frozen before dispatch. -/
def groupTime (firstLate : Option Nat) (localOwner : Bool)
    (beat atMs lead start normal : Nat) (speed : Speed) :=
  if localOwner then atMs
  else if firstLate.any (· ≤ beat) then start + scaled normal speed atMs
  else atMs + lead

theorem local_time_unchanged (cut beat atMs lead start normal speed) :
    groupTime cut true beat atMs lead start normal speed = atMs := by simp [groupTime]

theorem remote_beat_together (cut beat atMs lead start normal speed) (late : cut ≤ beat) :
    groupTime (some cut) false beat atMs lead start normal speed =
      start + scaled normal speed atMs := by simp [groupTime,late]

def stretch (inputOpen : Bool) (elapsed start base forecast : Nat) : Bool :=
  !inputOpen && decide (start ≤ elapsed ∧ elapsed < start + recovery base forecast ∧
    0 < base ∧ base < recovery base forecast)

theorem only_in_recovery {inputOpen elapsed start base forecast}
    (h : stretch inputOpen elapsed start base forecast = true) :
    inputOpen = false ∧ start ≤ elapsed ∧ elapsed < start + recovery base forecast ∧
    0 < base ∧ base < recovery base forecast := by
  simpa [stretch] using h

theorem recovery_bound (base forecast : Nat) :
    base ≤ recovery base forecast ∧ recovery base forecast ≤ 2*base := by
  unfold recovery
  omega

theorem never_early (base forecast actual : Nat) :
    actual ≤ playbackStart base forecast actual := Nat.le_max_right ..

theorem original_timing {normal : Nat} (positive : 0 < normal) (atMs : Nat) :
    scaled normal .original atMs = atMs := by
  simp [scaled, duration, Nat.mul_div_cancel _ positive]

theorem ordered (normal speed) {a b} (h : a ≤ b) :
    scaled normal speed a ≤ scaled normal speed b :=
  Nat.div_le_div_right (Nat.mul_le_mul_right _ h)

theorem within_window {normal atMs} (pos : 0 < normal) (inside : atMs ≤ normal) (limitMs) :
    scaled normal (.fit limitMs) atMs ≤ limitMs := by
  have h := ordered normal (.fit limitMs) inside
  have last : scaled normal (.fit limitMs) normal = min normal limitMs := by
    simp [scaled, duration, Nat.mul_div_cancel_left _ pos]
  rw [last] at h
  exact Nat.le_trans h (Nat.min_le_right _ _)

/-- Missing callbacks do not become successful just because recovery ended.
For a silent cue, the adapter can acknowledge sound on dispatch. -/
structure PlayedCue where
  serial : Nat
  issued : Nat
  picture : Option Nat
  sound : Option Nat
  deriving DecidableEq, Repr

def PlayedCue.done (c : PlayedCue) (elapsed : Nat) : Bool :=
  match c.picture, c.sound with
  | some p, some s => decide (c.issued ≤ p ∧ p ≤ elapsed ∧ c.issued ≤ s ∧ s ≤ elapsed)
  | _, _ => false

theorem callbacks_required {c : PlayedCue} {t : Nat} (ok : c.done t = true) :
    ∃ p s, c.picture = some p ∧ c.sound = some s ∧
      c.issued ≤ p ∧ p ≤ t ∧ c.issued ≤ s ∧ s ≤ t := by
  unfold PlayedCue.done at ok
  split at ok
  · rename_i p s hp hs
    exact ⟨p,s,hp,hs,of_decide_eq_true ok⟩
  · contradiction

/-- Distinct from accepting the plan. Each PC now confirms its local track
is ready for the release tick of the same committed batch. -/
structure Finished where
  pc : PC
  id : Key
  answers : List Report
  elapsed : Nat
  played : List PlayedCue
  deriving DecidableEq, Repr

structure Tail where
  base : Nat
  forecast : Nat
  lastReceipt : Nat
  original : Nat
  speed : Speed
  cues : List Nat
  deriving Repr

def Tail.releaseAt (t : Tail) :=
  playbackStart t.base t.forecast t.lastReceipt + duration t.original t.speed

/-- This is permission to advance, not a verdict that a counter was earned.
The host's native combat rule still selects the follow-up. -/
def release (s : State) (log : Log) (batch : Batch) (sender elapsed : Nat)
    (tail : Tail) (now : Nat) (ready : List Finished) : Option Log :=
  if tail.releaseAt ≤ now ∧
      (tail.original = 0 ∨ 0 < duration tail.original tail.speed) ∧
      ∀ pc ∈ s.clients, ∃ f ∈ ready, f.pc = pc ∧ f.id = batch.id ∧
        f.answers = batch.answers s ∧ f.elapsed ≤ now ∧
        f.played.map PlayedCue.serial = tail.cues ∧ ∀ c ∈ f.played, c.done f.elapsed = true then
    commit s log batch sender elapsed
  else none

theorem release_safe {s log batch sender elapsed tail now ready next}
    (ok : release s log batch sender elapsed tail now ready = some next) :
    commit s log batch sender elapsed = some next ∧
    tail.lastReceipt + duration tail.original tail.speed ≤ now ∧
    ∀ pc ∈ s.clients, ∃ f ∈ ready, f.pc = pc ∧ f.id = batch.id ∧
        f.answers = batch.answers s ∧ f.elapsed ≤ now ∧
        f.played.map PlayedCue.serial = tail.cues ∧ ∀ c ∈ f.played, c.done f.elapsed = true := by
  unfold release at ok
  split at ok
  · rename_i h
    exact ⟨ok, Nat.le_trans (Nat.add_le_add_right (never_early ..) _) h.1, h.2.2⟩
  · contradiction

end Coop.Prompts
