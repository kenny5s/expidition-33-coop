import Coop.Combat.Flow

/-! A finite derivation of the order in which callbacks run. It has no fuel
parameter. The complete initial arena includes the ordered loadouts, draws,
host gate answers and other native observations. An unresolved branch has no
successful derivation. -/
namespace Coop.Combat

inductive Ordered (book : Book) : Arena → List Event → List Event → Arena → Prop
  | done (a : Arena) : Ordered book a [] [] a
  | step {a b z e todo children log} :
      expand book a e = .ok (b,children) →
      Ordered book {b with trace := e :: a.trace} (children ++ todo) log z →
      Ordered book a (e :: todo) (e :: log) z

/-- The recording is chronological when read backwards, including any
events already in the arena at the start of this replay. -/
theorem Ordered.recorded {book a todo log z} (run : Ordered book a todo log z) :
    z.trace = log.reverse ++ a.trace := by
  induction run with
  | done => simp
  | step _ _ ih => simp [ih]

/-- All descendants of the first batch run before any event in the second.
The second batch sees the entire state produced by the first. -/
theorem Ordered.append {book a first xs b second ys z}
    (one : Ordered book a first xs b) (two : Ordered book b second ys z) :
    Ordered book a (first ++ second) (xs ++ ys) z := by
  induction one with
  | done => exact two
  | step h _ ih =>
    simp only [List.cons_append]
    exact .step h (by simpa only [List.append_assoc] using ih two)

/-- Fixing a start, program and input stream leaves at most one finite
event sequence and at most one complete final arena. -/
theorem Ordered.unique {book a todo xs b ys c}
    (one : Ordered book a todo xs b) (two : Ordered book a todo ys c) :
    xs = ys ∧ b = c := by
  induction one generalizing ys c with
  | done => cases two; exact ⟨rfl,rfl⟩
  | step h _ ih =>
    cases two with
    | step h' rest =>
      rw [h] at h'
      cases h'
      obtain ⟨rfl,rfl⟩ := ih rest
      exact ⟨rfl,rfl⟩

theorem drain_ordered {book fuel a todo b} (ok : drain book fuel a todo = .ok b) :
    ∃ log, Ordered book a todo log b ∧ log.length ≤ fuel := by
  induction fuel generalizing a todo with
  | zero =>
    cases todo with
    | nil => cases ok; exact ⟨[],.done _,Nat.le_refl _⟩
    | cons => contradiction
  | succ n ih =>
    cases todo with
    | nil => cases ok; exact ⟨[],.done _,Nat.zero_le _⟩
    | cons e tail =>
      cases h : expand book a e with
      | error => simp [drain,h,bind,Except.bind] at ok
      | ok pair =>
        obtain ⟨mid,children⟩ := pair
        simp only [drain,h,bind,Except.bind] at ok
        obtain ⟨log,run,len⟩ := ih ok
        exact ⟨e :: log,.step h run,Nat.succ_le_succ len⟩

theorem Ordered.sufficient {book a todo log b} (run : Ordered book a todo log b)
    {fuel} (enough : log.length ≤ fuel) : drain book fuel a todo = .ok b := by
  induction run generalizing fuel with
  | done => cases fuel <;> rfl
  | step h _ ih =>
    cases fuel with
    | zero => simp at enough
    | succ n =>
      simp only [drain,h,bind,Except.bind]
      exact ih (Nat.le_of_succ_le_succ enough)

theorem resolve_ordered {book fuel a todo b} (ok : resolve book fuel a todo = .ok b) :
    ∃ log, Ordered book a todo log b ∧ log.length ≤ fuel := by
  unfold resolve at ok
  split at ok
  · cases h : drain book fuel a todo with
    | error => simp [h] at ok
    | ok z =>
      cases v : z.valid <;> simp [h,v] at ok
      subst z
      exact drain_ordered h
  · contradiction

theorem deterministic_resolution {book m n a todo b c}
    (one : resolve book m a todo = .ok b) (two : resolve book n a todo = .ok c) :
    b = c ∧ ∃ log, Ordered book a todo log b ∧ b.trace = log.reverse ++ a.trace ∧
      ∀ ys z, Ordered book a todo ys z → ys = log ∧ z = b := by
  obtain ⟨xs,h,_⟩ := resolve_ordered one
  obtain ⟨ys,g,_⟩ := resolve_ordered two
  exact ⟨(h.unique g).2,xs,h,h.recorded,fun _ _ run => run.unique h⟩

theorem extra_budget_preserves_result {book m n a todo b}
    (ok : resolve book m a todo = .ok b) (more : m ≤ n) :
    resolve book n a todo = .ok b := by
  obtain ⟨_,run,len⟩ := resolve_ordered ok
  obtain ⟨va,s,vb⟩ := result_valid ok
  simp [resolve,va,s,run.sufficient (Nat.le_trans len more),vb]

/-- Death notification only registers a pending request. HP, the roster
and all resurrection callbacks remain untouched until the host resumes. -/
theorem queued_revival_is_silent {a i amount b events}
    (during : a.processingKill.isSome = true)
    (ok : requestRevival a i amount = .ok (b,events)) :
    b.roster = a.roster ∧ events = [] := by
  cases h : a.processingKill with
  | none => simp [h] at during
  | some actor =>
    cases g : a.get i with
    | error => simp [requestRevival,h,g,bind,Except.bind,pure,Except.pure] at ok
    | ok u =>
      by_cases bad : (amount == 0 || u.life != .dead) = true
      · simp [requestRevival,h,g,bind,Except.bind,pure,Except.pure,bad] at ok
      · simp [requestRevival,h,g,bind,Except.bind,pure,Except.pure,bad] at ok
        obtain ⟨rfl,rfl⟩ := ok
        exact ⟨rfl,rfl⟩

theorem only_queue_head {a serial i b events}
    (ok : completeRevival a serial i = .ok (b,events)) :
    ∃ r rest, a.revivals = r :: rest ∧ r.serial = serial ∧ r.actor = i := by
  cases kill : a.processingKill with
  | some => simp [completeRevival,kill,bind,Except.bind] at ok
  | none =>
    cases q : a.revivals with
    | nil => simp [completeRevival,kill,q,bind,Except.bind,pure,Except.pure] at ok
    | cons r rs =>
      by_cases bad : (r.serial != serial || r.actor != i) = true
      · simp [completeRevival,kill,q,bind,Except.bind,pure,Except.pure,bad] at ok
      · simp at bad
        exact ⟨r,rs,rfl,bad⟩

/-- Even with no random choices, exchanging a heal and a hit can change
survival. A common event multiset alone cannot determine the outcome. -/
theorem healing_order_matters :
    let ally : Fighter := {team := .expedition,hp := 10,maxHP := 100}
    let hit : Hit := {amount := 80}
    (damage (ally.heal 100) hit).1.hp = 20 ∧
    ((damage ally hit).1.heal 100).hp = 0 := by exact ⟨rfl,rfl⟩

namespace DamageOrder

/-- Starting at the positive-HP test, follow its false branch to return.
Use the entire visited path here so an unreviewed extra call cannot hide
between the cancellation and the zero-damage output. -/
def nonpositiveHPPath (f : Flow.Script) : Option (List Nat) := do
  let some index := f.body.findIdx? (·.pc == 10506) | none
  let trace ← (Flow.walk f 16 {index} [(10544,false)] {}).toOption
  return trace.pcs.reverse

def nonpositiveHPChecked (f : Flow.Script) : Bool :=
  nonpositiveHPPath f == some [10506,10544,12294,12353,12398,12452,12488,
    12515,12526,12537,12548,12567,17539]

/-- All guard paths through the committed damage tail. Some guard values are
irrelevant on a skipped branch. Cover even the infeasible combinations. -/
structure Route where
  testShields : Bool
  absorbed : Bool
  positive : Bool
  debugDraw : Bool
  deriving Repr, DecidableEq

def Route.answers (r : Route) : List (Nat × Bool) :=
  [(15889,r.testShields)] ++ (if r.testShields then [(15939,r.absorbed)] else []) ++
  [(16728,r.positive)] ++ (if r.positive then [(17015,r.debugDraw)] else [])

/-- Select the milestones of this function only. A called function can
itself dispatch other events. The source and target cleanup PCs differ. -/
def milestones : List Nat :=
  [15814,15899,16167,17502,16240,16393,16578,16928,17447,17386,17362,17253,17311]

theorem nonpositive_skips_damage (f : Flow.Script) (ok : nonpositiveHPChecked f = true)
    (pcs : List Nat) (observed : nonpositiveHPPath f = some pcs) :
    12294 ∈ pcs ∧ 10828 ∉ pcs ∧ 10895 ∉ pcs ∧ pcs.filter milestones.contains = [] := by
  unfold nonpositiveHPChecked at ok
  rw [observed] at ok
  have eq := Option.some.inj (eq_of_beq ok)
  subst pcs
  decide

def Route.expected (r : Route) : List Nat :=
  [15814] ++ (if r.testShields then [15899] else []) ++
  (if r.testShields && r.absorbed then [16167] else []) ++
  [17502,16240,16393,16578] ++ (if r.positive then [16928] else []) ++
  [17447,17386,17362,17253,17311]

def path (script : Flow.Script) (start : Nat) (answers : List (Nat × Bool))
    (sites : List Nat) : Option (List Nat) := do
  let some index := script.body.findIdx? (·.pc == start) | none
  let trace ← (Flow.walk script 256 {index} answers {}).toOption
  return trace.pcs.reverse.filter sites.contains

/-- Begin at TryParryHitFromCharacter. After a failed parry the dodge
branch below assumes TryDodgeHitFromCharacter succeeded. The team gate
controls the public callback in either case. -/
def defenseReturns (f : Flow.Script) (parried feedback team : Bool) :=
  let guards := if parried then [(13908,true),(14037,feedback),(14497,team)]
                else [(13908,false),(14691,true),(14787,team)]
  path f 13876 guards ([13876,14650,14593,14883,14290,14977,17539] ++ milestones)

def defensePaths (f : Flow.Script) : Bool :=
  [true,false].all fun team =>
    defenseReturns f false false team ==
        some ([13876,14650] ++ (if team then [14883] else []) ++ [14977,17539]) &&
    [true,false].all fun feedback =>
      defenseReturns f true feedback team ==
        some ([13876] ++ (if team then [14593] else []) ++ [14290,17539])

theorem defense_callback_before_cancel (f : Flow.Script) (ok : defensePaths f = true)
    (feedback : Bool) :
    defenseReturns f true feedback true = some [13876,14593,14290,17539] ∧
    defenseReturns f false false true = some [13876,14650,14883,14977,17539] := by
  simp only [defensePaths,List.all_eq_true,Bool.and_eq_true] at ok
  have both := ok true (by simp)
  exact ⟨eq_of_beq (both.2 feedback (by cases feedback <;> simp)), eq_of_beq both.1⟩

def guardPaths (f : Flow.Script) : Bool :=
  [false,true].all fun a => [false,true].all fun b =>
    [false,true].all fun c => [false,true].all fun d =>
      let r : Route := ⟨a,b,c,d⟩
      path f 15804 r.answers milestones == some r.expected

theorem checked_damage_order (f : Flow.Script) (checked : guardPaths f = true) (r : Route) :
    path f 15804 r.answers milestones = some r.expected := by
  simp only [guardPaths,List.all_eq_true] at checked
  have mem (b : Bool) : b ∈ [false,true] := by cases b <;> simp
  exact eq_of_beq (checked _ (mem r.testShields) _ (mem r.absorbed) _ (mem r.positive) _ (mem r.debugDraw))

theorem public_before_death_and_cleanup (r : Route) :
    ∃ earlier, r.expected = earlier ++ [17447,17386,17362,17253,17311] := by
  unfold Route.expected
  exact ⟨_,rfl⟩

def resurrectionPath (f : Flow.Script) (immediate : Bool) :=
  path f 0 [(324,immediate)] [175,249,396,441,518]

def resurrectionPaths (f : Flow.Script) : Bool :=
  resurrectionPath f false == some [175,249,518] &&
  resurrectionPath f true == some [175,249,396,441]

theorem queued_skips_resurrect_internal (f : Flow.Script) (ok : resurrectionPaths f = true) :
    resurrectionPath f false = some [175,249,518] := by
  exact eq_of_beq (Bool.and_eq_true _ _ |>.mp ok).1

/-- Replay the broadcast with no registered secondary listener and one
secondary listener. More listeners use the same array loop at 161. -/
def playerDeathPaths (f : Flow.Script) : Bool :=
  [false,true].all fun pending => [false,true].all fun listener =>
    let answers := (if listener then [(258,true)] else []) ++ [(258,false),(560,pending)]
    let expected := [5,35,63,86] ++ (if listener then [424] else []) ++ [493] ++
      (if pending then [574] else [665]) ++ [748,760]
    path f 0 answers [5,35,63,86,424,493,574,665,748,760] == some expected

end DamageOrder
end Coop.Combat
