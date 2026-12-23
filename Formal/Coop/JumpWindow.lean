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

/- One Defender. Each hero still has a local jump flag and native
   contact. A party-wide request cannot close the other heroes' windows.
   The caller has already checked world, attacker and ability equality. -/
namespace Party

structure Report where
  heroes : List Nat
  contacts : List (Nat × Bool)  -- true is an evade, false is an observed hit
  hostOpening : Nat
  guestOpening : Nat
  seat : Nat
  beat : Nat
  deriving DecidableEq

def covered (r : Report) (asked : List Nat) : Bool :=
  decide (1 ≤ r.beat ∧ r.beat * r.heroes.length ≤ 128 ∧ 2 ≤ r.heroes.length ∧ r.heroes.length ≤ 3 ∧ r.heroes.Nodup ∧
    (r.contacts.map Prod.fst).Nodup ∧ r.contacts.length = r.heroes.length ∧
    asked ≠ [] ∧ asked.Pairwise (· < ·)) &&
    r.heroes.all (fun i => (r.contacts.map Prod.fst).contains i) &&
    asked.all (fun i => r.heroes.contains i && r.contacts.contains (i,true))

def grant (localReport peer : Report) (asked : List Nat) (hero : Nat)
    (w : Window) (p : Permission) : Window × List Event :=
  if localReport == peer && covered localReport asked && asked.contains hero && w.key.hero == hero && localReport.beat == w.key.beat
  then release w p else (w, [])

theorem pending_contact (r q : Report) (asked : List Nat) (hero target : Nat) (w : Window)
    (p : Permission) (required : target ∈ r.heroes)
    (silent : target ∉ r.contacts.map Prod.fst) :
    grant r q asked hero w p = (w, []) := by
  have incomplete : covered r asked = false := by
    cases valid : covered r asked with
    | false => rfl
    | true =>
      simp only [covered, Bool.and_eq_true] at valid
      exact (silent (by simpa using List.all_eq_true.mp valid.1.2 target required)).elim
  simp [grant, incomplete]

theorem only_requested_evades (r q : Report) (asked : List Nat) (hero : Nat)
    (w : Window) (p : Permission) (effect : damage ∈ (grant r q asked hero w p).2) :
    r = q ∧ hero ∈ asked ∧ (hero,true) ∈ r.contacts ∧ w.key.hero = hero ∧ r.beat = w.key.beat ∧
      w.live ∧ w.requested ∧ p.verified ∧ p.presented ∧ p.earned := by
  unfold grant at effect
  split at effect
  · rename_i permitted
    simp only [Bool.and_eq_true, beq_iff_eq, List.contains_iff_mem] at permitted
    obtain ⟨⟨⟨⟨eq,ok⟩,member⟩,key⟩,beat⟩ := permitted
    simp only [covered, Bool.and_eq_true] at ok
    have evades := List.all_eq_true.mp ok.2 hero member
    simp only [Bool.and_eq_true, List.contains_iff_mem] at evades
    obtain ⟨_,live,req,_,verified,presented,earned⟩ := damage_authorized w p effect
    exact ⟨eq, member, evades.2, key, beat,
           live,req,verified,presented,earned⟩
  · simp at effect

theorem earlier_beat_blocked (r q : Report) (asked : List Nat) (hero : Nat)
    (w : Window) (p : Permission) (earlier : r.beat < w.key.beat) :
    grant r q asked hero w p = (w, []) := by
  simp [grant, Nat.ne_of_lt earlier]

theorem different_reports_blocked (r q : Report) (asked : List Nat) (hero : Nat)
    (w : Window) (p : Permission) (stale : r.beat ≠ q.beat) :
    grant r q asked hero w p = (w, []) := by
  have ne : r ≠ q := fun eq => stale (congrArg Report.beat eq)
  simp [grant, ne]

#guard covered ⟨[2,3],[(2,false),(3,true)],11,12,1,2⟩ [3]
#guard !(covered ⟨[2,3],[(2,false),(3,true)],11,12,1,2⟩ [2])
#guard !(covered ⟨[2,3],[(2,true),(3,true)],11,12,1,65⟩ [2])
#guard covered ⟨[2,3],[(2,true),(3,true)],11,12,1,1⟩ [2,3]
#guard covered ⟨[2,3],[(3,false),(2,true)],11,12,1,1⟩ [2]
#guard !(covered ⟨[2,3],[(2,true)],11,12,1,1⟩ [2])
#guard !(covered ⟨[2,3],[(2,true),(2,true)],11,12,1,1⟩ [2])
#guard !(covered ⟨[2,3],[(2,true),(3,false)],11,12,1,1⟩ [3])

-- Cruler has one reviewed jump beat. Here true means a native jump
-- window *and* DodgeSuccess, never DodgeSuccess alone. The adapter binds
-- the enemy, load, opening, roster and damage prefix before replay.
structure Replay where
  assignedHere : Bool
  sameOpening : Bool
  sameDamage : Bool
  beforeContact : Bool
  peerAtContact : Bool
  spent : Bool
  heroes : List Nat
  contacts : List (Nat × Bool)
  deriving DecidableEq

def permitted (s : Replay) : Bool :=
  !s.assignedHere && s.sameOpening && s.sameDamage && s.beforeContact &&
  s.peerAtContact && !s.spent && decide (2 ≤ s.heroes.length ∧
    s.heroes.length ≤ 3 ∧ s.heroes.Nodup ∧ s.contacts = s.heroes.map (·,true))

def replay (s : Replay) : Replay × List Nat :=
  if permitted s then ({s with spent := true},s.heroes) else (s,[])

theorem only_observer (s : Replay) (h : (replay s).2 ≠ []) :
    s.assignedHere = false ∧ s.sameOpening = true ∧ s.sameDamage = true ∧
    s.beforeContact = true ∧ s.peerAtContact = true ∧ s.spent = false ∧
    s.heroes.Nodup ∧ s.contacts = s.heroes.map (·,true) ∧ (replay s).2 = s.heroes := by
  by_cases gate : permitted s = true
  · simp only [replay, if_pos gate]
    simp [permitted] at gate
    grind
  · simp [replay, gate] at h

theorem duplicate_silent (s : Replay) :
    (replay (replay s).1).2 = [] := by
  by_cases gate : permitted s = true
  · simp [replay, gate]
    simp [permitted]
  · simp [replay, gate]

end Party
end Coop.JumpWindow
