import Coop.Combat.Actions

/-! Sequence ticks retain their sign. Clip times are display metadata.
Only the decision clock supplies gameplay deadlines. Nothing here dispatches
an animation notify or permits replaying a native gameplay handler. -/
namespace Coop.Combat

def Sequence.activeMarkers (s : Sequence) : Array Marker :=
  s.markers.filter fun m => decide (m.state = .keyed ∧ s.startTick ≤ m.tick ∧ m.tick < s.endTick)

theorem active_in_range {s : Sequence} {m : Marker} (h : m ∈ s.activeMarkers) :
    m.state = .keyed ∧ s.startTick ≤ m.tick ∧ m.tick < s.endTick := by
  simp [Sequence.activeMarkers] at h
  exact h.2

def Sequence.atTick (s : Sequence) (tick : Int) : Array Point :=
  s.points.filter (·.tick == tick)

/-- Simultaneous markers share the same deadline. The host still chooses
the order of listeners and the affected actors in a multi-target hit. -/
def Beat.dependencies (b : Beat) (hz : Nat) : List Deadline.Edge :=
  b.edges.toList.map fun d =>
    ⟨d.kind.use, ((d.afterTick.getD b.tick)-b.tick).toNat,hz⟩

def classify (edges : List Deadline.Edge) (budget : Deadline.Budget) : Forecast :=
  if edges.isEmpty || !edges.all Deadline.known then .review
  else if Deadline.plan edges budget then .fits else .hold

def baseline : Deadline.Budget := ⟨100,80,20,100,100⟩

def Sequence.forecast (s : Sequence) (b : Beat) (budget : Deadline.Budget) :=
  classify (b.dependencies s.hz) budget

/-- Check an upper bound supplied by the host. The keyed samples alone
cannot prove there is no interpolation overshoot or dynamic time dilation. -/
def withinRate (s : Sequence) (budget : Deadline.Budget) : Bool :=
  s.speeds.all fun k => !k.active || (0 < k.ppm && k.ppm ≤ budget.ratePct * 10000)

def moveLinked (c : Catalog) (enemy move seq : Nat) : Bool :=
  match c.enemies[enemy]?, c.moves[move]? with
  | some e, some m =>
    e.actions.contains move && e.sequences.contains seq && m.evidence.sequences.contains seq
  | _,_ => false

structure Bound where
  /-- Explicit host attestations, never inferred from static call names. -/
  completeCallbacks : Bool := false
  knownBranch : Bool := false
  boundedPlayback : Bool := false
  deriving Repr

def recommendation (book : Book) (a : Arena) (s : Sequence) (b : Beat)
    (budget : Deadline.Budget) (facts : Bound) : Forecast :=
  if facts.completeCallbacks && facts.knownBranch && facts.boundedPlayback &&
      a.valid && supported book a && outcome a == .fighting && withinRate s budget then
    s.forecast b budget
  else .review

theorem unbounded_review (book a s b budget facts) (h : facts.boundedPlayback = false) :
    recommendation book a s b budget facts = .review := by simp [recommendation,h]

theorem recommendation_sound {book a s b budget facts}
    (h : recommendation book a s b budget facts = .fits) :
    facts.completeCallbacks = true ∧ facts.knownBranch = true ∧ facts.boundedPlayback = true ∧
    supported book a = true ∧ Deadline.plan (b.dependencies s.hz) budget = true := by
  unfold recommendation at h
  split at h
  · rename_i guards
    simp only [Bool.and_eq_true] at guards
    obtain ⟨⟨⟨⟨⟨⟨h₁,h₂⟩,h₃⟩,_⟩,h₄⟩,_⟩,_⟩ := guards
    refine ⟨h₁,h₂,h₃,h₄,?_⟩
    unfold Sequence.forecast classify at h
    split at h
    · contradiction
    · split at h <;> first | assumption | contradiction
  · contradiction

theorem before_every_consumer {book a s b budget facts}
    (ok : recommendation book a s b budget facts = .fits)
    {e} (mem : e ∈ b.dependencies s.hz) {elapsed rate}
    (ht : elapsed ≤ budget.settle) (hr : rate ≤ budget.ratePct) :
    Deadline.before e elapsed (Deadline.reserve e.kind budget) rate = true :=
  Deadline.every_use_in_time (recommendation_sound ok).2.2.2.2 mem ht hr

def query (c : Catalog) (a : Arena) (enemy move seq : Nat) (tick : Int)
    (budget : Deadline.Budget) (facts : Bound := {}) : Forecast :=
  if !moveLinked c enemy move seq then .review else
  match c.sequences[seq]? with
  | none => .review
  | some s =>
    match s.beats.find? (·.tick == tick) with
    | none => .review
    | some b => recommendation c.book a s b budget facts

inductive Branch | proceed | interrupt | needHost deriving Repr, DecidableEq

/-- Reviewed interrupt branch for one specific attack. Queued death of
the attacker does not occur in this predicate. Other scripts need evidence. -/
def heavyBounce (living turn interruption : Nat) : Branch :=
  if living = 0 ∨ turn = interruption then .interrupt else .proceed

theorem heavy_stops (living turn interruption) :
    heavyBounce living turn interruption = .interrupt ↔ living = 0 ∨ turn = interruption := by
  unfold heavyBounce
  split <;> simp_all

def branchAt (s : Sequence) (tick : Int) (a : Arena) (turn : Nat)
    (interruption : Option Nat) : Branch :=
  if s.key == "SEQ_MF_GrossTete_Skill1_HeavyBounce_15" &&
      (s.atTick tick).any (fun p => p.handler == "InterruptSkill" &&
        p.calls.contains "GetAllAliveHeroes" && p.calls.contains "InterruptSequence") then
    match interruption with
    | none => .needHost
    | some n => heavyBounce (a.members .expedition).length turn n
  else .needHost

end Coop.Combat
