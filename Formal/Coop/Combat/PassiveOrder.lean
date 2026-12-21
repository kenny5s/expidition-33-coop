import Coop.Combat.Order

/-! Independent witnesses from the scanner use byte offsets. Replay them
against the linked scripts with the same guard observations. -/
namespace Coop.Combat

/-- There is no pair in which a defending callback precedes an attacking one,
even for a passive that subscribes to both sides. -/
theorem dealt_before_received (book : Book) (u v : Fighter) :
    (hitProgram book u v).Pairwise (fun earlier later =>
      earlier.1 = .received → later.1 = .received) := by
  have every (xs : List HitRule) : xs.Pairwise (fun _ _ => True) := by
    induction xs <;> simp_all
  simp [hitProgram,List.pairwise_append,List.pairwise_map,every]
  grind

namespace PassiveOrder

abbrev Guards := List (Nat × Bool)

/-- A typed request at a bytecode offset. An HP request does not establish
which fighter was healed, whether the heal succeeded or what listeners ran. -/
inductive Kind
  | damage | modifier | hp | ap | shields | turn | status | setup | perfection
  | fate | stain | gradient | item | rng | scheduling | memory | invoke | notify
  | field | dispatch | delayed
  deriving Repr, DecidableEq, Lean.FromJson

abbrev Request := Nat × Kind × String
abbrev Tags := List (String × Kind)

structure Handler where
  owner : String
  name : String
  start : Nat
  keys : List String
  writes : List (Nat × String)
  expected : List (List Request)
  routes : List (List Nat × Guards)
  pins : List (Guards × List Nat)
  deriving Lean.FromJson

/-- Shared by static script replay and the per-object live trace check. -/
def rawSites : List (Nat × String) :=
  [(10828,"ProcessDealtRawDamages"),(10895,"ProcessReceivedRawDamages"),
   (10954,"ApplyActiveModifiers"),(10990,"InitFinalDamages"),(11026,"ProcessFinalDamages")]

/-- This portion of ReceiveDamageFromObject is straight-line. Check every
statement in the interval so an inserted jump or call invalidates the order. -/
def rawCalls (f : Flow.Script) : Bool := Id.run do
  let some i := f.body.findIdx? (·.pc == 10828) | return false
  for (pc,label) in rawSites, j in [:rawSites.length] do
    let some s := f.body[i+j]? | return false
    if s.pc != pc || s.op != .Context || s.calls != #[label] then return false
  return true

def route (f : Flow.Script) (start : Nat) (guards : Guards) : Option (List Nat) := do
  let index ← f.body.findIdx? (·.pc == start)
  let result ← (Flow.walk f 256 {index} guards {}).toOption
  return result.pcs.reverse

/-- Compile only the tagged requests of one visited statement. Within a
statement the scanner reports mentioned calls, not nested runtime order.
Graph dispatch and delayed resumption stay distinct. -/
def requestsAt (lib : Flow.Library) (h : Handler) (tags : Tags)
    (s : Flow.Statement) : Except Err (List Request) := do
  let calls := s.calls.toList.filterMap fun name =>
    (tags.lookup name).map fun kind => (s.pc,kind,name)
  let writes := (h.writes.lookup s.pc).toList.map fun name => (s.pc,Kind.field,name)
  let some next := s.graph | return calls ++ writes
  let some graph := lib[next.fn]? | throw .unverified
  let some dest := graph.body[next.index]? | throw .unverified
  if graph.owner != h.owner then throw .unverified
  let kind := if s.op == .CallMath then Kind.delayed else .dispatch
  return calls ++ writes ++ [(s.pc,kind,toString dest.pc)]

/-- A single invocation. The caller supplies native guard observations in
order. Neither a missing implementation nor an unseen guard means no effect. -/
def program (lib : Flow.Library) (tags : Tags) (key : String) (h : Handler)
    (guards : Guards) : Except Err (List Request) := do
  if !h.keys.contains key then throw .unverified
  let some f := lib.find? (fun f => f.owner == h.owner && f.name == h.name) | throw .unverified
  let some index := f.body.findIdx? (·.pc == h.start) | throw .unverified
  let result ← Flow.walk f 256 {index} guards {}
  let mut out := #[]
  for pc in result.pcs.reverse do
    let some s := f.body.find? (·.pc == pc) | throw .unverified
    for r in ← requestsAt lib h tags s do out := out.push r
  return out.toList

theorem unlinked_holds (lib tags key) (h : Handler) (guards : Guards) (absent : h.keys.contains key = false) :
    program lib tags key h guards = .error .unverified := by
  simp only [program,absent,Bool.not_false,if_true]
  rfl

def checked (f : Flow.Script) (h : Handler) : Bool :=
  f.name == h.name && f.owner == h.owner && !h.routes.isEmpty &&
  h.routes.all (fun (pcs,gs) => route f h.start gs == some pcs) &&
  h.pins.all (fun (gs,sites) => DamageOrder.path f h.start gs sites == some sites)

theorem checked_visits (f : Flow.Script) (h : Handler) (ok : checked f h = true)
    (pcs : List Nat) (gs : Guards) (witness : (pcs,gs) ∈ h.routes) :
    route f h.start gs = some pcs := by
  simp only [checked,Bool.and_eq_true,List.all_eq_true] at ok
  exact eq_of_beq (ok.1.2 _ witness)

theorem checked_milestones (f : Flow.Script) (h : Handler) (ok : checked f h = true)
    (gs : Guards) (sites : List Nat) (review : (gs,sites) ∈ h.pins) :
    DamageOrder.path f h.start gs sites = some sites := by
  simp only [checked,Bool.and_eq_true,List.all_eq_true] at ok
  exact eq_of_beq (ok.2 _ review)

end PassiveOrder
end Coop.Combat
