import Coop.Combat.Chance
import Coop.Combat.Recovery

/-! Deterministic replay of a supplied callback order. One event expands
before its siblings. The order, final hits and chosen targets are inputs.
No prefix of an incomplete reaction chain is returned as a settled state. -/
namespace Coop.Combat
def claim (u : Fighter) (id : Nat) : Limit → Option Fighter
  | .always => some u
  | .battle => if id ∈ u.spent then none else some {u with spent := id :: u.spent}
  | .turn => if id ∈ u.thisTurn then none else some {u with thisTurn := id :: u.thisTurn}

theorem once_battle {u v id} (used : claim u id .battle = some v) :
    claim v id .battle = none ∧ claim v.turnEnd id .battle = none := by
  simp [claim] at used
  obtain ⟨_,rfl⟩ := used
  simp [claim,Fighter.turnEnd]

theorem once_turn {u v id} (used : claim u id .turn = some v) :
    claim v id .turn = none ∧ (claim v.turnEnd id .turn).isSome = true := by
  simp [claim] at used
  obtain ⟨_,rfl⟩ := used
  simp [claim,Fighter.turnEnd]

structure Strike where
  source : Actor
  target : Actor
  hit : Hit
  deriving Repr, DecidableEq

inductive Reward
  | plain | harvest | absorb | delay | burn | pool
  deriving Repr, DecidableEq

structure SkillStart where
  maskComponentSizes : Option (List Nat) := none
  kindAndCost : Option (Nat × Nat) := none
  deriving Repr, DecidableEq

inductive Event
  | preVisit (actor passive : Nat) (facts : SkillStart)
  | resumeGradient (serial actor elapsedMs : Nat)
  | selfFire (actor percent turns : Nat)
  | spreadFire (src target stacks : Nat)
  | skillBatch (actor : Actor) (made : List Stain)
  | passiveConsume (actor : Actor) (stains : List Stain)
  | resumeStatus (serial actor elapsedMs : Nat)
  | limitHP (actor cap : Nat) (replaceBase : Bool)
  | recover (src dst hundredths : Nat)
  | thaw (actor : Actor)
  | buffVisit (serial actor passive : Nat)
  | buffChange (serial actor passive : Nat) (step : BuffOrder.Change)
  | buffFinish (serial : Nat)
  | hpChanged (actor previous current : Nat)
  | endDeath (actor : Actor)
  | completeRevive (serial : Nat) (target : Actor)
  | resumeMark (serial : Nat) (applied : Bool)
  | unwind (actor id : Nat)
  | wheelStep (actor : Actor) (steps : Int)
  | bloodCost (actor : Actor)
  | livingFoe (actor target : Actor)
  | stanceResult (actor : Actor) (requested : Stance) (toggle : Bool)
      (observed : Stance) (refresh : Option Bool)
  | removeShields (src target count : Nat)
  | spendBurn (target count : Nat)
  | bindField (src holder : Actor) (kind : Spell) (enhanced : Bool)
  | pulse (id serial : Nat) (moment : Moment) (hits : List Strike)
  | tideHeal (source : Actor)
  | phase (actor : Actor) (enter : Option Nat) (limit : Nat)
  | draw (actor : Actor) (card : Card)
  | distribute (src : Actor) (order : List Actor)
  | finishCycle (actor : Actor) (sunSkill : Option Bool) (sun moon : Nat)
  | fourth (actor target : Actor) (frame : Nat)
  | debitSun (actor : Actor)
  | collect (src target : Actor) (quantity : Option Nat) (reward : Reward)
  | delay (actor : Actor) (amount : Nat)
  | rawPhase (s : Strike) (todo : List (DamageSide × HitRule)) (snapshot : Option Nat)
  | rawAction (wearer other : Actor) (rule : HitRule) (change : RawChange)
  | stealShields (source target : Actor) (initial : Nat)
  | drainShields (target : Actor)
  | hit (s : Strike)
  | testAureole (actor : Actor) (eligible : Bool)
  | transfer (donor receiver : Actor) (effect : Condition)
  | checkBurn (source target : Actor)
  | finishFire (source : Actor)
  | gain (actor target : Actor) (g : Gain) (crit : Option Bool)
  | status (src target : Actor) (condition : Condition) (stack : Bool)
  | signal (owner target : Actor) (sig : Signal)
  | callback (owner target : Actor) (sig : Signal) (id : Nat)
  | effect (owner target : Actor) (op : Op) (amount : Nat)
  | spendLast (actor : Actor) (stain : Stain)
  | finishThermal (actor : Actor)
  | thunderTarget (src target : Actor) (previous : Option Actor)
  | generateStain (actor : Actor) (stain : Stain)
  | consume (actor : Actor) (stains : List Stain)
  | spendCharge (actor : Actor) (sun : Bool)
  | finishSkill (actor : Actor)
  | endTurn (actor : Actor)
  deriving Repr, DecidableEq

/-- RegisterPendingResurrect adds the actor uniquely. Resurrect writes
NextResurrectParameters before that test. A subsequent request for the
same actor updates the amount without moving its place in the queue. -/
structure Revival where
  serial : Nat
  actor : Actor
  amount : Nat
  deriving Repr, DecidableEq

def registerRevival (queue : List Revival) (request : Revival) : List Revival :=
  if queue.any (·.actor == request.actor) then
    queue.map fun r => if r.actor == request.actor then {r with amount := request.amount} else r
  else queue ++ [request]

theorem revival_order_preserved (queue : List Revival) (r : Revival)
    (pending : queue.any (·.actor == r.actor) = true) :
    (registerRevival queue r).map Revival.actor = queue.map Revival.actor := by
  simp only [registerRevival,pending,if_true,List.map_map]
  apply List.map_congr_left
  intro item _
  simp only [Function.comp_apply]
  split <;> rfl

/-- The routed damage boundary before any public listener or death child.
An ending HP sample cannot distinguish a blocked hit from a later heal. -/
structure ImpactRecord where
  source : Actor
  target : Actor
  amount : Nat
  hpBefore : Nat
  shieldsBefore : Nat
  hpAfter : Nat
  shieldsAfter : Nat
  result : Impact
  deriving DecidableEq, Repr

structure Arena where
  pendingGradient : List (Nat × Actor) := []
  nextGradient : Nat := 0
  /-- Owner, listener, native RandomBool, resulting stain (if generated). -/
  stainRolls : List (Actor × Nat × Bool × Option Stain) := []
  darkSlots : List (Actor × Nat × Nat) := []
  spreadReports : List (Actor × Actor × Option Actor × Bool) := []
  delayed : List DelayedStatus := []
  nextStatus : Nat := 0
  /-- The One uses a switch expression for both stat selection and SetHP.
  Accept a one-HP activation only when the host confirms both values. -/
  oneChecks : List (Actor × Nat × Nat) := []
  healReports : List Recovery.Report := []
  dodgeChecks : List (Actor × Nat × Nat) := []
  buffReports : List BuffOrder.Report := []
  addStack : List BuffOrder.Pending := []
  nextBuff : Nat := 0
  roster : Array Fighter
  fields : List FieldEffect := []
  turnChecks : List (Actor × Nat × Bool) := []
  reports : List DrawReport := []
  nextDraw : Nat := 0
  pendingMarks : List (Nat × Actor × Actor) := []
  /-- Only live while a child of the same buff action is expanding. -/
  buffChain : List (Actor × Nat) := []
  nextField : Nat := 0
  /-- Host observations in callback order. Flush indices are zero-based. -/
  flushes : List (Actor × Stain × Nat) := []
  draws : List (Actor × Stain) := []
  stainTargets : List (Actor × Op × Actor) := []
  /-- One entry per Death Bomb victim in actual order, after all modifiers. -/
  blasts : List Strike := []
  /-- Host damage per stance transition, in callback order. -/
  switchHits : List (Actor × Op × List Strike) := []
  /-- Host credits for protected consumption, and random charge selections. -/
  credits : List (Actor × Actor × Nat) := []
  chargeDraws : List (Actor × Bool) := []
  harvestPool : Nat := 0
  /-- Additional revivals only known to the host. -/
  pendingRevives : Nat := 0
  processingKill : Option Actor := none
  revivals : List Revival := []
  nextRevival : Nat := 0
  /-- CheckCanResurrect verdict if Second Chance competes with an earlier request. -/
  competing : List (Actor × Bool) := []
  /-- Ordered host reports, with insertion index in the equipped callback list. -/
  almightyChecks : List (Actor × Bool) := []
  aureoleChecks : List (Actor × Nat × Bool) := []
  burningContact : Option Actor := none
  gauge : Option Gauge := none
  stacking : Option Stacking := none
  /-- Newest first, like the event trace. -/
  impacts : List ImpactRecord := []
  trace : List Event := []
  deriving Repr

def Arena.get (a : Arena) (i : Actor) : Except Err Fighter :=
  match a.roster[i]? with
  | some u => .ok u
  | none => .error .invalidActor

def Arena.put (a : Arena) (i : Actor) (v : Fighter) : Arena :=
  {a with roster := a.roster.setIfInBounds i v}

def Arena.members (a : Arena) (team : Team) (life : Life := .ready) : List Actor :=
  (List.range a.roster.size).filter fun i =>
    a.roster[i]?.any fun v => v.team == team && v.life == life

def Arena.valid (a : Arena) : Bool :=
  (a.pendingGradient.map Prod.fst).Nodup && (a.pendingGradient.map Prod.snd).Nodup &&
  a.pendingGradient.all (fun (n,i) => n < a.nextGradient && i < a.roster.size) &&
  (a.delayed.map DelayedStatus.serial).Nodup && a.delayed.all (fun d =>
    d.serial < a.nextStatus && a.roster[d.actor]?.any (·.equipped.contains d.passive)) &&
  a.processingKill.isNone && (a.revivals.map Revival.actor).Nodup &&
  (a.revivals.map Revival.serial).Nodup && a.revivals.all (fun r =>
    r.serial < a.nextRevival && 0 < r.amount && a.roster[r.actor]?.any (·.life == .dead)) &&
  a.addStack.isEmpty && a.buffChain.isEmpty && (a.pendingMarks.map Prod.fst).Nodup &&
  a.pendingMarks.all (fun (n,i,j) => n < a.nextDraw && i < a.roster.size && j < a.roster.size) &&
  a.roster.all Fighter.valid && (a.fields.map FieldEffect.id).Nodup &&
  (a.fields.map (fun f => (f.holder,f.kind))).Nodup &&
  a.fields.all (fun f => f.id < a.nextField && f.remaining != some 0 &&
    (f.kind == .storm || f.pending == 0) &&
    (match f.kind.duration f.enhanced, f.remaining with
     | some cap,some left => decide (left ≤ cap)
     | none,none => true
     | _,_ => false) &&
    (a.roster[f.source]?.any fun src => a.roster[f.holder]?.any fun holder =>
      if f.kind == .storm then src.team != holder.team else f.source == f.holder)) && a.gauge.all (fun g => g.points ≤ g.cap)

def Team.other : Team → Team | .expedition => .enemy | .enemy => .expedition

def recipients (a : Arena) (t : Team) (owner target : Actor) : Scope → List Actor
  | .owner => [owner]
  | .others => (a.members t).erase owner
  | .team => a.members t
  | .enemies => a.members t.other
  | .target => [target]

def deathEvents (i : Actor) (killer : Option Actor) : List Event :=
  [.signal i i .death] ++ match killer with
    | some k => if i == k then [] else [.signal k i .kill]
    | none => []

abbrev Expansion := Except Err (Arena × List Event)

/-- One notification of a given kind per mutation. An in-band loss and a
rank demotion are distinct. Direct changes use the supplied band starts. -/
def rankEvents (i : Actor) (before after : Meter) : List Event :=
  let signal := fun sig => Event.signal i i sig
  let lost := if after.points < before.points then [signal .perfectionLoss] else []
  if after.rank.code > before.rank.code then
    [signal .rankUp] ++ (if after.rank == .s then [signal .rankS] else [])
  else if after.rank.code < before.rank.code then signal .rankDown :: lost
  else lost

theorem no_rank_change (i m) : rankEvents i m m = [] := by simp [rankEvents]

def Arena.setMeter (a : Arena) (i : Actor) (u : Fighter) (m : Meter) : Expansion := do
  let some old := u.style.meter | throw .missingBranch
  if !m.valid || old.bands != m.bands then throw .unverified
  return (a.put i {u with style.meter := some m},rankEvents i old m)

def applyGain (book : Book) (a : Arena) (i target : Actor) (g : Gain) (crit : Option Bool) :
    Expansion := do
  let u ← a.get i
  let v ← a.get target
  let some m := u.style.meter | throw .missingBranch
  if !u.alive then throw .invalidLife
  let n ← gainPoints (← perks book u) g u v crit
  a.setMeter i u (m.gain n)

def sampleProtection (before after : Bool) (lossFirst : Option Bool) : Except Err Bool :=
  if before == after then .ok before else
    match lossFirst with
    | none => .error .missingBranch
    | some true => .ok after
    | some false => .ok before

theorem uncertain_lethal (before after : Bool) (changed : before ≠ after) :
    sampleProtection before after none = .error .missingBranch := by
  simp [sampleProtection,changed]

theorem stable_lethal (value : Bool) (order : Option Bool) :
    sampleProtection value value order = .ok value := by simp [sampleProtection]

/-- Rank protection is separate from one-shot Survivor. Only decide a
lethal crossing with evidence for the native protection check. -/
def rankedDamage (ps : List Perk) (attacker u : Fighter) (h : Hit) (i : Actor) :
    Except Err (Fighter × Impact × List Event) := do
  let (v,impact) := damage u h
  if impact == .ignored || impact == .absorbed then
    if h.loss.getD 0 != 0 then throw .stale
    return (v,impact,[])
  let some m := u.style.meter | do
    if h.loss.isSome || h.lossBeforeGuard.isSome then throw .stale
    return (v,impact,[])
  let some loss := h.loss | throw .missingBranch
  let next := m.damageLoss ps loss (attacker.has .powerless)
  let events := rankEvents i m next
  let before := m.rank.saves ps
  let after := next.rank.saves ps
  if h.amount ≥ u.hp && (before || after) then
    if ← sampleProtection before after h.lossBeforeGuard then
      if u.survivor || u.activeSkill then throw .missingBranch
      return ({u with hp := 1,style.meter := some next},.survived,events)
  return ({v with style.meter := some next},impact,events)

def Arena.dispel (a : Arena) (id : Nat) : Arena :=
  {a with fields := a.fields.filter (·.id != id)}

/-- Callbacks fire in the native order supplied by the host. A storm reaction
is a separate delayed damage callback, never a turn-end tick. -/
def pulse (a : Arena) (id serial : Nat) (moment : Moment) (hits : List Strike) : Expansion := do
  let some f := a.fields.find? (·.id == id) | throw .stale
  if !f.accepts moment serial then throw .wrongPhase
  let owner ← a.get f.source
  let holder ← a.get f.holder
  if !owner.alive || !holder.alive then throw .invalidLife
  let victims := hits.map Strike.target
  if hits.any (fun h => h.source != f.source || h.hit.connected.isNone || !h.hit.consistent) then
    throw .missingBranch
  if f.kind == .storm then
    let count := if moment == .finish && f.enhanced then 2 else 1
    if victims != List.replicate count f.holder then throw .invalidTarget
    if hits.any (·.hit.stormProc != some false) then throw .stale
  else
    let foes := a.members owner.team.other
    if victims.isEmpty || !victims.Nodup || victims.length != foes.length ||
        !victims.all (foes.contains ·) then throw .invalidTarget
  let a := a.dispel id
  let a := match f.advance moment with
    | none => a
    | some next => {a with fields := next :: a.fields}
  let heal := if f.kind == .typhoon then [Event.tideHeal f.source] else []
  return (a,hits.map Event.hit ++ heal)

def bindSpell (a : Arena) (src holder : Actor) (kind : Spell) (boost : Bool) : Expansion := do
  let u ← a.get src
  let v ← a.get holder
  if !u.alive || !v.alive then throw .invalidLife
  if (if kind == .storm then u.team == v.team else src != holder) then throw .invalidTarget
  if a.fields.any (fun f => f.holder == holder && f.kind == kind) then throw .missingBranch
  let field : FieldEffect := ⟨a.nextField,src,holder,kind,boost,kind.duration boost,0,0⟩
  return ({a with nextField := a.nextField+1,fields := field :: a.fields},[])

/-- Optional pre-rounding Break projection. Host-reported final hits already
include this modifier. -/
def quakeBreakPercent (a : Arena) (target : Actor) : Except Err Nat := do
  let v ← a.get target
  let quake := a.fields.any fun f => f.kind == .quake &&
    a.roster[f.source]?.any (fun u => u.alive && u.team != v.team)
  return if quake then 150 else 100

def impactHit (book : Book) (a : Arena) (s : Strike) : Expansion := do
  if !s.hit.consistent then throw .stale
  let attacker ← a.get s.source
  let u ← a.get s.target
  let mut gain := []
  if attacker.alive && attacker.style.meter.isSome && u.alive && attacker.team != u.team then
    let some connected := s.hit.connected | throw .missingBranch
    if connected then
      let some g := s.hit.gain | throw .missingBranch
      if ![GainKind.base,.aim,.counter,.skill].contains g.kind ||
          (attacker.activeSkill && g.kind != .skill) then throw .stale
      gain := [.gain s.source s.target g s.hit.criticalHit]
    else if s.hit.gain.isSome then throw .stale
  else if s.hit.gain.isSome then throw .stale
  let (v,outcome,changes) ← rankedDamage (← perks book u) attacker u s.hit s.target
  let v := if v.hp < u.hp then {v with windup := none} else v
  let record : ImpactRecord := ⟨s.source,s.target,s.hit.amount,u.hp,u.shields,v.hp,v.shields,outcome⟩
  let mut next := {a.put s.target v with impacts := record :: a.impacts}
  let mut interruption := []
  if outcome != .ignored then
    if let some storm := a.fields.find? (fun f => f.kind == .storm && f.holder == s.target) then
      let some proc := s.hit.stormProc | throw .missingBranch
      if proc then
        let fields := a.fields.map fun f =>
          if f.id == storm.id then {f with pending := f.pending+1} else f
        next := {next with fields}
    if let some rage := a.fields.find? (fun f => f.kind == .rage && f.holder == s.target) then
      let some reason := s.hit.reason | throw .missingBranch
      if reason == 1 then
        next := next.dispel rage.id
        interruption := [Event.status s.source s.target ⟨.stunned,1,some 1⟩ false]
  let changes := changes ++ interruption
  let send := fun sig => Event.signal s.target s.source sig
  match outcome with
  | .lethal => return (next,gain ++ changes ++ deathEvents s.target (some s.source))
  | .deferred => return (next.put s.target {v with killer := some s.source},gain ++ changes)
  | .survived | .hurt =>
    let marks := if u.has .mark then [Event.signal s.source s.target .hitMarked] else []
    let stuns := if u.has .stunned then [Event.signal s.source s.target .hitStunned] else []
    let onHit := fun (tag : Status) sig =>
      if u.has tag then [Event.signal s.source s.target sig] else []
    let skill := if attacker.activeSkill then onHit .stunned .hitSkillStunned else []
    let children := [send .damaged] ++ marks ++
      stuns ++ skill ++ onHit .burning .hitBurning ++ onHit .frozen .hitFrozen
    return (next,gain ++ changes ++ children)
  | .absorbed => return (next,gain ++ changes ++ [send .shieldLost,.signal s.source s.target .brokeShield])
  | .ignored => return (next,gain)

/-- Re-evaluate the protector at each hit, after earlier death callbacks.
The original target remains the owner of the defense prompt. -/
def routeStrike (a : Arena) (s : Strike) : Except Err Strike := do
  let attacker ← a.get s.source
  let intended ← a.get s.target
  let candidates := if attacker.team == .enemy && intended.team == .expedition && intended.alive then
    ((a.members intended.team).erase s.target).filter fun i => a.roster[i]?.any (·.egide > 0)
    else []
  if candidates.length > 1 then throw .missingBranch
  let some actual := recipient s.target candidates.head? s.hit.recipient | throw .missingBranch
  return {s with target := actual}

/-- Evaluate low-health listeners against the *same* pre/post pair, before
queued healing can move the wearer back over a boundary. -/
def thresholds (before after maximum : Nat) : List Signal :=
  if before == after then [] else
  (if 0 < after && 2*after < maximum then [.lowLiving,.belowHalf] else []) ++
  (if 10*after ≤ 3*maximum then [.atMostThirty] else []) ++
  (if 10*before ≥ 3*maximum && 10*after < 3*maximum then [.belowThirty] else [])

def hpChange (i before after : Nat) : List Event :=
  if before == after then [] else [.hpChanged i before after]

theorem lethal_no_sos (before maximum) :
    Signal.belowHalf ∉ thresholds before 0 maximum := by
  unfold thresholds
  split <;> simp

theorem no_shortcut_at_boundary (before after maximum) (eq : 10*after = 3*maximum) :
    Signal.belowThirty ∉ thresholds before after maximum := by
  unfold thresholds
  split
  · simp
  · simp [eq]

private def applyHit (book : Book) (a : Arena) (s : Strike) : Expansion := do
  let actor ← a.get s.source
  let target ← a.get s.target
  let hostile := actor.team != target.team
  if !s.hit.consistent then throw .stale
  if target.alive && target.style.stance == .defensive && hasTechnique book target .burnHeal then
    let some reason := s.hit.reason | throw .missingBranch
    if reason == 2 then
      let some healed := s.hit.burnRecovery | throw .missingBranch
      if s.hit.amount != 0 || s.hit.connected != some true || s.hit.removedMark == some true then throw .stale
      if healed > 0 && !(← adjustments book .blockHeal target actor {mode := .other}).isEmpty then throw .stale
      let v := target.heal healed
      return (a.put s.target v,hpChange s.target target.hp v.hp)
  if s.hit.burnRecovery.isSome then throw .stale
  let contact := s.hit.connected == some true && hostile && target.alive && actor.alive
  let keep := preservesMark book actor
  if s.hit.removedMark == some true && (!contact || !target.has .mark || keep) then throw .stale
  if contact && target.has .mark && !target.has .doubleMark && !keep && (actor.style.sinceTurn.isSome || actor.style.wheel.isSome) &&
      s.hit.removedMark.isNone then throw .missingBranch
  let burnDraw := hostile && actor.has .powerful && actor.equipped.any (fun id =>
    (book[id]?.join).any (·.draw == some .whilePowerful))
  if burnDraw && s.hit.connected.isNone then throw .missingBranch
  let strikeSignal := if burnDraw && contact then [Event.signal s.source s.target .strike] else []
  let appliesBurn := hostile && actor.style.stance == .virtuose && hasTechnique book actor .burn
  if appliesBurn && s.hit.connected.isNone then throw .missingBranch
  let strike := if hostile && pierces book actor then {s with hit.shieldable := false} else s
  let (after,events) ← impactHit book a strike
  let v ← after.get s.target
  let v ← BuffOrder.takeMark v s.hit keep
  let v := if v.hp < target.hp then
    {v with battle := v.battle.injured s.hit.reason, style.sinceTurn := v.style.sinceTurn.map fun t => {t with hits := t.hits+1}} else v
  let burn := if appliesBurn && contact then [Event.effect s.source s.target .burn 1] else []
  if v.hp < target.hp && s.hit.reason.isNone && target.equipped.any (fun id =>
      (book[id]?.join).any (fun r => r.modifiers.any (·.units == .dodges))) then throw .missingBranch
  let changed := hpChange s.target target.hp v.hp
  let resets := target.alive && target.equipped.any (fun id => (book[id]?.join).any (·.op == .parrySpin))
  if resets && s.hit.connected != some false && s.hit.reason.isNone then throw .missingBranch
  let reset := if resets && s.hit.connected != some false && s.hit.reason == some 1 then
      [Event.signal s.target s.source .resetWheel] else []
  return (after.put s.target v,changed ++ events ++ reset ++ burn ++ strikeSignal)

/-- Add stateful callbacks only on an explicitly observed raw damage path.
An incoming listener can observe AP and shield changes made by the attacker. -/
def hitProgram (book : Book) (u v : Fighter) : List (DamageSide × HitRule) :=
  let phase := fun side actor => ((hitRules book actor).filter (HitRule.listens side)).map (side,·)
  phase .dealt u ++ phase .received v

/-- Only callbacks actually observed on the public broadcast participate.
The synthetic last slot denotes Frozen itself, independent of its source. -/
def publicDamage (book : Book) (a : Arena) (s : Strike) (snapshot : Option Nat) :
    Except Err (List Event) := do
  let u ← a.get s.source
  let v ← a.get s.target
  let mut actions : List (Recovery.Listener × Event) := []
  let mut weapon := false
  for id in u.equipped do
    let some r := book[id]?.join | throw .unverified
    if r.hitRule == some .steal then
      if let some n := snapshot then
        actions := actions ++ [((s.source,id),.stealShields s.source s.target n)]
    if let some (rate,threshold) := r.reaction.bind LifeRule.drain then
      if s.hit.shieldBroadcast == some false then continue
      let some reason := s.hit.reason | throw .missingBranch
      if reason != 4 then continue
      let some input := s.hit.inputDamage | throw .missingBranch
      if input ≤ threshold then continue
      let amount := u.maxHP * rate
      actions := actions ++ [((s.source,id),.recover s.source s.source amount)]
      weapon := true
  for id in v.equipped do
    if (book[id]?.join).bind Rule.hitRule == some .shieldAffinity then
      actions := actions ++ [((s.target,id),.drainShields s.target)]
  if v.has .frozen then actions := actions ++ [((s.target,book.size),.thaw s.target)]
  if actions.isEmpty then
    if s.hit.publicOrder.any (!·.isEmpty) then throw .stale
    return []
  let some fired := s.hit.shieldBroadcast | throw .missingBranch
  if !fired then
    if s.hit.publicOrder.any (!·.isEmpty) then throw .stale
    return []
  let expected := actions.map Prod.fst
  if let some order := s.hit.publicOrder then
    if !Recovery.exact expected order || s.hit.shieldListeners.isSome then throw .stale
    return ← order.mapM fun k => do
      let some e := actions.lookup k | throw .stale
      return e
  let events := actions.map Prod.snd
  if events.length < 2 then return events
  if weapon || v.has .frozen then throw .missingBranch
  let some first := s.hit.shieldListeners | throw .missingBranch
  return if first then events else events.reverse

def dispatchHit (book : Book) (a : Arena) (original : Strike) : Expansion := do
  let s ← routeStrike a original
  let u ← a.get s.source
  let v ← a.get s.target
  if !s.hit.consistent then throw .stale
  let rules := hitProgram book u v
  let post := (hitRules book v).contains .shieldAffinity
  if rules.isEmpty && !post then
    if v.has .frozen || (lifeRules book u).any (·.2.drain.isSome) then
      return (a,[.rawPhase s [] none])
    return ← applyHit book a s
  let some raw := s.hit.enteredRaw | throw .missingBranch
  if !raw then
    if s.hit.connected != some false then throw .missingBranch
    return ← applyHit book a s
  if !u.alive || !v.alive || u.team == v.team then throw .unverified
  -- A raw callback can precede a later miss. Do not infer raw entry from
  -- final damage, a shield count, or a defense result.
  return (a,[.rawPhase s rules none])

def rawPhase (book : Book) (a : Arena) (s : Strike) (todo : List (DamageSide × HitRule))
    (snapshot : Option Nat) : Expansion := do
  let (side,rule) :: rest := todo | do
    let (b,events) ← applyHit book a s
    let listeners ← publicDamage book a s snapshot
    -- SetHP and shield changes precede the public damage notification.
    let first := events.takeWhile fun e => match e with
      | .hpChanged .. | .signal _ _ .shieldLost | .signal _ _ .brokeShield => true
      | _ => false
    return (b,first ++ listeners ++ events.drop first.length)
  let (i,j) := if side == .dealt then (s.source,s.target) else (s.target,s.source)
  let u ← a.get i
  let v ← a.get j
  let (state,changes) ← rawChanges rule side u v s.hit
  let capture := if rule == .steal then some v.shields else snapshot
  let next := Event.rawPhase s rest capture
  return (a.put i {u with raw := state},changes.map (Event.rawAction i j rule) ++ [next])

/-- Native queue insertion after ConsumeStainAtIndex and CreateStainByType
is reported for each changed slot. The loop reads the queue again at every index. -/
def replaceStains (a : Arena) (i : Actor) : Expansion := do
  let u ← a.get i
  let mut stains := u.style.stains
  let mut slots := a.darkSlots
  for index in [:stains.length] do
    let some s := stains[index]? | throw .stale
    if s == .dark then continue
    let (actor,removed,inserted) :: rest := slots | throw .missingBranch
    if actor != i || removed != index || inserted ≥ stains.length then throw .stale
    let left := stains.eraseIdx index
    stains := left.take inserted ++ [.dark] ++ left.drop inserted
    slots := rest
  return (({a with darkSlots := slots}).put i {u with style.stains := stains},[])

/-- The random victim excludes the initially attacked enemy. Only the
outer ActivateBuff success pin closes the gate until the next turn. -/
def propagateBurn (a : Arena) (i target count : Nat) : Expansion := do
  let u ← a.get i
  let v ← a.get target
  let (actor,fromTarget,recipient,success) :: rest := a.spreadReports | throw .missingBranch
  if actor != i || fromTarget != target || count != min 100 (v.stacks .burning) then throw .stale
  let b := {a with spreadReports := rest}
  let choices := (a.members v.team).erase target
  if choices.isEmpty then
    if recipient.isSome || success then throw .stale
    return (b,[])
  let some other := recipient | throw .missingBranch
  if !choices.contains other then throw .invalidTarget
  if !success then return (b,[])
  return (b.put i {u with raw.skills.canSpread := false},[.spreadFire i other count])

def applyRaw (a : Arena) (i j : Actor) (change : RawChange) : Expansion := do
  let u ← a.get i
  match change with
  | .spread count => propagateBurn a i j count
  | .convertStains => replaceStains a i
  | .clearStains => return (a.put i {u with style.stains := []},[])
  | .putFate => return (a,[.effect i j .foretell 1])
  | .spendFate count => return (a,[.collect i j (some count) .plain])
  | .sun => return (a,[.effect i i .sun 1])
  | .moon => return (a,[.effect i i .moon 1])
  | .spendAP n =>
    let some v := u.pay n | throw .invalidCost
    return (a.put i v,[])
  | .gauge n => return (a,[.effect i i .grantGradient n])
  | .gainAP n => return (a,[.effect i i .ap n])
  | .strip own n => return (a,[.removeShields i (if own then i else j) n])
  | .spendBurn n => return (a,[.spendBurn j n])
  | .burn duration => return (a,if duration == 0 then [] else [.effect i j .timedBurn duration])
  | .heal n => return (a,[.effect i i .heal n])
  | .play => return (a,[.effect i i .play 1])
  | .breakTarget => return (a,[.effect i j .breakTarget 1,.signal i j .breakEnemy])
  | .preserveMark | .factor .. | .bonus .. => return (a,[])

def rawListener (a : Arena) (i id : Actor) (rule : HitRule) (sig : Signal) : Expansion := do
  let u ← a.get i
  if !u.alive then return (a,[])
  if sig == .battle && rule == .initiative then
    return (a.put i {u with initiativeAdded := u.initiativeAdded+1000},[])
  if sig != .turn then return (a,[])
  if rule == .excessAP then
    let n := u.ap-4
    return (a.put i {u with ap := u.ap-n,raw.consumedAP := n},[])
  if rule == .cheater || rule == .faster then
    let (actor,passive,success) :: rest := a.turnChecks | throw .missingBranch
    if actor != i || passive != id then throw .stale
    return ({a with turnChecks := rest},if success then [.effect i i .play 1] else [])
  return (a,[])

def switchDamage (a : Arena) (i : Actor) (op : Op) : Expansion := do
  let u ← a.get i
  let foes := a.members u.team.other
  let (src,kind,strikes) :: rest := a.switchHits | throw .missingBranch
  if src != i || kind != op || strikes.any (fun h => h.source != src || h.hit.connected.isNone) then
    throw .stale
  let ids := strikes.map Strike.target
  if !ids.Nodup then throw .invalidTarget
  if op == .switchSelf then
    if ids != [i] then throw .invalidTarget
  else
    let count := if op == .switchRandom then min 1 foes.length else foes.length
    if ids.length != count || !ids.all (foes.contains ·) then throw .invalidTarget
  return ({a with switchHits := rest},strikes.map Event.hit)

/-- The cleanse set is an explicit modeling assumption. -/
def negative (s : Status) : Bool :=
  match s.family with
  | .precision | .powerful | .rush | .regen | .shell | .fury | .clea | .empowered | .initiative15 => false
  | _ => true

theorem fifth_requires_host (u : Fighter) (s) (full : u.style.stains.length = 4) :
    appendStain u.style.stains s none = none := by simp [appendStain,full]

def onStain : Stain → Option Signal
  | .ice => some .iceMade | .earth => some .earthMade
  | .fire => some .fireMade | .lightning => some .lightningMade
  | _ => none

def addStain (a : Arena) (i : Actor) (s : Stain) : Expansion := do
  let u ← a.get i
  if !u.alive then throw .invalidLife
  let mut a := a
  let mut slot := none
  if u.style.stains.length == 4 then
    let (who,incoming,index) :: rest := a.flushes | throw .missingBranch
    if who != i || incoming != s then throw .stale
    slot := some index
    a := {a with flushes := rest}
  let some xs := appendStain u.style.stains s slot | throw .stale
  let events := (onStain s).toList.map (Event.signal i i ·)
  return (a.put i {u with style.stains := xs},events)

def drawStains (a : Arena) (i n : Nat) (emptyOnly : Bool) : Expansion := do
  let u ← a.get i
  if emptyOnly && !u.style.stains.isEmpty then return (a,[])
  let (chosen,rest) := a.draws.splitAt n
  if chosen.length != n then throw .missingBranch
  if chosen.any (fun (who,s) => who != i || !elements.contains s) then throw .stale
  return ({a with draws := rest},chosen.map fun (_,s) => Event.generateStain i s)

def randomRecipient (a : Arena) (i : Actor) (op : Op) (amount : Nat) : Expansion := do
  let (src,kind,target) :: rest := a.stainTargets | throw .missingBranch
  if src != i || kind != op then throw .stale
  let u ← a.get i
  let v ← a.get target
  if !v.alive || ((u.team == v.team) != (op == .rushDraw)) then throw .invalidTarget
  let effect := if op == .rushDraw then Op.rush else if op == .slowDraw then .slow else .burn
  return ({a with stainTargets := rest},[.effect i target effect amount])

def consume : List Stain → List Stain → Option (List Stain)
  | haveStains, [] => some haveStains
  | haveStains, x :: rest =>
    if x ∈ haveStains then consume (haveStains.erase x) rest else none

theorem consume_exact {xs ys zs} (ok : consume xs ys = some zs) :
    zs.length + ys.length = xs.length := by
  induction ys generalizing xs with
  | nil =>
    simp [consume] at ok
    simp [ok]
  | cons y rest ih =>
    rw [consume] at ok
    split at ok
    · rename_i mem
      have h := ih ok
      have pos := List.length_pos_of_mem mem
      rw [List.length_erase_of_mem mem] at h
      simp only [List.length_cons]
      omega
    · contradiction

/-- Foretell rewards use the observed callback count. A capped application
cannot trigger payment on stacks that were never added. -/
def putForetell (book : Book) (a : Arena) (src i : Actor) (amount : Nat) (skill : Bool) :
    Expansion := do
  let u ← a.get src
  let v ← a.get i
  if src == i || u.team == v.team then throw .invalidTarget
  if !v.alive || amount == 0 then return (a,[])
  let some c := u.style.cycle | throw .missingBranch
  let ts := talents book u
  let old := v.stacks .foretell
  if old > c.limit then throw .stale
  let n := stackCredit c.limit old (if c.balanced then amount*2 else amount)
  if n == 0 then return (a,[])
  let next := if skill then {c with applied := c.applied+n} else c
  let victim := v.applyStatus ⟨.foretell,n,none⟩ true
  let a := (a.put src {u with style.cycle := some next}).put i victim
  let mut children := []
  for t in ts do
    if t == .healApply then children := Event.effect src src .heal (5*n) :: children
    if t == .burnThird && skill then
      let count := (c.applied % 3 + n) / 3
      if count > 0 then children := Event.effect src i .burn count :: children
  return (a,children.reverse)

/-- The reported permutation distributes the remainder before AP caps. -/
def splitAP (a : Arena) (src : Actor) (team : Team) (n : Nat) (order : List Actor) :
    Except Err (List Event) := do
  let alive := a.members team
  if order.isEmpty || !order.Nodup || order.length != alive.length || !order.all (alive.contains ·) then
    throw .invalidTarget
  return order.zipIdx.filterMap fun (target,index) =>
    let grant := share n order.length index
    if grant > 0 then some (.effect src target .ap grant) else none

def spendForetell (book : Book) (a : Arena) (src i : Actor) (requested : Option Nat)
    (reward : Reward) : Expansion := do
  let u ← a.get src
  let v ← a.get i
  if src == i || u.team == v.team then throw .invalidTarget
  let some c := u.style.cycle | throw .missingBranch
  let ts := talents book u
  let old := v.stacks .foretell
  if old > c.limit then throw .stale
  let keep := c.active && ts.contains .keepStacks
  let amount := requested.getD old
  let mut reported := none
  let mut reports := a.credits
  if keep && old > 0 && amount > 0 then
    let (owner,target,n) :: rest := reports | throw .missingBranch
    if owner != src || target != i then throw .stale
    reported := some n
    reports := rest
  let some (left,paid) := settleStacks old amount keep reported | throw .stale
  let updated := if left == 0 then v.remove .foretell else
    {v with statuses := v.statuses.map fun s => if s.tag == .foretell then {s with stacks := left} else s}
  let next := {c with consumed := c.consumed+paid}
  let result := (({a with credits := reports}).put src {u with style.cycle := some next}).put i updated
  let mut children := []
  if paid > 0 then
    for id in u.equipped do
      let some (some r) := book[id]? | throw .unverified
      if r.reaction == some .consumedHeal then
        children := Event.recover src src (u.maxHP*paid*2) :: children
      let some t := r.talent | continue
      if t == .markOnSpend then children := Event.effect src i .mark 1 :: children
      if t == .burnOnSpend && u.style.sun > 0 then children := Event.effect src i .burn (2*u.style.sun) :: children
      if t == .extraSunAP && u.style.sun > 0 then children := Event.effect src src .ap paid :: children
  let result := if reward == .pool then {result with harvestPool := a.harvestPool + min amount old} else result
  let more ← match reward with
    | .plain => pure []
    | .harvest => pure [Event.effect src src .heal (40+5*min amount old)]
    | .absorb => pure ((a.members u.team).map fun j => Event.effect src j .heal (30+5*min amount old))
    | .burn => pure [Event.effect src i .burn paid]
    | .delay => pure [Event.delay i (100*paid)]
    | .pool => pure []
  return (result,children.reverse ++ more)

/-- The decrease listener compares the new and previous values of a
single channel. A multi-unit drop on one channel sends one signal. -/
def clearedCharges (i : Actor) (u : Fighter) : List Event :=
  [u.style.sun,u.style.moon].filterMap fun n =>
    if n == 0 then none else some (.signal i i .chargeUse)

def shiftPhase (book : Book) (a : Arena) (i : Actor) (enter : Option Nat) (limit : Nat) : Expansion := do
  let u ← a.get i
  let some c := u.style.cycle | throw .missingBranch
  let ts := talents book u
  if !u.alive then throw .invalidLife
  if let some turns := enter then
    let some next := c.enter u.style.sun u.style.moon turns limit ts | throw .wrongPhase
    let v := {u with style.cycle := some next,style.sun := 0,style.moon := 0}
    return (a.put i v,clearedCharges i u ++ [.signal i i .twilight])
  let some next := c.tick limit | throw .wrongPhase
  return (a.put i {u with style.cycle := some next},[])

def fateSignal (book : Book) (a : Arena) (i target : Actor) (sig : Signal) : Expansion := do
  let u ← a.get i
  let ts := talents book u
  let some c := u.style.cycle | return (a,[])
  if !u.alive then return (a,[])
  let mut next := c
  let mut events := []
  if sig == .turn && ts.contains .balance then
    next := {next with balanced := u.style.sun == u.style.moon}
  if sig == .base then
    if ts.contains .baseSpend then events := [.collect i target (some 1) .plain]
    if ts.contains .moonBurn || ts.contains .burnInstead then events := [.collect i target none .burn]
    if ts.contains .moonBurn || ts.contains .healMoon then events := events ++ [.effect i i .moon 1]
    if ts.contains .rawSunDebit && u.style.sun > 0 then
      events := events ++ [.effect i target .foretell 5,.debitSun i]
    if ts.contains .sunAttack && u.style.sun > 0 then
      events := events ++ [.effect i target .foretell 5,.spendCharge i true]
    if ts.contains .consumeAP && c.active then
      events := events ++ [.effect i i .loseAP u.ap,.effect i target .foretell 1]
  if sig == .aim then
    if ts.contains .aimSpend then events := [.collect i target (some 1) .plain]
    if ts.contains .aimCharges then
      if u.style.sun > 0 then events := events ++ [.effect i target .foretell 5,.spendCharge i true]
      if u.style.moon > 0 then events := events ++ [.spendCharge i false]
  if sig == .damaged && ts.contains .sunHit && u.style.sun > 0 then
    events := events ++ [.effect i target .burn 1]
  if sig == .turn && ts.contains .healTurn && u.style.moon > 0 then
    events := events ++ [.spendCharge i false] ++ (a.members u.team).map (fun j => .effect i j .heal 20)
  if sig == .battle && ts.contains .curse then events := events ++ [.effect i i .curse 4]
  if sig == .sunSkill && c.active && ts.contains .extendOrPower then
    next := {next with bonus := next.bonus+50}
  if sig == .moonSkill && ts.contains .extendOrPower then next := next.extend 1
  return (a.put i {u with style.cycle := some next},events)

def afterDefiant (hp : Nat) : Nat := max 1 ((7*hp+5)/10)

theorem defiant_safe {hp : Nat} (living : 0 < hp) :
    1 ≤ afterDefiant hp ∧ afterDefiant hp ≤ hp := by
  unfold afterDefiant
  omega

/-- Percentages use floor division, with a minimum of one HP on revival.
Sun and Moon count deltas before any host-specific phase transition. -/
def reviveNow (a : Arena) (i amount : Nat) : Expansion := do
  let u ← a.get i
  let some v := u.revive amount | throw .invalidLife
  let next := {a with revivals := a.revivals.filter (·.actor != i)}
  return (next.put i {v with killer := none},hpChange i u.hp v.hp ++ [.signal i i .revived])

def requestRevival (a : Arena) (i amount : Nat) : Expansion := do
  if a.processingKill.isNone then return ← reviveNow a i amount
  if amount == 0 || (← a.get i).life != .dead then throw .invalidLife
  let revivals := registerRevival a.revivals ⟨a.nextRevival,i,amount⟩
  return ({a with revivals,nextRevival := a.nextRevival+1},[])

def completeRevival (a : Arena) (serial i : Nat) : Expansion := do
  if a.processingKill.isSome then throw .pending
  let r :: _ := a.revivals | throw .stale
  if r.serial != serial || r.actor != i then throw .stale
  reviveNow a i r.amount

/-- Only the component's admitted branch makes a buff visible. No status
notifications are sent for a veto, resisted roll or component rejection. -/
def admitBuff (book : Book) (a : Arena) (p : BuffOrder.Proposal) : Expansion := do
  let u ← a.get p.dst
  let tag := p.effect.tag.family
  if immune book u tag then return (a,[])
  let v := u.applyStatus p.effect p.stack
  let v := if tag == .shell && v.has .shell then {v with egide := egideExtension v.egide} else v
  let frozen := tag == .frozen && !u.has .frozen && v.has .frozen
  let events := if frozen then [Event.signal p.dst p.dst .frozenAdded] else []
  return (a.put p.dst v,events ++ p.signals.map (Event.signal p.src p.dst))

/-- The host identifies an activation by target, parent, serial and exact
incoming condition. Only compatible, complete listener orders are accepted. -/
def beginBuff (book : Book) (a : Arena) (p : BuffOrder.Proposal) (nested := false) : Expansion := do
  let src ← a.get p.src
  let dst ← a.get p.dst
  let listeners := BuffOrder.participants book p src dst
  let reviewed := listeners.any fun (_,id) => (book[id]?.join).any (·.intercept.isSome)
  if !nested && !reviewed then
    let some axis := BuffOrder.longerAxis p.effect.tag | return ← admitBuff book a p
    let extra ← adjustments book axis src dst {mode := .other}
    return ← admitBuff book a {p with effect.remaining := p.effect.remaining.map (·+extra.sum.toNat)}
  if p.effect.stacks == 0 || p.effect.remaining == some 0 || !dst.alive then throw .unverified
  let r :: rest := a.buffReports | throw .missingBranch
  if !BuffOrder.accepts r p a.nextBuff (BuffOrder.parentOf a.addStack p.dst) listeners then throw .stale
  let b := {a with buffReports := rest,nextBuff := a.nextBuff+1}
  if r.result == .resisted then return (b,[])
  let stack := {proposal := p,report := r : BuffOrder.Pending} :: a.addStack
  let visits := r.order.map fun (actor,id) => Event.buffVisit r.serial actor id
  return ({b with addStack := stack},visits ++ [.buffFinish r.serial])

def visitBuff (book : Book) (a : Arena) (serial i id : Nat) : Expansion := do
  let h :: rest := a.addStack | throw .stale
  if serial != h.report.serial || h.child.isSome then throw .stale
  let p := h.proposal
  let u ← a.get i
  let dst ← a.get p.dst
  let some (some r) := book[id]? | throw (.unknownPassive id)
  if !u.equipped.contains id || !h.report.order.contains (i,id) then throw .stale
  let some rule := r.intercept | do
    let some extra := BuffOrder.extension r p.effect.tag | throw .unverified
    let h := {h with proposal.effect.remaining := p.effect.remaining.map (·+extra)}
    return ({a with addStack := h :: rest},[])
  let facts : BuffOrder.Attempt :=
    {matchesClass := true,wearerIsTarget := i == p.dst,wearerIsSource := i == p.src,
     targetTeam := if dst.team == .enemy then 2 else 1,ap := u.ap,triggered := u.spent.contains id,
     duration := p.effect.remaining.getD (if p.effect.tag == .burning then 3 else 0),permanent := p.effect.remaining.isNone,
     castOK := h.report.castOK,selectedDuration := h.report.selectedDuration}
  let steps ← BuffOrder.changes rule facts
  return (a,steps.map (Event.buffChange serial i id))

def changeBuff (book : Book) (a : Arena) (serial i id : Nat) (change : BuffOrder.Change) :
    Expansion := do
  let h :: rest := a.addStack | throw .stale
  if serial != h.report.serial then throw .stale
  let u ← a.get i
  let p := h.proposal
  let update := fun top => ({a with addStack := top :: rest},([] : List Event))
  match change with
  | .prevent => return update {h with prevented := true}
  | .gain n => return (a,[.effect i i .ap n])
  | .pay n =>
    let some paid := u.pay n | throw .invalidCost
    return (a.put i paid,[])
  | .spent =>
    let some spent := claim u id .battle | throw .stale
    return (a.put i spent,[])
  | .extendBurn n | .breakTurns n => return update {h with proposal.effect.remaining := some n}
  | .requireHits n =>
    return update {h with proposal.effect := ⟨.doubleMark,n,p.effect.remaining⟩}
  | .blockBreak =>
    let some added := h.report.breakReference | throw .missingBranch
    let target ← a.get p.dst
    return (a.put p.dst {target with breakBlocked := target.breakBlocked || added},[])
  | .spawn rule =>
    let some tag := BuffOrder.replacementClass rule | throw .unverified
    let burn := tag == .burning
    let child : BuffOrder.Proposal :=
      {src := p.src,dst := p.dst,stack := burn,effect := ⟨tag,1,if burn then some 3 else p.effect.remaining⟩,
       signals := if burn then [.appliedBurn] else p.signals}
    return update {h with child := some child}
  | .setDuration _ | .permanent | .stacks _ =>
    let some child := h.child | throw .stale
    let effect := match change with
      | .stacks n => {child.effect with stacks := n}
      | .setDuration n => {child.effect with remaining := some n}
      | _ => {child.effect with remaining := none}
    return update {h with child := some {child with effect}}
  | .activate =>
    let some child := h.child | throw .stale
    let child ← if child.effect.tag == .burning then do
      let changes ← adjustments book .burnStacks (← a.get child.src) (← a.get child.dst) {mode := .other}
      let stacks ← scaled child.effect.stacks changes a.stacking
      pure {child with effect.stacks := stacks}
    else pure child
    return ← beginBuff book {a with addStack := {h with child := none} :: rest} child true
  -- Preserve the native property writes in the trace. Damage is already
  -- final when the hit arrives, so do not multiply it a second time.
  | .outgoing _ | .incoming _ | .notify | .handle => return (a,[])

def finishBuff (book : Book) (a : Arena) (serial : Nat) : Expansion := do
  let h :: rest := a.addStack | throw .stale
  if serial != h.report.serial || h.child.isSome then throw .stale
  let b := {a with addStack := rest}
  if h.prevented != (h.report.result == .prevented) then throw .stale
  if h.report.result != .admitted then return (b,[])
  let u ← b.get h.proposal.dst
  if !u.alive || immune book u h.proposal.effect.tag.family then throw .stale
  return ← admitBuff book b h.proposal

/-- ProcessHeal runs on the recipient before rounding. Successful healing
listeners read GetCurrentAmount, even if SetHP clamps the actual gain. -/
def recoverHP (book : Book) (a : Arena) (src i base : Nat) (secondary : Bool) : Expansion := do
  let u ← a.get i
  let fromUnit ← a.get src
  if !u.alive then return (a,[])
  let a ← if u.cureArmed then do
    let some g := a.gauge | throw .missingBranch
    if !hasLifeRule book u .cure then throw .stale
    pure (({a with gauge := some (g.gain 50)}).put i {u with cureArmed := false})
  else pure a
  if !(← adjustments book .blockHeal u fromUnit {mode := .other}).isEmpty then return (a,[])
  let bonuses ← adjustments book .healReceived u fromUnit {mode := .other}
  let bonuses := bonuses ++ (← adjustments book .healDealt fromUnit u {mode := .other})
  let bonuses := if (talents book fromUnit).contains .healMoon && fromUnit.style.moon > 0 then
    Int.ofNat (30*fromUnit.style.moon) :: bonuses else bonuses
  let amount ← scaled base bonuses a.stacking
  if amount == 0 then return (a,[])
  let v := ({u with cureArmed := false} : Fighter).heal ((amount+50)/100)
  let next := a.put i v
  let changed := hpChange i u.hp v.hp
  if secondary then return (next,changed)
  let signal := if src != i && fromUnit.team == u.team && v.hp > u.hp then
    [Event.signal src i .healingAlly] else []
  let expected := Recovery.audience book a.roster src i u.team 0
  if expected.isEmpty then return (next,changed ++ signal)
  let r :: rest := a.healReports | throw .missingBranch
  let listeners := Recovery.audience book a.roster src i u.team r.reason
  if r.src != src || r.dst != i || !Recovery.exact listeners (r.order.map Prod.fst) then throw .stale
  let mut children := []
  for ((j,id),accepted) in r.order do
    if !accepted then continue
    if !(← a.get j).alive then throw .stale
    let percent := if (book[id]?.join).bind Rule.reaction == some .sharing then 15 else 50
    children := Event.recover j j (amount*percent/100) :: children
  return ({next with healReports := rest},changed ++ children.reverse ++ signal)

/-- The three skill-start handlers read different native fields. In
particular the mask test checks the size of a component list. -/
def preVisit (book : Book) (a : Arena) (i id : Nat) (facts : SkillStart) : Expansion := do
  let u ← a.get i
  let some r := book[id]?.join | throw .unverified
  if !u.equipped.contains id then throw .stale
  match r.skillRule with
  | some .maskBurn =>
    let some sizes := facts.maskComponentSizes | throw .missingBranch
    return (a.put i {u with raw.skills.maskArmed := u.raw.skills.maskArmed || sizes.contains 1},[])
  | some .cheapMark =>
    let some (skillType,cost) := facts.kindAndCost | throw .missingBranch
    if skillType != 1 || cost > 3 then return (a,[])
    return (a,(a.members .enemy).map fun j => .effect i j .mark 1)
  | some .darkCast =>
    return (a.put i {u with raw.skills.darkSnapshot := some (u.style.stains.count .dark)},[])
  | _ => throw .unverified

def SkillRule.pre : SkillRule → Bool
  | .maskBurn | .cheapMark | .darkCast => true
  | _ => false

def startListeners (book : Book) (u : Fighter) (i : Actor) (tag : Option Bool)
    (facts : SkillStart) : Except Err (List Event) := do
  let mut events := []
  for id in u.equipped do
    let some r := book[id]?.join | throw .unverified
    if r.skillRule.any SkillRule.pre then events := Event.preVisit i id facts :: events
    if r.reaction == some .healer || r.reaction == some .cure then
      let some heal := tag | throw .missingBranch
      if heal then events := Event.callback i i .healPre id :: events
  return events.reverse

def skillListener (a : Arena) (i id : Nat) (sig : Signal) (rule : SkillRule) : Expansion := do
  let u ← a.get i
  if !u.alive then return (a,[])
  let s := u.raw.skills
  if sig == .turn then
    let b := a.put i {u with raw.skills := s.start rule}
    if rule == .selfFire then return (b,[.selfFire i 5 3])
    if rule != .overcharge then return (b,[])
    if a.pendingGradient.any (·.2 == i) then throw .pending
    let some gauge := a.gauge | throw .missingBranch
    let some paid := gauge.spend 3 | return (b,[])
    let queue := (a.nextGradient,i) :: a.pendingGradient
    return ({b with gauge := some paid,pendingGradient := queue,nextGradient := a.nextGradient+1},
      List.replicate 3 (.signal i i .gradientSpent))
  if sig == .almighty && rule == .almightyFire then
    let b := a.put i {u with raw.skills.maskCount := s.maskCount+1}
    return (b,(a.members .enemy).map fun j => .effect i j .doubleBurn 1)
  if sig == .skillStains && rule == .extraFire then return (a,[.generateStain i .fire])
  if sig == .skillSpend && [SkillRule.drawDark,.drawLight,.drawEither].contains rule then
    let (actor,passive,rolled,chosen) :: rest := a.stainRolls | throw .missingBranch
    if actor != i || passive != id then throw .stale
    let b := {a with stainRolls := rest}
    if !rolled || (rule == .drawDark && s.drewDark) then
      if chosen.isSome then throw .stale
      return (b,[])
    let some stain := chosen | throw .missingBranch
    if (stain != .light && stain != .dark) || (rule == .drawDark && stain != .dark) ||
        (rule == .drawLight && stain != .light) then throw .stale
    let b := if rule == .drawDark then b.put i {u with raw.skills.drewDark := true} else b
    return (b,[.generateStain i stain])
  return (a,[])

def resumeGradient (book : Book) (a : Arena) (serial i ms : Nat) : Expansion := do
  if ms < 1000 || !a.pendingGradient.contains (serial,i) then throw .stale
  let u ← a.get i
  if !u.alive || !hasSkillRule book u .overcharge then throw .unverified
  let b := {a with pendingGradient := a.pendingGradient.erase (serial,i)}
  return (b.put i {u with raw.skills.overcharged := true},[])

theorem early_gradient_blocked (book a serial i ms) (early : ms < 1000) :
    resumeGradient book a serial i ms = .error .stale := by
  simp [resumeGradient,early]
  <;> rfl

def lifeCallback (book : Book) (a : Arena) (i target id : Actor) (sig : Signal)
    (rule : LifeRule) : Expansion := do
  let u ← a.get i
  if rule == .clea && sig == .death then
    return (a,(a.members .expedition).map fun j => Event.status i j ⟨.clea,1,none⟩ true)
  if !u.alive then return (a,[])
  if sig == .revived && rule.revival.isSome then
    return ({a with delayed := ⟨a.nextStatus,i,id⟩ :: a.delayed,nextStatus := a.nextStatus+1},[])
  if sig == .battle then
    if let some op := rule.lastStand then
      if a.members .expedition == [i] then return (a,[.effect i i op 3])
    if rule == .medias then
      let some base := u.baseHP | throw .missingBranch
      if base == 0 then throw .stale
      return (a,[.effect i i .shield 3,.limitHP i ((base+1)/2) false])
    if rule == .one then
      let (actor,maximum,hp) :: rest := a.oneChecks | throw .missingBranch
      if actor != i || maximum != 1 || hp != 1 then throw .stale
      return ({a with oneChecks := rest},[.limitHP i 1 true])
  if sig == .healPre then
    if rule == .cure then return (a.put i {u with cureArmed := true},[])
    if rule == .healer then return (a,[.status i i ⟨.empowered,1,some 1⟩ false])
  if rule == .freezeWard && sig == .atMostThirty then return (a,[.effect i i .freeze 3])
  if sig == .dodge && (rule == .dodgeWeak || rule == .dodgeInitiative) then
    let (owner,key,draw) :: rest := a.dodgeChecks | throw .missingBranch
    if owner != i || key != id || draw > 10000 then throw .stale
    let b := {a with dodgeChecks := rest}
    if draw ≥ 2500 then return (b,[])
    let enemy ← a.get target
    if enemy.team == u.team then throw .invalidTarget
    let (dst,effect) : Actor × Condition := if rule == .dodgeWeak then
      (target,⟨.defenseless,1,some 3⟩) else (i,⟨.initiative15,1,some 5⟩)
    return ← beginBuff book b {src := i,dst,effect} true
  return (a,[])

def resumeStatus (book : Book) (a : Arena) (serial i elapsedMs : Nat) : Expansion := do
  if elapsedMs < 400 then throw .stale
  let some d := a.delayed.find? (·.serial == serial) | throw .stale
  if d.actor != i then throw .stale
  let u ← a.get i
  let some op := ((book[d.passive]?.join).bind Rule.reaction).bind LifeRule.revival | throw .stale
  if !u.alive || !u.equipped.contains d.passive then throw .unverified
  return ({a with delayed := a.delayed.erase d},[.effect i i op 3])

theorem no_early_revival_buff (book a serial i elapsedMs) (early : elapsedMs < 400) :
    resumeStatus book a serial i elapsedMs = .error .stale := by
  simp only [resumeStatus,if_pos early]
  rfl

def applyEffect (book : Book) (a : Arena) (src i : Actor) (op : Op) (n : Nat) : Expansion := do
  let fromUnit ← a.get src
  let u ← a.get i
  let set := fun v => (a.put i v, ([] : List Event))
  let buff := fun tag => beginBuff book a {src,dst := i,effect := ⟨tag,1,some n⟩}
  let notify := fun v sig => (a.put i v,[Event.signal src i sig])
  let give := fun tag sig => beginBuff book a
    {src,dst := i,effect := ⟨tag,1,some n⟩,signals := [sig,.buffGiven]}
  let switchMask := fun m sig =>
    let wheel := u.style.wheel.map (·.force m)
    let moved := a.put i {u with style.mask := some m,style.wheel := wheel}
    (moved,if u.style.mask == some m then [] else [Event.signal i i .maskChange,.signal i i sig])
  let switchStance := fun stance =>
    if u.style.stance == stance then (a,[]) else
    let entered := match stance with
      | .virtuose => [Event.signal i i .virtuose]
      | .offensive => [Event.signal i i .offensive]
      | .defensive => [Event.signal i i .defensive]
      | .none => []
    let exit := if u.style.stance == .virtuose then [Event.signal i i .leftVirtuose] else []
    (a.put i {u with style.stance := stance},Event.signal i i .stanceChange :: (exit ++ entered))
  let burnWith := fun amount remaining => do
    if amount == 0 then return (a,[])
    let increases ← adjustments book .burnStacks fromUnit u {mode := .other}
    let count ← scaled amount increases a.stacking
    return ← beginBuff book a
      {src,dst := i,effect := ⟨.burning,count,remaining⟩,stack := true,signals := [.appliedBurn]}
  let applyBurn := fun amount => burnWith amount none
  let grant := fun amount => do
    if amount == 0 then return set u
    let extra ← adjustments book .extraAP u u {mode := .other}
    let v := u.gain (amount+extra.sum.toNat)
    if v.ap > u.ap && u.style.stance == .defensive && hasTechnique book u .sharedAP then
      let others := (a.members u.team).erase i
      return (a.put i v,others.map fun j => Event.effect i j .ap 1)
    return set v
  if op == .revive then
    if n == 0 then throw .invalidLife
    return ← requestRevival a i ((u.maxHP*n+99)/100)
  if !u.alive then return (a,[])
  if [Op.shield,.doubleShields,.shieldIfEmpty,.shieldIfSun,.heal].contains op &&
      (← perks book u).contains .sealed then return (a,[])
  match op with
  | .linkedPower | .linkedRush | .linkedShell =>
    let (old,next) := match op with
      | .linkedPower => (Status.shell,Op.powerful)
      | .linkedRush => (.powerful,.rush)
      | _ => (.rush,.shell)
    let some duration := (u.statuses.find? (·.tag.matchesTag old)).bind (·.remaining) | throw .missingBranch
    return (a,[.effect src i next duration])
  | .invert => buff .inverted
  | .stun => buff .stunned
  | .maskOnBase =>
    if u.ap == 0 then throw .missingBranch
    return (a,[.effect i i .loseAP 1,.effect i i .almighty 1])
  | .sunMoon => return (a,[.effect i i .sun 1])
  | .almightyAP => grant n
  | .parrySpin => return (a,[.wheelStep i 1])
  | .wheelDraw =>
    let some w := u.style.wheel | throw .missingBranch
    if n ≥ 9 then throw .stale
    return (a,[.wheelStep i ((n : Int) - w.slot.val)])
  | .cleanHeal =>
    if u.battle.clean then return (a,[.effect src i .heal n])
    return (a,[])
  | .timedBurn => burnWith 1 (some n)
  | .doubleBurn =>
    let statuses := u.statuses.map fun s => if s.tag == .burning then {s with stacks := s.stacks*2} else s
    return set {u with statuses}
  | .spinOne => return (a,[.wheelStep i 1])
  | .precision => buff .precision
  | .freeze => return (a,[.status src i ⟨.frozen,1,some n⟩ false])
  | .startB =>
    let hp := min u.hp (max 1 (u.maxHP*n/100))
    return (a.put i {u with hp},hpChange i u.hp hp ++ [.effect src i .setRank 3])
  | .agile => return switchMask .agile .agile
  | .balanced => return switchMask .balanced .balanced
  | .caster => return switchMask .caster .caster
  | .heavy => return switchMask .heavy .heavy
  | .almighty => return switchMask .almighty .almighty
  | .virtuose => return switchStance .virtuose
  | .offensive => return switchStance .offensive
  | .defensive => return switchStance .defensive
  | .stanceless => return switchStance .none
  | .offensiveIfNone | .defensiveIfNone =>
    if u.style.stance != .none then return (a,[])
    return switchStance (if op == .offensiveIfNone then .offensive else .defensive)
  | .earthStain => addStain a i .earth
  | .fireStain => addStain a i .fire
  | .iceStain => addStain a i .ice
  | .lightningStain => addStain a i .lightning
  | .lightStain => addStain a i .light
  | .randomStain | .emptyStains => drawStains a i n (op == .emptyStains)
  | .burnDraw | .rushDraw | .slowDraw => randomRecipient a i op n
  | .frozenGift => return (a,[.generateStain i .ice,.generateStain i .ice,.effect i i .ap n])
  | .sun | .moon =>
    let count := if (talents book u).contains .doubleCharge then 2*n else n
    if op == .sun then return set {u with style.sun := u.style.sun+count}
    return set {u with style.moon := u.style.moon+count}
  | .randomCharge =>
    let (actor,sun) :: rest := a.chargeDraws | throw .missingBranch
    if actor != i then throw .stale
    let cleared := {u with style.sun := 0,style.moon := 0}
    return (({a with chargeDraws := rest}).put i cleared,
      clearedCharges i u ++ [.effect i i (if sun then .sun else .moon) 1])
  | .fury => buff .fury
  | .curse => buff .curse
  | .resetCurse => if u.has .curse then buff .curse else return (a,[])
  | .extendTime =>
    let some c := u.style.cycle | throw .missingBranch
    return set {u with style.cycle := some (c.extend n)}
  | .focus => putForetell book a src i (if u.has .foretell then 2 else 5) true
  | .skillForetell => putForetell book a src i n true
  | .reverseWheel =>
    let some w := u.style.wheel | throw .missingBranch
    let next := {w with reversed := !w.reversed}
    return set {u with style.wheel := some next,style.mask := some next.mask}
  | .longerStep | .randomStep | .almightyRevive
  | .fateRule | .stanceRule => throw .unverified
  | .switchSelf | .switchRandom | .switchAll => switchDamage a i op
  | .egide =>
    let group := a.members u.team
    if group.length < 2 || group.any (fun j => a.roster[j]?.any (·.egide > 0)) then throw .wrongPhase
    return set {u with egide := n}
  | .weakFire => buff .weakFire
  | .apPerMoon => grant (n*fromUnit.style.moon)
  | .burnPerSun => applyBurn (n*fromUnit.style.sun)
  | .burnPerFire => applyBurn (n*fromUnit.style.stains.count .fire)
  | .loseAP => return set {u with ap := u.ap-n}
  | .ap => grant n
  | .aureole =>
    if u.aureole then throw .missingBranch
    return set {u with aureole := true}
  | .aureoleOnS =>
    let some m := u.style.meter | throw .missingBranch
    if m.rank != .s then return (a,[])
    return (a,[.effect i i .setRank 1,.effect i i .aureole 1])
  | .extendStun =>
    let some stun := u.statuses.find? (·.tag == .stunned) | return (a,[])
    let some turns := stun.remaining | throw .missingBranch
    return set (u.applyStatus {stun with remaining := some (turns+1)} false)
  | .defiantCost =>
    let hp := afterDefiant u.hp
    return (a.put i {u with hp},hpChange i u.hp hp)
  | .modifier | .rankRule | .hitRule | .buffRule | .lifeRule | .skillRule => throw .unverified
  | .setRank | .raiseRank | .lowerRank =>
    let some m := u.style.meter | throw .missingBranch
    if op == .setRank then
      let some r := Rank.read n | throw .unverified
      a.setMeter i u (m.select r)
    else
      if n != 1 then throw .unverified
      if op == .lowerRank && m.rank == .d then throw .invalidCost
      a.setMeter i u (m.step (op == .raiseRank))
  | .addPerfection => applyGain book a i i ⟨.bonus,n⟩ none
  | .rankBurn =>
    let some m := fromUnit.style.meter | throw .missingBranch
    applyBurn (n*m.rank.code)
  | .healAtD =>
    let some m := u.style.meter | throw .missingBranch
    if m.rank == .d then return (a,[.effect i i .heal n]) else return (a,[])
  | .powerless => buff .powerless
  | .clearShields =>
    if u.shields == 0 then return (a,[])
    return (a,[.removeShields src i u.shields])
  | .clearForetell => spendForetell book a src i none .plain
  | .loseForetell => spendForetell book a src i (some n) .plain
  | .thaw =>
    if !u.has .frozen then return (a,[])
    return (a.put i (u.remove .frozen),[.effect i i .heal n])
  | .heavyAP =>
    if u.style.mask == some .heavy then grant n else return (a,[])
  | .stancelessPower =>
    if u.style.stance != .none then return (a,[])
    return (a,[.effect src i .powerful n])
  | .heal => recoverHP book a src i (u.maxHP*n) false
  | .resetCharges =>
    if u.style.chargeCap.isNone then throw .missingBranch
    return set {u with style.charges := 0}
  | .addCharge =>
    let some cap := u.style.chargeCap | throw .missingBranch
    return set {u with style.charges := min cap (u.style.charges+n)}
  | .breakTarget =>
    if u.breakBlocked then throw .stale
    return set {u with broken := true,breakFull := false}
  | .grantGradient =>
    let some g := a.gauge | throw .missingBranch
    if u.team != .expedition then throw .invalidTarget
    return ({a with gauge := some (g.gain n)},[])
  | .shieldIfEmpty | .shieldIfSun | .doubleShields =>
    if op == .shieldIfEmpty && u.shields != 0 then return (a,[])
    if op == .shieldIfSun && u.style.sun == 0 then return (a,[])
    let count := if op == .doubleShields then u.shields else n
    if count == 0 then return (a,[])
    return notify {u with shields := u.shields + count} .appliedShield
  | .shield => return notify {u with shields := u.shields+n} .appliedShield
  | .burn => applyBurn n
  | .shell => give .shell .appliedShell
  | .powerful => give .powerful .appliedPowerful
  | .rush => give .rush .appliedRush
  | .regen => beginBuff book a {src,dst := i,effect := ⟨.regen,1,some n⟩,signals := [.buffGiven]}
  | .slow => buff .slow
  | .mark => beginBuff book a {src,dst := i,effect := ⟨.mark,1,none⟩,signals := [.appliedMark]}
  | .defenseless => buff .defenseless
  | .foretell => putForetell book a src i n false
  | .cleanse => return set {u with statuses := u.statuses.filter (!negative ·.tag)}
  | .recharge => return set {u with breakFull := true}
  | .play => return set {u with immediateTurn := true}
  | .survivor => return set {u with survivor := true}
  | .setOne =>
    return (a.put i {u with hp := 1},hpChange i u.hp 1)
  | .suicide => return (a.put i {u with life := .dead, hp := 0,windup := none},deathEvents i none)
  | .bomb =>
    let b :: rest := a.blasts | throw (.missingDamage src i)
    if b.source != src || b.target != i then throw .stale
    return ({a with blasts := rest},[.hit b])
  | .revive => throw .invalidLife

def tryAureole (u : Fighter) (eligible : Bool) : Except Err Fighter :=
  if !u.aureole then .error .stale
  else if !eligible then .ok u
  else if u.life != .dead then .error .invalidLife
  else .ok {u with aureole := false}

theorem aureole_consumed {u v} (success : tryAureole u true = .ok v) :
    v.aureole = false ∧ tryAureole v true = .error .stale := by
  cases h : u.aureole <;> simp [tryAureole,h] at success
  split at success <;> simp_all
  subst v
  simp [tryAureole]

def spendStains (book : Book) (a : Arena) (i : Actor) (stains : List Stain) (last : Bool) (skill := true) :
    Expansion := do
    let u ← a.get i
    if stains.isEmpty || !u.alive then throw .invalidCost
    let rest ← if last then do
      if u.style.stains.getLast?.toList != stains then throw .stale
      pure u.style.stains.dropLast
    else do
      let some rest := consume u.style.stains stains | throw .invalidCost
      pure rest
    let more := stains.filterMap fun stain =>
      match stain with
      | .lightning => some (Event.signal i i .lightningUse)
      | .earth => some (Event.signal i i .earthUse)
      | .light => some (Event.signal i i .lightUse)
      | _ => none
    -- The fire handler draws one recipient for the entire map entry.
    let fire := stains.count .fire
    let burns := if fire > 0 && u.equipped.any (fun id =>
      (book[id]?.join).any (·.op == .burnDraw)) then [Event.effect i i .burnDraw fire] else []
    let spent := List.replicate stains.length (Event.signal i i .stainSpent)
    let hooks := if skill && [SkillRule.drawDark,.drawLight,.drawEither].any (hasSkillRule book u)
      then [Event.signal i i .skillSpend] else []
    return (a.put i {u with style.stains := rest},.signal i i .stainUse :: (more ++ burns ++ spent ++ hooks))

def stanceOp : Stance → Op
  | .none => .stanceless | .offensive => .offensive
  | .defensive => .defensive | .virtuose => .virtuose

def expand (book : Book) (a : Arena) : Event → Expansion
  | .buffVisit serial i id => visitBuff book a serial i id
  | .buffChange serial i id change => changeBuff book a serial i id change
  | .buffFinish serial => finishBuff book a serial
  | .unwind i id => do
    let key :: rest := a.buffChain | throw .stale
    if key != (i,id) then throw .stale
    return ({a with buffChain := rest},[])
  | .preVisit i id facts => preVisit book a i id facts
  | .resumeGradient serial i ms => resumeGradient book a serial i ms
  | .selfFire i percent turns => do
    if percent != 5 || turns != 3 then throw .stale
    return ← applyEffect book a i i .timedBurn turns
  | .spreadFire i j n => do
    if n == 0 || n > 100 then throw .stale
    let changes ← adjustments book .burnStacks (← a.get i) (← a.get j) {mode := .other}
    let stacks ← scaled n changes a.stacking
    return ← beginBuff book a
      {src := i,dst := j,effect := ⟨.burning,stacks,some 3⟩,stack := true,signals := [.appliedBurn]}
  | .skillBatch i made => do
    let u ← a.get i
    let hooks := if !made.isEmpty && hasSkillRule book u .extraFire then [Event.signal i i .skillStains] else []
    return (a,made.map (Event.generateStain i ·) ++ hooks)
  | .passiveConsume i stains => spendStains book a i stains false false
  | .resumeStatus serial i elapsed => resumeStatus book a serial i elapsed
  | .recover src i amount => recoverHP book a src i amount true
  | .thaw i => do
    let u ← a.get i
    return (a.put i (u.remove .frozen),[])
  | .limitHP i cap base => do
    let u ← a.get i
    if !u.alive || cap == 0 then throw .invalidLife
    -- These scripts can issue a manual OnHPChanged as well as SetHP.
    -- Their relative values are opaque when threshold listeners are present.
    if u.equipped.any (fun id => (book[id]?.join).any fun r =>
        r.reaction == some .freezeWard ||
        [Signal.lowLiving,.belowHalf,.atMostThirty,.belowThirty].contains r.trigger) then throw .missingBranch
    let v := {u with maxHP := cap,hp := min cap u.hp,baseHP := if base then some cap else u.baseHP}
    return (a.put i v,[])
  | .hpChanged i before after => do
    let u ← a.get i
    if u.hp != after || before > u.maxHP || before == after then throw .stale
    let matchesHP := thresholds before after u.maxHP
    -- There is one HP broadcast. Keep the reported listener order even
    -- when several distinct threshold predicates hold at the same time.
    let callbacks := u.equipped.filterMap fun id => do
      let r ← book[id]?.join
      if r.reaction == some .freezeWard && Recovery.crosses before after u.maxHP then
        return Event.callback i i .atMostThirty id
      if !matchesHP.contains r.trigger then none else some (Event.callback i i r.trigger id)
    return (a,callbacks)
  | .endDeath i => do
    if a.processingKill != some i then throw .stale
    let b := {a with processingKill := none}
    let [j] := a.members .expedition | return (b,[])
    let u ← a.get j
    return (b,(lifeRules book u).filterMap fun (_,r) =>
      r.lastStand.map fun op => Event.effect j j op 3)
  | .completeRevive serial i => completeRevival a serial i
  | .resumeMark serial applied => do
    let some entry := a.pendingMarks.find? (·.1 == serial) | throw .stale
    let (_,src,target) := entry
    if applied && !(← a.get target).alive then throw .invalidTarget
    return ({a with pendingMarks := a.pendingMarks.erase entry},
      if applied then [.effect src target .mark 1] else [])
  | .wheelStep i steps => do
    let u ← a.get i
    let some w := u.style.wheel | throw .missingBranch
    let next := w.spin steps
    let v := {u with style.mask := some next.mask,style.wheel := some next}
    let sig := match next.mask with
      | .almighty => Signal.almighty | .heavy => .heavy | .balanced => .balanced
      | .caster => .caster | .agile => .agile
    return (a.put i v,if w.mask == next.mask then [] else [.signal i i .maskChange,.signal i i sig])
  | .bloodCost i => do
    let u ← a.get i
    if !u.alive then throw .invalidLife
    let hp := bloodSwordHP u.hp
    return (a.put i {u with hp},hpChange i u.hp hp)
  | .livingFoe i target => do
    let u ← a.get i
    if !(a.members u.team.other).contains target then throw .invalidTarget
    return (a,[])
  | .stanceResult i requested toggle observed refresh => do
    let u ← a.get i
    if !u.alive then throw .invalidLife
    if !u.style.stance.accepts requested observed toggle then throw .stale
    if observed != u.style.stance then return (a,[.effect i i (stanceOp observed) 1])
    let some notify := refresh | throw .missingBranch
    let entered := match observed with
      | .none => [] | .offensive => [Event.signal i i .offensive]
      | .defensive => [Event.signal i i .defensive] | .virtuose => [Event.signal i i .virtuose]
    return (a,if notify then .signal i i .stanceChange :: entered else [])
  | .removeShields src target count => do
    let v ← a.get target
    if count > v.shields then throw .stale
    if count == 0 then return (a,[])
    let lost := [Event.signal target src .shieldLost]
    let broke := if src != target then [Event.signal src target .brokeShield] else []
    return (a.put target {v with shields := v.shields-count},lost ++ broke)
  | .spendBurn target count => do
    let v ← a.get target
    let old := v.stacks .burning
    if old < count then throw .stale
    let next := if old == count then v.remove .burning else
      {v with statuses := v.statuses.map fun s => if s.tag == .burning then {s with stacks := old-count} else s}
    return (a.put target next,[])
  | .bindField src holder kind enhanced => bindSpell a src holder kind enhanced
  | .pulse id serial moment hits => pulse a id serial moment hits
  | .tideHeal src => do
    let u ← a.get src
    if !u.alive then return (a,[])
    return (a,(a.members u.team).map fun j => .effect src j .heal 20)
  | .phase i enter limit => shiftPhase book a i enter limit
  | .distribute src order => do
    let u ← a.get src
    let shares ← splitAP a src u.team a.harvestPool order
    return ({a with harvestPool := 0},shares)
  | .debitSun i => do
    let u ← a.get i
    if !u.alive || u.style.sun == 0 then throw .invalidCost
    return (a.put i {u with style.sun := u.style.sun-1},[.signal i i .chargeUse])
  | .fourth i target frame => do
    let u ← a.get i
    let some c := u.style.cycle | throw .missingBranch
    if !(talents book u).contains .onFourth then throw .stale
    let some (next,trigger) := c.record frame | throw .stale
    let a := a.put i {u with style.cycle := some next}
    if !trigger then return (a,[])
    let charge := if c.active then [] else [Event.effect i i .sun 1]
    return (a,charge ++ [.effect i target .foretell 5])
  | .finishCycle i sunSkill sun moon => do
    let u ← a.get i
    let some _ := u.style.cycle | throw .missingBranch
    let ts := talents book u
    let moon := if ts.contains .stopMoon && sunSkill == some false then 0 else moon
    let signal := match sunSkill with
      | none => [] | some isSun => [Event.signal i i (if isSun then .sunSkill else .moonSkill)]
    return (a,[.effect i i .sun sun,.effect i i .moon moon] ++ signal)
  | .collect src target n reward => spendForetell book a src target n reward
  | .delay i n => do
    let u ← a.get i
    return (a.put i {u with initiativeRemoved := u.initiativeRemoved+n},[])
  | .draw i card => do
    let u ← a.get i
    let some c := u.style.cycle | throw .missingBranch
    if !u.alive || !allowedCard (talents book u) card then throw .stale
    let sig := match card with
      | .justice => [Signal.drawJustice] | .chariot => [.drawChariot]
      | .death => [.drawDeath] | .empress => [.drawEmpress] | _ => []
    return (a.put i {u with style.cycle := some {c with card := some card}},sig.map (.signal i i ·))
  | .testAureole i eligible => do
    let u ← a.get i
    let v ← tryAureole u eligible
    if !eligible then return (a,[])
    requestRevival (a.put i v) i u.maxHP
  | .transfer donor receiver status => do
    let u ← a.get donor
    let v ← a.get receiver
    let some old := u.statuses.find? (·.tag == status.tag) | throw .stale
    if donor == receiver || u.team != v.team || !u.alive || !v.alive then throw .invalidTarget
    if !negative status.tag || status.remaining != old.remaining || status.stacks == 0 then throw .stale
    if v.has status.tag then throw .missingBranch
    let cleared := a.put donor (u.remove status.tag)
    beginBuff book cleared {src := donor,dst := receiver,effect := status}
  | .checkBurn src i => do
    let u ← a.get i
    if u.has .burning then return ({a with burningContact := some src},[])
    return (a,[])
  | .thunderTarget src target previous => do
    let u ← a.get src
    let foes := a.members u.team.other
    if !foes.contains target || (foes.length > 2 && previous == some target) then throw .invalidTarget
    return (a,[])
  | .finishThermal src => do
    if let some i := a.burningContact then
      if i != src then throw .stale
      return ({a with burningContact := none},[.effect src src .ap 4])
    return (a,[])
  | .finishFire src => do
    if let some i := a.burningContact then
      if i != src then throw .stale
      return ({a with burningContact := none},[.effect src src .heal 20])
    return (a,[])
  | .hit s => dispatchHit book a s
  | .rawPhase s todo snapshot => rawPhase book a s todo snapshot
  | .rawAction i j _ change => applyRaw a i j change
  | .stealShields src target initial => do
    let lost := initial - (← a.get target).shields
    return (a,if lost > 0 then [.effect src src .shield lost] else [])
  | .drainShields target => do
    let n := (← a.get target).shields
    return (a,if n > 0 then [.removeShields target target n] else [])
  | .gain i target g crit => applyGain book a i target g crit
  | .status src i condition stack => do
    if condition.stacks == 0 || condition.remaining == some 0 then throw .unverified
    if condition.tag == .burning then
      if condition.remaining.isSome || !stack then throw .unverified
      applyEffect book a src i .burn condition.stacks
    else beginBuff book a {src,dst := i,effect := condition,stack}
  | .effect src i op n => applyEffect book a src i op n
  | .signal i target sig => do
    -- The dark-stain reset graph has no IsBuffTarget test.
    let a := if sig == .turn then
      {a with roster := a.roster.map fun v => {v with raw.skills.drewDark := false}} else a
    let u ← a.get i
    let a := if sig == .turn && u.windup == some .charging && u.alive then
      a.put i {u with windup := some .ready} else a
    let a := if sig == .death then
      {a with fields := a.fields.filter (fun f => f.holder != i && f.source != i)} else a
    let a ← if sig == .turn then do
      let unit ← a.get i
      let all := elements.all (unit.style.stains.contains ·)
      pure (a.put i {unit with style.history.eachAtStart := all})
    else pure a
    let unit ← a.get i
    let unit := {unit with battle := unit.battle.record sig,raw := unit.raw.record sig}
    let unit := if sig == .death then {unit.remove .clea with egide := 0,cureArmed := false}
      else if sig == .maskChange then {unit with style.maskChanges := unit.style.maskChanges+1}
      else if sig == .turn then {unit with egide := unit.egide-1}
      else if sig == .parry && unit.alive then
        {unit with style.sinceTurn := unit.style.sinceTurn.map fun t => {t with parries := t.parries+1}}
      else unit
    let (a,bonus) ← fateSignal book (a.put i unit) i target sig
    let defensive := u.alive && u.style.stance == .defensive
    let shield := hasTechnique book u .parryShield
    let personal := if defensive && sig == .dodge then [Event.effect i i .ap 1]
      else if defensive && shield && sig == .parry then [.effect i i .shield 1]
      else if shield && sig == .turn then [.removeShields i i u.shields] else []
    let dark := sig == .base && u.style.stains.contains .dark && u.equipped.any (fun id =>
      (book[id]?.join).any (fun r => r.modifiers.any (·.units == .darkAttack)))
    let debit := if dark then [Event.passiveConsume i [.dark]] else []
    let events := personal ++ bonus ++ debit ++ u.equipped.map (.callback i target sig ·)
    let (a,events) ← if sig == .death && u.aureole then do
      let (actor,index,canRevive) :: rest := a.aureoleChecks | throw .missingBranch
      if actor != i || index > events.length then throw .stale
      pure ({a with aureoleChecks := rest},
        events.take index ++ [.testAureole i canRevive] ++ events.drop index)
    else pure (a,events)
    if sig == .death && u.team == .expedition then
      if a.processingKill.isSome then throw .missingBranch
      if u.life != .dead then throw .invalidLife
      return ({a with processingKill := some i},events ++ [.endDeath i])
    return (a,events)
  | .callback i target sig id => do
    let u ← a.get i
    let some (some r) := book[id]? | throw (.unknownPassive id)
    if let some rule := r.skillRule then return ← skillListener a i id sig rule
    if let some rule := r.reaction then return ← lifeCallback book a i target id sig rule
    if r.intercept.isSome then return (a,[])
    if let some hook := r.hitRule then return ← rawListener a i id hook sig
    if r.op == .longerStep || r.op == .randomStep then return (a,[])
    if sig == .item && r.op == .sunMoon then return (a,[.effect i i .moon 1])
    if sig == .battle && r.op == .almightyAP && u.style.mask == some .almighty then
      return (a,[.effect i i .ap r.amount])
    if sig == .resetWheel && r.op == .parrySpin then
      let some pos := u.style.startingSlot | throw .missingBranch
      return (a,[.effect i i .wheelDraw pos.val])
    if r.op == .modifier || r.op == .rankRule || r.op == .fateRule || r.op == .stanceRule || sig != r.trigger then return (a,[])
    if let some kind := r.draw then
      if kind == .whilePowerful && !u.has .powerful then return (a,[])
      let d :: rest := a.reports | throw .missingBranch
      if !d.matches a.nextDraw i target id then throw .stale
      if (← a.get target).team == u.team then throw .invalidTarget
      let next := {a with reports := rest,nextDraw := a.nextDraw+1}
      let receiver := if r.scope == .owner then i else target
      match ← decideDraw kind r.amount d.result with
      | .skip => return (next,[])
      | .apply n => return (next,[.effect i receiver r.op n])
      | .land slot => return (next,[.effect i i .wheelDraw slot.val])
      | .deferMark =>
        return ({next with pendingMarks := (d.serial,i,target) :: a.pendingMarks},[])
    if [Op.linkedPower,.linkedRush,.linkedShell].contains r.op then
      if a.buffChain.contains (i,id) then return (a,[])
      return ({a with buffChain := (i,id) :: a.buffChain},
        [.effect i target r.op r.amount,.unwind i id])
    if r.op == .revive && sig == .death && u.alive then return (a,[])
    let some v := claim u id r.limit | return (a,[])
    if r.op == .revive && sig == .death && a.revivals.any (·.actor == i) then
      let (actor,approved) :: rest := a.competing | throw .missingBranch
      if actor != i then throw .stale
      let next := {a with competing := rest}
      if !approved then return (next,[])
      return (next.put i v,[.effect i i .revive r.amount])
    if r.op == .almightyRevive then
      if u.life != .dead || u.style.mask != some .almighty then return (a,[])
      let (id,eligible) :: rest := a.almightyChecks | throw .missingBranch
      if id != i then throw .stale
      let next := {a with almightyChecks := rest}
      if !eligible then return (next,[])
      return (next.put i v,[.effect i i .revive 100])
    let ids := recipients a u.team i target r.scope
    return (a.put i v, ids.map fun j => .effect i j r.op r.amount)
  | .generateStain i stain => addStain a i stain
  | .consume i stains => spendStains book a i stains false
  | .spendLast i s => spendStains book a i [s] true
  | .spendCharge i sun => do
    let u ← a.get i
    if !u.alive || (if sun then u.style.sun else u.style.moon) == 0 then throw .invalidCost
    let v := if sun then {u with style.sun := u.style.sun-1} else {u with style.moon := u.style.moon-1}
    return (a.put i v,[.signal i i .chargeUse])
  | .finishSkill i => do
    let u ← a.get i
    let (v,died) := finish u
    return (a.put i {v with killer := none,raw.skills.darkSnapshot := none}, if died then deathEvents i u.killer else [])
  | .endTurn i => do
    let u ← a.get i
    if u.activeSkill then throw .wrongPhase
    if a.pendingGradient.any (·.2 == i) then throw .pending
    return (a.put i u.turnEnd,[])

/-- The budget is an event count, not milliseconds. Exhaustion rejects the
whole calculation. Repeated effects cannot loop indefinitely. -/
def drain (book : Book) : Nat → Arena → List Event → Except Err Arena
  | _, a, [] => .ok a
  | 0, _, _ :: _ => .error .overflow
  | n+1, a, e :: rest => do
    let (b,children) ← expand book a e
    drain book n {b with trace := e :: a.trace} (children ++ rest)

def supported (book : Book) (a : Arena) : Bool :=
  a.roster.all fun u => (perks book u).toOption.isSome && validTalents book u

def resolve (book : Book) (fuel : Nat) (a : Arena) (events : List Event) : Except Err Arena :=
  if a.valid && supported book a then
    match drain book fuel a events with
    | .error e => .error e
    | .ok b => if b.valid then .ok b else .error .invalidLife
  else .error .unverified

theorem result_valid {book fuel a es b} (ok : resolve book fuel a es = .ok b) :
    a.valid = true ∧ supported book a = true ∧ b.valid = true := by
  unfold resolve at ok
  split at ok
  · rename_i h
    split at ok
    · contradiction
    · split at ok
      · cases ok
        exact ⟨(Bool.and_eq_true _ _).mp h |>.1,(Bool.and_eq_true _ _).mp h |>.2,by assumption⟩
      · contradiction
  · contradiction

theorem unknown_holds {book fuel a es} (bad : supported book a = false) :
    resolve book fuel a es = .error .unverified := by simp [resolve,bad]

theorem no_partial (book a e es) : drain book 0 a (e :: es) = .error .overflow := rfl

inductive Outcome | wait | fighting | victory | defeat | simultaneous deriving Repr, DecidableEq

def Arena.pendingAureole (a : Arena) :=
  a.roster.any (fun u => u.life == .dead && u.aureole)

def outcome (a : Arena) : Outcome :=
  if !a.pendingGradient.isEmpty || !a.revivals.isEmpty || !a.pendingMarks.isEmpty ||
      a.fields.any (·.pending > 0) || a.pendingRevives > 0 || a.pendingAureole ||
      a.roster.any (·.life == .queued) then .wait
  else match (a.members .expedition).isEmpty, (a.members .enemy).isEmpty with
    | false,false => .fighting
    | false,true => .victory
    | true,false => .defeat
    | true,true => .simultaneous

theorem gradient_dependency_blocks (a : Arena) (pending : a.pendingGradient.isEmpty = false) :
    outcome a = .wait := by simp [outcome,pending]

theorem revival_queue_blocks (a : Arena) (pending : a.revivals.isEmpty = false) :
    outcome a = .wait := by simp [outcome,pending]

theorem delayed_mark_blocks (a : Arena) (pending : a.pendingMarks.isEmpty = false) :
    outcome a = .wait := by simp [outcome,pending]

theorem storm_blocks (a : Arena) (waiting : a.fields.any (·.pending > 0) = true) :
    outcome a = .wait := by simp [outcome,waiting]

theorem aureole_blocks (a : Arena) (pending : a.pendingAureole = true) :
    outcome a = .wait := by simp [outcome,pending]

theorem pending_blocks (a : Arena) (h : 0 < a.pendingRevives) : outcome a = .wait := by
  simp [outcome,h]

end Coop.Combat
