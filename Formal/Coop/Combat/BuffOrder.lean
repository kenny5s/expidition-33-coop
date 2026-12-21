import Coop.Combat.Kernel

/-! One ProcessAddBuffAction invocation. A replacement can enter the native
dispatcher recursively. Keep each activation as a request until the host
establishes its outcome and which subsequent listeners see the old object. -/
namespace Coop.Combat.BuffOrder

inductive Rule
  | autoDispel | spendAP | burn | doubleMark | longerBreak | markBurn
  | defenseless | powerful | powerless | precision | shell | slow | speed
  deriving Repr, DecidableEq, Lean.FromJson

def rules : List (String × Rule) :=
  [("AutoDispelEnergy",.autoDispel),("DispelOnAPConsume",.spendAP),
   ("BurnDurationIncrease",.burn),("DoubleMark",.doubleMark),("LongerBreak",.longerBreak),
   ("MarkIsBurn",.markBurn),("GreaterDefenseless",.defenseless),("GreaterPowerful",.powerful),
   ("GreaterPowerless",.powerless),("GreaterPrecision",.precision),("GreaterShell",.shell),
   ("GreaterSlow",.slow),("GreaterSpeed",.speed)]

structure Attempt where
  /-- Exact native class, family or BuffsToDispel membership as appropriate. -/
  matchesClass : Bool
  wearerIsTarget : Bool
  wearerIsSource : Bool
  targetTeam : Nat
  ap : Nat
  triggered : Bool
  duration : Nat
  permanent : Bool
  castOK : Option Bool := none
  /-- EX_SwitchValue is opaque. Check the observed selected duration against
  the two computed candidates. -/
  selectedDuration : Option Nat := none
  deriving Repr

inductive Change
  | prevent | gain (ap : Nat) | pay (ap : Nat) | spent
  | extendBurn (turns : Nat) | breakTurns (turns : Nat) | handle | blockBreak
  | requireHits (count : Nat) | spawn (rule : Rule) | stacks (count : Nat)
  | setDuration (turns : Nat) | outgoing (percent : Nat) | incoming (percent : Nat)
  | permanent | activate | notify
  deriving Repr, DecidableEq

def Change.label : Change → String
  | .prevent => "PreventAddBuff"
  | .gain _ => "GainAP"
  | .pay _ => "ReduceAP"
  | .spent => "AlreadyTriggered"
  | .extendBurn _ => "TurnDuration"
  | .breakTurns _ => "SetTurnDuration"
  | .handle => "LongerBreakRefHandle"
  | .blockBreak => "AddReference"
  | .requireHits _ => "SetHitCountToRemoveMark"
  | .spawn _ => "SpawnObject"
  | .stacks _ => "ChangeStackCount"
  | .setDuration _ => "SetIntPropertyByName"
  | .outgoing _ => "DamageMultiplier"
  | .incoming _ => "DamageReceivedMultiplier"
  | .permanent => "SetPermanent"
  | .activate => "ActivateBuff"
  | .notify => "NotifyLuminaPassiveEffectBuff"

def extendsBuff (rule : Rule) : Bool := [.powerful,.shell,.speed].contains rule

def replacement (rule : Rule) (a : Attempt) : Except Err (List Change) := do
  let duration ← if extendsBuff rule then do
    let some n := a.selectedDuration | throw .missingBranch
    if n != a.duration && n != a.duration+2 then throw .stale
    pure n
  else pure a.duration
  let multiplier := match rule with
    | .defenseless => [Change.incoming 140]
    | .powerful => [.outgoing 140]
    | _ => []
  let keep := if a.permanent && extendsBuff rule then [Change.permanent] else []
  return [.prevent,.spawn rule,.setDuration duration] ++ multiplier ++ keep ++ [.activate,.notify]

def changes (rule : Rule) (a : Attempt) : Except Err (List Change) := do
  if !a.matchesClass then return []
  match rule with
  | .autoDispel =>
    return if a.wearerIsTarget && !a.triggered then [.prevent,.gain 2,.spent,.notify] else []
  | .spendAP =>
    return if a.wearerIsTarget && a.ap ≥ 1 then [.pay 1,.prevent,.notify] else []
  | _ =>
    if !a.wearerIsSource then return []
    match rule with
    | .burn => return [.extendBurn (a.duration+2),.notify]
    | .doubleMark =>
      let some ok := a.castOK | throw .missingBranch
      return if ok then [.requireHits 2,.notify] else []
    | .longerBreak =>
      return if a.targetTeam == 2 then [.breakTurns (a.duration+1),.handle,.blockBreak,.notify] else []
    | .markBurn => return [.prevent,.spawn .markBurn,.stacks 3,.activate,.notify]
    | _ => replacement rule a

theorem mismatched_class (r : Rule) (a : Attempt) (miss : a.matchesClass = false) :
    changes r a = .ok [] := by
  simp [changes,miss,pure,Except.pure]

theorem pay_before_prevent (a : Attempt) (hit : a.matchesClass = true)
    (self : a.wearerIsTarget = true) (enough : a.ap ≥ 1) :
    changes .spendAP a = .ok [.pay 1,.prevent,.notify] := by
  simp [changes,hit,self,enough,pure,Except.pure,bind,Except.bind]

theorem prevent_before_refund (a : Attempt) (hit : a.matchesClass = true)
    (self : a.wearerIsTarget = true) (fresh : a.triggered = false) :
    changes .autoDispel a = .ok [.prevent,.gain 2,.spent,.notify] := by
  simp [changes,hit,self,fresh,pure,Except.pure,bind,Except.bind]

end Coop.Combat.BuffOrder
