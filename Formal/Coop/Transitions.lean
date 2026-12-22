namespace Coop.Transitions

/-! One head of the campaign FIFO. Identity is the local event key (kind,
origin world and load, adapter detail) and a connection-local serial. The
authenticated relay supplies observations. A receipt without a continuation
only gates subsequent input. It cannot undo an engine side effect. -/

inductive Phase where
  | prepared | committed | applied | verified | failed
  deriving DecidableEq, Repr

inductive Command where
  | wait | commit | apply | verify | retire
  deriving DecidableEq, Repr

open Phase Command

def code : Phase → String
  | prepared => "p" | committed => "c" | applied => "d" | verified => "v" | failed => "x"

def wire : Command → String
  | wait => "-" | commit => "c" | apply => "d" | verify => "v" | retire => "r"

def decision : Bool → Phase → Phase → Command
  | true, prepared, prepared => commit
  | false, prepared, committed => apply
  | true, committed, applied => verify
  | false, applied, verified => verify
  | true, verified, verified => retire
  | _, _, _ => wait

structure Report where
  serial : Nat
  key : String
  phase : Phase
  deriving DecidableEq, Repr

/-- Tick freshness includes the session's transport and monotonicity checks. -/
def issue (host fresh : Bool) (a b : Report) : Command :=
  if fresh ∧ a.serial = b.serial ∧ a.key = b.key then decision host a.phase b.phase else wait

theorem guest_requires_host_commit (a b : Report) (fresh : Bool)
    (ok : issue false fresh a b = apply) :
    fresh = true ∧ a.serial = b.serial ∧ a.key = b.key ∧
    a.phase = prepared ∧ b.phase = committed := by
  unfold issue at ok
  split at ok
  · rename_i h
    refine ⟨h.1,h.2.1,h.2.2,?_⟩
    cases ha : a.phase <;> cases hb : b.phase <;> simp_all [decision]
  · contradiction

theorem commit_requires_both_prepared (a b : Report) (fresh : Bool)
    (ok : issue true fresh a b = commit) :
    fresh = true ∧ a.serial = b.serial ∧ a.key = b.key ∧
    a.phase = prepared ∧ b.phase = prepared := by
  unfold issue at ok
  split at ok
  · rename_i h
    refine ⟨h.1,h.2.1,h.2.2,?_⟩
    cases ha : a.phase <;> cases hb : b.phase <;> simp_all [decision]
  · contradiction

theorem stale_or_mismatched (host fresh : Bool) (a b : Report)
    (bad : fresh = false ∨ a.serial ≠ b.serial ∨ a.key ≠ b.key) :
    issue host fresh a b = wait := by
  unfold issue
  split
  · simp_all
  · rfl

theorem host_verifies_after_application (a b : Phase) (ok : decision true a b = verify) :
    a = committed ∧ b = applied := by
  cases a <;> cases b <;> simp_all [decision]

theorem host_retires_after_both_verify (a b : Phase) (ok : decision true a b = retire) :
    a = verified ∧ b = verified := by
  cases a <;> cases b <;> simp_all [decision]

/-- The trailing guest may retire when the host has advanced, even if
the idle snapshot was coalesced. It cannot apply the next continuation. -/
def trailing (localHead lastHost : Report) (idle : Bool) : Bool :=
  decide (localHead.phase = verified ∧
    ((idle = true ∧ lastHost.serial = localHead.serial ∧ lastHost.key = localHead.key ∧
        lastHost.phase = verified) ∨
     (idle = false ∧ lastHost.serial = localHead.serial + 1 ∧ lastHost.phase = prepared)))

theorem trailing_already_verified (a b : Report) (idle : Bool) (ok : trailing a b idle) :
    a.phase = verified := by
  simp [trailing] at ok
  exact ok.1

def current (first now ticket : Nat) : Bool :=
  decide (0 < first ∧ first ≤ ticket ∧ ticket < now ∧ now ≤ ticket + 6 ∧ now ≤ first + 600)

/-- Local continuation is consumed before control returns to the engine.
Retirement is terminal for this serial. Later serials get new machines. -/
def consume (host : Bool) : Phase → Command → Phase × Nat
  | prepared, commit => if host then (committed,1) else (prepared,0)
  | prepared, apply => if host then (prepared,0) else (applied,1)
  | committed, verify => if host then (verified,0) else (committed,0)
  | applied, verify => if host then (applied,0) else (verified,0)
  | phase, _ => (phase,0)

def deliver (host : Bool) (here : Report) (serial first now ticket : Nat) (cmd : Command) :
    Phase × Nat :=
  if here.serial = serial ∧ current first now ticket then consume host here.phase cmd
  else (here.phase,0)

theorem old_or_wrong_command (host : Bool) (a : Report) (s first now ticket : Nat) (c : Command)
    (bad : a.serial ≠ s ∨ ticket < first ∨ now ≤ ticket ∨ ticket + 6 < now ∨ first + 600 < now) :
    (deliver host a s first now ticket c).2 = 0 := by
  unfold deliver
  split
  · rename_i h
    simp [current] at h
    omega
  · rfl

def attempts (host : Bool) (phase : Phase) : List Command → Nat
  | [] => 0
  | c :: cs =>
    let (next,n) := consume host phase c
    n + attempts host next cs

/-- Includes duplicated, reordered, role-inappropriate and reentrant calls. -/
theorem at_most_once (host : Bool) (p : Phase) (xs : List Command) :
    attempts host p xs ≤ if p = prepared then 1 else 0 := by
  induction xs generalizing p with
  | nil => simp [attempts]
  | cons c cs ih =>
    have bound := ih (consume host p c).1
    cases p <;> cases c <;> cases host <;> simp_all [attempts, consume]

theorem stopped_never_runs (host : Bool) (xs : List Command) : attempts host failed xs = 0 := by
  have h := at_most_once host failed xs
  simpa using h

/-- Composition for one matched head. A scheduling choice delivers a
fresh decision to one bridge or stutters. A missing report, rejected
ticket or a delay that yields no command is a stutter. This projection
ends at joint verification, before queue retirement. -/
abbrev Pair := Phase × Phase

def advance (s : Pair) : Option Bool → Pair
  | none => s
  | some true => ((consume true s.1 (decision true s.1 s.2)).1, s.2)
  | some false => (s.1, (consume false s.2 (decision false s.2 s.1)).1)

inductive Ordered : Pair → Prop where
  | ready : Ordered (prepared,prepared)
  | host : Ordered (committed,prepared)
  | both : Ordered (committed,applied)
  | ack : Ordered (verified,applied)
  | done : Ordered (verified,verified)

theorem advance_ordered (s : Pair) (turn : Option Bool) (h : Ordered s) :
    Ordered (advance s turn) := by
  cases h <;> cases turn with
  | none => constructor
  | some side => cases side <;> constructor

theorem scheduled_order (s : Pair) (schedule : List (Option Bool)) (h : Ordered s) :
    Ordered (schedule.foldl advance s) := by
  induction schedule generalizing s with
  | nil => exact h
  | cons first rest ih => exact ih _ (advance_ordered s first h)

theorem no_guest_ahead (schedule : List (Option Bool)) :
    let s := schedule.foldl advance (prepared,prepared)
    (s.2 = applied → s.1 = committed ∨ s.1 = verified) ∧
    (s.2 = verified → s.1 = verified) := by
  have h := scheduled_order _ schedule .ready
  dsimp only
  generalize schedule.foldl advance (prepared,prepared) = s at *
  cases h <;> simp

theorem clean_run :
    [some true,some false,some true,some false].foldl advance (prepared,prepared) =
    (verified,verified) := by rfl

namespace Interaction

/-- The guest receives a local load, serial and sample. It can prepare
only its own unique overlapping actor. No callable is transmitted. -/
def canPrepare (guest idle : Bool) (count serial load proposed origin stamp now : Nat) : Bool :=
  decide (guest = true ∧ idle = true ∧ count = 1 ∧ proposed = serial + 1 ∧ origin = load) &&
    current stamp now stamp

theorem unique_fresh (g i : Bool) (n s l p o t now : Nat)
    (ok : canPrepare g i n s l p o t now = true) :
    g = true ∧ i = true ∧ n = 1 ∧ p = s + 1 ∧ o = l ∧ 0 < t ∧ t < now ∧ now ≤ t + 6 := by
  simp [canPrepare, current] at ok
  exact ⟨ok.1.1,ok.1.2.1,ok.1.2.2.1,ok.1.2.2.2.1,ok.1.2.2.2.2,by omega,by omega,by omega⟩

inductive Parent where
  | register | execute

inductive Effect where
  | hold | prompt | action
  deriving DecidableEq

/-- Only a second, still eligible pass can use the engine predicate.
The registration parent cannot consume an execution permission. -/
def resume (parent : Parent) (eligible near host : Bool) (a : Report)
    (serial first now ticket : Nat) (cmd : Command) : Effect :=
  if eligible && near then
    match parent with
    | .register => .prompt
    | .execute => if (deliver host a serial first now ticket cmd).2 = 1 then .action else .hold
  else .hold

theorem prompt_cannot_dispatch (e n h : Bool) (a : Report) (s f t u : Nat) (c : Command) :
    resume .register e n h a s f t u c ≠ .action := by
  cases e <;> cases n <;> simp [resume]

theorem dispatch_requires_authority (p : Parent) (e n h : Bool) (a : Report)
    (s f t u : Nat) (c : Command)
    (ok : resume p e n h a s f t u c = .action) :
    p = .execute ∧ e = true ∧ n = true ∧ a.phase = .prepared ∧
      s = a.serial ∧ current f t u = true ∧ c = (if h then .commit else .apply) := by
  cases p with
  | register => exact False.elim (prompt_cannot_dispatch _ _ _ _ _ _ _ _ _ ok)
  | execute =>
    simp [resume, deliver] at ok
    split at ok <;> simp_all
    split at ok <;> simp_all
    cases hp : a.phase <;> cases c <;> cases h <;> simp_all [consume]

end Interaction

namespace Portal

/-- The caller branches first on admission, then on an optional failure
wrapper. Forcing the first answer alone is insufficient. -/
inductive Effect | quiet | travel | failure deriving DecidableEq, Repr

def parent (eligible wrapper : Bool) : Effect :=
  if eligible then .travel else if wrapper then .failure else .quiet

def replay (host matched near eligible wrapper : Bool) (a : Report)
    (serial first now ticket : Nat) (cmd : Command) : Effect :=
  let approved := Interaction.resume .execute matched near host a serial first now ticket cmd
  let pass := approved == .action
  parent (pass && eligible) (pass && wrapper)

theorem false_alone_can_dispatch : parent false true = .failure := rfl

theorem both_branches_require_permission (h m n e w : Bool) (a : Report) (s f t u : Nat)
    (c : Command) (effect : replay h m n e w a s f t u c ≠ .quiet) :
    m = true ∧ n = true ∧ a.phase = .prepared ∧ s = a.serial ∧
    current f t u = true ∧ c = (if h then .commit else .apply) := by
  have ok : Interaction.resume .execute m n h a s f t u c = .action := by
    cases eq : Interaction.resume .execute m n h a s f t u c <;>
      simp [replay,eq,parent] at effect ⊢
  exact (Interaction.dispatch_requires_authority _ _ _ _ _ _ _ _ _ _ ok).2

end Portal
end Coop.Transitions
