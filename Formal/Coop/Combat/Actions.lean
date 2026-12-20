import Coop.Combat.Catalog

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
  !ids.isEmpty && ids.Nodup &&
    match sk.target with
    | .oneAlly =>
      let multi := sk.program == .speedUp || sk.program == .revitalize ||
        sk.program == .powerful || sk.program == .shellParty
      ids.length ≤ (if multi then 3 else 1) && ids.all (allies.contains ·)
    | .fallen => ids.length == 1 && ids.all ((a.members team .dead).contains ·)
    | .oneFoe => ids.length == 1 && ids.all (foes.contains ·)
    | .allies => exactSet allies
    | .foes => exactSet foes
    | .unspecified => (sk.program == .recovery || sk.program == .mezzo) && ids.length == 1

structure Pool where
  /-- Count for this item ID only. -/
  stock : Nat := 0
  deriving DecidableEq, Repr

structure Cast where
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
  stanceAfter : Option Stance := none
  stains : Option (List Stain × List Stain) := none
  flushed : Option (Nat × Nat) := none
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
    let some price := sk.price | throw .invalidCost
    let free := c.overcharge && (sk.program == .light || sk.program == .rebirth || sk.program == .replayAttack)
    let cuts ← if free then pure [] else
      adjustments book .discount u u {mode := .skill,tags := c.tags}
    let some v := u.pay (if free then 0 else discounted price cuts) | throw .invalidCost
    return (v,c.pool,gauge,[])

def Program.damages (p : Program) : Bool :=
  [.shot,.tsunami,.shift,.fire,.damageOnly,.criticalCharge,.lightningBreak,
   .omen,.firing,.wave,.finalPath,.shadowMark,.strip,.phantom,.spark,.replayAttack].contains p

def Program.needsContact (p : Program) : Bool :=
  [.spark,.omen,.finalPath,.shadowMark,.shot,.tsunami].contains p

/-- A qualifying contact is necessary for the guarded effect. It never
proves that an attempted Break succeeded. -/
def qualifies (index : Nat) (h : Hit) : Bool :=
  h.actionEffect == some index && h.connected == some true

theorem guarded_contact {index h} (ok : qualifies index h = true) :
    h.actionEffect = some index ∧ h.connected = some true := by
  simpa [qualifies] using ok

def maskOp : Mask → Op
  | .agile => .agile | .balanced => .balanced | .heavy => .heavy
  | .caster => .caster | .almighty => .almighty

def stanceOp : Stance → Op
  | .none => .stanceless | .offensive => .offensive
  | .defensive => .defensive | .virtuose => .virtuose

/-- Resource updates are driven by confirmed events, with no random draw
or assumption about a character's current bestial wheel or stain slots. -/
def resources (sk : Skill) (c : Cast) : Except Err (List Event × List Event) := do
  let mut pre := []
  let mut post := []
  let i := c.actor
  if sk.evidence.calls.contains "GenerateStainsFromSkill" then
    let some (used,made) := c.stains | throw .missingBranch
    if !used.isEmpty then
      if !c.overcharge || !sk.evidence.calls.contains "TryConsumeOverchargeStainsFromSkill" then
        throw .stale
      pre := [.consume i used]
    post := made.map (Event.generateStain i ·)
  if sk.evidence.calls.contains "AddMeterFromSkill" then
    let some mask := c.maskAfter | throw .missingBranch
    post := post ++ [.effect i i (maskOp mask) 1]
  if sk.program == .spark || sk.program == .phantom then
    let some stance := c.stanceAfter | throw .missingBranch
    post := post ++ [.effect i i (stanceOp stance) 1]
  if [.omen,.wave,.firing].contains sk.program then
    let some (sun,moon) := c.flushed | throw .missingBranch
    post := post ++ [.effect i i .sun sun,.effect i i .moon moon]
  return (pre,post)

/-- Emit one ordered program. A host-supplied final hit is mandatory for
each damage slot. A QTE coefficient alone does not determine HP loss. -/
def program (a : Arena) (team : Team) (sk : Skill) (c : Cast) (q : Nat) :
    Except Err (List Event) := do
  let src := c.actor
  let all := fun op n => c.targets.map fun i => Event.effect src i op n
  let self := fun op n => Event.effect src src op n
  let n := sk.value
  let damageSkill := sk.program.damages
  if !damageSkill && !c.hits.isEmpty then throw .stale
  let mut hits := []
  if damageSkill then
    if c.hits.length != n*c.targets.length then throw .missingBranch
    for target in c.targets do
      let group := c.hits.filter (fun h => h.source == src && h.target == target)
      if group.length != n then throw (.missingDamage src target)
      if let some k := sk.triggerEffect then
        let indices := group.filterMap (·.hit.actionEffect)
        if indices.length != n || !indices.contains k then throw .missingBranch
        if !indices.Nodup then throw .stale
    let mut seen : List Actor := []
    for h in c.hits do
      if (sk.program.needsContact || sk.triggerEffect.isSome) && h.hit.connected.isNone then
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
      if sk.program == .wave then
        seen := h.target :: seen
        if seen.count h.target == n then hits := .effect src h.target .clearForetell 1 :: hits
      if h.hit.connected == some true then
        if sk.program == .omen then hits := .effect src h.target .foretell 2 :: hits
        if sk.program == .finalPath then hits := .effect src h.target .foretell 10 :: hits
        if sk.program == .spark then
          hits := .effect src h.target .burn (if c.overcharge then 5 else 3) :: hits
      if sk.program == .criticalCharge && h.hit.criticalHit.isNone then throw .missingBranch
      if sk.program == .lightningBreak && h.hit.brokeTarget.isNone then throw .missingBranch
      if h.hit.criticalHit == some true then
        hits := .signal src h.target .skillCritical :: .signal src h.target .critical :: hits
        if sk.program == .criticalCharge then
          let some bonus := sk.bonus | throw .unverified
          hits := self .addCharge bonus :: hits
      if h.hit.brokeTarget == some true then
        hits := .signal src h.target .breakEnemy :: .effect src h.target .breakTarget 1 :: hits
        if sk.program == .lightningBreak then
          let some bonus := sk.bonus | throw .unverified
          hits := self .addCharge bonus :: hits
    hits := hits.reverse
  let connected := c.hits.filter (·.hit.connected == some true)
  let onContact := fun op amount =>
    (connected.map Strike.target).eraseDups.map (fun id => Event.effect src id op amount)
  match sk.program with
  | .native => throw .unverified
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
  | .energy => return all .ap n ++ [.signal src src .item]
  | .shot => return if sk.triggerEffect.isSome then hits else hits ++ onContact .mark 1
  | .tsunami => return hits ++ onContact .slow 3
  | .omen | .finalPath | .firing | .spark | .wave => return hits
  | .shadowMark =>
    let some last := c.hits.getLast? | throw .missingBranch
    if last.hit.connected == some true then return hits ++ all .mark 1 ++ all .foretell 3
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

def project (book : Book) (a : Arena) (sk : Skill) (c : Cast) (q fuel : Nat) :
    Except Err (Arena × Pool) := do
  if sk.conflict || sk.program == .native then throw .unverified
  if !sk.qte && q != 0 then throw .unmatchedPrompt
  let u ← a.get c.actor
  if !legalTargets a u.team sk c.targets then throw .invalidTarget
  if sk.target == .unspecified && c.targets != [c.actor] then throw .invalidTarget
  if [.criticalCharge,.lightningBreak,.powerful,.recovery].contains sk.program &&
      u.style.chargeCap.isNone then throw .missingBranch
  -- An equipped conditional callback cannot be silently lost if the caller
  -- omitted a per-hit observation on another skill.
  for id in u.equipped do
    if let some r := book[id]?.join then
      if (r.trigger == .critical || r.trigger == .skillCritical) &&
          c.hits.any (·.hit.criticalHit.isNone) then throw .missingBranch
      if r.trigger == .breakEnemy && c.hits.any (·.hit.brokeTarget.isNone) then throw .missingBranch
  let (v,pool,gauge,spent) ← charge book u sk c a.gauge
  let (pre,post) ← resources sk c
  let effects ← program a u.team sk c q
  let start := a.put c.actor {v with activeSkill := true}
  let healing := [.light,.revitalize,.tree,.recovery].contains sk.program
  let castSignals := if sk.cost == .gradient then [Event.signal c.actor c.actor .gradientCast] else []
  let afterCast := if healing then [Event.signal c.actor c.actor .healingSkill] else []
  let settled ← resolve book fuel {start with gauge}
    (spent ++ pre ++ effects ++ post ++ castSignals ++ afterCast ++ [.finishSkill c.actor])
  return (settled,pool)

def playSkill (cat : Catalog) (id : Nat) (a : Arena) (c : Cast) (s : Room.State)
    (l : Log) (windows : List Window) (cues : List Cue) (fuel : Nat) :
    Except Err (Log × Arena × Pool) := do
  let some sk := cat.skills[id]? | throw .unverified
  if sk.qte == windows.isEmpty then throw .unmatchedPrompt
  let (next,q) ← combo s l c.actor windows cues
  let (b,pool) ← project cat.book a sk c q fuel
  return (next,b,pool)

theorem native_blocked (book a sk c q fuel) (unknown : sk.program = Program.native) :
    project book a sk c q fuel = .error .unverified := by
  simp [project,unknown,bind,Except.bind]

end Coop.Combat
