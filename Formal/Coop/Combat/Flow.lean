import Coop.Combat.Contracts

/-! Control flow of the scanner's statement summaries. No game bytecode
runs. Statement addresses are retained alongside checked array indices.
The scanner omits most values. Conditional steps demand an explicit answer
at the matching address, and a latent entry remains a separate obligation. -/
namespace Coop.Combat.Flow
open Lean (FromJson)

inductive OpCode
  | Let | Context | LetBool | PopExecutionFlow | CallMath | JumpIfNot
  | LocalVirtualFunction | Return | EndOfScript | Jump | LetObj | LocalFinalFunction
  | PushExecutionFlow | SetArray | LetValueOnPersistentFrame | PopExecutionFlowIfNot
  | BindDelegate | ComputedJump | AddMulticastDelegate | CallMulticastDelegate
  | VirtualFunction | RemoveMulticastDelegate | SetMap | FinalFunction | ClearMulticastDelegate
  deriving Repr, DecidableEq, FromJson

structure Entry where
  fn : Nat
  index : Nat
  deriving Repr, DecidableEq, FromJson

structure Statement where
  pc : Nat
  op : OpCode
  dest : Option Nat
  graph : Option Entry
  calls : Array String
  deriving FromJson

structure Script where
  owner : String
  name : String
  body : Array Statement
  deriving FromJson

abbrev Library := Array Script

def validStatement (lib : Library) (f : Script) (s : Statement) : Bool :=
  let direct := [.Jump,.JumpIfNot,.PushExecutionFlow].contains s.op
  s.dest.isSome == direct && s.dest.all (· < f.body.size) &&
    s.graph.all fun e => lib[e.fn]?.any fun g =>
      g.owner == f.owner && e.index < g.body.size && s.calls.contains g.name &&
      (s.op == .CallMath || s.op == .LocalFinalFunction)

def valid (lib : Library) (cat : Catalog) : Bool := Id.run do
  if lib.size < cat.handlers.size then return false
  for i in [:lib.size] do
    let some f := lib[i]? | return false
    if let some h := cat.handlers[i]? then
      if f.name != h.name || f.owner != h.owner then return false
    if !f.body[0]?.any (·.pc == 0) || !f.body.back?.any (·.op == .EndOfScript) then return false
    let mut last := none
    for s in f.body do
      if last.any (· ≥ s.pc) || !validStatement lib f s then return false
      last := some s.pc
  return true

structure Frame where
  index : Nat := 0
  stack : List Nat := []
  entry : Option Nat := none
  deriving DecidableEq, Repr

inductive Step
  | run (next : Frame)
  | done
  | waitForGuard
  | invalid
  deriving Repr, DecidableEq

def pop (f : Frame) : Step :=
  match f.stack with
  | [] => .done
  | i :: rest => .run {f with index := i, stack := rest}

def jump (f : Frame) : Option Nat → Step
  | none => .invalid
  | some i => .run {f with index := i}

def step (f : Frame) (op : OpCode) (dest : Option Nat) (guardValue : Option Bool) : Step :=
  let fall := {f with index := f.index+1}
  match op with
  | .Return | .EndOfScript => .done
  | .ComputedJump => jump {f with entry := none} f.entry
  | .Jump => jump f dest
  | .PushExecutionFlow =>
    match dest with
    | some i => .run {fall with stack := i :: f.stack}
    | none => .invalid
  | .PopExecutionFlow => pop f
  | .JumpIfNot | .PopExecutionFlowIfNot =>
    match guardValue with
    | none => .waitForGuard
    | some true => .run fall
    | some false => if op == .JumpIfNot then jump f dest else pop f
  | _ => .run fall

theorem branch_needs_fact (f d) :
    step f .JumpIfNot d none = .waitForGuard ∧
    step f .PopExecutionFlowIfNot d none = .waitForGuard := by constructor <;> rfl

theorem branch_exact (f i) :
    step f .JumpIfNot (some i) (some false) = .run {f with index := i} ∧
    step f .JumpIfNot (some i) (some true) = .run {f with index := f.index+1} := by
  constructor <;> rfl

theorem push_pop (f i) : ∃ g, step f .PushExecutionFlow (some i) none = .run g ∧
    step g .PopExecutionFlow none none = .run {f with index := i} := by
  exact ⟨_,rfl,rfl⟩

theorem no_entry (f : Frame) (h : f.entry = none) :
    step f .ComputedJump none none = .invalid := by simp [step,h,jump]

structure Trace where
  pcs : List Nat := []
  calls : List String := []
  dispatches : List Entry := []
  deferred : List Entry := []
  deriving Repr

def record (t : Trace) (s : Statement) : Trace :=
  let v := {t with pcs := s.pc :: t.pcs, calls := s.calls.toList ++ t.calls}
  match s.graph with
  | none => v
  | some e =>
    if s.op == .CallMath then {v with deferred := e :: v.deferred}
    else {v with dispatches := e :: v.dispatches}

theorem latent_separate (t s e) (entry : s.graph = some e) (delay : s.op = OpCode.CallMath) :
    (record t s).deferred = e :: t.deferred ∧ (record t s).dispatches = t.dispatches := by
  simp [record,entry,delay]

/-- Reports are consumed in branch order, including repeated visits to
the same address. A trace lists calls mentioned by visited statements.
Evaluation of native expressions and target selection remain host facts. -/
def walk (script : Script) : Nat → Frame → List (Nat × Bool) → Trace → Except Err Trace
  | 0,_,_,_ => .error .overflow
  | n+1,f,answers,t =>
    match script.body[f.index]? with
    | none => .error .unverified
    | some s =>
      let asks := s.op == .JumpIfNot || s.op == .PopExecutionFlowIfNot
      let answer := if asks then answers.head?.bind (fun (pc,b) => if pc == s.pc then some b else none)
                    else none
      let rest := if asks then answers.drop 1 else answers
      match step f s.op s.dest answer with
      | .invalid => .error .unverified
      | .waitForGuard => .error .missingBranch
      | .done => if rest.isEmpty then .ok (record t s) else .error .stale
      | .run g => walk script n g rest (record t s)

def enter (lib : Library) (e : Entry) (answers : List (Nat × Bool)) (fuel : Nat) : Except Err Trace :=
  match lib[e.fn]? with
  | none => .error .unverified
  | some f =>
    if e.index < f.body.size then walk f fuel {entry := some e.index} answers {}
    else .error .unverified

end Coop.Combat.Flow
