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

/-- At the first sampled choice, a local pause can be released only
for the same turn, after the relay and the local mailbox both agree.
This is separate from relaying input on an already admitted turn. -/
def releaseTurn (h g held : View) (prior : Option Lease) (revision echoed : Nat)
    (pending paused : Bool) (first now stamp : Nat) : Bool :=
  authorize (offer h g revision prior) echoed &&
    decide (g = held ∧ pending = false ∧ paused = true ∧ 0 < first ∧ first ≤ stamp ∧
      stamp < now ∧ now ≤ stamp + 6 ∧ now ≤ first + 600)

theorem first_turn_release (h g held : View) (prior : Option Lease) (rev echo : Nat)
    (pending paused : Bool) (first now stamp : Nat)
    (ok : releaseTurn h g held prior rev echo pending paused first now stamp = true) :
    h = held ∧ g = held ∧ pending = false ∧ paused = true ∧ first ≤ stamp ∧
      stamp < now ∧ now ≤ stamp + 6 ∧ now ≤ first + 600 := by
  simp only [releaseTurn, Bool.and_eq_true, decide_eq_true_eq] at ok
  obtain ⟨auth,eq,empty,ours,_,age⟩ := ok
  exact ⟨(requires_host h g rev echo prior auth).trans eq,eq,empty,ours,age⟩

end Coop.SharedControl
