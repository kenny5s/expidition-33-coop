import Coop.Combat.Monoco

/-! Action projections. Host facts include resource mode, ordered targets,
final per-hit damage, overcharge and character-specific prerequisites.
A projection never authorizes writing the result back to Unreal. -/
namespace Coop.Combat
open Prompts

structure Cue where
  expected : Window
  batch : Batch
  sender : Room.PC
  now : Nat

/-- Defense and attack both cross the existing authenticated commit gate. -/
def receive (s : Room.State) (l : Log) (c : Cue) : Option Log :=
  if c.batch.id.window = c.expected then commit s l c.batch c.sender c.now else none

theorem receive_safe {s l c next} (ok : receive s l c = some next) :
    c.batch.id.window = c.expected ∧ c.expected.closes ≤ c.now ∧
    c.batch.pending = [] ∧ c.batch.interrupted = false ∧ next.serial = l.serial + 1 := by
  unfold receive at ok
  split at ok
  · rename_i h
    obtain ⟨cl,p,i⟩ := no_early_counter ok
    exact ⟨h,h ▸ cl,p,i,(committed ok).2.1⟩
  · contradiction

def grade (s : Room.State) (l : Log) (actor : Actor) (c : Cue) : Except Err (Log × Nat) := do
  let .attack who button := c.expected.prompt | throw .unmatchedPrompt
  if who != actor then throw .unmatchedPrompt
  let some next := receive s l c | throw .pending
  match result s (c.batch.answers s) (.hero who) with
  | some (.strike pressed) => if pressed == button then return (next,1) else throw .unmatchedPrompt
  | some .closed => return (next,0)
  | _ => throw .pending

def combo (s : Room.State) (l : Log) (actor : Actor) (windows : List Window)
    (cues : List Cue) : Except Err (Log × Nat) := do
  if windows != cues.map Cue.expected || !windows.Nodup then throw .unmatchedPrompt
  let mut successes := 0
  let mut log := l
  for c in cues do
    let (next,n) ← grade s log actor c
    successes := successes + n
    log := next
  return (log,successes)

def legalTargets (a : Arena) (team : Team) (sk : Skill) (ids : List Actor) : Bool :=
  let allies := a.members team
  let foes := a.members team.other
  let exactSet := fun xs : List Nat => ids.length == xs.length && ids.all (xs.contains ·)
  let target := match sk.program with
    | .healingTint => Target.oneAlly
    | .reviveTint => .fallen
    | _ => sk.target
  !ids.isEmpty && ids.Nodup &&
    match target with
    | .oneAlly =>
      let multi := sk.program == .speedUp || sk.program == .revitalize ||
        sk.program == .powerful || sk.program == .versoPower || sk.program == .shellParty || sk.program == .guardUp ||
        sk.program == .trumpet || sk.program == .orphelin
      ids.length ≤ (if multi then 3 else 1) && ids.all (allies.contains ·)
    | .fallen => ids.length == 1 && ids.all ((a.members team .dead).contains ·)
    | .oneFoe => ids.length == 1 && ids.all (foes.contains ·)
    | .allies => exactSet allies
    | .foes => exactSet foes
    | .unspecified => [.recovery,.mezzo,.versoRecovery,.overcharge,.lastChance].contains sk.program && ids.length == 1

structure Pool where
  /-- Count for this item ID only. -/
  stock : Nat := 0
  deriving DecidableEq, Repr

inductive Forced | prepare | release | cancel deriving DecidableEq, Repr

structure Cast where
  healingTag : Option Bool := none
  forced : Option Forced := none
  /-- Native boss and archetype decisions for execution skills. -/
  targetBoss : Option Bool := none
  executionEligible : Option Bool := none
  /-- Burden recreates instances with copied duration. Host supplies the
  resulting stack counts and the transfer order. -/
  transfers : Option (List (Actor × Condition)) := none
  exactRank : Option Rank := none
  actor : Actor
  targets : List Actor
  overcharge : Bool := false
  hits : List Strike := []
  pool : Pool := {}
  tags : Tags := {}
  /-- Powerful uses ordinary successes only. Require the host's split. -/
  perfectCount : Option Nat := none
  /-- Whether refreshing the current stance emits a switch notification. -/
  refreshNotifies : Option Bool := none
  /-- Engine-resolved wheel and stance transitions, and actual resource
  deltas. An empty list is an observation, distinct from no observation. -/
  maskAfter : Option Mask := none
  maskReport : MaskReport := {}
  /-- Explicit character selected by the native item handler. Required for the
  six Tint rows whose raw targeting enum disagrees with their action. -/
  itemRecipient : Option Actor := none
  canRecover : Option Bool := none
  stanceAfter : Option Stance := none
  stains : Option (List Stain × List Stain) := none
  /-- Gross queued or direct charge additions, before gear. -/
  flushed : Option (Nat × Nat) := none
  resolvedHits : Option Nat := none
  foretellTargets : Option (List Actor) := none
  apOrder : Option (List Actor) := none
  sharedBuffs : Option (List Status) := none
  observedAP : Option Nat := none
  deriving Repr

def charge (book : Book) (u : Fighter) (sk : Skill) (c : Cast) (gauge : Option Gauge) :
    Except Err (Fighter × Pool × Option Gauge × List Event) := do
  if !u.alive || u.activeSkill then throw .invalidLife
  match sk.cost with
  | .item =>
    if c.pool.stock == 0 then throw .invalidCost
    return (u,{stock := c.pool.stock-1},gauge,[])
  | .gradient =>
    let some cost := sk.price | throw .invalidCost
    let some paid := gauge.bind (·.spend cost) | throw .invalidCost
    let spent := List.replicate cost (Event.signal c.actor c.actor .gradientSpent)
    return (u,c.pool,some paid,spent)
  | .ap =>
    let price := if sk.program == .cleanDark && sk.price.isNone then c.observedAP else sk.price
    let some price := price | throw .invalidCost
    let price ← stancePrice sk.program u price
    let override ← if sk.program == .phantomStars then do
      let some exact := c.exactRank | throw .missingBranch
      let some meter := u.style.meter | throw .missingBranch
      pure (meter.rank == exact)
    else pure c.overcharge
    let price := if override then sk.costOverride.getD price else price
    let free := c.overcharge && (sk.program == .light || sk.program == .rebirth || sk.program == .replayAttack)
    let cuts ← if free then pure [] else
      adjustments book .discount u u {mode := .skill,tags := c.tags}
    let some v := u.pay (if free then 0 else discounted price cuts) | throw .invalidCost
    return (v,c.pool,gauge,[])

def Program.scielDamage (p : Program) : Bool :=
  [.doom,.endSlice,.weaver,.harvest,.plentiful,.sealedFate,.searing,.bringer,.sweep,
    .dance,.delayed,.focus,.grim,.drop,.absorption,.sacrifice].contains p

def Program.damages (p : Program) : Bool :=
  p.monocoDamage || p.maelleDamage || p.luneDamage || p.scielDamage || [.shot,.tsunami,.shift,.fire,.damageOnly,.criticalCharge,.lightningBreak,
   .unleash,.oldLight,.angels,.endBringer,.blitz,.fromFire,
   .versoCritical,.versoBreak,.quick,.defiant,.cleanseSelf,.lightHolder,.phantomStars,.steeled,
   .omen,.firing,.wave,.finalPath,.shadowMark,.strip,.phantom,.spark,.replayAttack].contains p

def Program.needsContact (p : Program) : Bool :=
  p.scielDamage || [.unleash,.angels,.endBringer,.blitz,.fromFire,.spark,.omen,.finalPath,.shadowMark,.shot,.tsunami,.defiant,.versoCritical,.versoBreak,.quick,.phantomStars].contains p

/-- A qualifying contact is necessary for the guarded effect. It never
proves that an attempted Break succeeded. -/
def qualifies (index : Nat) (h : Hit) : Bool :=
  h.actionEffect == some index && h.connected == some true

theorem guarded_contact {index h} (ok : qualifies index h = true) :
    h.actionEffect = some index ∧ h.connected = some true := by
  simpa [qualifies] using ok

/-- Exact rational coefficients at the damage-builder boundary. Neither
function supplies the final HP deduction. The full-charge switch is opaque
in the extracted expressions, so its selected value is an explicit input. -/
def unleashRatio (u : Fighter) (q : Nat) (fullBonus : Option Bool) : Except Err (Nat × Nat) := do
  let some cap := u.style.chargeCap | throw .missingBranch
  let some boosted := fullBonus | throw .missingBranch
  if cap == 0 || u.style.charges > cap || (boosted && u.style.charges != cap) then throw .stale
  return (3 * (10+q) * (5+u.style.charges) * (if boosted then 5 else 4),400)

def oldLightRatio (u : Fighter) : Nat × Nat :=
  (3*u.maxHP + 5*u.hp,10*u.maxHP)

theorem old_light_bounds (u : Fighter) (ok : u.hp ≤ u.maxHP) :
    3*u.maxHP ≤ (oldLightRatio u).1 ∧ (oldLightRatio u).1 ≤ 8*u.maxHP := by
  unfold oldLightRatio
  simp only
  omega

/-- Resource updates are driven by confirmed events, with no random draw
or assumption about a character's current bestial wheel or stain slots. -/
def resources (book : Book) (u : Fighter) (sk : Skill) (c : Cast) : Except Err (List Event × List Event) := do
  let mut pre := []
  let mut post := []
  let i := c.actor
  if sk.program == .genesis then
    let some (used,[]) := c.stains | throw .missingBranch
    if !genesisReady used then throw .invalidCost
    pre := [.consume i used]
  else if sk.program == .trick || sk.program == .mayhem then
    if c.stains != some ([],[]) || c.overcharge then throw .stale
  else if sk.evidence.calls.contains "GenerateStainsFromSkill" then
    let some (used,made) := c.stains | throw .missingBranch
    if c.overcharge && used.isEmpty && sk.character == "Lune" then throw .invalidCost
    if !used.isEmpty then
      if !c.overcharge || !sk.evidence.calls.contains "TryConsumeOverchargeStainsFromSkill" then
        throw .stale
      pre := [.consume i used]
    post := made.map (Event.generateStain i ·)
    if sk.program == .electrify && c.overcharge then post := .generateStain i .light :: post
    if !used.isEmpty && [.light,.revitalize,.rebirth].contains sk.program then
      post := post ++ [.signal i i .overchargedHeal]
  if let some mask := sk.wheel then
    let has := fun op => u.equipped.any fun id => (book[id]?.join).any (·.op == op)
    let delta ← stepDelta mask.advance (has .longerStep) (has .randomStep) c.maskReport.randomStep
    post := post ++ [.wheelStep i delta]
    if c.overcharge then post := post ++ [.signal i i .upgraded]
  if sk.program == .mighty then post := post ++ [.effect i i .almighty 1]
  if sk.character == "Sciel" then
    let some (sun,moon) := c.flushed | throw .missingBranch
    let some isSun := c.tags.sunSkill | throw .missingBranch
    let some isMoon := c.tags.moonSkill | throw .missingBranch
    if isSun && isMoon then throw .stale
    let affinity := if isSun || isMoon then some isSun else none
    post := post ++ [.finishCycle i affinity sun moon]
  return (pre,post)

/-- Validate the host's actually executed hit sequence. An all-enemies
target selector can be a draw pool rather than a fan-out per hit. -/
def scielTargets (a : Arena) (team : Team) (sk : Skill) (c : Cast) : Except Err Unit := do
  let ids := c.hits.map Strike.target
  if c.hits.any (·.source != c.actor) then throw .invalidActor
  match sk.program with
  | .bringer =>
    if ids.length != 10 || !ids.all (c.targets.contains ·) then throw .invalidTarget
    let some rolls := c.foretellTargets | throw .missingBranch
    if rolls.length != (c.hits.filter (·.hit.connected == some true)).length ||
        !rolls.all (c.targets.contains ·) then throw .stale
  | .searing =>
    let [main] := c.targets | throw .invalidTarget
    let others := ((a.members team.other).erase main).filter fun i =>
      a.roster[i]?.any (·.has .burning)
    if ids.head? != some main || !ids.Nodup || ids.length != others.length+1 ||
        !(ids.drop 1).all (others.contains ·) then throw .invalidTarget
  | .sweep | .sealedFate =>
    let some count := c.resolvedHits | throw .missingBranch
    let maxHits := if sk.program == .sweep then 6 else 7
    if count < sk.value || count > maxHits || ids.length != count ||
        !ids.all (c.targets.contains ·) then throw .stale
  | _ => throw .unverified

/-- The historical End Slice coefficient is per battle, not the target's
current Foretell count. Final HP damage still comes from the host. -/
def endSliceRatio (cycle : Cycle) : Nat × Nat := (10*(5+cycle.consumed),5)

def scielFinish (a : Arena) (team : Team) (sk : Skill) (c : Cast)
    (hits : List Event) : Except Err (List Event) := do
  let src := c.actor
  let targets := c.targets
  let onAll := fun op n => targets.map (fun i => Event.effect src i op n)
  let connected := c.hits.any (·.hit.connected == some true)
  match sk.program with
  | .allSet => return targets.flatMap fun t =>
      [.effect src t .powerful 3,.effect src t .rush 3,.effect src t .shell 3]
  | .fortunefury => return onAll .fury 1
  | .cleanDark =>
    let [target] := targets | throw .invalidTarget
    let u ← a.get target
    let some copy := c.sharedBuffs | throw .missingBranch
    if !copy.Nodup then throw .stale
    let mut events := onAll .cleanse 1
    for tag in copy do
      if !u.has tag then throw .stale
      let op ← match tag with
        | .powerful => pure Op.powerful | .rush => pure .rush
        | .shell => pure .shell | .regen => pure .regen
        | _ => throw .missingBranch
      events := events ++ ((a.members team).erase target).map fun j => .effect src j op 3
    return events
  | .sacrifice =>
    return ((a.members team).erase src).map (fun i => .effect src i .setOne 1) ++ hits
  | .weaver =>
    if !connected then return hits
    let [chosen] := targets | throw .invalidTarget
    let count := (← a.get chosen).stacks .foretell
    let spread := ((a.members team.other).erase chosen).map (fun i => Event.effect src i .skillForetell count)
    return hits ++ spread ++ [.effect src src .play 1]
  | .delayed | .dance =>
    let extra := if sk.program == .dance then [Event.effect src src .extendTime 1] else []
    let reward := if sk.program == .delayed then Reward.delay else .plain
    let consume := if connected then targets.map (fun i => Event.collect src i none reward) else []
    return hits ++ consume ++ extra
  | .plentiful =>
    if a.harvestPool != 0 then throw .stale
    if !connected then return hits
    let some order := c.apOrder | throw .missingBranch
    return hits ++ [.distribute src order]
  | _ => return hits

/-- Emit one ordered program. A host-supplied final hit is mandatory for
each damage slot. A QTE coefficient alone does not determine HP loss. -/
def program (book : Book) (a : Arena) (team : Team) (sk : Skill) (c : Cast) (q : Nat) :
    Except Err (List Event) := do
  let src := c.actor
  let all := fun op n => c.targets.map fun i => Event.effect src i op n
  let self := fun op n => Event.effect src src op n
  let n := sk.value
  let ts := talents book (← a.get src)
  if sk.program.monocoDamage || sk.program.monocoSupport then
    return ← monocoProgram a sk src c.targets c.hits q c.perfectCount c.overcharge c.maskReport
  if sk.program.maelleDamage || [.lastChance,.egide,.guardUp].contains sk.program then
    return ← maelleProgram book a sk src c.targets c.hits q c.perfectCount c.overcharge c.executionEligible c.targetBoss
  if sk.program.luneDamage || sk.program == .storm then
    return ← luneProgram a sk src c.targets c.hits q c.overcharge
  let damageSkill := sk.program.damages
  if !damageSkill && !c.hits.isEmpty then throw .stale
  let mut hits := []
  if damageSkill then
    let special := [Program.searing,.bringer,.sweep,.sealedFate].contains sk.program
    if special then scielTargets a team sk c
    else if c.hits.length != n*c.targets.length then throw .missingBranch
    if sk.program == .doom && c.hits.map (·.hit.actionEffect) != [some 0,some 1,some 2] then
      throw .missingBranch
    for target in (if special then [] else c.targets) do
      let group := c.hits.filter (fun h => h.source == src && h.target == target)
      if group.length != n then throw (.missingDamage src target)
      if sk.program == .oldLight && group.map (·.hit.actionEffect) != (List.range n).map some then
        throw .missingBranch
      if let some k := sk.triggerEffect then
        let indices := group.filterMap (·.hit.actionEffect)
        if indices.length != n || !indices.contains k then throw .missingBranch
        if !indices.Nodup then throw .stale
    let mut seen : List Actor := []
    let mut touched := false
    let mut rolls := c.foretellTargets.getD []
    let mut position := 0
    let mut pending : Option (Actor × Nat) := none
    for h in c.hits do
      position := position + 1
      if ts.contains .onFourth then
        let some frame := h.hit.frame | throw .missingBranch
        if let some (target,prev) := pending then
          if frame < prev then throw .stale
          if prev != frame then
            hits := .fourth src target prev :: hits
            pending := none
        if h.hit.connected == some true && pending.isNone then pending := some (h.target,frame)
      if (sk.program.needsContact || sk.triggerEffect.isSome || ts.contains .onFourth || ts.contains .sunMax) && h.hit.connected.isNone then
        throw .missingBranch
      if let some k := sk.triggerEffect then
        if h.hit.brokeTarget == some true && !qualifies k h.hit then throw .stale
      if !h.hit.consistent then throw .stale
      if sk.evidence.calls.contains "TryPerformBreakStun" && h.hit.brokeTarget.isNone then
        throw .missingBranch
      if sk.program == .firing then hits := .effect src h.target .loseForetell 1 :: hits
      hits := Event.hit h :: hits
      if let some k := sk.triggerEffect then
        if sk.program == .shot && qualifies k h.hit then hits := .effect src h.target .mark 1 :: hits
      if sk.program == .oldLight && c.overcharge then hits := self .ap 2 :: hits
      if sk.program == .phantomStars then
        seen := h.target :: seen
        if h.hit.brokeTarget == some true && seen.count h.target != n then throw .stale
      if sk.program == .wave then
        seen := h.target :: seen
        if seen.count h.target == n then hits := .effect src h.target .clearForetell 1 :: hits
      -- Dark Absorption calls ConsumeForetell unconditionally. Only the
      -- later party heal is gated on the stored HasHit result.
      if sk.program == .absorption then
        let reward := if h.hit.connected == some true then Reward.absorb else .plain
        hits := .collect src h.target none reward :: hits
      if h.hit.connected == some true then
        if ts.contains .sunMax && c.tags.sunSkill == some true then
          hits := .effect src h.target .foretell 10 :: hits
        if [.sweep,.sealedFate].contains sk.program && h.hit.criticalHit.isNone then throw .missingBranch
        if sk.program == .sweep then
          hits := .effect src h.target .skillForetell (if h.hit.criticalHit == some true then 2 else 1) :: hits
        if sk.program == .sealedFate && h.hit.criticalHit == some false then
          hits := .collect src h.target (some 1) .plain :: hits
        if sk.program == .doom then
          let debuff := if position == 1 then Op.powerless else if position == 2 then .defenseless else .slow
          hits := .effect src h.target debuff 3 :: hits
        if sk.program == .bringer then
          let id :: rest := rolls | throw .missingBranch
          rolls := rest
          hits := .effect src id .skillForetell 1 :: hits
        if sk.program == .focus then hits := .effect src h.target .focus 1 :: hits
        if sk.program == .searing then hits := .effect src h.target .skillForetell 5 :: hits
        if [.grim,.drop,.sacrifice].contains sk.program then hits := .collect src h.target none .plain :: hits
        if sk.program == .harvest then hits := .collect src h.target none .harvest :: hits
        if sk.program == .plentiful then hits := .collect src h.target none .pool :: hits
        if sk.program == .unleash then hits := self .resetCharges 1 :: hits
        if sk.program == .angels then hits := self .addPerfection 1 :: hits
        if sk.program == .fromFire then hits := .checkBurn src h.target :: hits
        if sk.program == .endBringer && c.overcharge && !touched then
          hits := .effect src h.target .extendStun 1 :: hits
          touched := true
        if sk.program == .quick && c.overcharge then hits := self .addPerfection 10 :: hits
        if sk.program == .omen then hits := .effect src h.target .skillForetell 2 :: hits
        if sk.program == .finalPath then hits := .effect src h.target .skillForetell 10 :: hits
        if sk.program == .spark then
          hits := .effect src h.target .burn (if c.overcharge then 5 else 3) :: hits
      if [.criticalCharge,.versoCritical].contains sk.program && h.hit.criticalHit.isNone then throw .missingBranch
      if sk.program == .lightningBreak && h.hit.brokeTarget.isNone then throw .missingBranch
      if h.hit.criticalHit == some true then
        hits := .signal src h.target .skillCritical :: .signal src h.target .critical :: hits
        if sk.program == .versoCritical then
          let some bonus := sk.bonus | throw .unverified
          hits := self .addPerfection bonus :: hits
        if sk.program == .criticalCharge then
          let some bonus := sk.bonus | throw .unverified
          hits := self .addCharge bonus :: hits
      if h.hit.brokeTarget == some true then
        hits := .signal src h.target .breakEnemy :: .effect src h.target .breakTarget 1 :: hits
        if sk.program == .versoBreak then hits := self .setRank 5 :: hits
        if sk.program == .lightningBreak then
          let some bonus := sk.bonus | throw .unverified
          hits := self .addCharge bonus :: hits
    if let some (target,prev) := pending then hits := .fourth src target prev :: hits
    hits := hits.reverse
  let connected := c.hits.filter (·.hit.connected == some true)
  let onContact := fun op amount =>
    (connected.map Strike.target).eraseDups.map (fun id => Event.effect src id op amount)
  match sk.program with
  | .burningLight | .balletCharm | .mortar | .breakPoint | .relentless | .chevalB | .chevalPierce
  | .chevalIce | .enfeeble | .angry | .fromVoid | .wing | .demineur | .echassier | .spear | .flying
  | .gault | .glaise | .wrecking | .hammer | .bloodSword | .hexga | .jar | .lamp | .estoc | .luster
  | .mighty | .vendange | .obscur | .orphelin | .freshAir | .fireShots | .slam | .bonk | .sapling
  | .thunderEstoc | .thunderThrows | .trumpet
  | .rulesBreak | .canvas | .degagement | .egide | .flurry | .rise | .fleuret | .gommage | .guardUp
  | .memoire | .invigorate | .lastChance | .momentum | .switchAttack | .payback | .percee
  | .pyrolyse | .rain | .revenge | .stendhal | .ballet
  | .native | .electrify | .lightningDance | .thunderfall | .genesis | .trick | .mayhem | .skyBreak
  | .rage | .hell | .wildfire | .iceGust | .immolation | .rockSlide | .thermal
  | .storm | .quake | .typhoon => throw .unverified
  | .allSet | .fortunefury | .cleanDark | .doom | .endSlice | .weaver | .harvest | .plentiful
  | .sealedFate | .searing | .bringer | .sweep | .dance | .delayed | .focus | .grim | .drop
  | .absorption | .sacrifice => scielFinish a team sk c hits
  | .unleash | .oldLight => return hits
  | .angels => return hits ++ [self .aureole 1]
  | .endBringer => return hits
  | .blitz =>
    let [h] := c.hits | throw .missingBranch
    let victim ← a.get h.target
    if victim.hp*10 < victim.maxHP then
      let some eligible := c.executionEligible | throw .missingBranch
      if eligible && h.hit.connected == some true && (damage victim h.hit).2 != .lethal then
        throw .missingBranch
    return hits ++ [self .play 1]
  | .fromFire =>
    if a.burningContact.isSome then throw .stale
    return hits ++ [.finishFire src]
  | .burden =>
    let some moved := c.transfers | throw .missingBranch
    let mut expected := []
    for i in c.targets.erase src do
      let donor ← a.get i
      for condition in donor.statuses do
        if negative condition.tag then expected := (i,condition.tag) :: expected
    if expected.isEmpty then throw .invalidTarget
    let actual := moved.map fun entry => (entry.1,entry.2.tag)
    if !actual.Nodup || expected.length != actual.length || !expected.all (actual.contains ·) then
      throw .stale
    return (moved.map (fun entry => Event.transfer entry.1 src entry.2)) ++ [self .raiseRank 1]
  | .versoCritical | .versoBreak | .quick | .phantomStars | .steeled => return hits
  | .cleanseSelf => return self .cleanse 1 :: hits
  | .defiant =>
    let some last := c.hits.getLast? | throw .missingBranch
    let mark := if last.hit.connected == some true then all .mark 1 else []
    return hits ++ mark ++ [self .defiantCost 1]
  | .lightHolder =>
    return hits ++ (if c.overcharge then [self .ap 2] else []) ++ [self .raiseRank 1]
  | .leadership =>
    if q > 2 then throw .unmatchedPrompt
    let others := c.targets.erase src
    if others.isEmpty then throw .invalidTarget
    let amount := n + q + (if c.overcharge then 1 else 0)
    return self .lowerRank 1 :: others.map fun i => .effect src i .ap amount
  | .overcharge => return [self .setOne 1,self .setRank 4,self .ap 9]
  | .versoRecovery =>
    if q > 2 then throw .unmatchedPrompt
    return [self .heal (if c.overcharge then 100 else n),self .addPerfection q,self .cleanse 1]
  | .versoPower =>
    let some perfect := c.perfectCount | throw .missingBranch
    if q > 2 || perfect > q then throw .unmatchedPrompt
    if c.targets.length != min (a.members team).length (1+q-perfect) then throw .invalidTarget
    return all .powerful (if c.overcharge then 5 else n) ++ [self .addPerfection perfect]
  | .light =>
    if q > 4 then throw .unmatchedPrompt
    return all .heal (n+5*q) ++ all .cleanse 1
  | .rebirth =>
    if q > 4 then throw .unmatchedPrompt
    return all .revive (n+10*q) ++ all .ap 2
  | .revitalize =>
    if q > 2 then throw .unmatchedPrompt
    return all .heal (n+10*q) ++ (if c.overcharge then all .regen 3 else [])
  | .phoenix =>
    if q > 2 then throw .unmatchedPrompt
    return all .burn 10 ++ (a.members team .dead).map fun i => .effect src i .revive (n+10*q)
  | .energy => return all .ap n ++ c.targets.map (fun t => .signal src t .energyTint) ++ [.signal src src .item]
  | .healingTint | .reviveTint =>
    let [t] := c.targets | throw .invalidTarget
    if sk.program == .healingTint then
      let some allowed := c.canRecover | throw .missingBranch
      if !allowed then throw .unverified
    let op := if sk.program == .reviveTint then Op.revive else .heal
    let sig := if sk.program == .reviveTint then Signal.reviveTint else .healthTint
    return [.effect src t op n,.signal src t sig,.signal src src .item]
  | .shot => return if sk.triggerEffect.isSome then hits else hits ++ onContact .mark 1
  | .tsunami => return hits ++ onContact .slow 3
  | .omen | .finalPath | .firing | .spark | .wave => return hits
  | .shadowMark =>
    let some last := c.hits.getLast? | throw .missingBranch
    if last.hit.connected == some true then return hits ++ all .mark 1 ++ all .skillForetell 3
    return hits
  | .strip => return all .clearShields 1 ++ hits
  | .phantom => return hits ++ [self .grantGradient 35]
  | .replayAttack => return hits ++ [self .play 1]
  | .shellParty => return all .shell n ++ (if c.overcharge then all .shield 1 else [])
  | .perfectShield =>
    let some perfect := c.perfectCount | throw .missingBranch
    if perfect > 1 || perfect > q then throw .unmatchedPrompt
    return all .shield (n+perfect) ++ (if c.overcharge then all .ap 2 else [])
  | .partyAP =>
    if q > 2 then throw .unmatchedPrompt
    let amount := n + q + (if c.overcharge then 1 else 0)
    return (a.members team).map fun id => .effect src id .ap amount
  | .shift =>
    if q > 2 then throw .unmatchedPrompt
    return hits ++ [self .ap (1+q+(if c.overcharge then 1 else 0))]
  | .fire =>
    let burning := c.targets.any fun i => a.roster[i]?.any (·.has .burning)
    return hits ++ (if burning then [self .heal 20] else [])
  | .damageOnly | .criticalCharge | .lightningBreak => return hits
  | .recovery =>
    if q > 2 then throw .unmatchedPrompt
    return [self .heal n,self .addCharge q,self .cleanse 1]
  | .powerful =>
    let some perfect := c.perfectCount | throw .missingBranch
    if q > 2 || perfect > q then throw .unmatchedPrompt
    return all .powerful n ++ [self .addCharge (q-perfect)]
  | .mezzo =>
    let some notify := c.refreshNotifies | throw .missingBranch
    if q > 2 then throw .unmatchedPrompt
    let u ← a.get src
    let entered := match u.style.stance with
      | .none => []
      | .offensive => [Event.signal src src .offensive]
      | .defensive => [Event.signal src src .defensive]
      | .virtuose => [Event.signal src src .virtuose]
    let changes := if notify then Event.signal src src .stanceChange :: entered else []
    return changes ++ [self .ap (n+q)]
  | .sanctuary => return all .shield n ++ all .regen 3
  | .tree => return all .cleanse 1 ++ all .heal n
  | .guardDown => return all .defenseless n
  | .intervention => return all .play 1 ++ all .ap n
  | .speedUp => return all .rush n

/-- Preparation charges AP once. The native next-turn callback supplies
the release or cancellation verdict, including any randomly chosen target. -/
def stage (book : Book) (a : Arena) (sk : Skill) (c : Cast) (u : Fighter)
    (q fuel : Nat) : Except Err (Arena × Pool) := do
  if sk.program != .steeled || !u.alive || u.activeSkill || !hasMeter u then throw .wrongPhase
  if !c.hits.isEmpty || q != 0 then throw .stale
  match c.forced,u.windup with
  | some .prepare,none =>
    if !legalTargets a u.team sk c.targets then throw .invalidTarget
    let (paid,pool,_,_) ← charge book u sk c a.gauge
    let ready := a.put c.actor {paid with windup := some .charging}
    return (← resolve book fuel ready [],pool)
  | some .cancel,some .ready =>
    let cleared := a.put c.actor {u with windup := none}
    return (← resolve book fuel cleared [],c.pool)
  | _,_ => throw .wrongPhase

def isRelease (u : Fighter) (c : Cast) : Bool :=
  u.alive && !u.activeSkill && u.windup == some .ready && c.forced == some .release

theorem no_early_release (u : Fighter) (c : Cast) (h : u.windup ≠ some .ready) :
    isRelease u c = false := by simp [isRelease,h]

def project (book : Book) (a : Arena) (sk : Skill) (c : Cast) (q fuel : Nat) :
    Except Err (Arena × Pool) := do
  if sk.program == .native then throw .unverified
  let tint := sk.program == .healingTint || sk.program == .reviveTint
  if sk.conflict != tint then throw .unverified
  if tint then
    let some selected := c.itemRecipient | throw .missingBranch
    if sk.cost != .item || c.targets != [selected] || ![30,65,100].contains sk.value then throw .stale
  else if c.itemRecipient.isSome then throw .stale
  if !a.revivals.isEmpty || a.pendingRevives > 0 || a.pendingAureole || a.fields.any (·.pending > 0) then throw .pending
  if !sk.qte && q != 0 then throw .unmatchedPrompt
  let u ← a.get c.actor
  if a.fields.any (fun f => f.holder == c.actor && f.kind == .rage) then throw .wrongPhase
  if sk.character == "Sciel" then
    if u.style.cycle.isNone then throw .missingBranch
  let c ← if let some spec := sk.wheel then do
    let some w := u.style.wheel | throw .missingBranch
    if u.style.mask != some w.mask || c.overcharge != spec.enhanced w then throw .stale
    if !sk.evidence.calls.contains "AddMeterFromSkill" then throw .unverified
    pure {c with tags.requiredMask := some spec.required}
  else pure c
  if sk.character == "Monoco" && sk.cost == .gradient && c.overcharge then throw .stale
  if sk.isMaelle && u.style.sinceTurn.isNone then throw .missingBranch
  if sk.character.endsWith "Verso" && !hasMeter u then throw .missingBranch
  if sk.program == .steeled then
    if c.forced != some .release then return ← stage book a sk c u q fuel
    if !isRelease u c then throw .wrongPhase
  else if c.forced.isSome || u.windup.isSome then throw .wrongPhase
  if !legalTargets a u.team sk c.targets then throw .invalidTarget
  if sk.target == .unspecified && c.targets != [c.actor] then throw .invalidTarget
  if [.unleash,.criticalCharge,.lightningBreak,.powerful,.recovery].contains sk.program &&
      u.style.chargeCap.isNone then throw .missingBranch
  -- An equipped conditional callback cannot be silently lost if the caller
  -- omitted a per-hit observation on another skill.
  for id in u.equipped do
    if let some r := book[id]?.join then
      if (r.trigger == .critical || r.trigger == .skillCritical) &&
          c.hits.any (·.hit.criticalHit.isNone) then throw .missingBranch
      if r.trigger == .breakEnemy && c.hits.any (·.hit.brokeTarget.isNone) then throw .missingBranch
  let (v,pool,gauge,spent) ← if sk.program == .steeled then
    pure ({u with windup := none},c.pool,a.gauge,[])
  else charge book u sk c a.gauge
  let (pre,post) ← resources book u sk c
  let effects ← program book a u.team sk c q
  -- Relentless Sword moves the wheel at action zero, even if the host
  -- subsequently interrupts the six-hit chain.
  let (effects,post) := if sk.program == .relentless then
    (effects.take 1 ++ post.take 1 ++ effects.drop 1,post.drop 1) else (effects,post)
  let override ← if sk.program == .mortar then do
    let [target] := c.targets | throw .invalidTarget
    let v ← a.get target
    pure (if v.has .mark then [Event.effect c.actor c.actor .almighty 1] else [])
  else pure []
  let switch ← if sk.isMaelle then
    stanceFinish a c.actor sk.program c.targets c.hits c.stanceAfter c.refreshNotifies
    else pure []
  let gradient := if sk.cost == .ap && u.style.stance == .defensive &&
      hasTechnique book u .gradient && u.ap > v.ap then
    [Event.effect c.actor c.actor .grantGradient (5*(u.ap-v.ap))] else []
  let v := if sk.character == "Lune" then
    {v with style.history := v.style.history.play c.overcharge (sk.program == .mayhem)} else v
  let v := if sk.wheel.isSome then
    {v with style.maskChain := if c.overcharge then v.style.maskChain+1 else 0} else v
  let v := if sk.program == .lamp then {v with style.lampCasts := v.style.lampCasts.map (·+1)} else v
  let start := a.put c.actor {v with activeSkill := true}
  let healing := [.light,.revitalize,.tree,.recovery,.versoRecovery].contains sk.program
  let castSignals := if sk.cost == .gradient then [Event.signal c.actor c.actor .gradientCast] else []
  let afterCast := if healing then [Event.signal c.actor c.actor .healingSkill] else []
  let tags ← if hasLifeRule book u .cure || hasLifeRule book u .healer then do
    let some tagged := c.healingTag | throw .missingBranch
    pure (if tagged then [Event.signal c.actor c.actor .healPre] else [])
  else pure []
  let settled ← resolve book fuel {start with gauge}
    (spent ++ gradient ++ tags ++ pre ++ effects ++ post ++ override ++ switch ++ castSignals ++ afterCast ++ [.finishSkill c.actor])
  if sk.wheel.isSome || sk.program == .mighty then
    let some mask := c.maskAfter | throw .missingBranch
    if (← settled.get c.actor).style.mask != some mask then throw .stale
  return (settled,pool)

def playSkill (cat : Catalog) (id : Nat) (a : Arena) (c : Cast) (s : Room.State)
    (l : Log) (windows : List Window) (cues : List Cue) (fuel : Nat) :
    Except Err (Log × Arena × Pool) := do
  let some sk := cat.skills[id]? | throw .unverified
  let prompt := sk.qte && (sk.program != .steeled || c.forced == some .release)
  if prompt == windows.isEmpty then throw .unmatchedPrompt
  let (next,q) ← combo s l c.actor windows cues
  let (b,pool) ← project cat.book a sk c q fuel
  return (next,b,pool)

theorem native_blocked (book a sk c q fuel) (unknown : sk.program = Program.native) :
    project book a sk c q fuel = .error .unverified := by
  simp [project,unknown,bind,Except.bind]

end Coop.Combat
