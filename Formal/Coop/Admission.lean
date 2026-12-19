import Coop.Campaign

namespace Coop.Campaign

/-- Already parsed, nonnegative 32-bit counters. The receiver tracks the
most recent completion it actually observed, which can lag the sender. -/
structure Cursor where
  epoch : Nat
  completed : Nat
  heard : Nat
  deriving Repr

def maxEpoch : Nat := 2147483647

def legacy (s : Cursor) (next done : Nat) : Bool :=
  decide (s.epoch < maxEpoch ∧ next = s.epoch + 1 ∧ s.heard ≤ done ∧ done ≤ next ∧
    (s.epoch = 0 ∨ s.completed = s.epoch ∧ s.heard = s.epoch))

def canAdvance (s : Cursor) (next done : Nat) : Bool :=
  decide (s.epoch < maxEpoch ∧ next = s.epoch + 1 ∧ s.completed = s.epoch ∧
    s.heard ≤ done ∧ s.epoch ≤ done ∧ done ≤ next)

def Valid (s : Cursor) : Prop := s.completed ≤ s.epoch ∧ s.heard ≤ s.epoch

/-- A guest finished load 1, and the host's first report of finishing it is
the header for load 2. The old receiver disconnected on that valid header. -/
def beforeReport : Machine :=
  let seed : Save := ⟨0, 100, 101⟩
  let t : Ticket := ⟨8, 1, seed⟩
  run (init 8 seed)
    [.beginLoad .host seed true, .verified t, .install t true,
     .world .guest t, .world .host t, .ack .host t]

theorem combined_witness :
    let m := beforeReport
    let n := m.ticket.epoch
    let guest : Cursor := ⟨n, if m.guestDone then n else 0, if m.atGuest then n else 0⟩
    ready m .host = true ∧ ready m .guest = false ∧
    legacy guest 2 1 = false ∧ canAdvance guest 2 1 = true ∧
    ready (step m (.beginLoad .host m.ticket.save true)) .guest = false := by
  decide

theorem preserves_old (s : Cursor) (next done : Nat) (v : Valid s)
    (h : legacy s next done = true) : canAdvance s next done = true := by
  simp only [legacy, canAdvance, decide_eq_true_eq, Valid] at *
  omega

theorem exactly_new_cases (s : Cursor) (next done : Nat) (v : Valid s) :
    (canAdvance s next done = true ∧ legacy s next done = false) ↔
    (s.epoch < maxEpoch ∧ next = s.epoch + 1 ∧ s.completed = s.epoch ∧
      s.heard < s.epoch ∧ s.epoch ≤ done ∧ done ≤ next) := by
  simp only [legacy, canAdvance, decide_eq_true_eq, decide_eq_false_iff_not, Valid] at *
  omega

theorem never_skips (s : Cursor) (next done : Nat) (h : canAdvance s next done = true) :
    next = s.epoch + 1 ∧ s.completed = s.epoch ∧ s.heard ≤ done ∧ s.epoch ≤ done ∧
      done ≤ next ∧ next ≤ maxEpoch ∧ s.completed < next := by
  simp only [canAdvance, decide_eq_true_eq] at h
  omega

/-- A ready host has actually seen guest completion. Even if the guest has
not heard the host finish yet, the next host header suffices. -/
theorem ready_host_can_advance (m : Machine) (hs : Sound m) (hr : ready m .host = true)
    (bound : m.ticket.epoch < maxEpoch) (heard : Nat) (old : heard ≤ m.ticket.epoch) :
    let n := m.ticket.epoch
    canAdvance ⟨n, if m.guestDone then n else n-1, heard⟩ (n+1) n = true := by
  have guest : m.guestDone = true := hs.2.2.2.2.1 (by
    simp only [ready, Bool.and_eq_true] at hr
    exact hr.2.2)
  simp [guest, canAdvance, old, bound]

end Coop.Campaign
