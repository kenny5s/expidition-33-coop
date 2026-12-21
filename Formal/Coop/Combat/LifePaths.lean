import Coop.Combat.BuffPaths

/-! Selected call sites along complete paths through the local graphs.
Encode.check_life_actions validates operands and delegate identity separately.
A latent continuation is checked as its own entry, never as fall-through. -/
namespace Coop.Combat.Recovery

structure Witness where
  owner : String
  handler : String
  start : Nat
  guards : PassiveOrder.Guards
  sites : List Nat
  expected : List Nat

def Witness.matches (w : Witness) (script : Flow.Script) : Bool :=
  w.owner == script.owner && w.handler == script.name &&
  DamageOrder.path script w.start w.guards w.sites == some w.expected

def graph (name : String) (entry : Nat) (guards : PassiveOrder.Guards)
    (sites expected : List Nat) : Witness :=
  let owner := "BP_LU_" ++ name
  ⟨owner,"ExecuteUbergraph_" ++ owner,entry,guards,sites,expected⟩

def healPath (allowed : Bool) : Witness :=
  let head := [742,1030,1084]
  let after := [1221,1277,1300,1354,1474,1529,3165]
  ⟨"AC_jRPG_CharacterBattleStats","RecoverHP",0,
   [(88,false),(244,false),(333,false),(812,true),(1211,allowed)] ++
     (if allowed then [(1710,false),(3216,false)] else []),
   head ++ after,head ++ (if allowed then after else [])⟩

theorem blocked_precedes_hp (f : Flow.Script) (h : (healPath false).matches f = true) :
    DamageOrder.path f 0 (healPath false).guards (healPath false).sites =
      some [742,1030,1084] := by
  simp only [Witness.matches,Bool.and_eq_true] at h
  exact eq_of_beq h.2

def revivePath (arm : Nat) : Witness :=
  let guards := (List.range (arm+1)).map fun n => (46+45*n,n != arm)
  let chosen := match arm with
    | 0 => [241,301]
    | 1 => [633]
    | 2 => [687]
    | _ => [741]
  graph "ReviveWithStatusOnAllie" 15 guards [241,301,633,687,741,357,594] (chosen ++ [357,594])

def cleaPath (count : Nat) : Witness :=
  graph "CleasDeath" 632 (List.replicate count (469,true) ++ [(469,false)])
    [632,20,83,120,156,215] (632 :: (List.replicate count [20,83,120,156,215]).flatten)

def dodgePath (arm : Option Nat) : Witness :=
  let answers := match arm with
    | none => [(386,false)]
    | some n => (386,true) :: (List.range (n+1)).map fun k => (431+45*k,k != n)
  let effects := match arm with
    | none => []
    | some 1 => [1232,761,10]
    | _ => [1340,1389,10]
  graph "DodgeCanInflictStatus" 234 ((288,true) :: answers)
    [302,348,1232,761,1340,1389,10] ([302,348] ++ effects)

def branches (accepted : Bool) : List Witness :=
  let whenOk := fun (xs : List Nat) => if accepted then xs else []
  [healPath accepted,
   graph "ReviveWithStatusOnAllie" 972 [(1032,accepted)] [1042] (whenOk [1042]),
   graph "Foretell_HealSelfOnConsume" 172 [(206,accepted)] [220,265,302,365,420,466]
     (whenOk [220,265,302,365,420,466]),
   graph "HealingShare" 126 [(459,true),(537,accepted)] [126,171,473,551,605,651]
     ([126,171,473] ++ whenOk [551,605,651]),
   graph "SharedCare" 10 [(299,true),(399,accepted)] [10,313,413,467,513]
     ([10,313] ++ whenOk [413,467,513]),
   graph "Weapon_Attack_Lifesteal_Medium" 213 [(457,accepted)] [213,266,381,471,516,562]
     ([213,266,381] ++ whenOk [471,516,562]),
   graph "FreezeOnLowHP2" 10 [(287,accepted)] [10,55,173,211,301,339]
     ([10,55,173,211] ++ whenOk [301,339]),
   ⟨"BP_LU_FreezeOnLowHP2","ProcessReceivedRawDamages",0,[(77,accepted)],[0,216],0 :: whenOk [216]⟩,
   ⟨"BP_BattleBuff_Frozen","ExecuteUbergraph_BP_BattleBuff_Frozen",2487,[(2519,accepted)],
     [2487,2529],2487 :: whenOk [2529]⟩,
   ⟨"BP_LU_GradientCounterCharge","ProcessDealtRawDamages",0,[(197,accepted)],
     [45,127,258,321],[45,127] ++ whenOk [258,321]⟩,
   graph "GradientCure" 141 [(232,accepted)] [141,10] (141 :: whenOk [10]),
   ⟨"BP_LU_GradientCure","ProcessHeal",0,[(0,accepted)],[14,124,252],whenOk [14,124,252]⟩,
   graph "EmpoweredHealer" 250 [(341,accepted)] [250,10,73] (250 :: whenOk [10,73]),
   graph "LastStandEffect" 437 [(761,accepted)] [437,775] (437 :: whenOk [775]),
   graph "LastStandEffect" 53 [(192,true),(267,accepted)] [53,206,281] ([53,206] ++ whenOk [281]),
   graph "MaxHealth1" 10 [(788,accepted)] [199,416,971,1112,1069]
     ([199,416] ++ (if accepted then [971] else [1112]) ++ [1069])]

def witnesses : List Witness :=
  branches true ++ branches false ++ [0,1,2,3].map revivePath ++ [0,1,2,3,4,5,6].map cleaPath ++
  [none,some 1,some 3].map dodgePath ++
  [graph "HealingShare" 126 [(459,false)] [473,551,651] [],
   graph "SharedCare" 10 [(299,false)] [313,413,513] [],
   graph "LastStandEffect" 300 [] [10,330,367,300] [300,330,367,10],
   graph "LastStandEffect" 53 [(192,false)] [53,206,281] [53],
   graph "CleasDeath_Buff" 98 [] [10] [10],
   ⟨"BP_LU_CleasDeath_Buff","ProcessDealtRawDamages",0,[],[0,63,123,304],[0,63,123,304]⟩,
   ⟨"BP_LU_EmpoweredHealer_Buff","ProcessDealtRawDamages",0,[],[0,203],[0,203]⟩,
   graph "InMediasRes" 53 [(85,true)] [10,99,212,349,423,803,1093,1161] [99,212,349,423,803,1093,1161,10]] ++
  ["Low","Medium","High"].map fun grade =>
    graph ("Weapon_Attack_Lifesteal_" ++ grade) (if grade == "Medium" then 10 else 213)
      [] [10,73,109,172] [10,73,109,172]

end Coop.Combat.Recovery
