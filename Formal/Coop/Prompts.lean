import Coop.Room
import Coop.Deadline

/-! The same protocol runs an attack QTE and a defense beat. Attacks are
identified by the entire frozen window, including save, roster revision,
sequence, beat and controller role. Time is measured on the owner's PC. -/
namespace Coop.Prompts

open Room

inductive Button | a | b | x | y deriving DecidableEq, Repr
inductive Prompt
  | attack (actor : Hero) (button : Button)
  /-- Potential targets of the entire sequence and actual targets of this beat. -/
  | defense (sequenceTargets affected : List Hero)
  deriving DecidableEq, Repr

def Prompt.group : Prompt → Bool
  | .attack .. => false
  | .defense targets _ => decide (targets.eraseDups.length > 1)

def roles (s : State) (p : Prompt) : List Role :=
  match p with
  | .attack actor _ => [.hero actor]
  | .defense _ affected =>
    if s.rules.defense = .shared ∧ p.group then [.party]
    else affected.eraseDups.map Role.hero

theorem one_party (s : State) (targets affected : List Hero)
    (mode : s.rules.defense = .shared) (multi : targets.eraseDups.length > 1) :
    roles s (.defense targets affected) = [.party] := by simp [roles, Prompt.group, mode, multi]

theorem one_target (s : State) (actor : Hero) :
    roles s (.defense [actor] [actor]) = [.hero actor] := by
  have one : [actor].eraseDups = [actor] := rfl
  simp [roles, Prompt.group, one]

structure Window where
  encounter : Nat
  sequence : Nat
  beat : Nat
  prompt : Prompt
  opens : Nat
  closes : Nat
  deriving DecidableEq, Repr

structure Key where
  session : Nat
  checkpoint : Campaign.Save
  revision : Nat
  serial : Nat
  window : Window
  deriving DecidableEq, Repr

def key (s : State) (serial : Nat) (w : Window) : Key :=
  ⟨s.session, s.checkpoint, s.revision, serial, w⟩

def eligible (s : State) : Prompt → Bool
  | .attack hero _ => decide (hero ∈ s.unlocked)
  | .defense targets affected =>
    !affected.isEmpty && targets.all (fun h => decide (h ∈ s.unlocked)) &&
    affected.all (fun h => decide (h ∈ targets))

/-- Sender is attached by the authenticated transport. Ready means the peer
installed the referenced checkpoint and agreed on this exact cue. -/
structure Ack where
  pc : PC
  id : Key
  deriving DecidableEq, Repr

def synchronized (s : State) (id : Key) (acks : List Ack) : Bool :=
  s.clients.all fun pc => decide ((⟨pc,id⟩ : Ack) ∈ acks)

def canBegin (s : State) (id : Key) (acks : List Ack) : Bool := decide (
  Valid s ∧ s.phase = .playing ∧ id = key s id.serial id.window ∧
  id.window.opens < id.window.closes ∧ eligible s id.window.prompt = true ∧
  (∀ r ∈ roles s id.window.prompt, controllers s r ≠ []) ∧
  synchronized s id acks = true)

theorem unanimous {s id acks} (go : canBegin s id acks = true)
    {pc} (connected : pc ∈ s.clients) : (⟨pc,id⟩ : Ack) ∈ acks := by
  simp [canBegin, synchronized] at go
  exact go.2.2.2.2.2.2 pc connected

theorem assigned {s id acks} (go : canBegin s id acks = true)
    {r} (needed : r ∈ roles s id.window.prompt) : controllers s r ≠ [] := by
  simp only [canBegin, decide_eq_true_eq] at go
  exact go.2.2.2.2.2.1 r needed

/-- Every local controller can respond to its assigned role. A silent network
does not create a timeout event. Only the owning PC can report a closed window. -/
inductive Input
  | strike (button : Button)
  | parry | dodge | gradient | jump | closed
  deriving DecidableEq, Repr

structure Report where
  id : Key
  sender : PC
  pad : Pad
  role : Role
  localMs : Nat
  input : Input
  deriving DecidableEq, Repr

def fitsPrompt (p : Prompt) (i : Input) : Bool :=
  match p, i with
  | .attack _ expected, .strike pressed => decide (expected = pressed)
  | .defense .., .parry | .defense .., .dodge | .defense .., .gradient | .defense .., .jump => true
  | _, _ => false

def inWindow (w : Window) (time : Nat) := decide (w.opens ≤ time ∧ time < w.closes)

def timely (w : Window) (time : Nat) (i : Input) : Bool :=
  if i = .closed then decide (w.closes ≤ time) else fitsPrompt w.prompt i && inWindow w time

theorem same_rule (a b : Window) (x y : Input) (time : Nat)
    (lo : a.opens = b.opens) (hi : a.closes = b.closes)
    (ix : x ≠ .closed) (iy : y ≠ .closed)
    (ax : fitsPrompt a.prompt x = true) (by' : fitsPrompt b.prompt y = true) :
    timely a time x = timely b time y := by
  simp [timely, inWindow, ix, iy, ax, by', lo, hi]

def permitted (s : State) (id : Key) (r : Report) : Bool := decide (
  r.id = id ∧ r.sender = r.pad.pc ∧ r.role ∈ roles s id.window.prompt ∧
  controls s r.role r.pad = true ∧ timely id.window r.localMs r.input = true)

def hasSpoken (rs : List Report) (role : Role) (pad : Pad) : Bool :=
  rs.any fun r => decide (r.role = role ∧ r.pad = pad)

def winner (rs : List Report) (role : Role) : Option Report :=
  rs.find? fun r => decide (r.role = role ∧ r.input ≠ .closed)

/-- The first accepted success wins once for the role. If all co-controllers
report closing without success, the role has explicitly missed. -/
def result (s : State) (rs : List Report) (role : Role) : Option Input :=
  match winner rs role with
  | some r => some r.input
  | none =>
    let owners := controllers s role
    if owners ≠ [] ∧ ∀ seat ∈ owners, hasSpoken rs role seat.pad = true
    then some .closed else none

structure Round where
  id : Key
  ready : List Ack
  reports : List Report := []
  deriving DecidableEq, Repr

def submit (s : State) (b : Round) (r : Report) : Option Round :=
  if canBegin s b.id b.ready ∧ permitted s b.id r ∧
      hasSpoken b.reports r.role r.pad = false ∧ winner b.reports r.role = none then
    some {b with reports := r :: b.reports}
  else none

theorem accepted {s b t r} (ok : submit s b r = some t) :
    canBegin s b.id b.ready = true ∧ permitted s b.id r = true ∧
    t = {b with reports := r :: b.reports} := by
  simp only [submit] at ok
  split at ok
  · rename_i h
    exact ⟨h.1,h.2.1,(Option.some.inj ok).symm⟩
  · contradiction

theorem owner_and_timing {s b t r} (ok : submit s b r = some t)
    (success : r.input ≠ .closed) :
    r.id = b.id ∧ r.sender = r.pad.pc ∧ controls s r.role r.pad = true ∧
    b.id.window.opens ≤ r.localMs ∧ r.localMs < b.id.window.closes := by
  have auth := (accepted ok).2.1
  simp [permitted, timely, success, inWindow] at auth
  exact ⟨auth.1,auth.2.1,auth.2.2.2.1,auth.2.2.2.2.2⟩

theorem cannot_repeat {s b t r} (ok : submit s b r = some t)
    (next : Report) (pad : next.pad = r.pad) (role : next.role = r.role) :
    submit s t next = none := by
  rw [(accepted ok).2.2]
  simp [submit, hasSpoken, pad, role]

theorem single_winner {s b t r} (ok : submit s b r = some t) (won : r.input ≠ .closed)
    (other : Report) (shared : other.role = r.role) :
    result s t.reports r.role = some r.input ∧ submit s t other = none := by
  rw [(accepted ok).2.2]
  simp [result, winner, submit, won, shared]

theorem no_silent_miss {s rs role} (miss : result s rs role = some .closed)
    {seat} (owner : seat ∈ controllers s role) : hasSpoken rs role seat.pad = true := by
  unfold result at miss
  split at miss
  · rename_i r h
    have win := List.find?_some h
    simp at win miss
    exact absurd miss win.2
  · dsimp only at miss
    split at miss
    · rename_i h
      exact h.2 seat owner
    · contradiction

end Coop.Prompts
