namespace Coop.JumpWindow

/- Steam 23765773, character battle base. The exported synchronous prefix
   is checked by TestJump.py. A post-hook on the parent cannot veto an
   automatic counter. We rely on an earlier callback with the correct Self.
   Latent expiry is modeled independently of the prompt and network clocks. -/
inductive Event where
  | enable | bind | successSound | hint | slow | testAuto | attempt | scheduleExpiry
  | guardFlag | counterSound | disable | animate | notify | damage | clear | restore
  deriving DecidableEq, Repr

open Event

def beginEvents (autoJump : Bool) : List Event :=
  [enable, bind, successSound, hint, slow, testAuto] ++
    (if autoJump then [attempt] else []) ++ [scheduleExpiry]

def tryEvents (available : Bool) : List Event :=
  if available then
    [guardFlag, counterSound, disable, animate, notify, damage, clear, restore]
  else [guardFlag]

theorem parent_post_is_late : attempt ∈ beginEvents true := by decide

theorem held_attempt : damage ∉ tryEvents false ∧ animate ∉ tryEvents false := by decide

structure Ticket where
  load : Nat
  encounter : Nat
  action : Nat
  beat : Nat
  revision : Nat
  attacker : Nat
  hero : Nat
  deriving DecidableEq, Repr

structure Window where
  key : Ticket
  requested : Bool
  live : Bool
  spent : Bool
  deriving DecidableEq, Repr

-- An early veto covers both the nested auto trigger and later manual
-- attempts. Do not infer a request from a successful jump alone.
def capture (key : Ticket) (autoJump : Bool) : Window :=
  ⟨key, autoJump, true, false⟩

def request (w : Window) : Window :=
  { w with requested := true }

def expire (w : Window) : Window :=
  { w with live := false }

structure Permission where
  key : Ticket
  pending : List Nat
  verified : Bool
  presented : Bool
  earned : Bool
  deriving DecidableEq, Repr

def allowed (w : Window) (p : Permission) : Bool :=
  w.key == p.key && w.live && !w.spent && w.requested &&
    p.pending.isEmpty && p.verified && p.presented && p.earned

def release (w : Window) (p : Permission) : Window × List Event :=
  if allowed w p then ({w with spent := true}, tryEvents true) else (w, [])

theorem pending_blocks (w : Window) (p : Permission) (h : p.pending ≠ []) :
    release w p = (w, []) := by
  cases he : p.pending with
  | nil => exact (h he).elim
  | cons => simp [release, allowed, he]

theorem native_expiry_wins (w : Window) (p : Permission) :
    release (request (expire w)) p = (request (expire w), []) := by
  simp [release, allowed, request, expire]

theorem damage_authorized (w : Window) (p : Permission)
    (h : damage ∈ (release w p).2) :
    w.key = p.key ∧ w.live ∧ w.requested ∧ p.pending = [] ∧
      p.verified ∧ p.presented ∧ p.earned := by
  by_cases ha : allowed w p = true
  · simp [allowed, Bool.and_eq_true] at ha
    obtain ⟨⟨⟨⟨⟨⟨⟨hk, hl⟩, _⟩, hr⟩, hp⟩, hv⟩, ht⟩, he⟩ := ha
    exact ⟨hk, hl, hr, hp, hv, ht, he⟩
  · simp [release, ha] at h

theorem once (w : Window) (p q : Permission)
    (h : damage ∈ (release w p).2) :
    (release (request (release w p).1) q).2 = [] := by
  by_cases ha : allowed w p = true
  · have hw : (release w p).1 = {w with spent := true} := by simp [release, ha]
    rw [hw]
    simp [release, allowed, request]
  · simp [release, ha] at h

end Coop.JumpWindow
