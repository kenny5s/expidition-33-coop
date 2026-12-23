namespace Coop.SharedControl

/-- Abstract keys stand for locally observed identities, not network object references.
The result key includes the ordered damage history, last turn and result kind. -/
inductive Surface where
  | explore (leader : Nat)
  | menu (page : Nat)
  | cinema (sequenceId : Nat)
  | dialogue (speaker : Nat)
  | results (kind : Nat)
  | choose (trial turn actor : Nat)
  deriving DecidableEq, Repr

structure View where
  world : Nat
  load : Nat
  encounter : Nat
  outcome : Nat
  screen : Surface
  deriving DecidableEq, Repr

/-- Guest revisions are local to one game thread. Both grant and echo use
the guest's clock. Previously sampled input is invalid after re-entry. -/
def fresh (first current receipt : Nat) : Bool := decide
  (0 < first ∧ first ≤ receipt ∧ receipt ≤ current ∧ current ≤ receipt + 6)

structure Lease where
  observed : View
  first : Nat
  latest : Nat
  deriving Repr

def offer (host guest : View) (revision : Nat) (prior : Option Lease) : Option Lease :=
  if host = guest ∧ 0 < revision then
    let first := match prior with
      | some p => if p.observed = guest then p.first else revision
      | none => revision
    some ⟨guest, first, revision⟩
  else none

def authorize (s : Option Lease) (receipt : Nat) : Bool :=
  match s with
  | none => false
  | some p => fresh p.first p.latest receipt

theorem requires_host (h g : View) (n receipt : Nat) (p : Option Lease)
    (ok : authorize (offer h g n p) receipt = true) : h = g := by
  by_cases eq : h = g
  · exact eq
  · simp [offer, eq, authorize] at ok

theorem expired (s : Lease) (r : Nat) (late : r + 6 < s.latest) :
    authorize (some s) r = false := by
  simp [authorize, fresh]
  omega

theorem new_screen_needs_new_receipt (s : Lease) (g : View) (r n : Nat)
    (different : s.observed ≠ g) (old : r < n) :
    authorize (offer g g n (some s)) r = false := by
  have pos : 0 < n := by omega
  simp [offer, pos, different, authorize, fresh]
  omega

theorem after_interruption (g : View) (r n : Nat) (old : r < n) :
    authorize (offer g g n none) r = false := by
  have pos : 0 < n := by omega
  simp [offer, pos, authorize, fresh]
  omega

inductive Input where
  | navigate (page : View)
  | reaction (assigned : List Nat)
  deriving Repr

/-- Seats start at one. Only seat one belongs to the host navigator.
Reaction assignment is a separate agreement made by the combat layer. -/
def routes (s : Option Lease) (receipt seat : Nat) : Input → Bool
  | .navigate page => match s with
    | none => false
    | some p => decide (seat = 1 ∧ p.observed = page) && authorize s receipt
  | .reaction assigned => assigned.contains seat

theorem no_guest_navigation (s : Option Lease) (receipt seat : Nat) (v : View)
    (guest : 1 < seat) : routes s receipt seat (.navigate v) = false := by
  have h : seat ≠ 1 := by omega
  cases s <;> simp [routes, h]

theorem host_navigation_agreed (h g v : View) (n r seat : Nat) (p : Option Lease)
    (ok : routes (offer h g n p) r seat (.navigate v) = true) :
    h = g ∧ g = v ∧ seat = 1 := by
  by_cases cond : h = g ∧ 0 < n
  · simp [routes, offer, cond] at ok
    exact ⟨cond.1, ok.1.2, ok.1.1⟩
  · simp [routes, offer, cond] at ok

theorem reaction_requires_assignment (s : Option Lease) (r seat : Nat) (seats : List Nat) :
    routes s r seat (.reaction seats) = true ↔ seat ∈ seats := by
  simp [routes]

-- Only network round trips for a held combat choice use milliseconds.
-- The local Unreal mailbox still expires after six bridge samples.
def turnFresh (first current receipt accepted seen clock : Nat) : Bool := decide
  (0 < first ∧ first ≤ receipt ∧ receipt ≤ current ∧ accepted ≤ receipt ∧
    seen ≤ clock ∧ clock ≤ seen + 500)

structure TurnLog where
  seen : Nat → Option Nat
  accepted : Nat
  clock : Nat

def turnGrant (s : Option Lease) (log : TurnLog) (receipt : Nat) : Bool :=
  match s, log.seen receipt with
  | some p, some start => turnFresh p.first p.latest receipt log.accepted start log.clock
  | _, _ => false

theorem turn_grant_bound (h g : View) (prior : Option Lease) (rev echo : Nat) (log : TurnLog)
    (ok : turnGrant (offer h g rev prior) log echo = true) :
    h = g ∧ log.accepted ≤ echo ∧ echo ≤ rev ∧
      ∃ start, log.seen echo = some start ∧ start ≤ log.clock ∧ log.clock ≤ start + 500 := by
  by_cases cond : h = g ∧ 0 < rev
  · cases stamp : log.seen echo with
    | none => simp [turnGrant, stamp] at ok
    | some start =>
      simp [offer, cond, turnGrant, stamp, turnFresh] at ok
      exact ⟨cond.1, ok.2.2.2.1, ok.2.2.1, start, rfl, ok.2.2.2.2⟩
  · simp [offer, cond, turnGrant] at ok

theorem interrupted_turn (g : View) (rev echo : Nat) (log : TurnLog) (old : echo < rev) :
    turnGrant (offer g g rev none) log echo = false := by
  have pos : 0 < rev := by omega
  cases stamp : log.seen echo <;> simp [offer, pos, turnGrant, stamp, turnFresh, Nat.not_le.mpr old]

/-- Each game must still observe the held turn and a fresh local mailbox. -/
def releaseTurn (h g held : View) (prior : Option Lease) (revision echoed : Nat) (log : TurnLog)
    (pending paused : Bool) (first now stamp : Nat) : Bool :=
  turnGrant (offer h g revision prior) log echoed &&
    decide (g = held ∧ pending = false ∧ paused = true ∧ 0 < first ∧ first ≤ stamp ∧
      stamp < now ∧ now ≤ stamp + 6 ∧ now ≤ first + 600)

theorem first_turn_release (h g held : View) (prior : Option Lease) (rev echo : Nat) (log : TurnLog)
    (pending paused : Bool) (first now stamp : Nat)
    (ok : releaseTurn h g held prior rev echo log pending paused first now stamp = true) :
    h = held ∧ g = held ∧ pending = false ∧ paused = true ∧ first ≤ stamp ∧
      stamp < now ∧ now ≤ stamp + 6 ∧ now ≤ first + 600 := by
  simp only [releaseTurn, Bool.and_eq_true, decide_eq_true_eq] at ok
  obtain ⟨auth,eq,empty,ours,_,age⟩ := ok
  exact ⟨(turn_grant_bound h g prior rev echo log auth).1.trans eq,eq,empty,ours,age⟩

/-- An observed item must include the ordered list fingerprint even if
the count, page and item are unchanged. This assumes faithful focus
observations and distinguishes fingerprints, without assuming injectivity. -/
structure ItemRow where
  revision : Nat
  ordinal : Nat
  count : Nat
  fingerprint : Nat
  enabled : Bool
  item : String
  deriving DecidableEq, Repr

inductive RowAction where
  | back
  | edit
  deriving DecidableEq, Repr

def releaseItem (h g : View) (n r seat : Nat) (prior : Option Lease)
    (prepared host guest current : ItemRow) (act : RowAction) (verified : Bool) : Bool :=
  routes (offer h g n prior) r seat (.navigate h) &&
    decide (h.screen = .menu 1 ∧ 0 < prepared.revision ∧ 0 < prepared.ordinal ∧
      prepared.ordinal ≤ prepared.count ∧ host = prepared ∧ guest = prepared ∧
      current = prepared ∧ verified = true ∧ (act = .edit → prepared.enabled = true))

theorem inventory_action_authorized {h g : View} {n r seat : Nat} {prior : Option Lease}
    {prepared host guest current : ItemRow} {act : RowAction} {verified : Bool}
    (ok : releaseItem h g n r seat prior prepared host guest current act verified = true) :
    h = g ∧ h.screen = .menu 1 ∧ seat = 1 ∧ host = guest ∧ current = prepared ∧
    host = current ∧ verified = true ∧ (act = .edit → current.enabled = true) := by
  simp only [releaseItem, Bool.and_eq_true, decide_eq_true_eq] at ok
  obtain ⟨route,page,_,_,_,a,b,c,v,e⟩ := ok
  obtain ⟨eq,_,owner⟩ := host_navigation_agreed h g h n r seat prior route
  exact ⟨eq,page,owner,a.trans b.symm,c,a.trans c.symm,v,by rw [c]; exact e⟩

theorem changed_inventory_blocks_release {h g : View} {n r seat : Nat} {prior : Option Lease}
    {prepared host guest current : ItemRow} {act : RowAction} {verified : Bool}
    (changed : host.fingerprint ≠ guest.fingerprint ∨ current.ordinal ≠ prepared.ordinal ∨
      current.revision ≠ prepared.revision ∨ current.enabled ≠ prepared.enabled) :
    releaseItem h g n r seat prior prepared host guest current act verified = false := by
  cases ok : releaseItem h g n r seat prior prepared host guest current act verified with
  | false => rfl
  | true =>
    obtain ⟨_,_,_,eq,same,_⟩ := inventory_action_authorized ok
    simp [eq,same] at changed

/-- Session-scoped assignments used by the two-game bridge. The six
character roles precede Party. Zero follows the slot, or for Party
selects individual defense. An actor can be absent without losing a grant. -/
structure Assignments where
  revision : Nat
  seats : List Nat
  deriving DecidableEq, Repr

structure Edit where
  proposed : Nat
  preceding : List Nat
  role : Fin 7
  deriving DecidableEq, Repr

def install (current : Assignments) (pads : Nat) (e : Edit)
    (h g : View) (sender : Nat) (hostVerified guestVerified : Bool) : Option Assignments :=
  if sender = 1 ∧ h = g ∧ h.screen = .menu 1 ∧ hostVerified ∧ guestVerified ∧
      current.revision + 1 = e.proposed ∧ current.seats = e.preceding ∧
      current.seats.length = 7 ∧ (pads = 2 ∨ pads = 3) then
    let i := e.role.val
    let n := (current.seats[i]?.getD 0 + 1) % (pads + 1)
    some ⟨e.proposed,current.seats.set i n⟩
  else none

theorem edit_requirements {a b : Assignments} {n s : Nat} {e : Edit} {h g : View} {x y : Bool}
    (ok : install a n e h g s x y = some b) :
    s = 1 ∧ h = g ∧ h.screen = .menu 1 ∧ x = true ∧ y = true ∧
      a.seats = e.preceding ∧ b.revision = e.proposed ∧ b.revision = a.revision + 1 := by
  unfold install at ok
  split at ok
  · rename_i accepted
    obtain ⟨rfl,rfl,screen,rfl,rfl,rev,ids,_⟩ := accepted
    cases ok
    exact ⟨rfl,rfl,screen,rfl,rfl,ids,rfl,rev.symm⟩
  · contradiction

theorem edit_not_reusable {a b : Assignments} {n s : Nat} {e : Edit} {h g : View} {x y : Bool}
    (ok : install a n e h g s x y = some b) :
    install b n e h g s x y = none := by
  obtain ⟨_,_,_,_,_,_,rev,_⟩ := edit_requirements ok
  simp [install, rev]

def inputReady (current : Assignments) (advertised device echo : Nat) (connected : Bool) : Bool :=
  connected && decide (current.revision = advertised ∧ device = echo)

theorem earlier_controller_blocked {a b : Assignments} {n s : Nat} {e : Edit} {h g : View} {x y : Bool}
    (ok : install a n e h g s x y = some b) (device echo : Nat) (connected : Bool) :
    inputReady b a.revision device echo connected = false := by
  obtain ⟨_,_,_,_,_,_,_,rev⟩ := edit_requirements ok
  simp [inputReady, rev]

theorem lost_controller_blocked (a : Assignments) (r device echo : Nat)
    (connected : Bool) (lost : connected = false ∨ device ≠ echo) :
    inputReady a r device echo connected = false := by
  rcases lost with off | stale
  · simp [inputReady, off]
  · simp [inputReady, stale]

/-- In restricted sessions both adapters must observe the named character
    at proposal and verification. Party (index six) is not a hero card. -/
structure Cards where
  prepared : List (Fin 7)
  applied : List (Fin 7)
  released : List (Fin 7)

def Cards.shows (c : Cards) (i : Fin 7) : Bool :=
  c.prepared.contains i && c.applied.contains i && c.released.contains i

def permitEdit (limited : Bool) (i : Fin 7) (c : Cards) : Bool :=
  !limited || i == 6 || c.shows i

def restrictedInstall (a : Assignments) (n : Nat) (e : Edit) (h g : View)
    (s : Nat) (x y limited : Bool) (left right : Cards) :=
  install a n e h g s (x && permitEdit limited e.role left) (y && permitEdit limited e.role right)

theorem restricted_hero_seen {a b : Assignments} {n s : Nat} {e : Edit} {h g : View}
    {x y : Bool} {l r : Cards} (hero : e.role ≠ 6)
    (ok : restrictedInstall a n e h g s x y true l r = some b) :
    s = 1 ∧ h = g ∧ x = true ∧ y = true ∧ l.shows e.role = true ∧ r.shows e.role = true := by
  unfold restrictedInstall at ok
  obtain ⟨sender, same, _, left, right, _⟩ := edit_requirements ok
  simp [permitEdit, hero] at left right
  exact ⟨sender, same, left.1, right.1, left.2, right.2⟩

theorem party_independent_of_cards (limited : Bool) (c : Cards) :
    permitEdit limited 6 c = true := by simp [permitEdit]

/- One optional pair of local controllers submits one P2 reaction.
    Both authenticated endpoints run the same layout. A held edge requires
    release on a new opening or after the connection loses agreement. -/
namespace JointPad

inductive Use where
  | menu | movement | reaction
  deriving DecidableEq

structure Grant where
  sourceHost : Bool
  pairOnHost : Bool
  use : Use
  permitsTwo : Bool
  agreed : Bool
  deriving DecidableEq

def live (g : Grant) : Bool :=
  g.sourceHost == g.pairOnHost && g.use == .reaction && g.permitsTwo && g.agreed

def emit (g : Grant) (sameOpening armed left right : Bool) : Bool :=
  live g && sameOpening && armed && (left || right)

theorem joint_authority {g k a l r} (ok : emit g k a l r = true) :
    g.sourceHost = g.pairOnHost ∧ g.use = .reaction ∧ g.permitsTwo = true ∧
    g.agreed = true ∧ k = true ∧ a = true ∧ (l = true ∨ r = true) := by
  cases k <;> cases a <;> cases l <;> cases r <;>
    simp [emit,live] at ok ⊢ <;> exact ⟨ok.1.1.1,ok.1.1.2,ok.1.2,ok.2⟩

theorem symmetric (g : Grant) (k a l r : Bool) :
    emit g k a l r = emit g k a r l := by simp only [emit, Bool.or_comm l r]

end JointPad

end Coop.SharedControl
