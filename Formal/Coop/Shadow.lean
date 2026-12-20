import Coop.Deadline

/-!
Bounded exploration of a pure combat reducer. A Future has no operation for
publishing native effects. A receipt can only come from the confirmed reducer.
-/
namespace Coop.Shadow
open Deadline

inductive Defense | miss | dodge | parry deriving DecidableEq, Repr

def options : Option Defense → List Defense
  | none => [.miss, .dodge, .parry]
  | some d => [d]

/-- The frozen roster fixes the order of slots. Never sample or trim alternatives. -/
def choices : List (Option Defense) → List (List Defense)
  | [] => [[]]
  | x :: xs => (options x).flatMap fun d => (choices xs).map (d :: ·)

def compatible : List (Option Defense) → List Defense → Prop
  | [], [] => True
  | x :: xs, d :: ds => (x = none ∨ x = some d) ∧ compatible xs ds
  | _, _ => False

theorem exhaustive (xs ds) : ds ∈ choices xs ↔ compatible xs ds := by
  induction xs generalizing ds with
  | nil => cases ds <;> simp [choices, compatible]
  | cons x xs ih =>
    cases ds with
    | nil => simp [choices, compatible]
    | cons d ds =>
      cases x <;> cases d <;> simp [choices, options, compatible, ih] <;> exact and_comm

theorem choice_count (xs : List (Option Defense)) :
    (choices xs).length = 3 ^ (xs.filter Option.isNone).length := by
  induction xs with
  | nil => rfl
  | cons x xs ih =>
    cases x <;> simp [choices, options, ih, Nat.pow_succ] <;> omega

variable {W A E K : Type}

structure Frame (A : Type) where
  beat : Beat
  action : A
  reports : Nat → Option Defense
  start : Nat
  reads : List Edge

def inputs (f : Frame A) := f.beat.affected.map f.reports

def report (f : Frame A) (a : Answer) (d : Defense) : Frame A :=
  if a.beat = f.beat ∧ a.slot ∈ f.beat.affected ∧ owns f.beat.layout a.sender a.slot ∧
      f.reports a.slot = none then
    {f with reports := fun i => if i = a.slot then some d else f.reports i}
  else f

theorem only_owner (f : Frame A) (a d) (changed : report f a d ≠ f) :
    a.beat = f.beat ∧ a.slot ∈ f.beat.affected ∧ owns f.beat.layout a.sender a.slot = true ∧
    f.reports a.slot = none ∧ (report f a d).reports a.slot = some d := by
  unfold report at *
  split at changed
  · rename_i h
    exact ⟨h.1, h.2.1, h.2.2.1, h.2.2.2, by simp [h]⟩
  · contradiction

theorem cannot_overwrite (f : Frame A) (a d i old) (seen : f.reports i = some old) :
    (report f a d).reports i = some old := by
  unfold report
  split
  · rename_i pre
    have ne : i ≠ a.slot := by intro h; rw [h, pre.2.2.2] at seen; contradiction
    simp [ne, seen]
  · exact seen

/-- Incorporating a real report can only remove alternatives. -/
theorem narrows (f : Frame A) (a d ds)
    (h : ds ∈ choices (inputs (report f a d))) : ds ∈ choices (inputs f) := by
  have same : (report f a d).beat = f.beat := by unfold report; split <;> rfl
  rw [inputs, same, exhaustive] at h
  rw [inputs, exhaustive]
  generalize f.beat.affected = slots at h ⊢
  induction slots generalizing ds with
  | nil => exact h
  | cons slot slots ih =>
    cases ds with
    | nil => exact h
    | cons x xs =>
      simp only [List.map_cons, compatible] at *
      refine ⟨?_, ih xs h.2⟩
      cases prior : f.reports slot with
      | none => exact Or.inl rfl
      | some old =>
        have kept := cannot_overwrite f a d slot old prior
        exact Or.inr (by simpa [kept] using h.1)

abbrev Reducer (W A E : Type) := W → A → List Defense → W × E

structure Future (W E : Type) where
  world : W
  staged : List E

def step (reduce : Reducer W A E) (p : Future W E) (f : Frame A) (ds : List Defense) :
    Future W E :=
  let r := reduce p.world f.action ds
  ⟨r.1, p.staged ++ [r.2]⟩

def expand (reduce : Reducer W A E) (ps : List (Future W E)) (f : Frame A) :=
  ps.flatMap fun p => (choices (inputs f)).map (step reduce p f)

theorem width (reduce : Reducer W A E) (ps : List (Future W E)) (f : Frame A) :
    (expand reduce ps f).length = ps.length * (choices (inputs f)).length := by
  induction ps with
  | nil => simp [expand]
  | cons p ps ih => simp [expand] at *; rw [ih, Nat.add_mul]; omega

/-- Each path uses one compatible reply per affected slot in each beat. -/
inductive Path (reduce : Reducer W A E) : Future W E → List (Frame A) → Future W E → Prop
  | nil (p) : Path reduce p [] p
  | cons {p f ds fs q} (choice : compatible (inputs f) ds)
      (tail : Path reduce (step reduce p f ds) fs q) : Path reduce p (f :: fs) q

structure Limits where
  depth : Nat
  branches : Nat
  horizon : Nat
  lead : Nat
  rate : Nat

/-- Only the projection for this read needs to agree. None means an
interruption or an unsupported projection and blocks advancement. -/
abbrev Observe (W E K : Type) := Use → Future W E → Option K

def consensus [DecidableEq K] (read : Observe W E K) (k : Use)
    (ps : List (Future W E)) : Option K :=
  match ps with
  | [] => none
  | p :: rest => do
    let v ← read k p
    if rest.all (fun q => decide (read k q = some v)) then some v else none

theorem consensus_iff [DecidableEq K] (read : Observe W E K) (k ps v) :
    consensus read k ps = some v ↔ ps ≠ [] ∧ ∀ p ∈ ps, read k p = some v := by
  cases ps with
  | nil => simp [consensus]
  | cons p rest =>
    cases h : read k p with
    | none => simp [consensus, h]
    | some val =>
      by_cases same : val = v <;> simp [consensus, h, List.all_eq_true, same]

def timely (lim : Limits) (now : Nat) (f : Frame A) : Bool :=
  decide (f.start ≤ now ∧ now < f.start + lim.horizon ∧ 0 < lim.rate) &&
  !f.reads.isEmpty && f.reads.all (fun e => known e &&
    before e (now - f.start) (reserve e.kind ⟨0,0,0,lim.lead,lim.rate⟩) lim.rate)

/-- Either extend the entire frontier or hold. Returning none is not a miss. -/
def attempt [DecidableEq K] (reduce : Reducer W A E) (read : Observe W E K)
    (lim : Limits) (now : Nat) (ps : List (Future W E)) (f : Frame A) : Option (List (Future W E)) :=
  if timely lim now f && decide (f.beat.affected.length ≤ 3 ∧
      ps.length * 3 ^ ((inputs f).filter Option.isNone).length ≤ lim.branches) then
    let next := expand reduce ps f
    if f.reads.all (fun e => (consensus read e.kind next).isSome) then some next else none
  else none

def replay [DecidableEq K] (reduce : Reducer W A E) (read : Observe W E K)
    (lim : Limits) (now : Nat) (ps : List (Future W E)) : List (Frame A) → Option (List (Future W E))
  | [] => some ps
  | f :: fs => (attempt reduce read lim now ps f).bind fun next => replay reduce read lim now next fs

variable [DecidableEq K] {reduce : Reducer W A E} {read : Observe W E K} {lim : Limits}
  {now : Nat} {ps next : List (Future W E)} {f : Frame A}

theorem attempt_ok (ok : attempt reduce read lim now ps f = some next) :
    next = expand reduce ps f ∧ next.length ≤ lim.branches ∧ timely lim now f = true ∧
    ∀ e ∈ f.reads, ∃ v, ∀ p ∈ next, read e.kind p = some v := by
  unfold attempt at ok
  split at ok
  · rename_i pre
    simp only [Bool.and_eq_true, decide_eq_true_eq] at pre
    dsimp only at ok
    split at ok
    · rename_i same
      simp only [Option.some.injEq] at ok
      subst next
      refine ⟨rfl, by rw [width, choice_count]; exact pre.2.2, pre.1, ?_⟩
      intro e mem
      have h := List.all_eq_true.mp same e mem
      obtain ⟨v, hv⟩ := Option.isSome_iff_exists.mp h
      exact ⟨v, ((consensus_iff _ _ _ _).mp hv).2⟩
    · contradiction
  · contradiction

theorem fork_present (p : Future W E) (mem : p ∈ ps) (ds : List Defense)
    (legal : compatible (inputs f) ds) : step reduce p f ds ∈ expand reduce ps f :=
  List.mem_flatMap.mpr ⟨p,mem,List.mem_map.mpr ⟨ds,(exhaustive _ _).mpr legal,rfl⟩⟩

/-- No prediction selected for convenience can dictate a dependent read.
This includes the branch corresponding to the eventual real report. -/
theorem safe_read (ok : attempt reduce read lim now ps f = some next)
    (e : Edge) (edge : e ∈ f.reads) :
    ∃ v, ∀ p ∈ ps, ∀ ds, compatible (inputs f) ds →
      read e.kind (step reduce p f ds) = some v := by
  obtain ⟨eq, _, _, same⟩ := attempt_ok ok
  obtain ⟨v,h⟩ := same e edge
  exact ⟨v, fun p hp ds legal => h _ (by rw [eq]; exact fork_present p hp ds legal)⟩

theorem replay_complete {fs : List (Frame A)} {p q : Future W E}
    (ok : replay reduce read lim now ps fs = some next)
    (start : p ∈ ps) (path : Path reduce p fs q) : q ∈ next := by
  induction path generalizing ps with
  | nil => simp [replay] at ok; rwa [← ok]
  | @cons p f ds fs q legal _ ih =>
    cases result : attempt reduce read lim now ps f with
    | none => simp [replay, result] at ok
    | some after =>
      simp [replay, result] at ok
      apply ih ok
      rw [(attempt_ok result).1]
      exact fork_present p start ds legal

theorem replay_bounded {fs : List (Frame A)}
    (ok : replay reduce read lim now ps fs = some next)
    (bound : ps.length ≤ lim.branches) :
    next.length ≤ lim.branches ∧ ∀ entry ∈ fs, timely lim now entry = true := by
  induction fs generalizing ps with
  | nil => simp [replay] at ok; subst next; simp [bound]
  | cons entry fs ih =>
    cases r : attempt reduce read lim now ps entry with
    | none => simp [replay, r] at ok
    | some after =>
      simp [replay, r] at ok
      obtain ⟨_, cap, time, _⟩ := attempt_ok r
      obtain ⟨size, rest⟩ := ih ok cap
      exact ⟨size, by simp [time]; exact rest⟩

structure Checkpoint (W : Type) where
  revision : Nat
  world : W

structure Window (W A : Type) where
  confirmed : Checkpoint W
  journal : List (Frame A)
  suspended : Bool

/-- Futures are derived data. They do not own the checkpoint or the reports. -/
def preview (reduce : Reducer W A E) (read : Observe W E K) (lim : Limits)
    (now : Nat) (s : Window W A) : Option (List (Future W E)) :=
  if !s.suspended && !s.journal.isEmpty &&
      decide (s.journal.length ≤ lim.depth ∧ 0 < lim.branches) then
    replay reduce read lim now [⟨s.confirmed.world, []⟩] s.journal
  else none

def rollback (s : Window W A) := {s with suspended := true}

theorem rollback_preserves (s : Window W A) :
    (rollback s).confirmed = s.confirmed ∧ (rollback s).journal = s.journal ∧
    rollback (rollback s) = rollback s := ⟨rfl, rfl, rfl⟩

theorem no_preview_after_rollback (s : Window W A) :
    preview reduce read lim now (rollback s) = none := by simp [preview, rollback]

theorem bounded {s : Window W A} (ok : preview reduce read lim now s = some next) :
    s.journal.length ≤ lim.depth ∧ next.length ≤ lim.branches ∧
    ∀ entry ∈ s.journal, now < entry.start + lim.horizon ∧
      ∀ e ∈ entry.reads, known e = true ∧
        before e (now-entry.start) (reserve e.kind ⟨0,0,0,lim.lead,lim.rate⟩) lim.rate = true := by
  unfold preview at ok
  split at ok
  · rename_i check
    simp only [Bool.and_eq_true, decide_eq_true_eq] at check
    obtain ⟨size, time⟩ := replay_bounded ok (by simp; omega)
    refine ⟨check.2.1, size, ?_⟩
    intro entry mem
    have t := time entry mem
    simp only [timely, Bool.and_eq_true, decide_eq_true_eq, List.all_eq_true] at t
    exact ⟨t.1.1.2.1, t.2⟩
  · contradiction

/-- Collect real defenses only. A speculative choice cannot fill a hole. -/
def collect : List (Option Defense) → Option (List Defense)
  | [] => some []
  | none :: _ => none
  | some d :: xs => (collect xs).map (d :: ·)

theorem resolved {xs ds} (ok : collect xs = some ds) :
    xs = ds.map some ∧ choices xs = [ds] := by
  induction xs generalizing ds with
  | nil => simp [collect] at ok; subst ds; exact ⟨rfl,rfl⟩
  | cons d xs ih =>
    cases d with
    | none => simp [collect] at ok
    | some d =>
      cases h : collect xs with
      | none => simp [collect, h] at ok
      | some tail =>
        simp [collect, h] at ok
        subst ds
        obtain ⟨raw, unique⟩ := ih h
        exact ⟨by simp [raw], by simp [choices, options, unique]⟩

/-- The sole event-producing operation re-evaluates the oldest hit with exact
answers from committed state. The trusted host declares reactions drained. -/
def confirm (reduce : Reducer W A E) (s : Window W A) (sender : Side)
    (ticket : Beat) (pending : Bool) : Option (Window W A × E) :=
  match s.journal with
  | [] => none
  | head :: tail =>
    if sender = .host ∧ ticket = head.beat ∧ ticket.base = s.confirmed.revision ∧
        pending = false ∧ head.beat.affected ≠ [] then
      (collect (inputs head)).map fun ds =>
        let r := reduce s.confirmed.world head.action ds
        (⟨⟨s.confirmed.revision + 1, r.1⟩,tail,false⟩, r.2)
    else none

variable {s t : Window W A} {sender : Side} {ticket : Beat} {pending : Bool} {effect : E}

theorem from_checkpoint (ok : confirm reduce s sender ticket pending = some (t,effect)) :
    sender = .host ∧ ticket.base = s.confirmed.revision ∧ pending = false ∧
    t.confirmed.revision = s.confirmed.revision + 1 ∧
    ∃ head ds, s.journal = head :: t.journal ∧ ticket = head.beat ∧
      inputs head = ds.map some ∧ choices (inputs head) = [ds] ∧
      reduce s.confirmed.world head.action ds = (t.confirmed.world, effect) := by
  cases h : s.journal with
  | nil => simp [confirm, h] at ok
  | cons head tail =>
    simp only [confirm,h] at ok
    split at ok
    · rename_i pre
      cases reports : collect (inputs head) with
      | none => simp [reports] at ok
      | some ds =>
        simp [reports] at ok
        obtain ⟨rfl,rfl⟩ := ok
        obtain ⟨raw, unique⟩ := resolved reports
        exact ⟨pre.1, pre.2.2.1, pre.2.2.2.1, rfl, head, ds, rfl, pre.2.1, raw, unique, rfl⟩
    · contradiction

theorem exactly_once (ok : confirm reduce s sender ticket pending = some (t,effect))
    (other : Side) (wait : Bool) : confirm reduce t other ticket wait = none := by
  obtain ⟨_, base, _, rev, _⟩ := from_checkpoint ok
  have stale : ticket.base ≠ t.confirmed.revision := by omega
  cases h : t.journal <;> simp [confirm,h,stale]

theorem stale_or_guest (s : Window W A) (who : Side) (b : Beat) (wait : Bool)
    (bad : who ≠ .host ∨ b.base ≠ s.confirmed.revision ∨ wait = true) :
    confirm reduce s who b wait = none := by
  cases h : s.journal <;> rcases bad with bad|bad|bad <;> simp [confirm,h,bad]

theorem rollback_same_commit (s : Window W A) (who ticket wait) :
    confirm reduce (rollback s) who ticket wait = confirm reduce s who ticket wait := by
  simp [confirm,rollback]

/-- Replaying the remaining input log after a late confirmation gives exactly
the same final state as playing the true prefix and that suffix from scratch.
Only the prefix's receipt was published. -/
theorem prepend_effect {p q : Future W E} {fs : List (Frame A)} (e : E)
    (path : Path reduce p fs q) :
    Path reduce {p with staged := e :: p.staged} fs {q with staged := e :: q.staged} := by
  induction path with
  | nil => exact .nil _
  | cons legal _ ih => exact .cons legal ih

theorem rebase (ok : confirm reduce s sender ticket pending = some (t,effect))
    {q : Future W E} (suffix : Path reduce ⟨t.confirmed.world, []⟩ t.journal q) :
    Path reduce ⟨s.confirmed.world, []⟩ s.journal ⟨q.world, effect :: q.staged⟩ := by
  obtain ⟨_, _, _, _, head, ds, log, _, _, unique, result⟩ := from_checkpoint ok
  rw [log]
  have legal : compatible (inputs head) ds := (exhaustive _ _).mp (by simp [unique])
  apply Path.cons legal
  simpa [step, result] using prepend_effect effect suffix

/-- The receipt and any remaining suffix of a corrected run were among the
original possibilities. A late answer can never introduce a new outcome. -/
theorem late_reply {q : Future W E} {a : Answer} {d : Defense} {fs : List (Frame A)}
    (old : replay reduce read lim now [⟨s.confirmed.world, []⟩] (f :: fs) = some next)
    (log : s.journal = report f a d :: fs)
    (ok : confirm reduce s sender ticket pending = some (t,effect))
    (suffix : Path reduce ⟨t.confirmed.world, []⟩ t.journal q) :
    (⟨q.world, effect :: q.staged⟩ : Future W E) ∈ next := by
  have path := rebase ok suffix
  rw [log] at path
  apply replay_complete old (List.mem_cons_self ..)
  cases path with
  | @cons _ _ ds _ _ legal rest =>
    have choice := narrows f a d ds ((exhaustive _ _).mpr legal)
    have same : (report f a d).action = f.action := by unfold report; split <;> rfl
    apply Path.cons ((exhaustive _ _).mp choice)
    simpa only [step, same] using rest

inductive Progress (reduce : Reducer W A E) : Window W A → Window W A → Prop
  | refl (s) : Progress reduce s s
  /-- Appending predictions, reporting, interrupting and discarding projections
  can all change the log without changing the confirmed checkpoint. -/
  | edit {s t u : Window W A} (same : s.confirmed = t.confirmed)
      (later : Progress reduce t u) : Progress reduce s u
  | commit {s t u side b wait receipt}
      (ok : confirm reduce s side b wait = some (t,receipt))
      (later : Progress reduce t u) : Progress reduce s u

theorem revisions_grow {u : Window W A} (p : Progress reduce s u) :
    s.confirmed.revision ≤ u.confirmed.revision := by
  induction p with
  | refl => exact Nat.le_refl _
  | edit same _ ih => rwa [same]
  | commit ok _ ih =>
    obtain ⟨_,_,_,rev,_⟩ := from_checkpoint ok
    omega

theorem never_republish {u : Window W A}
    (ok : confirm reduce s sender ticket pending = some (t,effect))
    (later : Progress reduce t u) (who wait) :
    confirm reduce u who ticket wait = none := by
  obtain ⟨_,base,_,rev,_⟩ := from_checkpoint ok
  have bound := revisions_grow later
  exact stale_or_guest u who ticket wait (Or.inr (Or.inl (by omega)))

end Coop.Shadow
