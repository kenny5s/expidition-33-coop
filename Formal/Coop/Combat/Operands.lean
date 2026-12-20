import Coop.Combat.Flow

/-! Straight-line operand slices, in postfix order. This interpreter only
accepts the selected pure operations. Game state and native results are
scoped to a single function invocation and occurrence of the consumer.
An unresolved value propagates through both sides of a Boolean expression. -/
namespace Coop.Combat.Operands
open Lean (FromJson)

inductive Op
  | integer | flag | decimal | setting | input | unknown
  | trunc | neg | empty | nonempty | length
  | eqInt | neInt | ltInt | leInt | gtInt | geInt
  | eqBool | neBool | both | either | add | sub | mul
  deriving Repr, DecidableEq, FromJson

structure Atom where
  op : Op
  data : String
  pc : Nat
  deriving Repr, DecidableEq, FromJson

structure Site where
  fn : Nat
  pc : Nat
  name : String
  position : Nat
  code : List Atom
  deriving Repr, FromJson

inductive Value
  | integer (n : Int)
  | flag (b : Bool)
  | size (n : Nat)
  | decimal (digits : String)
  deriving Repr, DecidableEq

/-- Host facts for this execution only. The source address distinguishes
multiple writes to a local within the same basic block. -/
abbrev Facts := Nat → String → Option Value

def absent : Facts := fun _ _ => none

def bounded (n : Int) : Option Value :=
  if -2147483648 ≤ n ∧ n < 2147483648 then some (.integer n) else none

theorem int32 {n v} (ok : bounded n = some v) :
    -2147483648 ≤ n ∧ n < 2147483648 ∧ v = .integer n := by
  unfold bounded at ok
  split at ok
  · rename_i h
    exact ⟨h.1,h.2,(Option.some.inj ok).symm⟩
  · contradiction

/-- Restrict FTrunc to integral table entries and literal decimals.
No assumption about rounding at floating-point boundaries. -/
def whole (s : String) : Option Value := do
  match s.splitOn "." with
  | [digits] => bounded (← digits.toInt?)
  | [digits,frac] =>
    guard (!frac.isEmpty && frac.toList.all (· == '0'))
    bounded (← digits.toInt?)
  | _ => none

def unary (op : Op) (x : Value) : Option Value :=
  match op,x with
  | .neg,.flag b => some (.flag (!b))
  | .trunc,.decimal d => whole d
  | .empty,.size n => some (.flag (n == 0))
  | .nonempty,.size n => some (.flag (n != 0))
  | .length,.size n => bounded n
  | _,_ => none

def binary (op : Op) (x y : Value) : Option Value :=
  match x,y with
  | .flag a,.flag b =>
    match op with
    | .eqBool => some (.flag (a == b))
    | .neBool => some (.flag (a != b))
    | .both => some (.flag (a && b))
    | .either => some (.flag (a || b))
    | _ => none
  | .integer a,.integer b =>
    match op with
    | .eqInt => some (.flag (a == b))
    | .neInt => some (.flag (a != b))
    | .ltInt => some (.flag (decide (a < b)))
    | .leInt => some (.flag (decide (a ≤ b)))
    | .gtInt => some (.flag (decide (a > b)))
    | .geInt => some (.flag (decide (a ≥ b)))
    | .add => bounded (a+b)
    | .sub => bounded (a-b)
    | .mul => bounded (a*b)
    | _ => none
  | _,_ => none

def push (settings : Array Setting) (facts : Facts) (stack : List Value)
    (a : Atom) : Option (List Value) := do
  match a.op with
  | .integer => return (← bounded (← a.data.toInt?)) :: stack
  | .flag =>
    guard (a.data == "true" || a.data == "false")
    return .flag (a.data == "true") :: stack
  | .decimal => return .decimal a.data :: stack
  | .setting =>
    let row ← settings[← a.data.toNat?]?
    return .decimal row.decimal :: stack
  | .input =>
    let value ← facts a.pc a.data
    if let .integer i := value then
      let _ ← bounded i
    return value :: stack
  | .unknown => none
  | .trunc | .neg | .empty | .nonempty | .length =>
    let x :: rest := stack | none
    return (← unary a.op x) :: rest
  | _ =>
    let y :: x :: rest := stack | none
    return (← binary a.op x y) :: rest

def run (settings : Array Setting) (facts : Facts) (code : List Atom) : Option Value := do
  let [v] ← code.foldlM (push settings facts) [] | none
  return v

def guardAt (settings : Array Setting) (facts : Facts) (s : Site) : Option (Nat × Bool) :=
  if s.name = "guard" ∧ s.position = 0 then
    match run settings facts s.code with
    | some (.flag b) => some (s.pc,b)
    | _ => none
  else none

theorem guard_source {settings facts s pc b} (ok : guardAt settings facts s = some (pc,b)) :
    s.name = "guard" ∧ s.position = 0 ∧ s.pc = pc ∧
    run settings facts s.code = some (.flag b) := by
  unfold guardAt at ok
  split at ok
  · rename_i good
    split at ok
    · rename_i value eq
      cases ok
      exact ⟨good.1,good.2,rfl,eq⟩
    · contradiction
  · contradiction

theorem blocked_suffix {settings facts stack a} (stop : push settings facts stack a = none)
    (rest : List Atom) :
    (a :: rest).foldlM (push settings facts) stack = none := by
  simp [List.foldlM_cons,stop]

theorem missing_stops (settings stack rest pc key) :
    (⟨.input,key,pc⟩ :: rest).foldlM (push settings absent) stack = none :=
  blocked_suffix (by rfl) rest

theorem unknown_stops (settings facts stack rest pc key) :
    (⟨.unknown,key,pc⟩ :: rest).foldlM (push settings facts) stack = none :=
  blocked_suffix (by rfl) rest

def valid (c : Catalog) (lib : Flow.Library) (s : Site) : Bool := Id.run do
  let some f := lib[s.fn]? | return false
  let some stmt := f.body.find? (·.pc == s.pc) | return false
  if s.name == "guard" then
    if s.position != 0 || (stmt.op != .JumpIfNot && stmt.op != .PopExecutionFlowIfNot) then
      return false
  else if !stmt.calls.contains s.name then return false
  if s.code.isEmpty then return false
  for a in s.code do
    if a.pc > s.pc || !f.body.any (·.pc == a.pc) then return false
    if a.op == .setting && !(a.data.toNat?.any (· < c.settings.size)) then return false
  return true

structure Observation where
  pc : Nat
  facts : Facts

/-- The caller gives the observed guard addresses and operand values, never
the taken branch. Flow.enter checks address order and rejects extra inputs. -/
def replay (c : Catalog) (lib : Flow.Library) (sites : Array Site) (e : Flow.Entry)
    (samples : List Observation) (fuel : Nat) : Except Err Flow.Trace := do
  let mut decisions := []
  for sample in samples do
    let matchesAtPC := sites.filter fun s => s.fn == e.fn && s.pc == sample.pc && s.name == "guard"
    let [site] := matchesAtPC.toList | throw .unverified
    if !valid c lib site then throw .unverified
    let some pair := guardAt c.settings sample.facts site | throw .missingBranch
    decisions := pair :: decisions
  Flow.enter lib e decisions.reverse fuel

/-- A counterexample to an assumed uninterrupted combo can be obtained
from two observed quantities and the actor's configured stop turn. -/
def bounceCode : List Atom :=
  [⟨.input,"local:K2Node_CustomEvent_TurnInterruption",112⟩,⟨.input,"field:TurnNumber",112⟩,
   ⟨.eqInt,"",112⟩,⟨.input,"local:CallFunc_GetAllAliveHeroes_Target_Heroes",61⟩,
   ⟨.empty,"",61⟩,⟨.either,"",150⟩]

def bounceFacts (living turn stop : Nat) : Facts
  | 61, "local:CallFunc_GetAllAliveHeroes_Target_Heroes" => some (.size living)
  | 112, "local:K2Node_CustomEvent_TurnInterruption" => some (.integer stop)
  | 112, "field:TurnNumber" => some (.integer turn)
  | _,_ => none

def interruptTest (living turn stop : Nat) : Option Value := do
  let equal ← binary .eqInt (.integer stop) (.integer turn)
  let emptyParty ← unary .empty (.size living)
  binary .either equal emptyParty

theorem bounce_equivalent (living turn stop : Nat) :
    interruptTest living turn stop = some (.flag (decide (heavyBounce living turn stop = .interrupt))) := by
  simp [interruptTest,binary,unary,heavyBounce]
  grind

theorem push_integer {facts : Facts} {pc key n} (settings stack)
    (read : facts pc key = some (.integer n)) (ok : bounded n = some (.integer n)) :
    push settings facts stack ⟨.input,key,pc⟩ = some (.integer n :: stack) := by
  simp [push,read,ok]

theorem push_size {facts : Facts} {pc key n} (settings stack)
    (read : facts pc key = some (.size n)) :
    push settings facts stack ⟨.input,key,pc⟩ = some (.size n :: stack) := by
  simp [push,read]

/-- The checked six instructions compute the predicate for any in-range
turn numbers, without asking the host to decide whether to interrupt. -/
theorem bounce_program (settings : Array Setting) (facts : Facts) (living turn stop : Nat)
    (party : facts 61 "local:CallFunc_GetAllAliveHeroes_Target_Heroes" = some (.size living))
    (target : facts 112 "local:K2Node_CustomEvent_TurnInterruption" = some (.integer stop))
    (current : facts 112 "field:TurnNumber" = some (.integer turn))
    (turnOK : bounded turn = some (.integer turn)) (stopOK : bounded stop = some (.integer stop)) :
    run settings facts bounceCode = some (.flag (decide (heavyBounce living turn stop = .interrupt))) := by
  rw [← bounce_equivalent]
  unfold run bounceCode
  rw [List.foldlM_cons, push_integer _ _ target stopOK]
  simp only [Option.bind_eq_bind,Option.bind_some]
  rw [List.foldlM_cons, push_integer _ _ current turnOK]
  simp only [Option.bind_eq_bind,Option.bind_some]
  have eqStep : push settings facts [.integer turn,.integer stop] ⟨.eqInt,"",112⟩ =
      some [.flag ((stop : Int) == (turn : Int))] := by simp [push,binary]
  rw [List.foldlM_cons, eqStep]
  simp only [Option.bind_eq_bind,Option.bind_some]
  rw [List.foldlM_cons, push_size _ _ party]
  simp [List.foldlM,push,interruptTest,unary,binary]

end Coop.Combat.Operands
