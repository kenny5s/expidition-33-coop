import Coop.Prompts

/-! Host ordering and peer consumption. Replay follows authenticated host
arrival order. A screen may use a committed result once, after its local
reaction track is ready. A prediction cannot manufacture a receipt. -/
namespace Coop.Prompts
open Room

def ingest (s : State) (b : Round) (r : Report) : Round := (submit s b r).getD b

def replay (s : State) (id : Key) (acks : List Ack) (events : List Report) : Round :=
  events.foldl (ingest s) ⟨id,acks,[]⟩

theorem retained {s : State} {b : Round} (events : List Report) :
    (events.foldl (ingest s) b).id = b.id ∧
    (events.foldl (ingest s) b).ready = b.ready ∧
    ∀ r ∈ (events.foldl (ingest s) b).reports,
      r ∈ b.reports ∨ (r ∈ events ∧ permitted s b.id r = true) := by
  induction events generalizing b with
  | nil => simp
  | cons r rest ih =>
    rw [List.foldl_cons]
    obtain ⟨i,a,h⟩ := ih (b := ingest s b r)
    unfold ingest at *
    cases e : submit s b r with
    | none =>
      simp only [e,Option.getD_none] at i a h
      refine ⟨i,a,?_⟩
      intro q mem
      simp only [List.mem_cons]
      specialize h q mem
      grind
    | some t =>
      obtain ⟨_,auth,eq⟩ := accepted e
      simp only [e,Option.getD_some,eq] at i a h
      rw [eq]
      refine ⟨i,a,?_⟩
      intro q mem
      specialize h q mem
      simp only [List.mem_cons] at h ⊢
      grind

/-- After one success no later legal event, including a release from a
second controller, can replace that role's result. Other roles can proceed. -/
theorem winner_stable {s : State} {b : Round} {r : Role} {w : Report}
    (won : winner b.reports r = some w) (later : List Report) :
    winner (later.foldl (ingest s) b).reports r = some w := by
  induction later generalizing b with
  | nil => exact won
  | cons e rest ih =>
    rw [List.foldl_cons]
    apply ih
    unfold ingest
    cases h : submit s b e with
    | none => exact won
    | some t =>
      have ne : e.role ≠ r := by
        intro same
        simp [submit, same, won] at h
      rw [(accepted h).2.2]
      simpa [winner,ne] using won

theorem all_authentic {s id acks events r}
    (mem : r ∈ (replay s id acks events).reports) :
    r ∈ events ∧ permitted s id r = true := by
  have h := (retained (s := s) (b := ⟨id,acks,[]⟩) events).2.2 r mem
  simpa using h

/-- Only the trusted host supplies engine callbacks and interruptions. -/
structure Batch where
  id : Key
  ready : List Ack
  events : List Report
  pending : List Deadline.Reaction := []
  interrupted : Bool := false

def Batch.answers (b : Batch) (s : State) := (replay s b.id b.ready b.events).reports

def Batch.complete (b : Batch) (children : List Deadline.Reaction) : Batch :=
  match b.pending with
  | [] => b
  | _ :: rest => {b with pending := children ++ rest}

/-- The host serial number stays monotonic across the campaign. -/
structure Log where
  serial : Nat := 0
  history : List (Key × List Report) := []
  deriving Repr

def releasable (s : State) (log : Log) (b : Batch) (sender : PC) (elapsed : Nat) : Prop :=
  sender = host ∧ b.id.serial = log.serial ∧ canBegin s b.id b.ready = true ∧
  b.id.window.closes ≤ elapsed ∧ b.pending = [] ∧ b.interrupted = false ∧
  ∀ role ∈ roles s b.id.window.prompt, (result s (b.answers s) role).isSome = true

instance (s l b p n) : Decidable (releasable s l b p n) := by unfold releasable; infer_instance

def commit (s : State) (log : Log) (b : Batch) (sender : PC) (elapsed : Nat) : Option Log :=
  if releasable s log b sender elapsed then
    some ⟨log.serial+1, (b.id,b.answers s) :: log.history⟩
  else none

theorem committed {s l b who now next} (ok : commit s l b who now = some next) :
    releasable s l b who now ∧ next.serial = l.serial + 1 ∧
    next.history = (b.id,b.answers s) :: l.history := by
  unfold commit at ok
  split at ok
  · rename_i h
    cases ok
    exact ⟨h,rfl,rfl⟩
  · contradiction

/-- After the window closes, additional network delay cannot change the
settled result for a fixed host-ordered collection of reports. -/
theorem same_after_delay {s l b who now next} (ok : commit s l b who now = some next)
    (extra : Nat) : commit s l b who (now+extra) = some next := by
  have later : releasable s l b who (now+extra) := by
    obtain ⟨sender,serial,ready,closed,empty,live,answers⟩ := (committed ok).1
    exact ⟨sender,serial,ready,by omega,empty,live,answers⟩
  have early := (committed ok).1
  simpa only [commit,if_pos later,if_pos early] using ok

theorem no_early_counter {s l b who now next} (ok : commit s l b who now = some next) :
    b.id.window.closes ≤ now ∧ b.pending = [] ∧ b.interrupted = false := by
  have h := (committed ok).1
  exact ⟨h.2.2.2.1,h.2.2.2.2.1,h.2.2.2.2.2.1⟩

theorem required_result {s l b who now next} (ok : commit s l b who now = some next)
    {r} (need : r ∈ roles s b.id.window.prompt) :
    ∃ i, result s (b.answers s) r = some i := by
  have h := (committed ok).1.2.2.2.2.2.2 r need
  exact Option.isSome_iff_exists.mp h

theorem no_skip_child (s l) (b : Batch) (who now) (head rest child more)
    (pending : b.pending = head :: rest) :
    commit s l (b.complete (child :: more)) who now = none := by
  simp [commit, releasable, Batch.complete, pending]

theorem once {s l b who now next} (ok : commit s l b who now = some next)
    (other : Batch) (same : other.id = b.id) (sender later) :
    commit s next other sender later = none := by
  obtain ⟨h,inc,_⟩ := committed ok
  have stale : other.id.serial ≠ next.serial := by rw [same,h.2.1,inc]; omega
  simp [commit, releasable, stale]

theorem changed_roster {s t : State} {l} {b : Batch} {who now} (old : b.id.revision = s.revision)
    {editor a} (change : step s editor a = some t) :
    commit t l b who now = none := by
  have diff : b.id.revision ≠ t.revision := by rw [old,(Room.accepted change).2.1]; omega
  have stale : b.id ≠ key t b.id.serial b.id.window := by
    intro eq
    exact diff (congrArg Key.revision eq)
  simp [commit, releasable, canBegin, stale]

/-- Peer playback requires the exact ticket it has been waiting for. A
replayed or out-of-order packet never moves the screen a second time. -/
def consume (expected : Key) (cursor : Nat) (sender : PC) (entry : Key × List Report) :
    Option Nat :=
  if sender = host ∧ entry.1 = expected ∧ cursor = expected.serial then some (cursor+1) else none

theorem consume_once {expected cursor sender entry next}
    (ok : consume expected cursor sender entry = some next) (again : Key × List Report) :
    consume expected next host again = none := by
  simp [consume] at ok
  obtain ⟨⟨_,_,eq⟩, rfl⟩ := ok
  simp [consume,eq]

end Coop.Prompts
