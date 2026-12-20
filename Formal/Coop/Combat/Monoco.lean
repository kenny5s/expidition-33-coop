import Coop.Combat.Maelle

/-! Monoco's native hit results, action indices, wheel movement and conditional effects.
The optional factors describe damage before rounding. Replay consumes final host values. -/
namespace Coop.Combat

def Program.monocoDamage (p : Program) : Bool :=
  [.burningLight,.balletCharm,.mortar,.breakPoint,.relentless,.chevalB,.chevalPierce,.chevalIce,
   .enfeeble,.angry,.fromVoid,.wing,.demineur,.echassier,.spear,.flying,.gault,.glaise,.wrecking,
   .hammer,.bloodSword,.hexga,.jar,.lamp,.estoc,.luster,.mighty,.vendange,.obscur,.fireShots,.slam,
   .bonk,.sapling,.thunderEstoc,.thunderThrows].contains p

def Program.monocoSupport (p : Program) := [.orphelin,.freshAir,.trumpet].contains p

structure MaskReport where
  /-- Completed damage actions in the native uninterrupted prefix, including misses. -/
  completed : Option Nat := none
  /-- Creation draws again to update its map, independently of the damage target. -/
  credited : Option (List Actor) := none
  /-- Signed host draw for the optional random advance passive. -/
  randomStep : Option Int := none
  /-- In recipient order. A boosted Trumpet draws twice without replacement. -/
  draws : List (Actor × List Status) := []
  /-- Native Break Bar value and maximum immediately before the Bonk bonus. -/
  beforeBonk : Option (Nat × Nat) := none
  /-- Which allies passed Fresh Air's native healing check. -/
  recoverable : Option (List Actor) := none
  deriving Repr

def stepDelta (base : Nat) (longer random : Bool) (draw : Option Int) : Except Err Int := do
  if random != draw.isSome then throw .missingBranch
  let n := draw.getD 0
  if n < -3 || n > 3 then throw .stale
  -- Two OverrideAddMeter callbacks can overwrite one another. Their native
  -- composition requires a separate observation.
  if longer && random then throw .unverified
  return Int.ofNat base + (if longer then 1 else 0) + n

theorem no_random_guess (base longer) :
    stepDelta base longer true none = .error .missingBranch := by rfl

def bonusBreak (current maximum : Nat) : Nat := min maximum (current + maximum/5)

theorem bonk_bounded (current maximum) (h : current ≤ maximum) :
    current ≤ bonusBreak current maximum ∧ bonusBreak current maximum ≤ maximum := by
  unfold bonusBreak
  omega

def maskHitIndex (p : Program) (ordinal : Nat) :=
  if p == .thunderThrows || p == .mortar then 2*ordinal+1
  else if p == .bloodSword then ordinal+1 else ordinal

theorem thunder_distinct (a b : Nat) :
    maskHitIndex .thunderThrows a = maskHitIndex .thunderThrows b ↔ a = b := by
  simp [maskHitIndex]
  omega

/-- Independent factors. Chevaliere uses initial shields. Flying Slashes uses the current HP snapshot. -/
def maskFactor (p : Program) (u v : Fighter) (hit : Hit) :
    Except Err Nat := do
  match p with
  | .chevalB =>
    let some crit := hit.criticalHit | throw .missingBranch
    return if crit then 250 else 100
  | .chevalPierce => return 100 + 30*v.shields
  | .wing => return if v.has .burning then 150 else 100
  | .flying => return 100 + (250*(u.maxHP-u.hp))/u.maxHP
  | .bloodSword => return 100 + (300*(u.hp-bloodSwordHP u.hp))/u.maxHP
  | .lamp =>
    let some n := u.style.lampCasts | throw .missingBranch
    return 100 + 200*n
  | .mighty => return if v.has .stunned then 200 else 100
  | .obscur => return if v.has .powerless then 200 else 100
  | .slam => return if v.has .mark then 200 else 100
  | .thunderEstoc => return if v.has .stunned then 600 else 100
  | _ => throw .unverified

/-- One factor per damage action. Count earlier map writes, never the
current action's credit or the number of earlier damage recipients. -/
def creationFactors (targets : List Actor) (hits : List Strike) (credits : Option (List Actor)) :
    Except Err (List Nat) := do
  let some draws := credits | throw .missingBranch
  if draws.length != 3 || hits.length != 3 || !draws.all (targets.contains ·) then throw .stale
  let mut prior := []
  let mut factors := []
  for h in hits, credit in draws do
    if !targets.contains h.target then throw .invalidTarget
    factors := (100 + 50*prior.count h.target) :: factors
    prior := credit :: prior
  return factors.reverse

def monocoDamagePercent (spec : MaskSkill) (w : Wheel) :=
  if spec.enhanced w then spec.boostedDamage else 100

def demineurBreakPercent (boosted : Bool) : Nat := if boosted then 1000 else 500

theorem blood_action_after_cost (ordinal : Nat) : 0 < maskHitIndex .bloodSword ordinal := by
  simp [maskHitIndex]

def maskSupport (a : Arena) (src : Actor) (p : Program) (targets : List Actor)
    (q : Nat) (perfect : Option Nat) (boost : Bool) (report : MaskReport) : Except Err (List Event) := do
  let u ← a.get src
  let allies := a.members u.team
  let some n := perfect | throw .missingBranch
  if q > 2 || n > q then throw .unmatchedPrompt
  if p == .freshAir then
    let effects := allies.map (fun i => Event.effect src i .regen 3)
    if !boost then return effects
    let some ids := report.recoverable | throw .missingBranch
    if !ids.Nodup || !ids.all (allies.contains ·) then throw .invalidTarget
    return effects ++ ids.map (fun i => .effect src i .heal (40 + 4*n))
  let extra := if p == .trumpet then q-n else q
  if targets.length != min allies.length (1+extra) then throw .invalidTarget
  if p == .orphelin then
    return targets.flatMap fun i => [Event.effect src i .powerful 3] ++
      (if boost then [.effect src i .ap 3] else [])
  if report.draws.map Prod.fst != targets then throw .missingBranch
  let mut effects := []
  for (i,choices) in report.draws do
    if !choices.Nodup || choices.length != (if boost then 2 else 1) then throw .stale
    for tag in choices do
      let op ← match tag with
        | .powerful => pure Op.powerful | .shell => pure .shell | .rush => pure .rush
        | _ => throw .unverified
      effects := Event.effect src i op 3 :: effects
  return effects.reverse

/-- Thunder Throws picks from a shuffled list, removing each selected enemy
until the final entry. The bonus stays on that enemy and cannot recurse. -/
def throwsEvents (targets : List Actor) (hits : List Strike) : Except Err (List Event) := do
  let mut pool := targets
  let mut rest := hits
  let mut events := []
  for j in [:3] do
    let first :: tail := rest | throw .missingBranch
    if first.hit.actionEffect != some (maskHitIndex .thunderThrows j) then throw .stale
    if !pool.contains first.target then throw .invalidTarget
    if pool.length > 1 then pool := pool.erase first.target
    let some bonus := bonusStrike first.hit.connected first.hit.criticalHit | throw .missingBranch
    events := .hit first :: Event.livingFoe first.source first.target :: events
    rest := tail
    if bonus then
      let second :: tail := rest | throw .missingBranch
      if second.target != first.target || second.hit.actionEffect != first.hit.actionEffect then throw .stale
      events := .hit second :: events
      rest := tail
  if !rest.isEmpty then throw .stale
  return hitSignals events.reverse

def monocoProgram (a : Arena) (sk : Skill) (src : Actor) (targets : List Actor)
    (hits : List Strike) (q : Nat) (perfect : Option Nat) (boost : Bool) (report : MaskReport) :
    Except Err (List Event) := do
  let u ← a.get src
  let p := sk.program
  if p.monocoSupport then
    if !hits.isEmpty then throw .stale
    return ← maskSupport a src p targets q perfect boost report
  let allies := a.members u.team
  if hits.any (fun h => h.source != src || !targets.contains h.target) then throw .invalidTarget
  if hits.any (fun h => h.hit.connected.isNone || !h.hit.consistent) then throw .missingBranch
  let canBreak := [.bonk,.vendange,.breakPoint].contains p
  if !canBreak && hits.any (·.hit.brokeTarget == some true) then throw .stale
  if p == .thunderThrows then return ← throwsEvents targets hits
  let mut count := sk.value
  if p == .relentless then
    let some n := report.completed | throw .missingBranch
    if n == 0 || n > count then throw .stale
    count := n
  if p == .fromVoid then
    let _ ← creationFactors targets hits report.credited
  if p == .fromVoid || p == .mortar then
    if hits.length != count then throw .missingBranch
    for j in [:count] do
      if hits[j]?.bind (·.hit.actionEffect) != some (maskHitIndex p j) then throw .stale
  else if p == .bloodSword then
    let mut numbered := []
    for h in hits do
      let some n := h.hit.actionEffect | throw .missingBranch
      if n == 0 then throw .stale
      numbered := {h with hit.actionEffect := some (n-1)} :: numbered
    checkWaves targets numbered.reverse count
  else checkWaves targets hits count
  let mut events : List Event := []
  if p == .bloodSword then events := [.bloodCost src]
  if p == .luster then events := [.effect src src .rush 3]
  if p == .jar then
    events := (if boost then allies else [src]).reverse.map (fun i => Event.effect src i .shell 3)
  let mut connected := 0
  for h in hits do
    let _ ← a.get h.target
    let contact := h.hit.connected == some true
    let final := h.hit.actionEffect == some (maskHitIndex p (count-1))
    if canBreak && h.hit.brokeTarget.isNone then throw .missingBranch
    if h.hit.brokeTarget == some true && !(contact && final) then throw .stale
    if p == .fromVoid then events := .livingFoe src h.target :: events
    if p == .chevalB && contact && h.hit.criticalHit.isNone then throw .missingBranch
    if p == .lamp && u.style.lampCasts.isNone then throw .missingBranch
    let strike := if p == .chevalPierce then {h with hit.shieldable := false} else h
    events := Event.hit strike :: events
    if contact then
      connected := connected+1
      let apply := fun op n => Event.effect src h.target op n
      match p with
      | .burningLight => events := apply .burn (if boost then 6 else 4) :: events
      | .balletCharm | .enfeeble | .spear => events := apply .powerless 3 :: events
      | .hammer | .fireShots => events := apply .burn 3 :: events
      | .estoc => events := apply .slow 3 :: events
      | .sapling => events := .effect src src .heal (if boost then 10 else 5) :: events
      | .breakPoint =>
        if h.hit.brokeTarget != some true then events := apply .recharge 1 :: events
      | .bonk =>
        if boost then
          let some (before,cap) := report.beforeBonk | throw .missingBranch
          if cap == 0 || before > cap then throw .stale
          if h.hit.brokeTarget != some true && bonusBreak before cap == cap then
            events := apply .recharge 1 :: events
      | _ => pure ()
      if final then
        match p with
        | .chevalIce => events := apply .slow 3 :: events
        | .echassier | .gault => events := apply .mark 1 :: events
        | .hexga => events := apply .defenseless (if boost then 5 else 3) :: events
        | .wrecking => events := apply .defenseless 3 :: events
        | _ => pure ()
  if p == .angry && connected > 0 then
    events := allies.reverse.map (fun i => Event.effect src i .heal (10*connected)) ++ events
  if p == .glaise then
    events := (if boost then allies else [src]).reverse.map (fun i => Event.effect src i .powerful 3) ++ events
  return hitSignals events.reverse

end Coop.Combat
