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
      let multi := sk.program == .speedUp || sk.program == .revitalize || sk.program == .powerful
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
  /-- Powerful uses ordinary successes only. Require the host's split. -/
  perfectCount : Option Nat := none
  /-- Whether refreshing the current stance emits a switch notification. -/
  refreshNotifies : Option Bool := none
  deriving Repr

def charge (u : Fighter) (sk : Skill) (c : Cast) (gauge : Option Gauge) :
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
    let free := c.overcharge && (sk.program == .light || sk.program == .rebirth)
    let some v := u.pay (if free then 0 else price) | throw .invalidCost
    return (v,c.pool,gauge,[])

/-- Emit one ordered program. A host-supplied final hit is mandatory for
each damage slot. A QTE coefficient alone does not determine HP loss. -/
def program (a : Arena) (team : Team) (sk : Skill) (c : Cast) (q : Nat) :
    Except Err (List Event) := do
  let src := c.actor
  let all := fun op n => c.targets.map fun i => Event.effect src i op n
  let self := fun op n => Event.effect src src op n
  let n := sk.value
  let damageSkill := [.shot,.tsunami,.shift,.fire,.damageOnly,.criticalCharge,.lightningBreak].contains sk.program
  if !damageSkill && !c.hits.isEmpty then throw .stale
  let mut hits := []
  if damageSkill then
    if c.hits.length != n*c.targets.length then throw .missingBranch
    for target in c.targets do
      if (c.hits.filter (fun h => h.source == src && h.target == target)).length != n then
        throw (.missingDamage src target)
    for h in c.hits do
      hits := Event.hit h :: hits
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
  | .shot => return hits ++ all .mark 1
  | .tsunami => return hits ++ all .slow 3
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
  let (v,pool,gauge,spent) ← charge u sk c a.gauge
  let effects ← program a u.team sk c q
  let start := a.put c.actor {v with activeSkill := true}
  let settled ← resolve book fuel {start with gauge} (spent ++ effects ++ [.finishSkill c.actor])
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
