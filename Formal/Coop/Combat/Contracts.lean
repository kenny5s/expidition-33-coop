import Coop.Combat.Enemy

/-! Partial contracts for the entire atlas. A call signature is evidence
of a possible operation. It says nothing about reachability, order or
multiplicity. Native code remains a barrier even for an empty call list. -/
namespace Coop.Combat

inductive Mechanic
  | randomTarget | partyTarget | chosenTarget | roster | qte | defense
  | damage | modifier | shields | breakGauge | hp | ap | gradient | death
  | revive | status | stains | meter | interrupt | timing | native
  deriving Repr, DecidableEq

def classifyCall : String → Mechanic
  | "AcquireTargetRandomHero" => .randomTarget
  | "AcquireTargetAllHeroes" => .partyTarget
  | "AcquireSpecificTarget" | "TryAcquireNextTarget" | "GetAcquiredTargets"
  | "GetTargetedCharacters" | "GetTargetCharactersForSequence" | "GetTargetCharacter"
  | "IsBuffTarget" | "Acquire Targets" => .chosenTarget
  | "GetAllAliveHeroes" | "GetAllAliveEnemies" | "GetAllHeroesAliveAndDead"
  | "GetAllAliveCharacters" | "FillTargetsWithOtherHeroes" | "KickCharacterFromBattle" => .roster
  | "GetLastSkillComboInfo" | "ForceSkillButton" => .qte
  | "StartCounterableMove" | "AddDodgeLock" | "AddParryLock" | "GetDodgeWindowModifier"
  | "GetParryWindowModifier" | "ForceParryInput" | "TryStartGradientParry"
  | "StartGradientAttack" | "RequestLastStand" => .defense
  | "PerformStandardHit" | "PerformStandardHitOnCharacter" | "ReceiveDamage"
  | "DealDamages" | "DealDamageAndFeedback" | "MakeDamageBuilder" => .damage
  | "AddDamageModifier" | "ProcessDealtRawDamages" | "ProcessReceivedRawDamages"
  | "ProcessReceivedFinalDamages" | "ModifyBaseDamageElement" | "AddFinalDamageMultiplier"
  | "AddCriticalHitDamageMultiplier" | "AddStraightDamageAsMaxHPPercent" => .modifier
  | "AddShieldPoints" | "TryConsumeShieldPoints" | "GetCurrentShieldPoints"
  | "SetIgnoreShields" => .shields
  | "TryPerformBreakStun" | "SetCurrentBreakBarDamage" | "SetBreakBarDamagePercentage"
  | "AddBreakBarDamageMultiplier" | "AddBreakBarDamagePercentage" => .breakGauge
  | "SetHP" | "RecoverHP" | "CheckCanRecoverHP" | "ProcessHeal" => .hp
  | "GainAP" | "GetSkillCost" | "GetSkillCostOverride" | "GetSkillBaseCost"
  | "GetSkillCostModifier" => .ap
  | "ChangeGradientGauge" => .gradient
  | "SetDead" | "IsDead" | "CheckIsAlive" | "OnDeath" | "OnDeathPublic"
  | "SetPreventDeath" | "SetAsDeathtouch" | "UpdatePreventDeath" => .death
  | "Resurrect" | "CheckCanResurrect" => .revive
  | "ApplyStandardStatusEffect" | "ApplyStandardStatusEffectOnTarget"
  | "ActivateBuff" | "PreventAddBuff" | "RemoveBuffInstance"
  | "ApplyDefenselessOnCurrentTarget" => .status
  | "GenerateStainsFromSkill" | "TryConsumeOverchargeStainsFromSkill" => .stains
  | "AddMeterFromSkill" | "OverrideAddMeter" => .meter
  | "InterruptSequence" => .interrupt
  | "Delay" | "IsLastActionEffectOfSkill" | "ExecuteSkillEvent" => .timing
  | _ => .native

structure Contract where
  observed : List Mechanic
  unresolved : Bool
  deriving Repr, DecidableEq

def contract (e : Evidence) (external : Bool) : Contract :=
  let ops := (e.calls.toList.map classifyCall).eraseDups
  ⟨ops,external || !e.missing.isEmpty || ops.contains .native⟩

def Skill.contractOf (sk : Skill) : Contract :=
  contract sk.evidence true

def Passive.contractOf (p : Passive) : Contract :=
  contract p.evidence true

def Move.contractOf (m : Move) : Contract := contract m.evidence true

/-- In an unresolved script, absence from the static call list is not
evidence that a mechanic is impossible. -/
def Contract.mayUse (c : Contract) (m : Mechanic) : Bool :=
  c.unresolved || c.observed.contains m

theorem unresolved_covers (e : Evidence) (m) :
    (contract e true).mayUse m = true := by simp [Contract.mayUse,contract]

/-- Even a projected ability can have unobserved native listeners. -/
theorem open_skill (sk : Skill) (m) :
    sk.contractOf.mayUse m = true := unresolved_covers _ _

theorem open_passive (p : Passive) (m) :
    p.contractOf.mayUse m = true := unresolved_covers _ _

/-- Activity on the game timeline is evaluated per tick. A simultaneous
unknown consumer cannot be masked by a known hit or longer animation. -/
def Point.contractOf (p : Point) : Contract :=
  ⟨(p.calls.toList.map classifyCall).eraseDups, p.uses.contains .unknown ||
    p.calls.isEmpty || p.calls.any (fun call => classifyCall call == .native)⟩

def Sequence.possible (s : Sequence) (tick : Int) (m : Mechanic) : Bool :=
  let points := s.atTick tick
  points.isEmpty || points.any fun p => p.contractOf.mayUse m

end Coop.Combat
