import Coop.Combat.BuffOrder

/-! Conditional adjustments are evaluated against the pre-hit snapshot.
These projections take unmodified inputs. The existing hit reducer always
consumes final host values and never reapplies these multipliers. -/
namespace Coop.Combat
open Lean (FromJson)

inductive Axis
  | attackPower | healDealt | dealt | taken | breakPower | criticalChance | discount | healReceived
  | parryWindow | dodgeWindow | lockParry | lockDodge | blockHeal
  | extraHits | baseBreak | pierceAim | resist | bypass | convertVoid | convertDark | convertPhysical
  | powerfulTurns | rushTurns | shellTurns
  | immunity | burnStacks | extraAP | extraShieldsBroken
  deriving Repr, DecidableEq, FromJson

inductive Element | physical | fire | ice | lightning | earth | light | dark | void
  deriving Repr, DecidableEq, FromJson

inductive Mode | base | aim | counter | skill | gradient | burn | other
  deriving Repr, DecidableEq

inductive Gate
  | always | base | aim | counter | skill | gradient | burn
  | upgraded | critical | weakness | thirdHit | healing | support | sunSkill
  | element | skillElement | targetStatus | selfStatus | fullHP | belowTen | belowThirty
  | balancedCrit | heavy | almighty | agile | caster | balanced | casterSupport
  | aimAlmighty | aimOtherMask | offensive | defensive | stanceless | virtuose
  | virtuoseBurn | fullStains | solo | teamAlive
  | untouched | firstLife | laterLife
  | requiresAgile | requiresHeavy | requiresBalanced | requiresAlmighty
  deriving Repr, DecidableEq, FromJson

inductive Units
  | one | shields | sun | moon | ice | lightning | earth | fire | light
  | revivals | promotions | jumps | dodges | parries
  | maskChanges | maskChain
  | ordinaryStreak | boostedStreak | eachElement | darkAttack
  | foretell | burn | statuses | previousHits | turns
  deriving Repr, DecidableEq, FromJson

structure Modifier where
  axis : Axis
  gate : Gate
  units : Units
  /-- Signed percentage points, or a flat number for AP and shields. -/
  delta : Int
  status : Option Status
  element : Option Element
  deriving Repr, DecidableEq, FromJson

inductive Scope | owner | others | team | enemies | target deriving DecidableEq, Repr, FromJson
inductive Limit | always | battle | turn deriving DecidableEq, Repr, FromJson
inductive LifeRule
  | clea | healer | consumedHeal | freezeWard | counterCharge | cure | sharing | medias
  | soloPower | soloShell | soloRush | dodgeWeak | dodgeInitiative | care | one
  | drainHigh | drainMedium | drainLow | reviveRegen | revivePower | reviveRush | reviveShell
  deriving Repr, DecidableEq, FromJson

inductive SkillRule
  | maskBurn | almightyFire | spreadBurn | toDark | alternate | darkBonus
  | overcharge | cheapMark | physical | selfFire | fateShot | extraFire
  | darkCast | cycling | drawDark | drawEither | drawLight | thunderBurn
  deriving Repr, DecidableEq, FromJson

def SkillRule.raw : SkillRule → Bool
  | .cheapMark | .physical | .extraFire | .drawLight => false
  | _ => true

inductive HitRule
  | skill (rule : SkillRule)
  | alternating | sacrifice | firstExposed | burnMark | steal | cheater
  | consume | successive | defensiveMode | faster | opening | initiative
  | frenzy | frenzyBase | fullEnergy | gradientPlus | stunReplay | lightCrit
  | lightFire | lightHeal | parryBonus | stripMark | excessAP | doubleGradient
  | pain | randomDefense | parade | roulette | keepMark | shieldAffinity
  | sniper | triggerHappy | versatile | weakening
  | frozenWard | gradientCounter | cleaBuff | healerBuff
  deriving Repr, DecidableEq, FromJson

inductive Op
  | hitRule | buffRule | lifeRule | skillRule
  | wheelDraw | maskOnBase | parrySpin | almightyAP | sunMoon
  | invert | stun | linkedPower | linkedRush | linkedShell
  | cleanHeal | precision | freeze | spinOne | startB | doubleBurn | timedBurn
  | longerStep | randomStep | almightyRevive | reverseWheel
  | stanceRule | switchSelf | switchRandom | switchAll | weakFire | egide
  | fateRule | fury | curse | resetCurse | focus | skillForetell | extendTime | randomCharge
  | aureole | aureoleOnS | extendStun | defiantCost | rankRule | setRank | raiseRank | lowerRank | rankBurn | healAtD | addPerfection
  | modifier | thaw | powerless | heavyAP | stancelessPower
  | loseForetell | clearForetell | clearShields | offensive | defensive | stanceless
  | resetCharges | addCharge | breakTarget | grantGradient | shieldIfEmpty | shieldIfSun | doubleShields
  | ap | heal | revive | shield | burn | shell | rush | powerful | regen | slow
  | agile | balanced | caster | heavy | almighty | virtuose | offensiveIfNone | defensiveIfNone
  | randomStain | emptyStains | frozenGift | burnDraw | rushDraw | slowDraw
  | earthStain | fireStain | iceStain | lightningStain | lightStain
  | sun | moon | apPerMoon | burnPerSun | burnPerFire | loseAP
  | mark | defenseless | foretell | cleanse | recharge | play | bomb | suicide | setOne | survivor
  deriving DecidableEq, Repr, FromJson

/-- A sampled comparison, a host-confirmed native outcome, or an absolute wheel position. -/
inductive DrawKind
  | shot | evade | weakPoint | native | aim20 | aim33 | aimMark | delayedMark | slot | whilePowerful
  deriving Repr, DecidableEq, FromJson

structure Rule where
  trigger : Signal
  scope : Scope
  op : Op
  amount : Nat
  limit : Limit
  modifiers : List Modifier := []
  perk : Option Perk := none
  talent : Option Talent := none
  technique : Option Technique := none
  draw : Option DrawKind := none
  hitRule : Option HitRule := none
  intercept : Option BuffOrder.Rule := none
  reaction : Option LifeRule := none
  skillRule : Option SkillRule := none
  deriving Repr, DecidableEq, FromJson

abbrev Book := Array (Option Rule)

def interceptors (book : Book) (u : Fighter) : List (Nat × BuffOrder.Rule) :=
  u.equipped.filterMap fun id => ((book[id]?.join).bind Rule.intercept).map (id,·)

def lifeRules (book : Book) (u : Fighter) : List (Nat × LifeRule) :=
  u.equipped.filterMap fun id => ((book[id]?.join).bind Rule.reaction).map (id,·)

def hasLifeRule (book : Book) (u : Fighter) (rule : LifeRule) : Bool :=
  (lifeRules book u).any (·.2 == rule)

def hasSkillRule (book : Book) (u : Fighter) (rule : SkillRule) : Bool :=
  u.equipped.any fun id => ((book[id]?.join).bind Rule.skillRule) == some rule

def hitRules (book : Book) (u : Fighter) : List HitRule :=
  let equipped := u.equipped.filterMap fun id => do
    let r ← book[id]?.join
    if let some skill := r.skillRule then
      if skill.raw then return HitRule.skill skill else none
    match r.reaction with
    | some .counterCharge => some HitRule.gradientCounter
    | some .freezeWard => some .frozenWard
    | _ => r.hitRule
  let buffs := u.statuses.filterMap fun c => match c.tag with
    | .clea => some HitRule.cleaBuff
    | .empowered => some .healerBuff
    | _ => none
  equipped ++ buffs

structure Tags where
  element : Option Element := none
  healing : Option Bool := none
  support : Option Bool := none
  sunSkill : Option Bool := none
  moonSkill : Option Bool := none
  requiredMask : Option Mask := none
  deriving Repr, DecidableEq

structure Context where
  mode : Mode
  tags : Tags := {}
  critical : Option Bool := none
  weakness : Option Bool := none
  upgraded : Option Bool := none
  /-- One-based skill-hit ordinal, independent of the number of victims. -/
  ordinal : Option Nat := none
  completedTurns : Option Nat := none
  livingParty : Option Nat := none
  allAlive : Option Bool := none
  deriving Repr, DecidableEq

def Context.skill (c : Context) := c.mode == .skill || c.mode == .gradient

def ordinal (c : Context) : Option Nat := c.ordinal.filter (· > 0)

def active (m : Modifier) (u v : Fighter) (c : Context) : Option Bool := do
  match m.gate with
  | .untouched => return u.battle.untouched
  | .firstLife => return !u.battle.died
  | .laterLife => return u.battle.died
  | .always => return true
  | .base => return c.mode == .base
  | .aim => return c.mode == .aim
  | .counter => return c.mode == .counter
  | .skill => return c.skill
  | .gradient => return c.mode == .gradient
  | .burn => return c.mode == .burn
  | .critical => c.critical
  | .weakness =>
    if c.weakness.isNone && c.tags.element == some .fire && v.has .weakFire then return true
    c.weakness
  | .upgraded => if c.skill then c.upgraded else return false
  | .thirdHit => if !c.skill then return false else return (← ordinal c) % 3 == 0
  | .healing => c.tags.healing
  | .support => c.tags.support
  | .sunSkill => c.tags.sunSkill
  | .element | .skillElement =>
    if m.gate == .skillElement && !c.skill then return false
    return (← c.tags.element) == (← m.element)
  | .targetStatus => return v.has (← m.status)
  | .selfStatus => return u.has (← m.status)
  | .fullHP => return u.hp == u.maxHP
  | .belowTen => return u.hp * 10 < u.maxHP
  | .belowThirty => return u.hp * 10 < 3 * u.maxHP
  | .balancedCrit => if u.style.mask == some .balanced then c.critical else return false
  | .heavy => return u.style.mask == some .heavy
  | .almighty => return u.style.mask == some .almighty
  | .agile => return u.style.mask == some .agile
  | .caster => return u.style.mask == some .caster
  | .balanced => return u.style.mask == some .balanced
  | .casterSupport => if u.style.mask == some .caster then c.tags.support else return false
  | .aimAlmighty => return c.mode == .aim && u.style.mask == some .almighty
  | .aimOtherMask => return c.mode == .aim && u.style.mask.isSome && u.style.mask != some .almighty
  | .offensive => return u.style.stance == .offensive
  | .defensive => return u.style.stance == .defensive
  | .stanceless => return u.style.stance == .none
  | .virtuose => return u.style.stance == .virtuose
  | .virtuoseBurn => return u.style.stance == .virtuose && c.mode == .burn
  | .fullStains => return u.style.stains.length == 4
  | .requiresAgile => return (← c.tags.requiredMask) == .agile
  | .requiresHeavy => return (← c.tags.requiredMask) == .heavy
  | .requiresAlmighty => return (← c.tags.requiredMask) == .almighty
  | .requiresBalanced => return (← c.tags.requiredMask) == .balanced
  | .solo => return (← c.livingParty) == 1
  | .teamAlive => c.allAlive

def Fighter.stacks (u : Fighter) (tag : Status) : Nat :=
  ((u.statuses.find? (·.tag.matchesTag tag)).map Condition.stacks).getD 0

def quantity (u v : Fighter) (c : Context) : Units → Option Nat
  | .revivals => some u.battle.revivals
  | .promotions => some u.battle.promotions
  | .jumps => some u.battle.jumps
  | .parries => some u.battle.parries
  | .dodges => some (min 10 u.battle.dodges)
  | .maskChanges => some u.style.maskChanges
  | .maskChain => some u.style.maskChain
  | .ordinaryStreak => some u.style.history.ordinary
  | .boostedStreak => some u.style.history.boosted
  | .eachElement => some (if u.style.history.eachAtStart then 1 else 0)
  | .darkAttack => some (if u.style.stains.contains .dark then 1 else 0)
  | .one => some 1
  | .shields => some u.shields
  | .sun => some u.style.sun
  | .moon => some u.style.moon
  | .earth => some (u.style.stains.count .earth)
  | .fire => some (u.style.stains.count .fire)
  | .lightning => some (u.style.stains.count .lightning)
  | .ice => some (u.style.stains.count .ice)
  | .light => some (u.style.stains.count .light)
  | .foretell => some (v.stacks .foretell)
  | .burn => some (v.stacks .burning)
  | .statuses => some u.statuses.length
  | .previousHits => (ordinal c).map (· - 1)
  | .turns => c.completedTurns.map (min 5)

def evaluate (m : Modifier) (u v : Fighter) (c : Context) : Option Int := do
  if !(← active m u v c) then return 0
  return m.delta * (← quantity u v c m.units : Nat)

theorem inactive {m u v c} (h : active m u v c = some false) :
    evaluate m u v c = some 0 := by simp [evaluate,h]

theorem missing_gate {m u v c} (h : active m u v c = none) :
    evaluate m u v c = none := by simp [evaluate,h]

def hasMeter (u : Fighter) : Bool := u.style.meter.isSome

/-- Multiple overrides of a native value require an observed precedence. -/
def perks (book : Book) (u : Fighter) : Except Err (List Perk) := do
  let mut ps := []
  for id in u.equipped do
    let some (some r) := book[id]? | throw (.unknownPassive id)
    if let some p := r.perk then ps := p :: ps
  if !ps.isEmpty && !hasMeter u then throw .missingBranch
  if !ps.Nodup then throw .missingBranch
  if (ps.filter fun p => [Perk.defense,.noLoss,.onlyD].contains p).length > 1 ||
      (ps.contains .oneLost && ps.contains .halfLost) then throw .missingBranch
  return ps

def rankAdjust (ps : List Perk) (m : Meter) (ctx : Context) (axis : Axis) : Int :=
  let r := m.rank
  match axis with
  | .taken => if ps.contains .defense then -20 * ((r.code : Int)-1) else 0
  | .criticalChance => if ps.contains .critS && r == .s then 100 else 0
  | .dealt =>
    if ctx.mode == .burn then
      if ps.contains .burnPower then 50 * ((r.code : Int)-1) else 0
    else if ps.contains .defense || ps.contains .noLoss then 0
    else if ps.contains .onlyD then (if r == .d then 50 else 0)
    else r.bonus
  | _ => 0

/-- The ordinary engine gain is supplied independently of the explicit
AddPerfection calls in a skill. A missing critical result is not a miss. -/
def gainPoints (ps : List Perk) (g : Gain) (u v : Fighter) (crit : Option Bool) :
    Except Err Nat := do
  let base := match g.kind with
    | .base => if ps.contains .base then 4 else g.amount
    | .aim => if ps.contains .aim then 2 else g.amount
    | .counter => if ps.contains .counter then 2*g.amount else g.amount
    | .parry => if ps.contains .parry then 2 else g.amount
    | .dodge => if ps.contains .dodge then 2 else g.amount
    | .turn => if ps.contains .turn then 2 else g.amount
    | _ => g.amount
  let hit := [GainKind.base,.aim,.counter,.skill].contains g.kind
  let mut additions := 0
  if hit && ps.contains .critical then
    let some result := crit | throw .missingBranch
    if result then additions := additions+1
  if hit && ps.contains .burning && v.has .burning then additions := additions+1
  if hit && ps.contains .powerless && v.has .powerless then additions := additions+1
  if ps.contains .powerful && u.has .powerful && base > 0 then additions := additions+1
  let separate := if g.kind == .base && ps.contains .perBurn then v.stacks .burning else 0
  -- These callbacks override the same pending value. Do not stack them
  -- until the native ordering is known.
  if additions > 1 || ((additions > 0 || separate > 0) && ps.contains .twice) then throw .missingBranch
  return (if ps.contains .twice then 2*base else base) + additions + separate

theorem defensive_no_damage_bonus (ps : List Perk) (m : Meter) (ctx : Context)
    (has : ps.contains .defense = true) (direct : ctx.mode ≠ .burn) :
    rankAdjust ps m ctx .dealt = 0 := by
  simp only [rankAdjust,has,Bool.true_or,if_true]
  simp [direct]

def talents (book : Book) (u : Fighter) : List Talent :=
  u.equipped.filterMap fun id => (book[id]?.join).bind Rule.talent

def validTalents (book : Book) (u : Fighter) : Bool :=
  let ts := talents book u
  (ts.isEmpty || u.style.cycle.isSome) && ts.Nodup &&
  (ts.filter (fun t => [Talent.deathEmpress,.justiceChariot,.foolTower].contains t)).length ≤ 1 &&
  !(ts.contains .sunAttack && ts.contains .rawSunDebit) &&
  (ts.filter (fun t => [Talent.burnInstead,.moonBurn,.baseSpend].contains t)).length ≤ 1

/-- Evaluate the element override before evaluating element-specific gear. -/
def effectiveContext (ts : List Talent) (u : Fighter) (c : Context) : Context :=
  if ts.contains .dark && u.style.cycle.any Cycle.active then {c with tags.element := some .dark}
  else c

def hasTechnique (book : Book) (u : Fighter) (t : Technique) : Bool :=
  u.equipped.any fun i => (book[i]?.join).any (·.technique == some t)

def pierces (book : Book) (u : Fighter) : Bool :=
  u.style.stance == .virtuose && hasTechnique book u .pierce

def preservesMark (book : Book) (u : Fighter) : Bool :=
  (u.style.stance == .virtuose && hasTechnique book u .keepMark) ||
  ((talents book u).contains .keepMark && u.style.cycle.any Cycle.active)

def fateAdjust (book : Book) (axis : Axis) (u v : Fighter) (ctx : Context) :
    Except Err (List Int) := do
  if !validTalents book u then throw .missingBranch
  let ts := talents book u
  let mut out : List Int := []
  if axis == .dealt && u.has .fury then out := 100 :: out
  let some c := u.style.cycle | return out
  if axis == .taken then
    if ts.contains .sunMax then out := 100 :: out
    if ts.contains .moonCrit then out := 100 :: out
  if axis == .criticalChance then
    if c.active && ts.contains .twilightCrit then out := 100 :: out
    if ts.contains .moonCrit && u.style.moon > 0 && ctx.skill then
      let some moon := ctx.tags.moonSkill | throw .missingBranch
      if moon then out := 100 :: out
  if axis == .dealt then
    if c.active && c.bonus > 0 then out := Int.ofNat c.bonus :: out
    if c.balanced && ts.contains .balance then out := 100 :: out
    if u.has .curse && ts.contains .curse then out := 50 :: out
    if c.active && ctx.mode == .burn && ts.contains .twilightBurn then out := 100 :: out
    if ctx.mode == .aim then
      if ts.contains .tower && c.card == some .tower then out := 100 :: out
      if c.active && ts.contains .twilightAim then out := 100 :: out
      if ts.contains .aimSpend && v.has .foretell then out := 100 :: out
      if ts.contains .aimCharges && u.style.moon > 0 then out := 400 :: out
    if ctx.mode == .base then
      if ts.contains .baseSpend && v.has .foretell then out := 30 :: out
      if ts.contains .consumeAP && c.active && u.ap > 0 then out := Int.ofNat (50*u.ap) :: out
    if ts.contains .stopMoon && ctx.skill && v.has .foretell then
      let some sun := ctx.tags.sunSkill | throw .missingBranch
      if sun then out := Int.ofNat (10 * v.stacks .foretell) :: out
  return out

def adjustments (book : Book) (axis : Axis) (u v : Fighter) (c : Context) :
    Except Err (List Int) := do
  let ps ← perks book u
  let c := effectiveContext (talents book u) u c
  let extra ← fateAdjust book axis u v c
  let rankDelta := u.style.meter.map (fun m => rankAdjust ps m c axis) |>.getD 0
  let mut changes := if rankDelta == 0 then extra else rankDelta :: extra
  for id in u.equipped do
    let some (some r) := book[id]? | throw (.unknownPassive id)
    for m in r.modifiers do
      if m.axis == axis then
        let some n := evaluate m u v c | throw .missingBranch
        if n != 0 then changes := n :: changes
  return changes.reverse

inductive Stacking | additive | compound deriving Repr, DecidableEq

/-- Preserve the full product until the final division. No guessed policy
when multiple percentage effects are active. -/
def scaled (base : Nat) (changes : List Int) (policy : Option Stacking) : Except Err Nat :=
  match changes with
  | [] => .ok base
  | [x] => .ok (base * (100+x).toNat / 100)
  | _ :: _ :: _ =>
    match policy with
    | none => .error .missingBranch
    | some .additive => .ok (base * (100+changes.sum).toNat / 100)
    | some .compound =>
      let factor := changes.foldl (fun n x => n * (100+x).toNat) base
      .ok (factor / 100^changes.length)

theorem ambiguity_holds (n x y xs) :
    scaled n (x :: y :: xs) none = .error .missingBranch := rfl

theorem single_independent (n x a b) : scaled n [x] a = scaled n [x] b := rfl

/-- The owner gets the native window in the same units as the input clock.
A lock denies success even at time zero. Network delay never enlarges it. -/
inductive DefenseKind | parry | dodge deriving DecidableEq, Repr

def defenseWindow (book : Book) (u : Fighter) (kind : DefenseKind) (base : Nat)
    (policy : Option Stacking := none) : Except Err Nat := do
  let ctx : Context := {mode := .other}
  let (lock,axis) := match kind with
    | .parry => (Axis.lockParry,Axis.parryWindow)
    | .dodge => (.lockDodge,.dodgeWindow)
  if !(← adjustments book lock u u ctx).isEmpty then return 0
  scaled base (← adjustments book axis u u ctx) policy

def inWindow (span elapsed : Nat) : Bool := elapsed < span

theorem closed_defense (elapsed) : inWindow 0 elapsed = false := by simp [inWindow]
theorem no_late_success {span elapsed} (h : span ≤ elapsed) :
    inWindow span elapsed = false := by simp [inWindow,Nat.not_lt.mpr h]

/-- Preserve weakness when bypassing affinities. The game still supplies
the numeric damage formula and non-equipment affinity sources. -/
inductive Affinity | neutral | weak | resistant | blocked | absorbed deriving Repr, DecidableEq

def converted (book : Book) (u v : Fighter) (mode : Mode) (input : Element) :
    Except Err Element := do
  let ctx : Context := {mode,tags.element := some input}
  let mut choices := if input != .physical && hasSkillRule book u .physical then [Element.physical] else []
  for (axis,element) in [(Axis.convertDark,Element.dark),(.convertVoid,.void),(.convertPhysical,.physical)] do
    if !(← adjustments book axis u v ctx).isEmpty && !choices.contains element then choices := element :: choices
  match choices with
  | [] => return input
  | [out] => return out
  | _ => throw .missingBranch

def affinity (book : Book) (u v : Fighter) (ctx : Context) (native : Affinity) :
    Except Err Affinity := do
  let bypass := !(← adjustments book .bypass u v ctx).isEmpty
  let resist := !(← adjustments book .resist v u ctx).isEmpty
  if resist && native != .neutral && native != .resistant then throw .missingBranch
  let base := if resist then Affinity.resistant else native
  return if bypass && base != .weak then .neutral else base

structure AttackTraits where
  extraHits : Nat
  canBreak : Bool
  ignoresShields : Bool
  deriving Repr, DecidableEq

def attackTraits (book : Book) (u v : Fighter) (mode : Mode) : Except Err AttackTraits := do
  let ctx : Context := {mode}
  let extra ← adjustments book .extraHits u v ctx
  let breaks ← adjustments book .baseBreak u v ctx
  let ignores ← adjustments book .pierceAim u v ctx
  return ⟨extra.sum.toNat,!breaks.isEmpty,pierces book u || !ignores.isEmpty⟩

def discounted (cost : Nat) (deltas : List Int) : Nat := cost - deltas.sum.toNat

theorem discount_bounded (cost deltas) : discounted cost deltas ≤ cost :=
  Nat.sub_le _ _

theorem discount_conserves (cost ds) :
    discounted cost ds + min cost ds.sum.toNat = cost := by
  unfold discounted
  omega

def immune (book : Book) (u : Fighter) (tag : Status) : Bool :=
  u.equipped.any fun id => (book[id]?.join).any fun r =>
    r.modifiers.any fun m => m.axis == .immunity && m.status == some tag

def inflict (book : Book) (u : Fighter) (status : Condition) (stack : Bool) : Fighter :=
  if immune book u status.tag then u else u.applyStatus status stack

theorem immune_unchanged {book u status stack} (h : immune book u status.tag = true) :
    inflict book u status stack = u := by simp [inflict,h]

structure BaseValues where
  damage : Nat
  breakPower : Nat
  criticalChance : Nat
  shieldsRemoved : Nat := 1
  deriving Repr, DecidableEq

/-- Evaluate a candidate hit. Critical chance is a percentage. The caller
supplies any actual critical result and never rolls a new outcome here. -/
def projectValues (book : Book) (u v : Fighter) (ctx : Context) (raw : BaseValues)
    (policy : Option Stacking := none) : Except Err BaseValues := do
  if !u.valid || !v.valid || !u.alive || !v.alive || u.team == v.team then throw .invalidTarget
  -- Stateful raw callbacks must run in the hit interpreter. A stateless
  -- estimate would silently omit their debits, gates and random results.
  if !(hitRules book u).isEmpty || !(hitRules book v).isEmpty ||
     !(lifeRules book u).isEmpty || !(lifeRules book v).isEmpty ||
     !(interceptors book u).isEmpty || !(interceptors book v).isEmpty then throw .missingBranch
  let out ← adjustments book .dealt u v ctx
  let incoming ← adjustments book .taken v u ctx
  let gauge ← adjustments book .breakPower u v ctx
  if raw.criticalChance > 100 then throw .unverified
  let chance ← adjustments book .criticalChance u v ctx
  let extra ← adjustments book .extraShieldsBroken u v ctx
  let stance := [u.style.stance.outgoing,v.style.stance.incoming].filterMap fun n =>
    if n == 100 then none else some (Int.ofNat n - 100)
  let damage ← scaled raw.damage (out ++ incoming ++ stance) policy
  let breakPower ← scaled raw.breakPower gauge policy
  return ⟨damage,breakPower,min 100 (raw.criticalChance + chance.sum.toNat),
    raw.shieldsRemoved + extra.sum.toNat⟩

theorem compound_pair_symmetric (base : Nat) (a b : Int) :
    scaled base [a,b] (some .compound) = scaled base [b,a] (some .compound) := by
  simp [scaled,List.foldl,Nat.mul_assoc,Nat.mul_comm,Nat.mul_left_comm]

theorem zero_cost (ds) : discounted 0 ds = 0 := by simp [discounted]

theorem third_skill_hit (u v : Fighter) (n : Nat) (m : Modifier)
    (gate : m.gate = .thirdHit) :
    active m u v {mode := .skill,ordinal := some (3*(n+1))} = some true := by
  simp [active,gate,Context.skill,ordinal,Option.filter]

theorem damage_unchanged (n) (p) : scaled n [] p = .ok n := rfl

end Coop.Combat
