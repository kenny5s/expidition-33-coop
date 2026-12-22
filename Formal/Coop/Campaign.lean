import Std

/-!
A session trace abstracts authenticated delivery, file verification, and game-thread
notifications. The network can delay, duplicate or drop a message. The two
acknowledgments are independent. A host may start the next load before the
guest has seen the host's completion of the old one.
-/
namespace Coop

inductive Side | host | guest deriving DecidableEq, Repr
open Side

namespace Campaign

/-- A fresh reference to the pair of file contents, not a hash algorithm. -/
structure Save where
  slot : Fin 10
  data : Nat
  index : Nat
  deriving DecidableEq, Repr

structure Ticket where
  session : Nat
  epoch : Nat
  save : Save
  deriving DecidableEq, Repr

structure Machine where
  ticket : Ticket
  installed : Option Save := none
  checked : Bool := false
  written : Bool := false
  hostDone : Bool := false
  guestDone : Bool := false
  atHost : Bool := false
  atGuest : Bool := false
  connected : Bool := true
  deriving Repr

def init (session : Nat) (seed : Save) : Machine :=
  { ticket := ⟨session, 0, seed⟩ }

def ready (s : Machine) (who : Side) : Bool :=
  s.connected && s.ticket.epoch != 0 &&
  match who with
  | host => s.hostDone && s.atHost
  | guest => s.guestDone && s.atGuest

inductive Event where
  | beginLoad (sender : Side) (save : Save) (privateProfiles : Bool)
  | verified (t : Ticket)
  | install (t : Ticket) (idle : Bool)
  | world (who : Side) (t : Ticket)
  | ack (receiver : Side) (t : Ticket)
  | disconnect
  deriving Repr

open Event

/-- The old guest files may still exist on disk during a reload. They have no
authority for the new ticket. Invalid events stutter, including late replies. -/
def step (s : Machine) (event : Event) : Machine :=
  if !s.connected then s else
  match event with
  | .disconnect => {s with connected := false}
  | .beginLoad side save isolated =>
    if side = host ∧ isolated ∧ save.slot = s.ticket.save.slot ∧
        (s.ticket.epoch = 0 ∨ ready s host) then
      { ticket := ⟨s.ticket.session, s.ticket.epoch + 1, save⟩, installed := s.installed }
    else s
  | .verified t =>
    if t = s.ticket ∧ 0 < t.epoch then {s with checked := true} else s
  | .install t idle =>
    if t = s.ticket ∧ s.checked ∧ idle ∧ !s.written then
      {s with installed := some t.save, written := true}
    else s
  | .world host t =>
    if t = s.ticket ∧ 0 < t.epoch then {s with hostDone := true} else s
  | .world guest t =>
    if t = s.ticket ∧ s.written then {s with guestDone := true} else s
  | .ack host t =>
    if t = s.ticket ∧ s.guestDone then {s with atHost := true} else s
  | .ack guest t =>
    if t = s.ticket ∧ s.hostDone then {s with atGuest := true} else s

def run (s : Machine) (events : List Event) := events.foldl step s

/-- Stronger than the visible ready bit. Proofs must also account for files
left behind by a previous load and for a delayed acknowledgment. -/
def Sound (s : Machine) : Prop :=
  (s.checked = true → 0 < s.ticket.epoch) ∧
  (s.written = true → s.checked = true ∧ s.installed = some s.ticket.save) ∧
  (s.guestDone = true → s.written = true) ∧
  (s.hostDone = true → 0 < s.ticket.epoch) ∧
  (s.atHost = true → s.guestDone = true) ∧
  (s.atGuest = true → s.hostDone = true)

theorem init_sound (session seed) : Sound (init session seed) := by
  simp [init, Sound]

/-- Private campaign startup, after both local games have identified their
profiles. The host supplies the snapshot. The guest supplies no slot or path. -/
def admit (session : Nat) (image : Save) (authenticated roster profiles : Bool) : Option Machine :=
  if authenticated && roster && profiles then
    some (step (init session image) (.beginLoad .host image true))
  else none

theorem startup_disarmed {session image authenticated roster profiles s}
    (ok : admit session image authenticated roster profiles = some s) :
    authenticated = true ∧ roster = true ∧ profiles = true ∧
    s.ticket = ⟨session,1,image⟩ ∧ s.installed = none ∧
    ready s host = false ∧ ready s guest = false ∧ Sound s := by
  simp [admit] at ok
  obtain ⟨⟨⟨auth,players⟩,privateDirs⟩,rfl⟩ := ok
  simp [auth,players,privateDirs,step,init,ready,Sound]

theorem step_sound (s : Machine) (e : Event) (hs : Sound s) : Sound (step s e) := by
  unfold step
  split
  · exact hs
  cases e with
  | world side t | ack side t =>
    cases side <;> simp only <;> split <;> simp_all [Sound] <;> grind
  | disconnect => exact hs
  | _ => simp only <;> split <;> simp_all [Sound] <;> grind

theorem run_sound (s : Machine) (events : List Event) (hs : Sound s) : Sound (run s events) := by
  induction events generalizing s with
  | nil => exact hs
  | cons e tail ih => exact ih (step s e) (step_sound s e hs)

theorem ready_agreement (s : Machine) (events : List Event) (side : Side)
    (hs : Sound s) (h : ready (run s events) side = true) :
    let u := run s events
    u.hostDone = true ∧ u.guestDone = true ∧ u.checked = true ∧
    u.installed = some u.ticket.save ∧ 0 < u.ticket.epoch := by
  have inv := run_sound s events hs
  cases side <;> simp only [ready, Bool.and_eq_true, Sound] at h inv <;> dsimp <;> grind

theorem epoch_monotone (s : Machine) (events : List Event) :
    s.ticket.epoch ≤ (run s events).ticket.epoch := by
  induction events generalizing s with
  | nil => exact Nat.le_refl _
  | cons e es ih =>
    apply Nat.le_trans _ (ih (step s e))
    unfold step
    split
    · exact Nat.le_refl _
    cases e with
    | world side _ | ack side _ => cases side <;> simp only <;> split <;> exact Nat.le_refl _
    | disconnect => exact Nat.le_refl _
    | _ => simp only <;> split <;> simp

theorem slot_fixed (s : Machine) (events : List Event) :
    (run s events).ticket.save.slot = s.ticket.save.slot := by
  induction events generalizing s with
  | nil => rfl
  | cons e es ih =>
    refine (ih (step s e)).trans ?_
    unfold step
    split
    · rfl
    cases e with
    | world side _ | ack side _ => cases side <;> simp only <;> split <;> rfl
    | disconnect => rfl
    | _ => simp only <;> split <;> simp_all

theorem only_host_advances (s : Machine) (e : Event) (h : (step s e).ticket ≠ s.ticket) :
    ∃ save, e = beginLoad host save true ∧
      (step s e).ticket = ⟨s.ticket.session, s.ticket.epoch + 1, save⟩ ∧
      ready (step s e) host = false ∧ ready (step s e) guest = false := by
  unfold step at *
  split at h
  · contradiction
  rename_i hc
  simp only [hc]
  cases e with
  | beginLoad side save iso =>
    simp only at h ⊢
    split at h
    · rename_i valid
      obtain ⟨rfl, rfl, _, _⟩ := valid
      exact ⟨save, by simp_all [ready]⟩
    · contradiction
  | world side _ | ack side _ => cases side <;> simp only at h <;> split at h <;> contradiction
  | disconnect => exact False.elim (h rfl)
  | _ => simp only at h <;> split at h <;> contradiction

theorem host_provenance (s : Machine) (es : List Event) (h : (run s es).ticket ≠ s.ticket) :
    beginLoad host (run s es).ticket.save true ∈ es := by
  induction es generalizing s with
  | nil => exact False.elim (h rfl)
  | cons e es ih =>
    change (run (step s e) es).ticket ≠ s.ticket at h
    change beginLoad host (run (step s e) es).ticket.save true ∈ e :: es
    by_cases last : (run (step s e) es).ticket = (step s e).ticket
    · rw [last] at h ⊢
      obtain ⟨save, eq, ticket, _⟩ := only_host_advances s e h
      rw [ticket, eq]
      exact List.mem_cons_self
    · exact List.mem_cons_of_mem e (ih (step s e) last)

theorem no_second_install (s : Machine) (t : Ticket) (idle : Bool)
    (hw : s.written = true) : step s (install t idle) = s := by
  simp [step, hw]

theorem stopped (s : Machine) (es : List Event) (h : s.connected = false) :
    run s es = s := by
  induction es with
  | nil => rfl
  | cons e es ih =>
    have frozen : step s e = s := by simp [step, h]
    change run (step s e) es = s
    rwa [frozen]

/-- Constructive progress under successful delivery, idle storage and two
engine confirmations. The model makes no fairness promise for the network. -/
def successful (t : Ticket) : List Event :=
  [world host t, verified t, install t true, ack guest t, world guest t, ack host t]

theorem progress (s : Machine) (hc : s.connected = true) (he : 0 < s.ticket.epoch)
    (hw : s.written = false) :
    let u := run s (successful s.ticket)
    ready u host = true ∧ ready u guest = true ∧ u.installed = some s.ticket.save := by
  simp [successful, run, List.foldl, step, ready, hc, hw, he, Nat.ne_of_gt he]

end Campaign
end Coop
