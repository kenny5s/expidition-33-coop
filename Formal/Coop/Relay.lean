import Coop.Campaign

/-! Observation boundary of State.Matches, Session.Step and CombatInput.Sample.
Finite protocol values are normalized by the parser before these decisions.
Positions use whole centimetres and clocks use nonnegative milliseconds. -/
namespace Coop

inductive Layout | pair | twoHost | twoGuest deriving Repr, DecidableEq
def Layout.hosts : Layout → Nat | .twoHost => 2 | _ => 1
def Layout.guests : Layout → Nat | .twoGuest => 2 | _ => 1

/-- Player numbers start at zero internally, as in XInput. -/
def owns (l : Layout) (side : Side) (p : Nat) : Bool :=
  match side with
  | .host => decide (p < l.hosts)
  | .guest => decide (l.hosts ≤ p ∧ p < l.hosts + l.guests)

theorem exclusive_owner (l : Layout) (p : Nat) (h : p < l.hosts + l.guests) :
    owns l .host p ≠ owns l .guest p := by
  simp [owns, h] <;> omega

theorem no_phantom_pad (l : Layout) (side : Side) (p : Nat) (h : owns l side p = true) :
    p < l.hosts + l.guests ∧ p < 3 := by
  cases l <;> cases side <;> simp [owns, Layout.hosts, Layout.guests] at * <;> omega

namespace Relay

/-- Party positions contain zero-based pad indices after parsing. A name
    never appears in the route decision. Each party slot may independently
    select any real pad in the current two-PC layout. -/
def validSlots (l : Layout) (a b c : Nat) : Bool :=
  decide (a < l.hosts + l.guests ∧ b < l.hosts + l.guests ∧ c < l.hosts + l.guests)

def route (l : Layout) (sender : Side) (seat port : Nat) : Bool :=
  let pad := match sender with | .host => port | .guest => l.hosts + port
  owns l sender pad && pad == seat

theorem routed_once (l sender seat x y)
    (hx : route l sender seat x = true) (hy : route l sender seat y = true) : x = y := by
  cases sender <;> simp [route] at hx hy <;> omega

theorem no_two_pcs (l seat x y)
    (hx : route l .host seat x = true) : route l .guest seat y = false := by
  simp [route,owns] at hx ⊢
  omega

theorem assigned_is_reachable (l : Layout) (seat : Nat) (h : seat < l.hosts + l.guests) :
    ∃ sender port, route l sender seat port = true := by
  by_cases own : seat < l.hosts
  · exact ⟨.host,seat,by simp [route,owns,own]⟩
  · exact ⟨.guest,seat-l.hosts,by simp [route,owns]; omega⟩

/- Once the session has checked both action descriptors, both games must
   echo the other game's opening revision. Revision zero means no echo.
   These decisions authorize relay input, not a native damage callback. -/
namespace Windup

inductive Phase | waiting | active | missed deriving DecidableEq, Repr

structure Ticket where
  phase : Phase
  start : Nat
  peer : Nat
  deriving DecidableEq, Repr

def pairedOpening (a b : Ticket) : Prop := a.peer = b.start ∧ b.peer = a.start
instance (a b) : Decidable (pairedOpening a b) := by unfold pairedOpening; infer_instance

def decision (a b : Ticket) : Nat :=
  if a.phase ≠ .waiting ∨ b.phase = .missed then 0
  else if pairedOpening a b then 2
  else if a.peer = 0 ∧ b.phase = .waiting ∧ (b.peer = 0 ∨ b.peer = a.start) then 1
  else 0

def live (a b : Ticket) : Bool :=
  decide (a.phase = .active ∧ b.phase = .active ∧ pairedOpening a b)

theorem grant_requires_both (a b : Ticket) (grant : decision a b = 2) :
    a.phase = .waiting ∧ b.phase ≠ .missed ∧ a.peer = b.start ∧ b.peer = a.start := by
  unfold decision at grant
  split at grant <;> simp_all [pairedOpening]
  grind

theorem cannot_rebind (a b : Ticket) (h : a.peer ≠ 0) (stale : a.peer ≠ b.start) :
    decision a b = 0 := by simp [decision, pairedOpening, h, stale]

theorem expired (a b : Ticket) (miss : b.phase = .missed) :
    decision a b = 0 ∧ decision b a = 0 ∧ live a b = false ∧ live b a = false := by
  simp [decision, live, miss]

theorem live_symmetric (a b : Ticket) : live a b = live b a := by
  simp [live, pairedOpening, and_comm, and_left_comm, and_assoc]

theorem no_reuse (a b : Ticket) (ok : live a b = true) (next : Nat) (fresh : next ≠ a.start) :
    live { a with start := next } b = false := by
  simp [live, pairedOpening] at ok
  simp [live, pairedOpening, ok.2.2.2, Ne.symm fresh]

end Windup

/- Same map, load and encounter. Observe the reason and critical flag at
   NotifyListeners. Neither game may edit evidence already published. -/
namespace DamageLog

abbrev History := List (Nat × Bool)

def conflict (a b : History) : Bool := decide (¬ (a <+: b ∨ b <+: a))

def resumeWorld (a b : History) (x y : Nat) : Bool := decide (a = b ∧ x = y)

theorem delayed (a extra : History) : conflict a (a ++ extra) = false := by
  simp [conflict]

theorem irreversible (a b tailA tailB : History) (h : conflict a b = true) :
    a ++ tailA ≠ b ++ tailB := by
  have no : ¬ (a <+: b ∨ b <+: a) := of_decide_eq_true h
  intro same
  exact no (List.prefix_or_prefix_of_prefix (List.prefix_append a tailA)
    (same.symm ▸ List.prefix_append b tailB : b <+: a ++ tailA))

theorem critical_split (r : Nat) (a b : History) :
    conflict ((r,true)::a) ((r,false)::b) = true := by
  simp [conflict, List.IsPrefix]

theorem return_requires_both (a b : History) (x y : Nat) :
    resumeWorld a b x y = true ↔ a = b ∧ x = y := by simp [resumeWorld]

end DamageLog

structure Point where
  x : Int
  y : Int
  z : Int
  deriving Repr, DecidableEq

def distanceSq (a b : Point) : Int :=
  (a.x - b.x)^2 + (a.y - b.y)^2 + (a.z - b.z)^2

structure Row where
  actor : Nat
  ko : Bool
  active : Bool
  deriving Repr, DecidableEq

inductive Action
  | wait
  | choose (owner : Nat)
  | act (owner : Nat) (skill : Option Nat) (effect : Int)
  deriving Repr, DecidableEq

structure Battle where
  turn : Nat
  roster : List Row
  action : Action
  deriving Repr, DecidableEq

inductive Scene
  | paused
  | loading
  | explore (leader : Nat) (position : Point)
  | fight (battle : Battle)
  deriving Repr, DecidableEq

structure Frame where
  zone : Nat
  load : Nat
  scene : Scene
  deriving Repr, DecidableEq

def compatible (a b : Frame) : Bool :=
  decide (a.zone = b.zone ∧ a.load = b.load) &&
  match a.scene, b.scene with
  | .explore i x, .explore j y => decide (i = j ∧ distanceSq x y ≤ 2500^2)
  | .fight p, .fight q => decide (p = q ∧ p.action ≠ .wait)
  | _, _ => false

structure Link where
  hasEcho : Bool
  age : Nat
  echoAge : Nat
  padsReady : Bool
  localRevision : Nat
  seenByPeer : Nat
  focused : Bool
  deriving Repr

def usable (l : Link) : Bool :=
  l.hasEcho && decide (l.age ≤ 250 ∧ l.echoAge ≤ 500) &&
    l.padsReady && decide (l.localRevision = l.seenByPeer) && l.focused

def relay (armed : Bool) (l : Link) (a b : Frame) : Bool :=
  armed && usable l && compatible a b

def correct (who : Side) (armed : Bool) (l : Link) (a b : Frame) (excessDelay : Nat) : Bool :=
  decide (who = .guest) && relay armed l a b &&
  match a.scene with
  | .explore .. => decide (excessDelay ≤ 100)
  | _ => true

theorem relay_safety (armed l a b) (h : relay armed l a b = true) :
    armed = true ∧ l.hasEcho = true ∧ l.age ≤ 250 ∧ l.echoAge ≤ 500 ∧
    l.padsReady = true ∧ l.localRevision = l.seenByPeer ∧ l.focused = true ∧
    a.zone = b.zone ∧ a.load = b.load := by
  simp only [relay, usable, compatible, Bool.and_eq_true, decide_eq_true_eq] at h
  grind

theorem no_menu_input (armed l z n b) :
    relay armed l ⟨z,n,.paused⟩ b = false ∧ relay armed l ⟨z,n,.loading⟩ b = false := by
  simp [relay, compatible]

theorem fight_agreement (armed l z n p b)
    (h : relay armed l ⟨z,n,.fight p⟩ b = true) :
    b.scene = .fight p ∧ p.action ≠ .wait := by
  cases hb : b.scene <;> simp [relay, compatible, hb] at h <;> grind

theorem movement_bound (armed l z n p x q y)
    (h : relay armed l ⟨z,n,.explore p x⟩ ⟨z,n,.explore q y⟩ = true) :
    p = q ∧ distanceSq x y ≤ 2500^2 := by
  simpa [relay, compatible] using (show compatible ⟨z,n,.explore p x⟩ ⟨z,n,.explore q y⟩ = true from
    (Bool.and_eq_true _ _ |>.mp h).2)

/-- Exact radial displacement in *quarter* centimetres for a whole-centimetre
gap. The Lua bridge applies this scalar along the three-dimensional offset. -/
def moveQuarters (gap : Nat) : Nat :=
  if 12 < gap ∧ gap ≤ 2500 then min gap 120 else 0

theorem bounded_step (gap : Nat) :
    moveQuarters gap ≤ 120 ∧ moveQuarters gap ≤ 4 * gap ∧
    (0 < moveQuarters gap ↔ 12 < gap ∧ gap ≤ 2500) := by
  unfold moveQuarters
  split <;> omega

/-- At a stationary sample, only a recent overshoot shortens the
distance presented to the Lua follower. Matching and freshness precede
this scalar calculation. This assumes no movement between both samples. -/
def stopTarget (gap age : Nat) (reverse : Bool) : Nat :=
  if reverse && age ≤ 400 then min gap 80 else gap

theorem soft_stop (gap age : Nat) (reverse : Bool) (matched : gap ≤ 2500) :
    let d := stopTarget gap age reverse
    d ≤ gap ∧ moveQuarters d ≤ moveQuarters gap ∧
    (reverse = true → age ≤ 400 → moveQuarters d ≤ 80) ∧
    (gap > 12 → moveQuarters d ≥ 12) ∧
    (reverse = false ∨ age > 400 → d = gap) := by
  cases reverse <;> by_cases h : age ≤ 400 <;>
    simp [stopTarget, moveQuarters, h] <;> (repeat' split) <;> omega

/-- Whole-centimetre model, rounding up after each ideal correction
to a stationary target. -/
def remaining (gap : Nat) := (4 * gap - moveQuarters gap + 3) / 4

theorem contracts (gap : Nat) (h : gap ≤ 2500) :
    remaining gap ≤ gap ∧ (12 < gap → remaining gap + 3 ≤ gap) := by
  unfold remaining moveQuarters
  split <;> omega

def errorBound : Nat → Nat → Nat
  | 0, gap => gap
  | n+1, gap => errorBound n (remaining gap)

theorem settles (ticks gap : Nat) (h : gap ≤ 2500) (time : gap ≤ 12 + 3 * ticks) :
    errorBound ticks gap ≤ 12 := by
  induction ticks generalizing gap with
  | zero => simpa [errorBound] using time
  | succ n ih =>
    have := contracts gap h
    rw [errorBound]
    exact ih (remaining gap) (by omega) (by omega)

theorem correction_authority (who armed l a b delay)
    (h : correct who armed l a b delay = true) :
    who = .guest ∧ relay armed l a b = true ∧
    (∀ p x, a.scene = .explore p x → delay ≤ 100) := by
  simp only [correct, Bool.and_eq_true, decide_eq_true_eq] at h
  refine ⟨h.1.1, h.1.2, ?_⟩
  intro p x hx
  simpa [hx] using h.2

/-- Compose the per-frame decision with the campaign trace theorem. -/
theorem relay_after_load (session seed events side l a b)
    (h : relay (Campaign.ready (Campaign.run (Campaign.init session seed) events) side) l a b = true) :
    let s := Campaign.run (Campaign.init session seed) events
    s.installed = some s.ticket.save ∧ s.hostDone = true ∧ s.guestDone = true ∧ a.load = b.load := by
  have gates := relay_safety _ _ _ _ h
  have agreed := Campaign.ready_agreement _ events side (Campaign.init_sound session seed) gates.1
  exact ⟨agreed.2.2.2.1, agreed.1, agreed.2.1, gates.2.2.2.2.2.2.2.2⟩

/-- One rising face/shoulder edge, after button masking. A pending edge and
a raw button held by the player are distinct inputs. -/
structure Hit where
  zone : Nat
  load : Nat
  turn : Nat
  roster : List Row
  owner : Nat
  skill : Nat
  effect : Int
  deriving Repr, DecidableEq

def Hit.next (h : Hit) : Hit := { h with effect := h.effect + 1 }

structure Tap where
  target : Hit
  atMs : Nat
  deriving Repr, DecidableEq

def buffer (here there : Hit) (prior : Option Hit) (edge : Bool) (now : Nat) : Option Tap :=
  if edge ∧ there = here.next ∧ (prior = some here ∨ prior = some there)
    then some ⟨there,now⟩ else none

/-- Called on a matching sample. The pending edge is consumed or discarded. -/
def consume (pending : Option Tap) (hit : Hit) (now : Nat) : Bool × Option Tap :=
  match pending with
  | none => (false, none)
  | some t => (decide (hit = t.target ∧ t.atMs ≤ now ∧ now ≤ t.atMs + 120), none)

def pulse (start now : Nat) : Bool := decide (start ≤ now ∧ now < start + 24)

theorem buffered_hit (a b prior edge start hit now)
    (h : (consume (buffer a b prior edge start) hit now).1 = true) :
    edge = true ∧ hit = a.next ∧ b = hit ∧ start ≤ now ∧ now ≤ start + 120 := by
  unfold buffer at h
  split at h <;> simp [consume] at h <;> grind

theorem no_repeat (p h n h' n') :
    (consume (consume p h n).2 h' n').1 = false := by
  cases p <;> rfl

theorem pulse_expires (start now : Nat) (h : start + 24 ≤ now) : pulse start now = false := by
  simp [pulse] <;> omega

end Relay
end Coop
