import Coop.Profiles

/-! Reference protocol for a host and any number of client PCs. Identifiers
come from authenticated connections, never from the human-readable names. -/
namespace Coop.Room

abbrev PC := Nat
def host : PC := 0
abbrev Hero := Nat

structure Pad where
  pc : PC
  port : Fin 4
  deriving DecidableEq, Repr

inductive Role | hero (id : Hero) | party deriving DecidableEq, Repr
inductive Keyboard | controller | physical deriving DecidableEq, Repr
inductive Defense | shared | individual deriving DecidableEq, Repr
inductive Phase | lobby | playing deriving DecidableEq, Repr

structure Name where
  text : String
  source : Keyboard
  deriving DecidableEq, Repr

structure Seat where
  pad : Pad
  /-- A reservation after Y counts against capacity, including while typing. -/
  name : Option Name := none
  deriving DecidableEq, Repr

structure Grant where
  pad : Pad
  role : Role
  deriving DecidableEq, Repr

structure Rules where
  title : String
  capacity : Nat
  /-- Reference to a verifier outside the model. No password enters the HUD. -/
  verifier : Option Nat := none
  availableOnly : Bool := true
  defense : Defense := .shared
  deriving DecidableEq, Repr

structure Draft where
  session : Nat
  store : Profiles.Store
  unlocked : List Hero
  deriving Repr

/-- The caller obtains the unlocked roster from this exact checkpoint. -/
def hostSave (sender : PC) (session : Nat) (disk : Profiles.Store)
    (backup : Option Profiles.Image) (roster : List Hero) : Option Draft := do
  guard (sender = host)
  let archive ← Profiles.enter disk .multiplayer backup
  return ⟨session, archive, roster⟩

theorem hosted {sender session disk backup heroes draft}
    (ok : hostSave sender session disk backup heroes = some draft) :
    sender = host ∧ Profiles.enter disk .multiplayer backup = some draft.store ∧
    draft.unlocked = heroes := by
  by_cases h : sender = host
  · cases e : Profiles.enter disk .multiplayer backup <;> simp [hostSave, guard, h, e] at ok
    subst draft
    exact ⟨h,rfl,rfl⟩
  · simp [hostSave, guard, h] at ok
    cases ok

structure State where
  session : Nat
  checkpoint : Campaign.Save
  rules : Rules
  revision : Nat := 0
  phase : Phase := .lobby
  unlocked : List Hero
  clients : List PC := [host]
  seats : List Seat := []
  grants : List Grant := []
  deriving DecidableEq, Repr

def labelOK (s : String) : Bool :=
  s.toList.any (fun ch => !ch.isWhitespace) &&
  s.toList.all (fun ch => decide (ch.toNat ≥ 32 ∧ ch.toNat ≠ 127))

def named (s : State) (p : Pad) : Bool :=
  s.seats.any fun x => decide (x.pad = p) && x.name.isSome

def allowed (s : State) : Role → Bool
  | .party => true
  | .hero h => decide (h ∈ s.unlocked)

def selectable (s : State) (r : Role) : Bool :=
  s.phase == .playing || !s.rules.availableOnly || allowed s r

/-- Name uniqueness is per controller. Equal display names never merge seats. -/
def Valid (s : State) : Prop :=
  s.rules.capacity > 0 ∧ labelOK s.rules.title = true ∧
  host ∈ s.clients ∧ s.clients.Nodup ∧ s.seats.length ≤ s.rules.capacity ∧
  (s.seats.map Seat.pad).Nodup ∧ s.grants.Nodup ∧
  (∀ x ∈ s.seats, x.pad.pc ∈ s.clients ∧
    (x.name.map (fun n => labelOK n.text)).getD true = true ∧
    (s.phase = .playing → x.name.isSome = true)) ∧
  (∀ g ∈ s.grants, named s g.pad = true ∧ selectable s g.role = true) ∧
  (∀ a ∈ s.grants, ∀ b ∈ s.grants, a.role = b.role → a.pad.pc = b.pad.pc)

instance (s : State) : Decidable (Valid s) := by unfold Valid; infer_instance

def configure (sender : PC) (d : Draft) (r : Rules) : Option State :=
  let s : State := {session := d.session, checkpoint := d.store.current.file, unlocked := d.unlocked, rules := r}
  if sender = host ∧ d.store.current.mode = .multiplayer ∧ Valid s then some s else none

/-- Produced only by a trusted verifier, bound to this session and sender.
This is evidence of a successful external check, never a password sent by a guest. -/
structure Permit where
  session : Nat
  pc : PC
  verifier : Nat
  deriving DecidableEq, Repr

def admitted (s : State) (who : PC) (proof : Option Permit) : Bool :=
  match s.rules.verifier with
  | none => true
  | some key => decide (proof = some ⟨s.session, who, key⟩)

inductive Action
  | connect (proof : Option Permit)
  | pressY (port : Fin 4)
  | enterName (port : Fin 4) (name : Name)
  | leaveSeat (port : Fin 4)
  | assign (pad : Pad) (role : Role)
  | unassign (pad : Pad) (role : Role)
  | start
  | unlock (hero : Hero)
  | setDefense (mode : Defense)
  | disconnect
  deriving DecidableEq, Repr

def removeSeats (s : State) (drop : Pad → Bool) : State :=
  {s with seats := s.seats.filter fun x => !(drop x.pad)
          grants := s.grants.filter fun g => !(drop g.pad)}

def propose (s : State) (who : PC) (event : Action) : Option State :=
  let localPad (port : Fin 4) : Pad := ⟨who,port⟩
  match event with
  | .connect proof =>
    if s.phase = .lobby ∧ who ∉ s.clients ∧ admitted s who proof then
      some {s with clients := s.clients ++ [who]}
    else none
  | .pressY port =>
    if s.phase = .lobby ∧ who ∈ s.clients then
      some {s with seats := s.seats ++ [⟨localPad port,none⟩]}
    else none
  | .enterName port n =>
    let pad := localPad port
    if s.phase = .lobby ∧ (⟨pad,none⟩ : Seat) ∈ s.seats ∧ labelOK n.text then
      let players := s.seats.map fun x => if x.pad = pad then {x with name := some n} else x
      -- P1 is the first host controller. The host can move the Party grant.
      let auto := who == host && port == 0 && !(s.grants.any fun g => g.role == .party)
      some {s with seats := players, grants := if auto then ⟨pad,.party⟩ :: s.grants else s.grants}
    else none
  | .leaveSeat port =>
    if localPad port ∈ s.seats.map Seat.pad then some (removeSeats s (· == localPad port)) else none
  | .assign pad role =>
    if who = host ∨ who = pad.pc then some {s with grants := ⟨pad,role⟩ :: s.grants} else none
  | .unassign pad role =>
    if (who = host ∨ who = pad.pc) ∧ (⟨pad,role⟩ : Grant) ∈ s.grants then
      some {s with grants := s.grants.erase ⟨pad,role⟩}
    else none
  | .start =>
    if who = host ∧ s.phase = .lobby ∧ s.seats ≠ [] then some {s with phase := .playing}
    else none
  | .unlock h =>
    if who = host ∧ s.phase = .playing ∧ h ∉ s.unlocked then some {s with unlocked := h :: s.unlocked}
    else none
  | .setDefense m =>
    if who = host then some {s with rules.defense := m} else none
  | .disconnect =>
    if who ≠ host ∧ who ∈ s.clients then
      some {(removeSeats s (fun p => p.pc == who)) with clients := s.clients.erase who}
    else none

/-- The host serializes requests against the current revision. A second
contender for the last seat has to apply to the new state. -/
def step (s : State) (who : PC) (event : Action) : Option State :=
  match propose s who event with
  | none => none
  | some next =>
    let t := {next with revision := s.revision + 1}
    if Valid t then some t else none

theorem configured {sender d r s} (ok : configure sender d r = some s) :
    sender = host ∧ Valid s ∧ s.checkpoint = d.store.current.file := by
  simp only [configure] at ok
  split at ok
  · rename_i h
    cases ok
    exact ⟨h.1,h.2.2,rfl⟩
  · contradiction

theorem accepted {s t who a} (ok : step s who a = some t) :
    Valid t ∧ t.revision = s.revision + 1 ∧
    ∃ candidate, propose s who a = some candidate ∧ t = {candidate with revision := s.revision + 1} := by
  unfold step at ok
  split at ok
  · contradiction
  · rename_i next proposal
    dsimp only at ok
    split at ok
    · rename_i h
      cases ok
      exact ⟨h,rfl,next,proposal,rfl⟩
    · contradiction

theorem password_required {s t who proof key} (protectedRoom : s.rules.verifier = some key)
    (ok : step s who (.connect proof) = some t) :
    proof = some ⟨s.session, who, key⟩ := by
  obtain ⟨_,_,_,proposal,_⟩ := accepted ok
  simp [propose, admitted, protectedRoom] at proposal
  grind

theorem controller_reserved {s t who port name}
    (ok : step s who (.enterName port name) = some t) :
    (⟨⟨who,port⟩,none⟩ : Seat) ∈ s.seats ∧ labelOK name.text = true := by
  obtain ⟨_,_,_,proposal,_⟩ := accepted ok
  simp [propose] at proposal
  grind

theorem no_overbooking {s t who port} (ok : step s who (.pressY port) = some t) :
    s.seats.length < s.rules.capacity ∧ (⟨who, port⟩ : Pad) ∉ s.seats.map Seat.pad := by
  obtain ⟨v,_,next,proposal,rfl⟩ := accepted ok
  simp [propose] at proposal
  obtain ⟨_,rfl⟩ := proposal
  simp [Valid] at v
  grind

theorem shared_only_locally {s : State} (v : Valid s) {a b : Grant}
    (ha : a ∈ s.grants) (hb : b ∈ s.grants) (same : a.role = b.role) :
    a.pad.pc = b.pad.pc := by
  obtain ⟨_,_,_,_,_,_,_,_,_,localOnly⟩ := v
  exact localOnly a ha b hb same

theorem available_in_lobby {s : State} (v : Valid s) (lobby : s.phase = .lobby)
    (restricted : s.rules.availableOnly = true) {pad h}
    (assigned : (⟨pad,.hero h⟩ : Grant) ∈ s.grants) : h ∈ s.unlocked := by
  obtain ⟨_,_,_,_,_,_,_,_,perm,_⟩ := v
  have ok := (perm _ assigned).2
  simpa [selectable, lobby, restricted, allowed] using ok

/-- Invalid or delayed requests cannot displace an existing seat. A client
must first see the new revision before retrying a rejected edit. -/
structure Request where
  session : Nat
  revision : Nat
  sender : PC
  action : Action

def applyRequest (s : State) (r : Request) : State :=
  if r.session = s.session ∧ r.revision = s.revision then
    (step s r.sender r.action).getD s
  else s

theorem apply_valid {s : State} (v : Valid s) (r : Request) :
    Valid (applyRequest s r) := by
  unfold applyRequest
  split
  · cases h : step s r.sender r.action with
    | none => exact v
    | some t => exact (accepted h).1
  · exact v

theorem trace_valid {s : State} (v : Valid s) (rs : List Request) :
    Valid (rs.foldl applyRequest s) := by
  induction rs generalizing s with
  | nil => exact v
  | cons r rs ih => exact ih (apply_valid v r)

theorem once (s : State) (r : Request) :
    applyRequest (applyRequest s r) r = applyRequest s r := by
  by_cases same : r.session = s.session ∧ r.revision = s.revision
  · cases e : step s r.sender r.action with
    | none => simp [applyRequest, same, e]
    | some t =>
      have changed := (accepted e).2.1
      have ne : r.revision ≠ t.revision := by omega
      have one : applyRequest s r = t := by simp [applyRequest, same, e]
      rw [one]
      simp [applyRequest, ne]
  · simp [applyRequest, same]

theorem removed {s t who} (ok : step s who .disconnect = some t) :
    (∀ g ∈ t.grants, g.pad.pc ≠ who) ∧ (∀ x ∈ t.seats, x.pad.pc ≠ who) := by
  obtain ⟨_,_,candidate,proposal,rfl⟩ := accepted ok
  simp [propose] at proposal
  obtain ⟨_,rfl⟩ := proposal
  simp [removeSeats]

/-- Slot labels for the lobby. A pending controller is visible before it has
a name. It cannot control a character until it has joined. -/
inductive Slot
  | pressY
  | typing (pad : Pad)
  | joined (pad : Pad) (name : Name)
  deriving DecidableEq, Repr

def slots (s : State) : List Slot :=
  (s.seats.map fun x => match x.name with
    | none => .typing x.pad
    | some n => .joined x.pad n) ++
  List.replicate (s.rules.capacity - s.seats.length) .pressY

theorem slot_count {s : State} (v : Valid s) :
    (slots s).length = s.rules.capacity := by
  have cap := v.2.2.2.2.1
  simp [slots]
  omega

/-- Both the HUD and the protocol use this predicate. Locked heroes are
permitted as future settings but never give input authority while locked. -/
def controls (s : State) (r : Role) (pad : Pad) : Bool :=
  decide (pad.pc ∈ s.clients ∧ (⟨pad,r⟩ : Grant) ∈ s.grants) &&
    allowed s r && named s pad

def controllers (s : State) (r : Role) : List Seat :=
  s.seats.filter fun seat => controls s r seat.pad

theorem displayed_iff (s : State) (r : Role) (seat : Seat) :
    seat ∈ controllers s r ↔ seat ∈ s.seats ∧ controls s r seat.pad = true := by
  simp [controllers]

theorem one_machine {s : State} (v : Valid s) {r p q}
    (a : controls s r p = true) (b : controls s r q = true) : p.pc = q.pc := by
  simp [controls] at a b
  exact shared_only_locally v a.1.1.2 b.1.1.2 rfl

theorem locked_inactive (s : State) (h : Hero) (locked : h ∉ s.unlocked) (p : Pad) :
    controls s (.hero h) p = false := by simp [controls, allowed, locked]

end Coop.Room
