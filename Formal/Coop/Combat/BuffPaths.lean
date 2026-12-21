import Coop.Combat.PassiveOrder

/-! Validate the dispatcher independently from the effect handlers. In
particular the component admission result is different from the outer
ActivateBuff success pin, even on a path with no component broadcast. -/
namespace Coop.Combat.BuffOrder

def sites : List Nat :=
  [1163,1502,3636,3751,3912,3993,4114,2463,3368,3514,3352,1548]

def visits (count : Nat) : List Nat :=
  (List.replicate count [3751,3912,3993]).flatten ++ [3751]

def actionGuards (nested : Bool) (listeners : Nat) (veto admitted : Bool) :
    PassiveOrder.Guards :=
  [(88,false),(232,true),(277,true),(1148,true),(1374,nested)] ++
  List.replicate listeners (3870,true) ++ [(3870,false),(2537,!veto)] ++
  (if veto then [] else [(3440,admitted)])

def dispatched (nested : Bool) (listeners : Nat) (veto admitted : Bool) : List Nat :=
  [1163] ++ (if nested then [1502] else []) ++ [3636] ++ visits listeners ++ [4114,2463] ++
  (if veto then [1548] else [3368] ++ (if admitted then [3514] else []) ++ [3352])

def paths (script : Flow.Script) : Bool :=
  DamageOrder.path script 0 [(88,false),(232,true),(277,true),(1148,false)] sites == some [1548] &&
  [false,true].all fun nested => [0,1,2,3].all fun count =>
    [false,true].all fun veto => [false,true].all fun admitted =>
      DamageOrder.path script 0 (actionGuards nested count veto admitted) sites ==
        some (dispatched nested count veto admitted)

theorem checked_veto (script : Flow.Script) (ok : paths script = true) (nested : Bool)
    (count : Nat) (small : count ∈ [0,1,2,3]) :
    DamageOrder.path script 0 (actionGuards nested count true false) sites =
      some ([1163] ++ (if nested then [1502] else []) ++ [3636] ++ visits count ++ [4114,2463] ++ [1548]) := by
  simp only [paths,Bool.and_eq_true,List.all_eq_true] at ok
  have mem (b : Bool) : b ∈ [false,true] := by cases b <;> simp
  exact eq_of_beq (ok.2 nested (mem nested) count small true (mem true) false (mem false))

/-- There is no successful parent pop while a child is on top. -/
theorem child_before_parent (book : Book) (a : Arena) (serial : Nat) (child : Pending)
    (rest : List Pending) (stack : a.addStack = child :: rest) (different : serial ≠ child.report.serial) :
    finishBuff book a serial = .error .stale := by
  simp [finishBuff,stack,different,bind,Except.bind]

def markPaths (f : Flow.Script) : Bool :=
  let watch := [10,530,619,661,815,894]
  let path := fun guards => DamageOrder.path f 10 guards watch
  path [(374,false)] == some [10] &&
  path [(374,true),(388,false),(605,false)] == some [10,530] &&
  path [(374,true),(388,false),(605,true),(801,false)] == some [10,530,619,661] &&
  path [(374,true),(388,false),(605,true),(801,true)] == some [10,530,619,661,815,894]

end Coop.Combat.BuffOrder
