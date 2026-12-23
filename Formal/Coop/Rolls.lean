/-! Event-addressed combat draws. Only the host chooses the lobby seed.
    On each PC occurrence is local to one full event identity. The game
    still computes the threshold and consumes the roll on the game thread. -/
namespace Coop.Rolls

def modulus : Nat := 4294967296

def round (key x y : Nat) : Nat × Nat :=
  let p := 0xD256D193 * x
  ((p / modulus) ^^^ y ^^^ key, p % modulus)

def rounds : Nat → Nat → Nat → Nat → Nat × Nat
  | 0, _, x, y => (x,y)
  | n+1, k, x, y =>
    let (u,v) := round k x y
    rounds n ((k + 0x9E3779B9) % modulus) u v

-- Reference vectors from Random123 tests/kat_vectors.
theorem zero_vector : rounds 10 0 0 0 = (0xff1dae59,0x6cd10df2) := by decide
theorem max_vector : rounds 10 0xffffffff 0xffffffff 0xffffffff =
    (0x2c3f628b,0xab4fd7ad) := by decide

structure Event where
  mapLoad : String
  encounter : Nat
  turn : Nat
  action : String
  source : String
  target : String
  reason : Nat
  purpose : String
  deriving DecidableEq, Repr

def Event.text (e : Event) : String :=
  String.intercalate "|" ["v1",e.mapLoad,toString e.encounter,toString e.turn,
    e.action,e.source,e.target,toString e.reason,e.purpose]

def word (seed : Nat) (key : String) (index : Nat) : Nat :=
  let bytes := (key ++ "|" ++ toString index).toUTF8
  let (x,y) := bytes.data.foldl (fun (x,y) b =>
    ((x*257 + b.toNat) % modulus,(y*65599 + b.toNat) % modulus)) (0,0)
  (rounds 10 seed x y).1 % modulus

/-- The Lua table is indexed by the full uncompressed string, before
    packing it into a counter. Model only admitted draws within the cap. -/
def sample (seed : Nat) (history : List String) (key : String) :=
  word seed key (history.count key)

theorem unrelated_draws (seed history noise key) (other : key ∉ noise) :
    sample seed (history ++ noise) key = sample seed history key := by
  simp [sample, List.count_append, List.count_eq_zero_of_not_mem other]

theorem next_occurrence (seed history key) :
    sample seed (history ++ [key]) key = word seed key (history.count key + 1) := by
  simp [sample, List.count_append]

-- The exact Lua percentage is numerator / (2 * modulus). Use a rational
-- threshold here. Display rounding in a trace never decides a critical.
def numerator (w : Nat) := (2*w+1)*100
def critical (w threshold scale : Nat) : Bool :=
  decide (numerator w * scale ≤ threshold * (2 * modulus))

theorem within_open_range (seed history key) :
    0 < numerator (sample seed history key) ∧
    numerator (sample seed history key) < 100 * (2 * modulus) := by
  have bound : sample seed history key < modulus :=
    Nat.mod_lt _ (by decide : 0 < modulus)
  unfold numerator
  omega

theorem same_decision (host guest a b key t scale)
    (seed : host = guest) (count : List.count key a = List.count key b) :
    critical (sample host a key) t scale = critical (sample guest b key) t scale := by
  simp [sample,seed,count]

theorem identical_draw_is_insufficient (seed history key) :
    critical (sample seed history key) 0 1 = false ∧
    critical (sample seed history key) 100 1 = true := by
  have h := within_open_range seed history key
  simp only [critical, decide_eq_true_eq, decide_eq_false_iff_not, Nat.mul_one]
  omega

/- The two local Luster routing handles can contain different GUIDs on
   different machines. Only the move and the shared event are semantic.
   Keep the original pair outside the synchronous dispatch operation. -/
namespace Luster

inductive Move | melee | fury deriving DecidableEq

def choose (seed : Nat) (map actor : String) (encounter turn : Nat) : Move :=
  let key : Event := ⟨map,encounter,turn,"ai",actor,actor,0,"luster"⟩
  if word seed key.text 0 < 2147483648 then .melee else .fury

abbrev Handle := Nat × String

def dispatch (localHandles : Move → Handle) (selected : Move) (coin : Bool) :
    Handle × (Move → Handle) :=
  let routed := match selected with
    | .melee => (localHandles .melee, localHandles .melee)
    | .fury => (localHandles .fury, localHandles .fury)
  (if coin then routed.1 else routed.2, localHandles)

theorem independent_of_local_draw (handles : Move → Handle) (chosen : Move) (coin : Bool) :
    dispatch handles chosen coin = (handles chosen, handles) := by
  cases chosen <;> cases coin <;> rfl

theorem same_move (seed : Nat) (map actor : String) (encounter turn : Nat)
    (h g : Move → Handle) (x y : Bool) :
    let selected := choose seed map actor encounter turn
    (dispatch h selected x).1 = h selected ∧ (dispatch g selected y).1 = g selected := by
  simp [independent_of_local_draw]

end Luster

namespace DirectChoice

/-- The bridge maps the two local handles to ordinal one or two.
    The class-specific purpose is pinned by the reviewed selector list. -/
def choose (seed : Nat) (map actor purpose : String) (encounter turn : Nat) : Luster.Move :=
  let key : Event := ⟨map,encounter,turn,"ai",actor,actor,0,purpose⟩
  if word seed key.text 0 < 2147483648 then .melee else .fury

theorem same_local_selection (seed : Nat) (map actor purpose : String) (encounter turn : Nat)
    (h g : Luster.Move → Luster.Handle) (x y : Bool) :
    let selected := choose seed map actor purpose encounter turn
    Luster.dispatch h selected x = (h selected,h) ∧ Luster.dispatch g selected y = (g selected,g) := by
  simp [Luster.independent_of_local_draw]

example : choose 34862 "Level_Side_CleasTower@1" "BP_EnemyBattle_Gault_C.2.YF_GaultA"
    "gault" 1 20 = .fury := by decide +kernel

end DirectChoice

namespace Ramasseur

-- Only the base class has this reviewed graph. The initial local coin is
-- replaced on its first dispatch. Later calls check the observed bit from
-- the prior native return, including across turns spent on other actors.
structure Cursor where
  turn : Nat
  expected : Bool
  deriving DecidableEq

def initial (seed : Nat) (map actor : String) (encounter turn : Nat) : Bool :=
  let key : Event := ⟨map,encounter,turn,"ai",actor,actor,0,"ramasseur"⟩
  decide (word seed key.text 0 < 2147483648)

def enter (shared : Bool) (prior : Option Cursor) (turn : Nat) (localBit : Bool) : Option Bool :=
  match prior with
  | none => if turn > 0 then some shared else none
  | some c => if turn > c.turn ∧ localBit = c.expected then some localBit else none

def finish (turn : Nat) (choice returned : Bool) : Option Cursor :=
  if returned != choice then some ⟨turn,returned⟩ else none

theorem same_branch {seed map actor encounter turn prior h g x y}
    (host : enter (initial seed map actor encounter turn) prior turn h = some x)
    (guest : enter (initial seed map actor encounter turn) prior turn g = some y) :
    x = y := by
  cases prior with
  | none => exact Option.some.inj (host.symm.trans guest)
  | some c =>
    simp only [enter] at host guest
    split at host <;> split at guest <;> simp_all

theorem native_alternation {turn next a b c fresh d}
    (post : finish turn a b = some c)
    (accepted : enter fresh (some c) next b = some d) :
    turn < next ∧ d = !a := by
  unfold finish at post
  split at post
  · obtain rfl := Option.some.inj post
    simp only [enter] at accepted
    split at accepted
    · cases a <;> cases b <;> simp_all
    · contradiction
  · contradiction

#guard enter true none 14 false == some true
#guard enter true (some ⟨14,false⟩) 19 false == some false
#guard enter true (some ⟨14,false⟩) 14 false == none
#guard enter true (some ⟨14,false⟩) 19 true == none
#guard finish 19 true true == none

end Ramasseur

namespace Cruler

inductive Move | shield | hammer | jump deriving DecidableEq

def select (tutorial canShield unshielded : Bool) (x y : Nat) : Move :=
  if tutorial then .jump
  else if canShield && unshielded && decide (x < 2147483648) then .shield
  else if y < 2147483648 then .hammer else .jump

def choose (seed : Nat) (map actor : String) (encounter turn : Nat)
    (tutorial canShield unshielded : Bool) : Move :=
  let key : Event := ⟨map,encounter,turn,"ai",actor,actor,0,"cruler"⟩
  select tutorial canShield unshielded (word seed key.text 0) (word seed key.text 1)

theorem shield_eligible (t c u : Bool) (x y : Nat) :
    select t c u x y = .shield ↔
      t = false ∧ c = true ∧ u = true ∧ x < 2147483648 := by
  cases t <;> cases c <;> cases u <;> simp [select] <;> split <;> simp_all <;> split <;> simp_all

-- Only the selected local handle is visible during synchronous dispatch.
-- The caller restores all three original handles even after native return.
def dispatch (handles : Move → Luster.Handle) (chosen branch : Move) :=
  let routed := fun _ : Move => handles chosen
  (routed branch, handles)

theorem same_move (h g : Move → Luster.Handle) (chosen left right : Move) :
    dispatch h chosen left = (h chosen,h) ∧ dispatch g chosen right = (g chosen,g) :=
  ⟨rfl,rfl⟩

example : choose 6 "Level_Side_CleasTower@1" "BP_EnemyBattle_Cruler_C.1.GO_Cruler" 1 23
    false true true = .jump := by decide +kernel

example : ([19,20,21,22,23,24,25] : List Nat).all (fun t =>
    decide (choose 34862 "Level_Side_CleasTower@1" "BP_EnemyBattle_Cruler_C.1.GO_Cruler"
      1 t false true true = .jump)) = true := by decide +kernel

end Cruler

end Coop.Rolls
