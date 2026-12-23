import Coop.Transitions

namespace Coop.RoomQueue

/- A receipt depends on the authenticated channel index. The revision and
   two serials distinguish a gameplay decision from a local Lua FIFO head.
   The trace contains only successful, advancing local readbacks. -/
structure Key where
  session : Nat
  epoch : Nat
  revision : Nat
  decision : Nat
  head : Nat
  detail : String
  deriving DecidableEq

inductive Stage | ready | applied | verified | retired deriving DecidableEq

structure Receipt where
  key : Key
  pc : Nat
  stage : Stage
  deriving DecidableEq

structure Room where
  key : Key
  guests : List Nat

def allAt (r : Room) (trace : List Receipt) (stage : Stage) : Prop :=
  ∀ pc ∈ 0 :: r.guests, Receipt.mk r.key pc stage ∈ trace

def mayRecord (r : Room) (trace : List Receipt) (x : Receipt) : Prop :=
  x.key = r.key ∧ x.pc ∈ 0 :: r.guests ∧ x ∉ trace ∧
    (x.pc = 0 ∨ Receipt.mk r.key 0 x.stage ∈ trace) ∧
    match x.stage with
    | .ready => True
    | .applied => allAt r trace .ready
    | .verified => allAt r trace .applied
    | .retired => allAt r trace .verified

inductive History (r : Room) : List Receipt → Prop where
  | start : History r []
  | append {t x} : History r t → mayRecord r t x → History r (x :: t)

theorem guest_apply {r t pc} (guest : pc ≠ 0)
    (step : mayRecord r t ⟨r.key,pc,.applied⟩) :
    Receipt.mk r.key 0 .applied ∈ t ∧ allAt r t .ready :=
  ⟨step.2.2.2.1.resolve_left guest, step.2.2.2.2⟩

theorem no_duplicate {r t} (run : History r t) : t.Nodup := by
  induction run with
  | start => exact .nil
  | append _ allowed ih => exact List.nodup_cons.mpr ⟨allowed.2.2.1,ih⟩

theorem readback {r t x} (run : History r t) (seen : x ∈ t) :
    ∃ before after, t = after ++ x :: before ∧ mayRecord r before x := by
  induction run with
  | start => simp at seen
  | @append t y _ allowed ih =>
    rcases List.mem_cons.mp seen with eq | seen
    · subst x
      exact ⟨t,[],rfl,allowed⟩
    · obtain ⟨b,a,e,s⟩ := ih seen
      exact ⟨b,y::a,by simp [e],s⟩

theorem complete_before {r t} (run : History r t) (s prev : Stage)
    (order : (s = .applied ∧ prev = .ready) ∨ (s = .verified ∧ prev = .applied) ∨
      (s = .retired ∧ prev = .verified)) (done : allAt r t s) : allAt r t prev := by
  obtain ⟨b,a,e,h⟩ := readback run (done 0 (by simp))
  have prior : allAt r b prev := by
    rcases order with ⟨rfl,rfl⟩ | ⟨rfl,rfl⟩ | ⟨rfl,rfl⟩ <;> exact h.2.2.2.2
  intro pc member
  rw [e]
  exact List.mem_append_right _ (List.mem_cons_of_mem _ (prior pc member))

theorem release_requires_all {r t} (run : History r t) (released : allAt r t .retired) :
    allAt r t .ready ∧ allAt r t .applied ∧ allAt r t .verified := by
  have v := complete_before run .retired .verified (by simp) released
  have a := complete_before run .verified .applied (by simp) v
  exact ⟨complete_before run .applied .ready (by simp) a,a,v⟩

theorem absent_blocks {r t pc} (member : pc ∈ r.guests)
    (absent : Receipt.mk r.key pc .retired ∉ t) : ¬ allAt r t .retired :=
  fun complete => absent (complete pc (List.mem_cons_of_mem _ member))

-- The transport carries a native grade or explicit expiry. Arrival
-- time is absent. Each code is checked against the same local interval.
def timelyGrade (code time opens closes : Nat) : Bool :=
  decide (code ≤ 3 ∧ opens < closes ∧
    if code = 3 then closes ≤ time else opens ≤ time ∧ time < closes)

theorem accepted_grade {code time opens closes}
    (valid : timelyGrade code time opens closes = true) (graded : code ≠ 3) :
    opens ≤ time ∧ time < closes := by
  simp [timelyGrade,graded] at valid
  exact valid.2.2

theorem expiry_after_close {time opens closes}
    (valid : timelyGrade 3 time opens closes = true) : closes ≤ time := by
  simp [timelyGrade] at valid
  exact valid.2

-- In a verified queue the key names the locally recomputed evidence
-- for each channel. The native readback and encoding are assumptions.
theorem every_observation {r t} (run : History r t)
    (evidence : Nat → String)
    (read : ∀ pc, Receipt.mk r.key pc .ready ∈ t → evidence pc = r.key.detail)
    (released : allAt r t .retired) :
    ∀ pc ∈ 0 :: r.guests, evidence pc = evidence 0 := by
  have ready := (release_requires_all run released).1
  intro pc member
  exact (read pc (ready pc member)).trans (read 0 (ready 0 (by simp))).symm

/- The streaming campaign host has one validator per authenticated PC.
   A projected observation carries the guest's actual ticket. The common
   decision, result and host ticket must survive the projection unchanged.
   The local checkpoint, role and ticket readbacks are hypotheses. -/
structure Projected where
  key : Key
  hostTicket : Nat
  guestTicket : Nat
  owner : Nat
  port : Nat
  outcome : String
  deriving DecidableEq

def project (p : Projected) (tickets : Nat → Nat) (pc : Nat) : Projected :=
  { p with guestTicket := tickets pc }

def unanimous (guests : List Nat) (p : Projected) (tickets : Nat → Nat)
    (votes : Nat → Option Projected) : Bool :=
  !guests.isEmpty && guests.all fun pc =>
    decide (tickets pc > 0 ∧ votes pc = some (project p tickets pc))

theorem granted_at {guests p tickets votes}
    (granted : unanimous guests p tickets votes = true) {pc} (member : pc ∈ guests) :
    tickets pc > 0 ∧ votes pc = some (project p tickets pc) := by
  simp only [unanimous, Bool.and_eq_true, List.all_eq_true, decide_eq_true_eq] at granted
  exact granted.2 pc member

theorem missing_holds {guests p tickets votes pc} (member : pc ∈ guests)
    (absent : votes pc = none) : unanimous guests p tickets votes = false := by
  cases h : unanimous guests p tickets votes with
  | false => rfl
  | true => have vote := (granted_at h member).2
            simp [absent] at vote

theorem stale_holds {guests p tickets votes pc old} (member : pc ∈ guests)
    (reply : votes pc = some old) (stale : old.guestTicket ≠ tickets pc ∨ old.key ≠ p.key) :
    unanimous guests p tickets votes = false := by
  cases h : unanimous guests p tickets votes with
  | false => rfl
  | true =>
    have eq := Option.some.inj (reply.symm.trans (granted_at h member).2)
    simp [eq, project] at stale

theorem same_outcome {guests p tickets votes i j a b}
    (granted : unanimous guests p tickets votes = true)
    (left : i ∈ guests) (right : j ∈ guests)
    (va : votes i = some a) (vb : votes j = some b) :
    a.outcome = b.outcome ∧ a.owner = b.owner ∧ a.port = b.port ∧
    a.hostTicket = b.hostTicket ∧ a.guestTicket = tickets i ∧ b.guestTicket = tickets j := by
  rw [Option.some.inj (va.symm.trans (granted_at granted left).2),
      Option.some.inj (vb.symm.trans (granted_at granted right).2)]
  simp [project]

-- Every guest's physical controller is strictly above the virtual host
-- seats. On an observing guest only virtual P1 can play a remote reaction.
def gameSeat (hostPads owner port pc : Nat) : Nat :=
  if owner = 0 then port + 1
  else if pc = 0 ∨ pc = owner then hostPads + port + 1 else 1

theorem assigned_guest {hostPads owner port pc : Nat}
    (hosts : 0 < hostPads) (remote : owner ≠ 0) (guest : pc ≠ 0) :
    hostPads < gameSeat hostPads owner port pc ↔ pc = owner := by
  simp only [gameSeat, remote, guest, false_or, if_false]
  split <;> omega

end Coop.RoomQueue
