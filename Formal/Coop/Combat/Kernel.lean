import Coop.Combat.Wheel
import Coop.Combat.Stances
import Coop.Combat.Stains
import Coop.Combat.Foretell
import Coop.Combat.Perfection
import Coop.Presentation
import Coop.Survival
import Lean.Data.Json

/-! Pure combat state. HP and AP are integral units supplied by the host.
Damage has already passed the game's elemental, critical, status and difficulty
calculations. A missing final value cannot be synthesized from a skill tooltip. -/
namespace Coop.Combat

open Lean (FromJson)
abbrev Actor := Nat

inductive Team | expedition | enemy deriving Repr, DecidableEq
inductive Life | ready | queued | dead deriving Repr, DecidableEq
inductive Status
  | precision | weakFire | greaterDefenseless | fury | shell | powerful | rush | regen | slow | powerless | defenseless | frozen
  | mark | curse | inverted | stunned | burning | foretell | poison | charm
  | blight | bound | dizzy | exhaust | silenced | barbapapa
  | greaterPowerful | greaterPowerless | greaterPrecision | greaterShell | greaterSlow | greaterRush
  | doubleMark | clea | empowered | initiative15
  deriving Repr, DecidableEq, FromJson

/-- Keep the native replacement distinct while answering family predicates. -/
def Status.family : Status → Status
  | .greaterPowerful => .powerful
  | .greaterPowerless => .powerless
  | .greaterPrecision => .precision
  | .greaterShell => .shell
  | .greaterSlow => .slow
  | .greaterRush => .rush
  | .greaterDefenseless => .defenseless
  | .doubleMark => .mark
  | s => s

def Status.matchesTag (actual query : Status) : Bool :=
  actual == query || actual.family == query

structure Style where
  cycle : Option Cycle := none
  meter : Option Meter := none
  mask : Option Mask := none
  wheel : Option Wheel := none
  startingSlot : Option (Fin 9) := none
  lampCasts : Option Nat := none
  maskChanges : Nat := 0
  maskChain : Nat := 0
  stance : Stance := .none
  sinceTurn : Option SinceTurn := none
  stains : List Stain := []
  history : StainHistory := {}
  sun : Nat := 0
  moon : Nat := 0
  /-- Gustave's individual meter, in whole charges. -/
  charges : Nat := 0
  chargeCap : Option Nat := none
  deriving Repr, DecidableEq

inductive Signal
  | battle | turn | base | strike | critical | skillCritical | appliedMark | aim | counter | kill | death | revived
  | parry | dodge | perfectDodge | jump | jumpCounter | gradient | breakEnemy
  | damaged | shieldLost | healingAlly | weakness | weakPoint | item | healthTint | reviveTint | skip
  | appliedBurn | appliedShield | appliedShell | appliedRush | appliedPowerful
  | agile | balanced | caster | heavy | almighty | virtuose | perfectionLoss | upgraded
  | offensive | defensive | gradientSpent | stainSpent | belowHalf | hitMarked | hitStunned
  | earthMade | iceMade | fireMade | lightningMade
  | fireUse | lightningUse | frozenAdded | overchargedHeal | stainUse | earthUse | lightUse | chargeUse | twilight | sunSkill | moonSkill
  | hitBurning | hitFrozen | hitSkillStunned | brokeShield | healingSkill | gradientCast
  | drawJustice | drawDeath | drawChariot | drawEmpress
  | leftVirtuose | lowLiving
  | skillStains | skillSpend | healPre | resetWheel | rankS | belowThirty | atMostThirty | energyTint | buffGiven
  | rankUp | rankDown | maskChange | stanceChange | lethal | other
  deriving Repr, DecidableEq, FromJson

inductive Err
  | invalidActor | invalidTarget | invalidLife | invalidCost | pending | wrongPhase
  | unknownPassive (id : Nat) | missingDamage (source target : Actor)
  | missingBranch | stale | unverified | overflow | unmatchedPrompt
  deriving Repr, DecidableEq

structure Condition where
  tag : Status
  stacks : Nat
  /-- A permanent condition has no expiry. Turns are target-relative. -/
  remaining : Option Nat
  deriving Repr, DecidableEq

def age (c : Condition) : Option Condition :=
  match c.remaining with
  | none => some c
  | some 0 | some 1 => none
  | some (n+2) => some {c with remaining := some (n+1)}

inductive Windup | charging | ready deriving Repr, DecidableEq

structure FrameSeries where
  first : Option Nat := none
  last : Option Nat := none
  count : Nat := 0
  deriving Repr, DecidableEq

/-- Mid-action listener state. Cast snapshots, turn state and battle-wide
counters have separate lifetimes. -/
structure SkillMemory where
  /-- none means no qualifying hit yet. Zero is a completed first hit. -/
  thunderSpent : Option Nat := none
  maskSpent : Option Nat := none
  maskArmed : Bool := false
  maskCount : Nat := 0
  canSpread : Bool := false
  convertedBase : Bool := false
  alternateNext : Option Nat := none
  alternateNow : Option Nat := none
  overcharged : Bool := false
  canSun : Bool := true
  baseFate : Option Nat := none
  darkSnapshot : Option Nat := none
  elementsUsed : List Nat := []
  firstElement : Bool := true
  updateBonus : Bool := false
  cycleBonus : Nat := 0
  drewDark : Bool := false
  deriving Repr, DecidableEq

def SkillMemory.finish (s : SkillMemory) : SkillMemory :=
  {s with thunderSpent := none,maskSpent := none,maskArmed := false,
          convertedBase := false,darkSnapshot := none}

/-- Some listeners count frames within an action, others count every shot.
Their resets are bound to different events. -/
structure RawHistory where
  skills : SkillMemory := {}
  nextNonCrit : Bool := false
  openedOut : Bool := false
  openedIn : Bool := false
  exposed : Bool := false
  sniper : Bool := true
  shots : Nat := 0
  versatile : Bool := false
  parries : Nat := 0
  consumedAP : Nat := 0
  gradient : Bool := false
  skillSeries : FrameSeries := {}
  baseSeries : FrameSeries := {}
  mixedSeries : FrameSeries := {}
  deriving Repr, DecidableEq

def RawHistory.record (h : RawHistory) : Signal → RawHistory
  | .turn => {h with shots := 0,versatile := false,sniper := true,gradient := false}
  | .gradientCast => {h with gradient := true}
  | .parry => {h with parries := h.parries+1}
  | _ => h

def RawHistory.finish (h : RawHistory) : RawHistory :=
  {h with skills := h.skills.finish, parries := 0, skillSeries := {}, baseSeries := {}, mixedSeries := {}}

/-- Per wearer, sampled between hits. A prior turn must actually exist before
a clean-turn recovery can fire. Restore this state on mid-fight joins. -/
structure BattleHistory where
  started : Bool := false
  untouchedTurn : Bool := true
  clean : Bool := false
  untouched : Bool := true
  died : Bool := false
  revivals : Nat := 0
  promotions : Nat := 0
  jumps : Nat := 0
  parries : Nat := 0
  dodges : Nat := 0
  deriving Repr, DecidableEq

def BattleHistory.record (h : BattleHistory) : Signal → BattleHistory
  | .turn => {h with started := true, clean := h.started && h.untouchedTurn, jumps := 0, untouchedTurn := true}
  | .death => {h with died := true}
  | .revived => {h with revivals := h.revivals + 1}
  | .rankUp => {h with promotions := h.promotions + 1}
  | .jumpCounter => {h with jumps := h.jumps + 1}
  | .parry => {h with parries := h.parries + 1}
  | .dodge => {h with dodges := min 10 (h.dodges + 1)}
  | _ => h

def BattleHistory.injured (h : BattleHistory) (reason : Option Nat) : BattleHistory :=
  {h with untouched := false, untouchedTurn := false, promotions := 0, parries := 0,
          dodges := if reason == some 1 then 0 else h.dodges}

theorem dodge_cap (h : BattleHistory) : (h.record .dodge).dodges ≤ 10 :=
  Nat.min_le_left _ _

theorem damage_resets_streaks (h : BattleHistory) (r) :
    (h.injured r).promotions = 0 ∧ (h.injured r).parries = 0 ∧
    ((h.injured r).record .turn).clean = false := by simp [BattleHistory.record,BattleHistory.injured]

theorem death_survives_revival (h : BattleHistory) :
    ((h.record .death).record .revived).died = true ∧
    ((h.record .death).record .revived).revivals = h.revivals + 1 := by exact ⟨rfl,rfl⟩

structure Fighter where
  raw : RawHistory := {}
  initiativeAdded : Nat := 0
  battle : BattleHistory := {}
  egide : Nat := 0
  initiativeRemoved : Nat := 0
  windup : Option Windup := none
  aureole : Bool := false
  team : Team
  hp : Nat
  maxHP : Nat
  /-- Unmodified stat map entry, read by In Medias Res. -/
  baseHP : Option Nat := none
  cureArmed : Bool := false
  ap : Nat := 0
  maxAP : Nat := 9
  shields : Nat := 0
  life : Life := .ready
  activeSkill : Bool := false
  killer : Option Actor := none
  style : Style := {}
  survivor : Bool := false
  breakFull : Bool := false
  broken : Bool := false
  breakBlocked : Bool := false
  immediateTurn : Bool := false
  statuses : List Condition := []
  /-- Passive IDs in host callback order, already deduplicated across sources. -/
  equipped : List Nat := []
  spent : List Nat := []
  thisTurn : List Nat := []
  deriving Repr, DecidableEq

def Fighter.alive (u : Fighter) : Bool := decide (u.life = .ready ∧ 0 < u.hp)

def Fighter.valid (u : Fighter) : Bool := decide (
  0 < u.maxHP ∧ u.hp ≤ u.maxHP ∧ u.ap ≤ u.maxAP ∧
  (u.life = .ready ↔ 0 < u.hp) ∧ (u.life = .queued → u.activeSkill = true) ∧
  u.style.history.boosted ≤ 5 ∧ u.style.history.ordinary * u.style.history.boosted = 0 ∧
  u.raw.skills.elementsUsed.Nodup ∧ u.raw.skills.darkSnapshot.all (· ≤ 4) ∧
  u.raw.skills.maskSpent.all (· ≤ 100) ∧ u.raw.skills.thunderSpent.all (· ≤ 100) ∧
  u.style.stains.length ≤ 4 ∧ u.style.charges ≤ u.style.chargeCap.getD 0 ∧
  u.style.wheel.all (fun w => u.style.mask == some w.mask) = true ∧
  u.style.cycle.all Cycle.valid = true ∧ u.style.meter.all Meter.valid = true ∧
  u.equipped.Nodup ∧ (u.statuses.map (fun c => c.tag.family)).Nodup ∧
  ∀ c ∈ u.statuses, 0 < c.stacks ∧ c.remaining ≠ some 0 ∧ (c.tag = .doubleMark → c.stacks ≤ 2))

def Fighter.has (u : Fighter) (s : Status) : Bool := u.statuses.any (·.tag.matchesTag s)

def Fighter.remove (u : Fighter) (s : Status) :=
  {u with statuses := u.statuses.filter (!·.tag.matchesTag s)}

/-- The operation is supplied by the host's effect program. Stack addition
and replacement are distinct. Refreshing sets the supplied duration. -/
def Fighter.applyStatus (u : Fighter) (c : Condition) (stack : Bool) : Fighter :=
  if !u.alive || c.stacks == 0 || c.remaining == some 0 then u else
  let old := (u.statuses.find? (·.tag == c.tag)).map Condition.stacks |>.getD 0
  let total := if stack then old + c.stacks else c.stacks
  {u with statuses := {c with stacks := total} :: (u.remove c.tag.family).statuses}

def Fighter.turnEnd (u : Fighter) : Fighter :=
  {u with raw := u.raw.finish, statuses := u.statuses.filterMap age, thisTurn := [], immediateTurn := false,
          style.maskChanges := 0, style.sinceTurn := u.style.sinceTurn.map (fun _ => {}),
          style.cycle := u.style.cycle.map (fun c => {c with hitCount := 0,lastFrame := none})}

def Fighter.heal (u : Fighter) (amount : Nat) : Fighter :=
  if u.alive then {u with hp := min u.maxHP (u.hp + amount)} else u

def Fighter.gain (u : Fighter) (amount : Nat) : Fighter :=
  if u.alive then {u with ap := min u.maxAP (u.ap + amount)} else u

def Fighter.pay (u : Fighter) (cost : Nat) : Option Fighter :=
  if u.alive ∧ cost ≤ u.ap then some {u with ap := u.ap - cost} else none

def Fighter.revive (u : Fighter) (amount : Nat) : Option Fighter :=
  if u.life = .dead ∧ 0 < amount ∧ 0 < u.maxHP then
    some {u with hp := min u.maxHP amount, windup := none, life := .ready, activeSkill := false}
  else none

/-- Hundredths of a party Gradient charge. The host supplies the current
capacity. A missing gauge does not implicitly grant unlimited resources. -/
structure Gauge where
  points : Nat
  cap : Nat
  deriving DecidableEq, Repr

def Gauge.gain (g : Gauge) (amount : Nat) : Gauge :=
  {g with points := min g.cap (g.points+amount)}

def Gauge.spend (g : Gauge) (charges : Nat) : Option Gauge :=
  if charges*100 ≤ g.points then some {g with points := g.points-charges*100} else none

theorem gradient_conserved {g t : Gauge} {n} (paid : g.spend n = some t) :
    t.points + n*100 = g.points ∧ t.cap = g.cap := by
  simp [Gauge.spend] at paid
  obtain ⟨enough,rfl⟩ := paid
  exact ⟨Nat.sub_add_cancel enough,rfl⟩

theorem gradient_capped (g : Gauge) (n) :
    (g.gain n).points ≤ g.cap := Nat.min_le_left _ _

inductive MarkCheck
  | noBroadcast | broadcast (nonzero ignored : Bool)
  deriving Repr, DecidableEq

structure Hit where
  /-- OnCharacterReceivedDamages and GetInputDamages are separate from
  connection and final HP loss. Required for the two-use Mark listener. -/
  markCheck : Option MarkCheck := none
  amount : Nat
  /-- Entered both raw-damage callbacks. A contact report alone cannot
  establish this. Raw observations refer to the routed recipient. -/
  enteredRaw : Option Bool := none
  baseElement : Option Nat := none
  /-- The input and final elements can differ after conversion. -/
  inputElement : Option Nat := none
  finalElement : Option Nat := none
  /-- TryRemoveBuffStacks output on each listener's first qualifying hit. -/
  thunderRemoved : Option Nat := none
  maskRemoved : Option Nat := none
  lightRoll : Option Bool := none
  /-- Activation result for the three distinct native Burn objects.
  Zero turns means the attempt failed. The light scripts do not set a duration. -/
  lightCritTurns : Option Nat := none
  lightFireTurns : Option Nat := none
  burningMarkAccepted : Option Bool := none
  /-- Selected Trigger Happy factor in hundredths. The switch is opaque. -/
  shotFactor : Option Nat := none
  roulette : Option Bool := none
  /-- Random Defense's sampled integer and selected reciprocal arm. -/
  randomDefense : Option (Nat × Bool) := none
  defensePaid : Option Bool := none
  forceReplay : Option Bool := none
  sniperBreak : Option Bool := none
  /-- Order of the two public shield listeners when both are present.
  some true = steal first, some false = drain first. -/
  shieldListeners : Option Bool := none
  shieldBroadcast : Option Bool := none
  /-- Input damage before mitigation in hundredths of HP. The weapon
  listener tests this independently of the final HP debit. -/
  inputDamage : Option Nat := none
  /-- Native public damage order if weapon recovery or thaw competes
  with another listener. -/
  publicOrder : Option (List (Actor × Nat)) := none
  /-- Final physical recipient for an attack that can be intercepted. -/
  recipient : Option Actor := none
  /-- Final credited healing for a Burn conversion, including explicit zero. -/
  burnRecovery : Option Nat := none
  /-- Observed ordinary Mark debit when a hit can consume it. -/
  removedMark : Option Bool := none
  shieldable : Bool := true
  shieldsRemoved : Nat := 1
  /-- Host observations, independent of final damage or shield consumption. -/
  connected : Option Bool := none
  /-- Observed engine action number. Separate from the hit ordinal. -/
  actionEffect : Option Nat := none
  frame : Option Nat := none
  /-- Host-selected element for a variable-element skill and native damage reason. -/
  stainElement : Option Stain := none
  reason : Option Nat := none
  /-- Result of the native damage-reason whitelist on the Storm Caller listener. -/
  stormProc : Option Bool := none
  /-- Observed ordinary gain, excluding explicit bonuses in the skill script. -/
  gain : Option Gain := none
  /-- Unmodified loss on damage. If protection changes at a threshold,
  the host must establish when the lethal check samples the rank. -/
  loss : Option Nat := none
  lossBeforeGuard : Option Bool := none
  criticalHit : Option Bool := none
  brokeTarget : Option Bool := none
  deriving Repr, DecidableEq

def Hit.consistent (h : Hit) : Bool :=
  h.connected != some false ||
    (h.amount == 0 && h.criticalHit != some true && h.brokeTarget != some true)

inductive Impact | ignored | absorbed | hurt | survived | deferred | lethal
  deriving Repr, DecidableEq

/-- A zero-HP active caster remains pending until turn end. This is the
standard damage path. Special kill and immunity branches need their own facts. -/
def damage (u : Fighter) (h : Hit) : Fighter × Impact :=
  if !u.alive || h.amount == 0 then (u,.ignored)
  else if h.shieldable ∧ 0 < u.shields ∧ 0 < h.shieldsRemoved then
    ({u with shields := u.shields - h.shieldsRemoved}, .absorbed)
  else if h.amount < u.hp then ({u with hp := u.hp - h.amount}, .hurt)
  else if u.activeSkill then ({u with hp := 0, life := .queued}, .deferred)
  else if u.survivor then ({u with hp := 1, survivor := false}, .survived)
  else ({u with hp := 0, life := .dead}, .lethal)

theorem confirmed_miss (u : Fighter) (h : Hit) (miss : h.connected = some false)
    (ok : h.consistent = true) : damage u h = (u,.ignored) := by
  simp [Hit.consistent,miss] at ok
  simp [damage,ok.1.1]

def finish (u : Fighter) : Fighter × Bool :=
  if u.life = .queued then ({u with activeSkill := false, life := .dead}, true)
  else ({u with activeSkill := false}, false)

theorem payment {u v : Fighter} {n} (ok : u.pay n = some v) :
    u.alive = true ∧ v.ap + n = u.ap := by
  simp [Fighter.pay] at ok
  obtain ⟨⟨alive,enough⟩,rfl⟩ := ok
  exact ⟨alive,Nat.sub_add_cancel enough⟩

theorem capped (u : Fighter) (living : u.alive = true) (n) :
    (u.heal n).hp ≤ u.maxHP ∧ (u.gain n).ap ≤ u.maxAP := by
  simp [Fighter.heal,Fighter.gain,living]
  omega

theorem heal_not_revive (u : Fighter) (h : u.life ≠ .ready) (n) : u.heal n = u := by
  simp [Fighter.heal,Fighter.alive,h]

theorem revive_once {u v : Fighter} {amount} (ok : u.revive amount = some v) (n) :
    u.life = .dead ∧ v.alive = true ∧ v.revive n = none := by
  simp [Fighter.revive] at ok
  obtain ⟨⟨dead,pos,cap⟩,rfl⟩ := ok
  simp [Fighter.alive,Fighter.revive,dead]
  omega

theorem absorbed (u : Fighter) (h : Hit) (a : u.alive = true) (positive : 0 < h.amount)
    (guarded : h.shieldable = true) (shields : 0 < u.shields) (cost : 0 < h.shieldsRemoved) :
    (damage u h).1.hp = u.hp ∧ (damage u h).1.shields = u.shields - h.shieldsRemoved ∧
    (damage u h).2 = .absorbed := by
  simp [damage,a,Nat.ne_of_gt positive,guarded,shields,cost]

theorem active_lethal (u : Fighter) (h : Hit) (a : u.alive = true) (lethal : u.hp ≤ h.amount)
    (active : u.activeSkill = true) (unshielded : u.shields = 0) :
    (damage u h).2 = .deferred ∧ (damage u h).1.life = .queued ∧
    (finish (damage u h).1).2 = true := by
  have pos := (of_decide_eq_true a).2
  have nz : h.amount ≠ 0 := by omega
  simp [damage,a,nz,unshielded,Nat.not_lt.mpr lethal,active,finish]

theorem finish_once (u : Fighter) : (finish (finish u).1).2 = false := by
  by_cases q : u.life = .queued <;> simp [finish,q]

theorem survivor_used (u : Fighter) (h : Hit) (used : (damage u h).2 = .survived) :
    (damage u h).1.hp = 1 ∧ (damage u h).1.survivor = false := by
  unfold damage at *
  split <;> simp_all
  split <;> simp_all
  split <;> simp_all
  split <;> simp_all
  split <;> simp_all

theorem damage_safe (u : Fighter) (h : Hit) :
    (damage u h).1.hp ≤ u.hp ∧ (damage u h).1.shields ≤ u.shields := by
  unfold damage
  split
  · simp
  · rename_i taken
    simp [Fighter.alive] at taken
    split
    · simp
    split
    · simp
    split
    · simp
    split <;> simp <;> omega

end Coop.Combat
