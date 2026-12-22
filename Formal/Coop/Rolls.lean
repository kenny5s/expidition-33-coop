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

end Coop.Rolls
