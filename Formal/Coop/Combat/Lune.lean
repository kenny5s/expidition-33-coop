import Coop.Combat.Catalog

/-! Lune's host-ordered skill replays. Variable attacks must provide every
strike, including the separate non-recursive lightning follow-ups. -/
namespace Coop.Combat

def Program.lightningChain (p : Program) : Bool :=
  [.electrify,.lightningDance,.thunderfall].contains p

def Program.luneDamage (p : Program) : Bool :=
  p.lightningChain || [.genesis,.trick,.mayhem,.skyBreak,.rage,.hell,.wildfire,.iceGust,
    .immolation,.rockSlide,.thermal,.quake,.typhoon].contains p

def Program.backfire (p : Program) : Bool := p == .hell || p == .wildfire

/-- One group per action number. A bonus is still part of the same action.
The actual target pool is checked again after earlier hits and callbacks. -/
def lightningGroups (p : Program) (count : Nat) (strikes : List Strike) :
    Except Err (List Event) := do
  let mut rest := strikes
  let mut previous := none
  let mut events := []
  for j in [:count] do
    let first :: tail := rest | throw .missingBranch
    if first.hit.actionEffect != some j then throw .stale
    if p == .thunderfall then
      events := Event.thunderTarget first.source first.target previous :: events
      previous := some first.target
    let some bonus := bonusStrike first.hit.connected first.hit.criticalHit | throw .missingBranch
    events := .hit first :: events
    rest := tail
    if bonus then
      let extra :: tail := rest | throw .missingBranch
      if extra.hit.actionEffect != some j || extra.target != first.target then throw .stale
      events := .hit extra :: events
      rest := tail
  if !rest.isEmpty then throw .stale
  return events.reverse

def checkWaves (targets : List Actor) (strikes : List Strike) (n : Nat) : Except Err Unit := do
  if strikes.length != n*targets.length then throw .missingBranch
  for j in [:n] do
    let group := (strikes.drop (j*targets.length)).take targets.length
    let ids := group.map Strike.target
    if !ids.Nodup || !ids.all (targets.contains ·) ||
        !group.all (·.hit.actionEffect == some j) then throw .stale

/-- Preserve the usual critical and Break callbacks even on bonus strikes.
Final HP loss is already resolved. -/
def hitSignals (events : List Event) : List Event :=
  events.flatMap fun e => match e with
    | .hit h =>
      let crit := if h.hit.criticalHit == some true then
        [Event.signal h.source h.target .critical,.signal h.source h.target .skillCritical] else []
      let stun := if h.hit.brokeTarget == some true then
        [Event.effect h.source h.target .breakTarget 1,.signal h.source h.target .breakEnemy] else []
      e :: (crit ++ stun)
    | _ => [e]

def luneProgram (a : Arena) (sk : Skill) (src : Actor) (targets : List Actor)
    (hits : List Strike) (q : Nat) (boost : Bool) : Except Err (List Event) := do
  let u ← a.get src
  let p := sk.program
  let xs := u.style.stains
  if hits.any (·.source != src) then throw .invalidActor
  if hits.any (fun h => h.hit.connected.isNone || !h.hit.consistent) then throw .missingBranch
  if p.backfire then
    if q > 2 then throw .unmatchedPrompt
    if q < 2 then
      -- The combo failure branch builds damage against CurrentCharacter.
      let [self] := hits | throw .missingBranch
      if self.target != src || self.hit.brokeTarget == some true then throw .invalidTarget
      return [.hit self]
  if !hits.all (fun h => targets.contains h.target) then throw .invalidTarget
  if p == .storm then
    if !hits.isEmpty then throw .stale
    return targets.map (fun i => .bindField src i .storm boost)
  if p.lightningChain then
    let count := if p == .thunderfall then thunderCount q else sk.value
    if hits.any (·.hit.brokeTarget == some true) then throw .stale
    return hitSignals (← lightningGroups p count hits)
  let n := if p == .mayhem then xs.length else sk.value
  checkWaves targets hits n
  let mut events := []
  if p == .mayhem then
    if (mayhemPercent n).isNone || xs.contains .dark then throw .invalidCost
    if hits.map (·.hit.stainElement) != xs.reverse.map some then throw .stale
  if p == .genesis then
    if !genesisReady xs then throw .invalidCost
    for j in [:n] do
      let wave := (hits.drop (j*targets.length)).take targets.length
      let some element := wave.head?.bind (·.hit.stainElement) | throw .missingBranch
      if !elements.contains element || !wave.all (·.hit.stainElement == some element) then throw .stale
  if p == .trick then
    let observed := hits.filterMap (·.hit.stainElement)
    if observed.length != 4 || !observed.Nodup || !observed.all (elements.contains ·) then
      throw .missingBranch
  if p == .skyBreak then
    let some element := hits.head?.bind (·.hit.stainElement) | throw .missingBranch
    if !dominant xs element || !hits.all (·.hit.stainElement == some element) then throw .stale
  if p == .rage then events := [.bindField src src .rage boost]
  if p == .quake then events := [.bindField src src .quake boost]
  if p == .typhoon then events := [.bindField src src .typhoon boost]
  if p == .thermal && a.burningContact.isSome then throw .stale
  for h in hits do
    let contact := h.hit.connected == some true
    let final := h.hit.actionEffect == some (n-1)
    if [.rockSlide,.skyBreak,.mayhem].contains p && h.hit.brokeTarget.isNone then throw .missingBranch
    if h.hit.brokeTarget == some true && !(contact && final &&
        (p == .rockSlide || p == .skyBreak || (p == .mayhem && n == 4))) then throw .stale
    if p == .mayhem then
      let some element := h.hit.stainElement | throw .missingBranch
      events := Event.spendLast src element :: events
    if contact && p == .thermal then events := .checkBurn src h.target :: events
    events := .hit h :: events
    if contact then
      if p == .trick then
        let some crit := h.hit.criticalHit | throw .missingBranch
        let some element := h.hit.stainElement | throw .missingBranch
        if crit then events := .generateStain src element :: events
      if p == .immolation then
        let target ← a.get h.target
        events := .effect src h.target .burn (if target.has .mark then 5 else 3) :: events
      if p.backfire then
        events := .effect src h.target .burn (if p == .hell then 5 else 3) :: events
      if p == .iceGust then events := .effect src h.target .slow 3 :: events
  if p == .typhoon then events := .tideHeal src :: events
  if p == .thermal then
    events := .finishThermal src :: events
    if boost then events := .effect src src .play 1 :: events
  return hitSignals events.reverse

end Coop.Combat
