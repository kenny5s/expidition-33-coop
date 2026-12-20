import Coop.Combat.Lune

/-! Maelle and Alicia share script rows. All damage amounts are final host
inputs. Skill multipliers below are available independently for inspection. -/
namespace Coop.Combat

def Skill.isMaelle (s : Skill) : Bool := s.character == "Maelle | Alicia"

def Program.maelleDamage (p : Program) : Bool :=
  [.rulesBreak,.canvas,.degagement,.flurry,.rise,.fleuret,.gommage,.memoire,.invigorate,
   .momentum,.switchAttack,.payback,.percee,.pyrolyse,.rain,.revenge,.stendhal,.ballet].contains p

def stancePrice (p : Program) (u : Fighter) (base : Nat) : Except Err Nat := do
  if p == .payback then
    let some history := u.style.sinceTurn | throw .missingBranch
    return history.payback base
  if u.style.stance == .virtuose then
    if p == .percee then return 2
    if p == .momentum then return 4
  return base

/-- Percent before unrelated modifiers. Pass the current enemy for Canvas
and the initial capped Burn count for the two Invigorating Fire strikes. -/
def maellePercent (p : Program) (u v : Fighter) (h : Hit) (reserved : Option Nat := none) :
    Except Err Nat := do
  let marked := v.has .mark
  match p with
  | .memoire =>
    let some j := h.actionEffect | throw .missingBranch
    if j ≥ 8 then throw .stale
    return (if marked then 150 else 100) * (if j == 7 then 2 else 1)
  | .percee | .momentum => return if marked then 200 else 100
  | .canvas => return 100 + 10*(v.stacks .burning)
  | .invigorate =>
    let some n := reserved | throw .missingBranch
    if n > 10 then throw .stale
    return 100 + 40*n
  | .ballet =>
    let some crit := h.criticalHit | throw .missingBranch
    return if crit then 200 else 100
  | .revenge =>
    let some history := u.style.sinceTurn | throw .missingBranch
    return history.revengePercent
  | _ => throw .unverified

theorem payback_requires_count (u : Fighter) (absent : u.style.sinceTurn = none) (cost) :
    stancePrice .payback u cost = .error .missingBranch := by unfold stancePrice; rw [absent]; rfl

/-- Only an explicit positive host verdict for a non-boss enables Deathtouch. -/
def gommageExecution (eligible boss : Option Bool) : Except Err Bool :=
  match eligible,boss with
  | some true,some true => .error .stale
  | some result,some _ => .ok result
  | _,_ => .error .missingBranch

theorem gommage_only_nonboss {eligible boss}
    (ok : gommageExecution eligible boss = .ok true) :
    eligible = some true ∧ boss = some false := by
  unfold gommageExecution at ok
  split at ok <;> grind

theorem virtuose_prices (u : Fighter) (h : u.style.stance = .virtuose) (base : Nat) :
    stancePrice .percee u base = .ok 2 ∧ stancePrice .momentum u base = .ok 4 := by
  unfold stancePrice
  rw [h]
  exact ⟨rfl,rfl⟩

def stanceCommand (p : Program) (prior : Stance) : Stance × Bool :=
  match p with
  | .rulesBreak | .canvas | .degagement | .flurry | .guardUp | .guardDown
  | .invigorate | .switchAttack | .rain | .phoenix => (.offensive,true)
  | .egide | .momentum | .payback | .percee | .pyrolyse | .revenge | .ballet
  | .spark | .phantom => (.defensive,true)
  | .lastChance => (.virtuose,false)
  | .fleuret => if prior == .virtuose then (.virtuose,false) else (.none,true)
  | .rise | .memoire | .gommage | .damageOnly => (.virtuose,true)
  | .stendhal => (.none,true)
  | _ => (prior,false)

def stanceFinish (a : Arena) (src : Actor) (p : Program) (targets : List Actor) (hits : List Strike)
    (observed : Option Stance) (notify : Option Bool) : Except Err (List Event) := do
  let u ← a.get src
  if p == .mezzo then return []
  let some after := observed | throw .missingBranch
  let (wanted,toggle) := stanceCommand p u.style.stance
  let mut post := [Event.stanceResult src wanted toggle after notify]
  if p == .rise || p == .rulesBreak || p == .invigorate then
    let [i] := targets | throw .invalidTarget
    let v ← a.get i
    if p == .rise && !(v.has .burning && hits.any (·.hit.connected == some true)) then
      if after != u.style.stance then throw .stale
      return []
    if p == .rulesBreak then
      let extra := if v.has .defenseless || v.has .greaterDefenseless then
        [Event.effect src src .play 1] else []
      post := post ++ [.effect src src .ap (shieldDebit v.shields)] ++ extra
    if p == .invigorate then post := post ++ [.spendBurn i (burnDebit (v.stacks .burning))]
  return post

/-- The shield removal action of Breaking Rules precedes its two strikes.
A successful Break on Fleuret Fury is possible only on the final hit. -/
def maelleProgram (book : Book) (a : Arena) (sk : Skill) (src : Actor) (targets : List Actor)
    (hits : List Strike) (q : Nat) (perfect : Option Nat) (boost : Bool)
    (eligible boss : Option Bool) : Except Err (List Event) := do
  let u ← a.get src
  let p := sk.program
  if !p.maelleDamage && !hits.isEmpty then throw .stale
  if p == .lastChance then return [.effect src src .setOne 1,.effect src src .ap 9]
  if p == .egide then return [.effect src src .egide 2]
  if p == .guardUp then
    let some n := perfect | throw .missingBranch
    if q > 2 || n > q then throw .unmatchedPrompt
    if targets.length != min (a.members u.team).length (1+q-n) then throw .invalidTarget
    return targets.map (fun t => .effect src t .shell 3)
  if p == .rise && q > 2 then throw .unmatchedPrompt
  if p == .revenge && u.style.sinceTurn.isNone then throw .missingBranch
  if hits.any (·.source != src) then throw .invalidActor
  if hits.any (fun h => h.hit.connected.isNone || !h.hit.consistent) then throw .missingBranch
  if p == .rulesBreak then
    if hits.map (·.hit.actionEffect) != [some 1,some 2] || !hits.all (targets.contains ·.target) then
      throw .stale
  else checkWaves targets hits sk.value
  let mut out := []
  if p == .rulesBreak then
    let [i] := targets | throw .invalidTarget
    let v ← a.get i
    out := [Event.removeShields src i (shieldDebit v.shields)]
  for h in hits do
    let v ← a.get h.target
    let contact := h.hit.connected == some true
    let canBreak := [.fleuret,.payback,.revenge].contains p
    if canBreak && h.hit.brokeTarget.isNone then throw .missingBranch
    if h.hit.brokeTarget == some true && !(canBreak && contact &&
        h.hit.actionEffect == some (sk.value-1)) then throw .stale
    if p == .gommage then
      let deathTouch ← gommageExecution eligible boss
      let hit := if pierces book u then {h.hit with shieldable := false} else h.hit
      if deathTouch && contact && (damage v hit).2 != .lethal then throw .missingBranch
    if p == .memoire && h.hit.removedMark == some true then throw .stale
    let h := if p == .memoire then {h with hit.removedMark := some false} else h
    if contact && [.ballet,.memoire,.momentum,.percee,.revenge,.canvas,.invigorate].contains p then
      let _ ← maellePercent p u v h.hit (some (burnDebit (v.stacks .burning)))
    out := .hit h :: out
    if contact then
      let target := fun op n => Event.effect src h.target op n
      match p with
      | .canvas => out := target .burn 1 :: out
      | .degagement => out := target .weakFire 2 :: out
      | .flurry => out := target .defenseless 1 :: out
      | .switchAttack => out := target .defenseless 3 :: out
      | .pyrolyse => out := target .burn (if boost then 7 else 5) :: out
      | .rain => out := target .burn (if boost then 5 else 3) :: out
      | _ => pure ()
  if p == .rise then out := .effect src src .ap q :: out
  if p == .stendhal then
    out := .effect src src .defenseless 5 :: .effect src src .clearShields 1 :: out
  return hitSignals out.reverse

end Coop.Combat
