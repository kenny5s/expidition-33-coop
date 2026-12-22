import Coop.Combat.Operands
import Coop.Combat.SkillPaths
import Coop.Combat.Listeners
import Coop.Combat.Havoc

/-! Reconcile the typed model against every row of the pinned local build.
Run only on the private JSON produced by Encode.py. -/
open Coop Coop.Combat

namespace Check

def ensure (test : Bool) (what : String) : IO Unit :=
  unless test do throw <| IO.userError s!"Combat catalog mismatch: {what}"

def expect {α : Type} (x : Except Err α) : IO α := do
  match x with
  | .error e => throw <| IO.userError s!"Unexpected hold: {repr e}"
  | .ok v => return v

def lookup {α : Type} (xs : Array α) (f : α → Bool) : IO Nat := do
  let some idx := xs.findIdx? f | throw <| IO.userError "Missing catalog entry"
  return idx

def sizes (c : Catalog) : IO Unit := do
  ensure (c.build == "23765773" && c.valid) "build and cross references"
  ensure (c.settings.size == 1914 && c.handlers.size == 7538) "settings and handlers"
  ensure (c.passives.size == 657 && c.skills.size == 174 && c.pictos.size == 342) "abilities"
  ensure (c.weapons.size == 117 && (c.weapons.map (·.slots.size)).sum == 351) "weapon slots"
  ensure (c.enemies.size == 434 && (c.enemies.filter (·.boss)).size == 181 && c.moves.size == 3126)
    "actors and move handlers"
  ensure (c.clips.size == 1158 && (c.clips.filter (·.montage)).size == 158 &&
    (c.clips.map (·.notifies.size)).sum == 1727) "animations and montages"
  let ss := c.sequences
  ensure (ss.size == 1075 && (ss.filter (·.groupAttack)).size == 219) "sequences"
  ensure ((ss.map (·.sections.size)).sum == 3346 &&
    (ss.map fun s => (s.sections.filter (·.clip.isNone)).size).sum == 748) "animation links"
  ensure ((ss.map (·.markers.size)).sum == 13094 && (ss.map (·.activeMarkers.size)).sum == 12494 &&
    (ss.map (·.speeds.size)).sum == 5346) "active and excluded keys"
  ensure ((ss.map (·.points.size)).sum == 3075 && (ss.map (·.beats.size)).sum == 1777 &&
    (ss.map fun s => (s.beats.map (·.edges.size)).sum).sum == 3271) "deadlines"
  ensure ((c.pictos.filter (·.passive.isSome)).size == 288) "explicit Picto links"
  ensure ((c.skills.filter (·.conflict)).size == 6) "item target conflicts"
  ensure (c.passives.any (fun p => p.key == "ReviveWithRegen" && !p.conflict &&
      p.rule.bind Rule.reaction == some .reviveRegen))
    "regen conflict"
  ensure (c.passives.any (fun p => p.key == "Foretell_HealSelfOnConsume" && !p.conflict &&
      p.rule.bind Rule.reaction == some .consumedHeal))
    "Foretell healing conflict"
  ensure (c.moves.all (·.contractOf.unresolved)) "native enemy handlers cannot self-authorize"
  let damage := c.moves.filter (fun m => m.contractOf.observed.contains .damage)
  let links := c.weapons.flatMap (·.slots)
  let book := c.book
  IO.println s!"Lean checked {c.build}, {c.enemies.size} enemies, {damage.size} handlers with damage calls."
  let modeled := (links.filter (fun slot => (book[slot.2]?.join).isSome)).size
  let pictos := (c.pictos.filter fun p => p.passive.any (fun i => (book[i]?.join).isSome)).size
  ensure (modeled == 324 && pictos == 259) "modeled equipment links"
  IO.println s!"Mapped {modeled}/{links.size} weapon slots and {pictos}/{c.pictos.size} Pictos to modeled rules."

def hero : Fighter := {team := .expedition,hp := 10,maxHP := 100,ap := 9}
def sciel : Fighter := {hero with style.cycle := some {limit := 20}}
def enemy : Fighter := {team := .enemy,hp := 100,maxHP := 100}
def scene : Arena := {roster := #[hero,hero,enemy], gauge := some ⟨300,300⟩}

/-- Activate each gate with one unit of its multiplier and no other gear.
Route immunities through the same status reducer as the combat replay. -/
def witness (book : Book) (i : Nat) (key : String) (m : Modifier) : IO Unit := do
  let mask := match m.gate with
    | .almighty | .aimAlmighty | .requiresAlmighty => Mask.almighty
    | .heavy | .requiresHeavy => .heavy
    | .balanced | .balancedCrit | .requiresBalanced => .balanced
    | .caster | .casterSupport => .caster
    | _ => .agile
  let stance := match m.gate with
    | .virtuose | .virtuoseBurn => Stance.virtuose
    | .offensive => .offensive
    | .defensive => .defensive
    | _ => .none
  let stains : List Stain := if m.gate == .fullStains then [.fire,.ice,.light,.earth] else
    match m.units with
    | .darkAttack => [.dark]
    | .fire => [.fire] | .earth => [.earth] | .ice => [.ice]
    | .lightning => [.lightning] | .light => [.light] | _ => []
  let mode := match m.gate with
    | .base => Mode.base | .aim | .aimAlmighty | .aimOtherMask => .aim
    | .burn | .virtuoseBurn => .burn | .counter => .counter
    | .gradient => .gradient | _ => .skill
  let ctx : Context :=
    {mode,ordinal := some 3,critical := some true,weakness := some true,upgraded := some true,
     livingParty := some 1,allAlive := some true,completedTurns := some 1,
     tags := {element := m.element,requiredMask := some mask,healing := some true,
              support := some true,sunSkill := some true}}
  let u := {hero with
    battle := {died := m.gate == .laterLife,revivals := 1,promotions := 1,jumps := 1,parries := 1,dodges := 1},
    equipped := [i],hp := if m.gate == .fullHP then 100 else 5,
    style := {mask := some mask,stance,stains,sun := 1,moon := 1,maskChain := 1,maskChanges := 1,
              history := if m.units == .boostedStreak then ⟨0,1,true⟩ else ⟨1,0,true⟩},shields := 1,
    statuses := [⟨m.status.getD .shell,1,none⟩]}
  let v := {enemy with statuses := [⟨m.status.getD (if m.units == .foretell then .foretell else .burning),1,none⟩]}
  let ds ← expect (adjustments book m.axis u v ctx)
  ensure (ds == [m.delta] && m.delta != 0) key
  if m.axis == .immunity then
    let some tag := m.status | throw <| IO.userError key
    let events := [Event.status 2 0 ⟨tag,1,none⟩ true]
    let clean := {hero with equipped := [i]}
    let blocked ← expect (resolve book 40 (scene.put 0 clean) events)
    let allowed ← expect (resolve book 40 scene events)
    ensure (blocked.roster[0]? == some clean && allowed.roster[0]?.any (·.has tag)) key

/-- Deliberately synthetic thresholds. Every test supplies the whole table. -/
def meter (n : Nat) : Meter := ⟨⟨5,10,15,20,25⟩,n⟩
def verso (n : Nat) : Fighter := {hero with style.meter := some (meter n)}
def points (a : Arena) (i : Nat := 0) : IO Nat := do
  let some m := (← expect (a.get i)).style.meter | throw <| IO.userError "Missing meter"
  return m.points

def perkTest (book : Book) (i : Nat) (p : Perk) (key : String) : IO Unit := do
  let actor := fun n => {verso n with equipped := [i]}
  let atRank := fun n => scene.put 0 (actor n)
  let hit := fun loss => Event.hit ⟨2,0,{amount := 2,loss := some loss}⟩
  let raw : BaseValues := ⟨100,0,0,1⟩
  let attack := fun n mode => projectValues book (actor n) enemy {mode} raw
  ensure (resolve book 30 (scene.put 0 {hero with equipped := [i]}) []).toOption.isNone key
  match p with
  | .defense =>
    let defended ← expect (projectValues book enemy (actor 20) {mode := .skill} raw)
    ensure (defended.damage == 20 && (← expect (attack 20 .skill)).damage == 100) key
  | .onlyD => ensure ((← expect (attack 0 .skill)).damage == 150 && (← expect (attack 15 .skill)).damage == 100) key
  | .critS => ensure ((← expect (attack 20 .base)).criticalChance == 100 &&
      (← expect (attack 19 .base)).criticalChance == 0) key
  | .burnPower => ensure ((← expect (attack 20 .burn)).damage == 300) key
  | .surviveA | .surviveS =>
    let floor := if p == .surviveA then 15 else 20
    let lethal := fun whenLoss => Event.hit ⟨2,0,{amount := 50,loss := some 1,lossBeforeGuard := whenLoss}⟩
    let run := fun flag => resolve book 80 (atRank floor) [lethal flag]
    ensure (run none).toOption.isNone "ambiguous lethal rank crossing"
    let saved ← expect (run (some false))
    let dead ← expect (run (some true))
    ensure (saved.roster[0]?.any (·.hp == 1) && dead.roster[0]?.any (·.life == .dead)) key
    let second ← expect (resolve book 80 saved [lethal none])
    ensure (second.roster[0]?.any (·.life == .dead)) "recheck protection on next hit"
  | .noLoss | .oneLost | .halfLost | .minC | .powerlessGuard =>
    let a := if p == .powerlessGuard then (atRank 7).put 2 {enemy with statuses := [⟨.powerless,1,none⟩]}
      else atRank 7
    let after ← expect (resolve book 80 a [hit 7])
    let expected := match p with
      | .oneLost => 6 | .halfLost => 4 | .minC => 5 | _ => 7
    ensure ((← points after) == expected) key
    if p == .noLoss then ensure ((← expect (attack 20 .base)).damage == 100) "no loss also disables bonus"
  | .sealed => throw <| IO.userError "sealed must also set S"
  | _ =>
    let kind := match p with
      | .counter => GainKind.counter | .base | .perBurn => .base | .aim => .aim
      | .dodge => .dodge | .parry => .parry | .turn => .turn | _ => .skill
    let a := (scene.put 0 {actor 0 with statuses := [⟨.powerful,1,none⟩]}).put 2
      {enemy with statuses := [⟨.burning,3,none⟩,⟨.powerless,1,none⟩]}
    let after ← expect (resolve book 60 a [.gain 0 2 ⟨kind,1⟩ (some true)])
    ensure ((← points after) == if p == .base || p == .perBurn then 4 else 2) key
    if p == .critical then
      ensure (resolve book 60 a [.gain 0 2 ⟨kind,1⟩ none]).toOption.isNone "missing hit grade"

def rankChains (c : Catalog) : IO Unit := do
  let book := c.book
  let id := fun k => lookup c.passives (·.key == k)
  let up ← id "Perfection_GainAPOnRankUp"
  let loss ← id "Perfection_APOnPerfectionLoss"
  let rise ← id "Perfection_RankUpOnMark"
  let rankBurn ← id "Perfection_BurnOnBaseAtkPerRank"
  let target := {verso 4 with ap := 0,equipped := [rise,up,loss,rankBurn]}
  let result ← expect (resolve book 120 (scene.put 0 target)
    [.effect 0 2 .mark 1,.signal 0 2 .base,.gain 0 2 ⟨.aim,2⟩ none,.hit ⟨2,0,{amount := 3,loss := some 1}⟩])
  ensure ((← points result) == 6 && result.roster[0]?.any (·.ap == 2) &&
    result.roster[2]?.any (fun u => u.stacks .burning == 4)) "rank gain, Burn and in-band loss"
  let sealed ← id "Perfection_StartRankSButNoHeal"
  let start := scene.put 0 {verso 0 with equipped := [sealed]}
  let kept ← expect (resolve book 60 start [.signal 0 0 .battle,.effect 1 0 .heal 100,.effect 1 0 .shield 1])
  ensure ((← points kept) == 20 && kept.roster[0]?.any (fun u => u.hp == 10 && u.shields == 0)) "sealed rank"
  let aura ← id "AureoleRankSToD"
  let chance ← id "SecondChance"
  let aegis ← id "AegisRevival"
  let blessed := scene.put 0 {verso 19 with equipped := [aura,chance,aegis]}
  let risen ← expect (resolve book 120 blessed [.gain 0 2 ⟨.aim,1⟩ none])
  ensure ((← points risen) == 0 && risen.roster[0]?.any (·.aureole)) "Aureole on S drops to D"
  let death := Event.hit ⟨2,0,{amount := 100,loss := some 0}⟩
  let first ← expect (resolve book 120 {risen with aureoleChecks := [(0,0,true)],competing := [(0,false)]}
    [death,.completeRevive 0 0])
  ensure (first.roster[0]?.any (fun u => u.hp == 100 && u.shields == 1 && !u.aureole && u.spent.isEmpty))
    "Aureole first and denied Second Chance leaves its use available"
  let other ← expect (resolve book 120 {risen with aureoleChecks := [(0,2,false)]} [death,.completeRevive 0 0])
  ensure (other.roster[0]?.any (fun u => u.hp == 100 && u.shields == 1 && u.aureole && u.spent.contains chance))
    "Second Chance first preserves Aureole"
  ensure (resolve book 120 {risen with aureoleChecks := [(0,0,true)]} [death]).toOption.isNone
    "competing revival eligibility unresolved"
  let both ← expect (resolve book 120 {risen with aureoleChecks := [(0,2,true)]} [death])
  ensure (both.revivals.length == 1 && both.roster[0]?.any (fun u =>
    u.life == .dead && u.shields == 0 && !u.aureole && u.spent.contains chance)) "one pending actor"
  let once ← expect (resolve book 120 both [.completeRevive 0 0])
  ensure (once.roster[0]?.any (fun u => u.battle.revivals == 1 && u.shields == 1) &&
    (resolve book 40 once [.completeRevive 0 0]).toOption.isNone) "one resurrection callback"
  let bad := {verso 0 with style.meter := some ⟨⟨5,5,8,9,9⟩,0⟩}
  ensure (resolve book 1 (scene.put 0 bad) []).toOption.isNone "duplicate thresholds"
  let burn ← id "Perfection_Perfection+1OnBurn"
  let crit ← id "Perfection_Perfection+1OnCrit"
  let conflict := result.put 0 {verso 5 with equipped := [burn,crit]}
  ensure (resolve book 40 conflict [.gain 0 2 ⟨.skill,1⟩ (some true)]).toOption.isNone "gain overrides"
  IO.println "Perfection rank thresholds, competing gain rules, guarded lethals and callbacks passed."

def talentTest (book : Book) (i : Nat) (t : Talent) (key : String) : IO Unit := do
  let cycle : Cycle := {limit := 20,turns := if [.extend,.balance].contains t then 0 else 2}
  let u := {sciel with equipped := [i],style.cycle := some cycle,style.sun := 1,style.moon := 1,ap := 3}
  let v := {enemy with statuses := [⟨.foretell,4,none⟩]}
  let a := (scene.put 0 u).put 2 v
  let run := fun es => resolve book 100 a es
  let get := fun es j => expect ((run es).bind (·.get j))
  let skill : Context := {mode := .skill,tags := {moonSkill := some true,sunSkill := some true}}
  let mods := fun axis ctx => expect (adjustments book axis u v ctx)
  match t with
  | .healApply | .burnThird =>
    let b ← expect (run [.effect 0 2 .skillForetell 2,.effect 0 2 .skillForetell 1])
    let self ← expect (b.get 0)
    let foe ← expect (b.get 2)
    ensure (foe.stacks .foretell == 7 && self.style.cycle.any (·.applied == 3) &&
      (if t == .healApply then self.hp == 25 else foe.stacks .burning == 1)) key
  | .burnOnSpend | .markOnSpend | .extraSunAP =>
    let b ← expect (run [.collect 0 2 none .plain])
    let foe ← expect (b.get 2)
    ensure (!foe.has .foretell && (if t == .extraSunAP then b.roster[0]?.any (·.ap == 7)
      else if t == .burnOnSpend then foe.stacks .burning == 2 else foe.has .mark)) key
  | .keepStacks =>
    let es := [Event.collect 0 2 none .delay]
    let settle := fun n => resolve book 80 {a with credits := [(0,2,n)]} es
    let b ← expect (settle 3)
    let foe ← expect (b.get 2)
    ensure (b.credits.isEmpty && foe.stacks .foretell == 4 && foe.initiativeRemoved == 300 &&
      (run es).toOption.isNone && (settle 5).toOption.isNone) key
    let healed ← expect (resolve book 80 {a with credits := [(0,2,0)]} [.collect 0 2 none .harvest])
    ensure (healed.roster[0]?.any (·.hp == 70)) "Harvest uses pre-debit count"
  | .doubleCharge => ensure ((← get [.effect 0 0 .sun 2] 0).style.sun == 5) key
  | .extend =>
    let entered ← get [.phase 0 (some 2) 20] 0
    ensure (entered.style.sun == 0 && entered.style.moon == 0 &&
      entered.style.cycle.any (fun c => c.turns == 3 && c.bonus == 50)) key
  | .extendOrPower =>
    let changed ← get [.signal 0 0 .sunSkill,.signal 0 0 .moonSkill] 0
    ensure (changed.style.cycle.any (fun c => c.turns == 3 && c.bonus == 50)) key
  | .stopMoon =>
    ensure ((← get [.finishCycle 0 (some false) 0 2] 0).style.moon == 1 &&
      (← mods .dealt skill) == [40]) key
  | .balance =>
    ensure ((← get [.signal 0 0 .turn,.effect 0 2 .skillForetell 2] 2).stacks .foretell == 8 &&
      (run [.phase 0 (some 1) 20]).toOption.isNone) key
  | .moonCrit | .twilightCrit => ensure ((← mods .criticalChance skill) == [100]) key
  | .twilightAim => ensure ((← mods .dealt {mode := .aim}) == [100]) key
  | .twilightBurn => ensure ((← mods .dealt {mode := .burn}) == [100]) key
  | .tower =>
    let drawn ← get [.draw 0 .tower] 0
    ensure ((← expect (adjustments book .dealt drawn v {mode := .aim})) == [100]) key
  | .sunMax => ensure ((← mods .taken skill) == [100]) key
  | .dark => ensure ((effectiveContext (talents book u) u skill).tags.element == some .dark) key
  | .keepMark => ensure (preservesMark book u) key
  | .healMoon => ensure ((← get [.effect 0 0 .heal 10] 0).hp == 23) key
  | .curse => ensure ((← get [.signal 0 0 .battle] 0).has .curse) key
  | .deathEmpress | .justiceChariot | .foolTower =>
    let choices := if t == .deathEmpress then [Card.death,.empress] else
      if t == .justiceChariot then [.justice,.chariot] else [.fool,.tower]
    for card in [Card.death,.empress,.justice,.chariot,.fool,.tower] do
      ensure ((run [.draw 0 card]).toOption.isSome == choices.contains card) key
  | .baseSpend | .aimSpend =>
    let sig := if t == .baseSpend then Signal.base else .aim
    ensure ((← get [.signal 0 2 sig] 2).stacks .foretell == 3) key
  | .burnInstead | .moonBurn =>
    let foe ← get [.signal 0 2 .base] 2
    ensure (!foe.has .foretell && foe.stacks .burning == 4) key
  | .sunAttack | .rawSunDebit | .aimCharges =>
    let sig := if t == .aimCharges then Signal.aim else .base
    let b ← expect (run [.signal 0 2 sig])
    let self ← expect (b.get 0)
    ensure (self.style.sun == 0 && self.style.moon == (if t == .aimCharges then 0 else 1) &&
      (← expect (b.get 2)).stacks .foretell == 9) key
  | .consumeAP => ensure ((← get [.signal 0 2 .base] 0).ap == 0) key
  | .sunHit => ensure ((← get [.signal 0 2 .damaged] 2).has .burning) key
  | .healTurn => ensure ((← get [.signal 0 0 .turn] 1).hp == 30) key
  | .onFourth =>
    let events := [1,2,2,3,4,4].map (Event.fourth 0 2)
    ensure ((← get (events.take 4) 2).stacks .foretell == 4 &&
      (← get events 2).stacks .foretell == 9 &&
      (← get (events ++ [.endTurn 0]) 0).style.cycle.any (·.hitCount == 0) &&
      (run (events ++ [.fourth 0 2 3])).toOption.isNone) key

def maelle : Fighter := {hero with style.sinceTurn := some {}}

def techniqueTest (book : Book) (i : Nat) (t : Technique) (key : String) : IO Unit := do
  let u := {maelle with equipped := [i],style.stance := .defensive,ap := 0}
  let a := (scene.put 0 u).put 1 {hero with ap := 0}
  let run := resolve book 100
  let hit : Hit := {amount := 4,connected := some true}
  match t with
  | .parryShield =>
    let b ← expect (run a [.signal 0 2 .parry])
    ensure (b.roster[0]?.any (·.shields == 1)) key
    let c ← expect (run b [.signal 0 0 .turn])
    ensure (c.roster[0]?.any (·.shields == 0)) key
  | .sharedAP =>
    let b ← expect (run a [.signal 0 2 .dodge])
    ensure (b.roster[0]?.any (·.ap == 1) && b.roster[1]?.any (·.ap == 1)) key
  | .gradient =>
    ensure (hasTechnique book u .gradient && !hasTechnique book hero .gradient) key
  | .burnHeal =>
    let burn : Hit := {amount := 0,reason := some 2,connected := some true}
    ensure (run a [.hit ⟨2,0,burn⟩]).toOption.isNone key
    let b ← expect (run a [.hit ⟨2,0,{burn with burnRecovery := some 20}⟩])
    ensure (b.roster[0]?.any (fun v => v.hp == 30 && v.style.sinceTurn == some ⟨0,0⟩)) key
  | .pierce | .burn | .keepMark =>
    let a := a.put 0 {u with style.stance := .virtuose}
    let a := if t == .pierce then a.put 2 {enemy with shields := 1}
      else if t == .keepMark then a.put 2 {enemy with statuses := [⟨.mark,1,none⟩]} else a
    let b ← expect (run a [.hit ⟨0,2,hit⟩])
    let v ← expect (b.get 2)
    if t == .pierce then ensure (v.shields == 1 && v.hp == 96) key
    if t == .burn then ensure (v.stacks .burning == 1) key
    if t == .keepMark then
      ensure (v.has .mark) key
      ensure (run a [.hit ⟨0,2,{hit with removedMark := some true}⟩]).toOption.isNone key

def maelleChains (c : Catalog) : IO Unit := do
  let run := resolve c.book 140
  let a := scene.put 0 maelle
  let b ← expect (run a [.effect 0 0 .egide 2,.effect 1 0 .shell 3,.signal 0 0 .turn])
  ensure (b.roster[0]?.any (·.egide == 2)) "Shell extends active Égide"
  let direct := Event.hit ⟨2,1,{amount := 3,connected := some true}⟩
  let redirected := Event.hit ⟨2,1,{amount := 10,connected := some true,recipient := some 0}⟩
  ensure (run b [direct]).toOption.isNone "wait for actual recipient"
  let knockout ← expect (run b [redirected,direct])
  ensure (knockout.roster[0]?.any (fun v => v.life == .dead && v.egide == 0) &&
    knockout.roster[1]?.any (·.hp == 7)) "redirect expires within combo"
  ensure (run b [redirected,redirected]).toOption.isNone "reject stale second redirect"
  let ended ← expect (run b [.signal 0 0 .turn,.signal 0 0 .turn,direct])
  ensure (ended.roster[1]?.any (·.hp == 7)) "guard expires on turn"
  let hit := Event.hit ⟨2,0,{amount := 3,connected := some true}⟩
  let tally ← expect (run a [.effect 0 0 .shield 1,hit,hit,.signal 0 2 .parry,.signal 0 2 .parry])
  let u ← expect (tally.get 0)
  ensure (u.style.sinceTurn == some (SinceTurn.mk 2 1) && (← expect (stancePrice .payback u 9)) == 7 &&
    (← expect (maellePercent .revenge u enemy {amount := 1})) == 250) "shielded hit excluded"
  let reset ← expect (run tally [.endTurn 0])
  ensure (reset.roster[0]?.any (·.style.sinceTurn == some ⟨0,0⟩)) "per-turn counts"
  let splash ← lookup c.passives (·.key == "Stance_AOEOnSwitch")
  let armed := a.put 0 {maelle with equipped := [splash]}
  let change := Event.effect 0 0 .virtuose 1
  ensure (run armed [change]).toOption.isNone "missing stance damage"
  let bad := {armed with switchHits := [(0,.switchAll,[⟨0,1,{amount := 1,connected := some true}⟩])]}
  ensure (run bad [change]).toOption.isNone "switch damage on ally"
  let shell ← lookup c.passives (·.key == "Stance_ShellOutVStance")
  let left ← expect (run (a.put 0 {maelle with equipped := [shell]}) [change,.effect 0 0 .defensive 1])
  ensure (left.roster[0]?.any (·.has .shell)) "Shell on leaving Virtuose"

def defenseChecks (c : Catalog) : IO Unit := do
  let book := c.book
  let actor := fun (keys : List String) => do
    let ids ← keys.mapM (fun key : String => lookup c.passives (·.key == key))
    pure {hero with equipped := ids}
  let long ← actor ["ParryHelper","LongerDodge"]
  let short ← actor ["ParrySpecialist"]
  let closed ← actor ["BestDefense"]
  let mixed ← actor ["ParrySpecialist","ParryHelper"]
  let check := fun u time =>
    validateDefense book u {target := 0,input := .parry,reaction := .parry 1,timing := time} none
  ensure ((check long (some ⟨100,124⟩)).toOption.isSome &&
    (check long (some ⟨100,125⟩)).toOption.isNone &&
    (check short (some ⟨100,74⟩)).toOption.isSome &&
    (check short (some ⟨100,75⟩)).toOption.isNone) "owner-local parry window"
  ensure ((check long none).toOption.isNone && (check closed none).toOption.isNone &&
    (check mixed (some ⟨100,0⟩)).toOption.isNone) "unknown window, lock or ambiguous stacking"
  ensure ((← expect (defenseWindow book long .dodge 80)) == 100 &&
    (← expect (defenseWindow book closed .dodge 80)) == 0) "dodge duration and lock"
  let shooter ← actor ["PiercingShot","ComboAttack1","ComboAttack2","ComboAttack3","BreakingAttack"]
  ensure ((← expect (attackTraits book shooter enemy .aim)) == ⟨0,false,true⟩ &&
    (← expect (attackTraits book shooter enemy .base)) == ⟨3,true,false⟩) "attack mode separation"
  let dark ← actor ["SkillsConversionToDark"]
  let both ← actor ["SkillsConversionToDark","SkillsConversionToVoid"]
  ensure ((← expect (converted book dark enemy .skill .fire)) == .dark &&
    (← expect (converted book dark enemy .base .fire)) == .fire &&
    (converted book both enemy .skill .fire).toOption.isNone) "conflicting element conversions"
  let bypass ← actor ["BypassAffinities"]
  let coat ← actor ["DarkCoat"]
  let ctx : Context := {mode := .skill,tags.element := some .dark}
  ensure ((← expect (affinity book enemy coat ctx .neutral)) == .resistant &&
    (← expect (affinity book bypass coat ctx .neutral)) == .neutral &&
    (← expect (affinity book bypass enemy ctx .weak)) == .weak &&
    (affinity book enemy coat ctx .weak).toOption.isNone) "resistance and bypass"

def hitChains (c : Catalog) : IO Unit := do
  let book := c.book
  let start := fun (keys : List String) => do
    let ids ← keys.mapM (fun key => lookup c.passives (·.key == key))
    pure (scene.put 0 {hero with equipped := ids,hp := 100})
  let hit := fun amount => Event.hit ⟨2,0,{amount,reason := some 1}⟩
  let run := fun a es => expect (resolve book 500 a es)
  let get := fun (a : Arena) => expect (a.get 0)
  let delta := fun u => expect (adjustments book .dealt u enemy {mode := .base})
  let low ← start ["Shortcut","FreezeOnLowHP","SosPower"]
  let boundary ← run low [hit 70]
  ensure ((← get boundary).has .powerful && !(← get boundary).immediateTurn &&
    (← expect (boundary.get 2)).has .frozen) "inclusive freeze at 30%, strict shortcut"
  let under ← run boundary [hit 1]
  ensure ((← get under).immediateTurn && (← get under).spent.length == 3) "cross below 30%"
  let later ← run under [.endTurn 0,.effect 1 0 .heal 100,hit 80]
  ensure (!(← get later).immediateTurn) "Shortcut stays spent"
  let ko ← run low [hit 100]
  ensure (!(← get ko).has .powerful && (← expect (ko.get 2)).has .frozen &&
    !(← get ko).immediateTurn) "zero HP can freeze, SOS needs positive HP"
  let healFromLow ← run (low.put 0 {(← get low) with hp := 10}) [.effect 1 0 .heal 5]
  ensure ((← get healFromLow).has .powerful && !(← get healFromLow).immediateTurn)
    "SOS reads new HP, Shortcut requires crossing"
  let order := ko.trace.reverse.filterMap fun e => match e with
    | .callback 0 _ sig _ => if [.atMostThirty,.belowThirty].contains sig then some sig else none
    | .signal 0 _ .death => some Signal.death
    | _ => none
  ensure (order == [.belowThirty,.atMostThirty,.death]) "HP listeners before death in the supplied order"
  let lives ← start ["FirstLife","SecondChance","DamageBonusOnRevive","EmpoweringDeath","LongerPowerful"]
  ensure ((← delta (← get lives)) == [25]) "first life"
  let up ← run lives [hit 100,.completeRevive 0 0,hit 1]
  ensure ((← delta (← get up)) == [-20,30] && (← get up).hp == 99 &&
    (← expect (up.get 1)).statuses == [⟨.powerful,1,some 5⟩]) "death effects before next hit"
  let again ← run up [hit 100,.effect 1 0 .revive 100]
  ensure ((← delta (← get again)) == [-20,60]) "second revival, one death penalty"
  let clean ← start ["CleasLife","Immaculate","PowerDodgeCombo","ParryDamageNoDodge"]
  let dodge := Event.signal 0 2 .dodge
  let streak ← run clean ([.signal 0 0 .turn,.effect 0 0 .shield 1,hit 40,.signal 0 2 .parry] ++
    List.replicate 12 dodge)
  ensure ((← delta (← get streak)) == [30,50,5]) "shielded damage, capped dodges"
  ensure (resolve book 100 streak [.hit ⟨2,0,{amount := 1}⟩]).toOption.isNone "missing damage reason"
  let hurt ← run streak [hit 50,.signal 0 0 .turn]
  ensure ((← delta (← get hurt)).isEmpty && (← get hurt).hp == 50) "injury clears bonuses"
  ensure ((← get (← run hurt [.signal 0 0 .turn])).hp == 100) "clean interval"
  let noHeal ← start ["Confident"]
  ensure ((← get (← run noHeal [hit 50,.effect 1 0 .heal 100])).hp == 50) "blocked heal"
  let marks ← start ["MarkOnBreak","PowerlessMark","GreatFireBreak","DoubleBurn","CritAppliesBurn"]
  let broke ← run marks [.signal 0 2 .critical,.signal 0 2 .breakEnemy]
  let target ← expect (broke.get 2)
  ensure (target.has .mark && target.has .powerless && target.stacks .burning == 4)
    "doubling existing Burn does not reapply a new Burn"
  let gear ← start ["Perfection_StartRankBButLessHP","Perfection_PowerlessOnS","Perfection_HealRankDownMedium"]
  let ready ← run (gear.put 0 {(← get gear) with style.meter := some (meter 0)}) [.signal 0 0 .battle]
  ensure ((← get ready).hp == 50 && (← get ready).style.meter.any (·.rank == .b)) "start B"
  let lost ← run ready [.effect 0 0 .setRank 5,.effect 0 0 .lowerRank 1]
  ensure ((← get lost).hp == 75 && (← expect (lost.get 2)).has .powerless) "promotion and demotion"
  defenseChecks c

def drawCheck (book : Book) (id : Nat) (r : Rule) (kind : DrawKind) (key : String) : IO Unit := do
  let u := {hero with equipped := [id],ap := 0,style.wheel := some ⟨1,false⟩,style.mask := some .balanced}
  let u := if kind == .whilePowerful then {u with statuses := [⟨.powerful,1,some 3⟩]} else u
  let a := scene.put 0 u
  let events := [Event.signal 0 2 r.trigger]
  let success := match kind with
    | .native | .whilePowerful | .delayedMark => DrawResult.fired true
    | .slot => .position 4
    | _ => .sample 1 10
  let d : DrawReport := ⟨0,0,2,id,success⟩
  let run := fun reports => resolve book 100 {a with reports} events
  ensure ((run []).toOption.isNone && (run [{d with source := 1}]).toOption.isNone &&
    (run [{d with target := 1}]).toOption.isNone && (run [{d with passive := id+1}]).toOption.isNone &&
    (run [{d with serial := 1}]).toOption.isNone) key
  let b ← expect (run [d])
  ensure (b.nextDraw == 1 && b.reports.isEmpty &&
    (resolve book 100 {b with reports := [d]} events).toOption.isNone) key
  if kind == .slot then
    ensure (b.roster[0]?.any (fun v => v.style.wheel == some ⟨4,false⟩ && v.style.mask == some .almighty)) key
    return
  if kind == .delayedMark || kind == .aimMark then
    ensure (outcome b == .wait && b.roster[2]?.any (fun t => !t.has .mark) &&
      (resolve book 50 b [.resumeMark 1 true]).toOption.isNone) key
    let resumed ← expect (resolve book 50 b [.resumeMark 0 true])
    ensure (resumed.roster[2]?.any (·.has .mark) && resumed.pendingMarks.isEmpty &&
      (resolve book 50 resumed [.resumeMark 0 true]).toOption.isNone) key
    let cancelled ← expect (resolve book 50 b [.resumeMark 0 false])
    ensure (cancelled.pendingMarks.isEmpty && cancelled.roster[2]?.any (fun t => !t.has .mark)) key
  else
    let recipient := if r.scope == .owner then 0 else 2
    ensure (b.trace.contains (.effect 0 recipient r.op r.amount) && b.roster[recipient]? != a.roster[recipient]?) key
  let miss := match success with
    | .fired _ => DrawResult.fired false
    | _ => .sample 1 1
  let skipped ← expect (run [{d with result := miss}])
  ensure (skipped.nextDraw == 1 && skipped.pendingMarks.isEmpty &&
    !skipped.trace.any (fun e => match e with | .effect .. => true | _ => false)) key

def callbackChains (c : Catalog) : IO Unit := do
  let book := c.book
  let id := fun key => lookup c.passives (·.key == key)
  let links ← ["PowerfulOnShell","RushOnPowerful","ShellOnRush"].mapM id
  let linked := scene.put 0 {hero with equipped := links}
  let chain ← expect (resolve book 240 linked [.effect 0 1 .shell 3,.effect 0 1 .shell 5])
  let ally ← expect (chain.get 1)
  ensure (ally.has .powerful && ally.has .shell && ally.has .rush &&
    ally.statuses.all (·.remaining == some 5) && chain.buffChain.isEmpty &&
    (chain.trace.filter (· == .effect 0 1 .linkedPower 1)).length == 2) "buff cycle scoped to one action"
  let spins ← ["Masks_BestialMeter+OnParrybutResetOnDMG","Masks_APOnAlmighty"].mapM id
  let wheel := {hero with
    equipped := spins,ap := 0,style.wheel := some ⟨3,false⟩,
    style.mask := some .heavy,style.startingSlot := some 1}
  let hit := Event.hit ⟨2,0,{amount := 1,reason := some 1,connected := some true}⟩
  let moved ← expect (resolve book 100 (scene.put 0 wheel) [.signal 0 2 .parry,hit])
  ensure (moved.roster[0]?.any (fun x => x.ap == 3 && x.style.wheel == some ⟨1,false⟩))
    "entry grant and reset to observed starting slot"
  let both ← id "AttackSunItemMoon"
  let changed ← expect (resolve book 80 (scene.put 0 {sciel with equipped := [both]})
    [.signal 0 2 .base,.signal 0 0 .item])
  ensure (changed.roster[0]?.any (fun x => x.style.sun == 1 && x.style.moon == 1)) "two triggers"
  let burn ← id "AttackBurnWhilePowerful"
  let strike := Event.hit ⟨0,2,{amount := 1,connected := some true}⟩
  let draw : DrawReport := ⟨0,0,2,burn,.fired true⟩
  let base := scene.put 0 {hero with equipped := [burn]}
  let off ← expect (resolve book 60 {base with reports := [draw]} [strike])
  ensure (off.nextDraw == 0 && off.reports == [draw]) "inactive condition does not debit a draw"
  let on ← expect (resolve book 60 off [.effect 0 0 .powerful 3,strike])
  ensure (on.nextDraw == 1 && on.roster[2]?.any (·.has .burning)) "on-contact draw"
  IO.println "Ordered draws, delayed Mark, buff cycles and wheel resets passed."

def revivalChecks (c : Catalog) : IO Unit := do
  let chance ← lookup c.passives (·.key == "SecondChance")
  let actor := {hero with equipped := [chance]}
  let a := (scene.put 0 actor).put 1 actor
  let h := fun i => Event.hit ⟨2,i,{amount := 20}⟩
  let queue ← expect (resolve c.book 100 a [h 1,h 0])
  ensure (queue.revivals.map Revival.actor == [1,0] && outcome queue == .wait)
    "death requests keep insertion order, not actor order"
  ensure ((resolve c.book 40 queue [.completeRevive 1 0]).toOption.isNone &&
    (resolve c.book 40 queue [.completeRevive 0 0]).toOption.isNone) "no out-of-order revival"
  let first ← expect (resolve c.book 40 queue [.completeRevive 0 1])
  let last ← expect (resolve c.book 40 first [.completeRevive 1 0])
  ensure (outcome first == .wait && outcome last == .fighting && last.revivals.isEmpty &&
    (resolve c.book 40 last [.completeRevive 1 0]).toOption.isNone) "no replay or early completion"
  let all ← expect (resolve c.book 500 a [h 1,h 0,.completeRevive 0 1,.completeRevive 1 0])
  ensure (last.trace == all.trace && last.roster == all.roster) "split and joined host deliveries"
  let partialHP := scene.put 0 {hero with hp := 1,maxHP := 101}
  let healed ← expect (resolve c.book 50 partialHP [.effect 1 0 .heal 50])
  let revived ← expect (resolve c.book 50 partialHP [h 0,.effect 1 0 .revive 25])
  ensure (healed.roster[0]?.any (·.hp == 52) && revived.roster[0]?.any (·.hp == 26))
    "nearest integer for healing and ceiling for resurrection"

def physicalHit : Hit :=
  {amount := 1,connected := some true,enteredRaw := some true,reason := some 1,criticalHit := some true,
   frame := some 10,lightRoll := some true,lightCritTurns := some 3,lightFireTurns := some 3,
   burningMarkAccepted := some true,shotFactor := some 100,baseElement := some 7,roulette := some true,
   randomDefense := some (75,true),defensePaid := some true,shieldBroadcast := some true,
   forceReplay := some true,sniperBreak := some true,removedMark := some false}

def rawTrace (a : Arena) : List RawChange :=
  a.trace.reverse.filterMap fun e => match e with
    | .rawAction _ _ _ change => some change
    | _ => none

def rawLabel (rule : HitRule) : RawChange → String
  | .bonus _ | .factor .. => "AddDamageModifier"
  | .spendAP _ => if rule == .defensiveMode then "TryConsumeAP" else "ReduceAP"
  | .gauge _ => "ChangeGradientGauge"
  | .spread _ => "ActivateBuff"
  | .convertStains => "ConsumeStainAtIndex"
  | .clearStains => "ConsumeAllStains"
  | .putFate => "ApplyForetell"
  | .spendFate _ => "ConsumeForetell"
  | .sun => "AddSunCharges"
  | .moon => "AddMoonCharges"
  | .gainAP _ => "GainAP"
  | .strip .. => "TryConsumeShieldPoints"
  | .spendBurn _ => "TryRemoveBuffStacks"
  | .burn _ => "ActivateBuff"
  | .heal _ => "RecoverHP"
  | .preserveMark => "SetIgnoreMarkedRemoval"
  | .breakTarget => "TryPerformBreakStun"
  | .play => "Force Play Again"

/-- One activating witness for each equipped passive, including turn listeners
that run before the first strike. The one point here is the final native amount. -/
def checkHitRule (book : Book) (id : Nat) (key : String) (rule : HitRule) : IO (List String) := do
  let series : FrameSeries := ⟨some 1,some 1,1⟩
  let history : RawHistory :=
    {nextNonCrit := true,parries := 2,shots := 9,versatile := true,gradient := true,
     baseSeries := series,skillSeries := series,mixedSeries := series}
  let u := {hero with
    equipped := [id],ap := 5,shields := if [.sacrifice,.shieldAffinity].contains rule then 2 else 0,
    raw := history}
  let v := {enemy with
    shields := if [.steal,.stripMark].contains rule then 2 else 0,
    statuses := [⟨.mark,1,none⟩,⟨.stunned,1,none⟩,⟨.burning,5,none⟩]}
  let a := (scene.put 0 u).put 2 v
  let start ← if [.cheater,.faster,.excessAP,.initiative].contains rule then do
    let trigger := if rule == .initiative then Signal.battle else Signal.turn
    let replay := rule == .cheater || rule == .faster
    if replay then
      ensure ((resolve book 100 a [.signal 0 0 trigger]).toOption.isNone) key
    let b ← expect (resolve book 100 {a with turnChecks := if replay then [(0,id,true)] else []}
      [.signal 0 0 trigger])
    let wearer ← expect (b.get 0)
    ensure (b.turnChecks.isEmpty && (if replay then wearer.immediateTurn
      else if rule == .excessAP then wearer.ap == 4 else wearer.initiativeAdded == 1000)) key
    pure b
  else pure a
  if rule == .initiative then return ["AddInitiative"]
  if rule == .cheater then return ["Force Play Again"]
  let (src,dst) := if rule.listens .dealt then (0,2) else (2,0)
  let reason := match rule with
    | .sacrifice | .consume | .frenzyBase | .versatile => 4
    | .sniper | .triggerHappy => 3
    | _ => 1
  let h := {physicalHit with reason := some reason,criticalHit := some (rule != .alternating)}
  let run := fun hit => resolve book 200 start [.hit ⟨src,dst,hit⟩]
  ensure ((run {h with enteredRaw := none}).toOption.isNone) key
  let b ← expect (run h)
  let x ← expect (b.get 0)
  let y ← expect (b.get 2)
  let xs : List RawChange := match rule with
    | .skill _ | .cleaBuff | .healerBuff | .frozenWard | .gradientCounter => []
    | .cheater | .initiative | .steal => []
    | .opening | .gradientPlus | .excessAP => [.factor 150 100]
    | .alternating => [.bonus 100]
    | .sacrifice => [.strip true 2,.bonus 200]
    | .firstExposed | .versatile => [.bonus 50]
    | .burnMark | .lightCrit | .lightFire => [.burn 3]
    | .consume => [.factor 150 100,.spendBurn 5]
    | .successive | .frenzy => [.factor 11 10]
    | .defensiveMode => [.spendAP 1,.factor 70 100]
    | .roulette | .faster => [.factor 50 100]
    | .frenzyBase | .doubleGradient | .parryBonus => [.factor 200 100]
    | .fullEnergy => [.spendAP 1,.bonus 20]
    | .stunReplay => [.play]
    | .lightHeal => [.heal 3]
    | .stripMark => [.strip false 2]
    | .pain => [.gainAP 1]
    | .randomDefense => [.factor 100 75]
    | .parade => [.bonus 10]
    | .keepMark => [.preserveMark]
    | .shieldAffinity => [.bonus 30]
    | .sniper => [.bonus 200,.breakTarget]
    | .triggerHappy => [.factor 100 100,.gainAP 2]
    | .weakening => [.factor 70 100]
  ensure (rawTrace b == xs) s!"{key} ordered actions {repr (rawTrace b)}"
  ensure (if dst == 0 then x.hp == 9 else y.hp == (if rule == .steal then 100 else 99)) key
  ensure (match rule with
    | .burnMark | .lightCrit | .lightFire => y.stacks .burning == 6
    | .consume => !y.has .burning
    | .lightHeal => x.hp == 13
    | .sacrifice => x.shields == 0
    | .stripMark => y.shields == 0
    | .steal => x.shields == 1 && y.shields == 1
    | .stunReplay => x.immediateTurn
    | .pain => x.ap == 6
    | .triggerHappy => x.ap == 7 && x.raw.shots == 10
    | .fullEnergy | .defensiveMode => x.ap == 4
    | .sniper => y.broken && !x.raw.sniper
    | .firstExposed => x.raw.exposed
    | _ => true) key
  if rule == .steal then return ["AddShieldPoints"]
  let removed := if rule == .firstExposed && x.raw.exposed then ["MarkBuffForRemoval"] else []
  return (rawTrace b).map (rawLabel rule) ++ removed

def hitInteractions (c : Catalog) : IO Unit := do
  let book := c.book
  let gear := fun (keys : List String) => keys.mapM fun key => lookup c.passives (·.key == key)
  let both := fun outgoing incoming => do
    let src := {hero with ap := 5,equipped := ← gear outgoing}
    let dst := {enemy with ap := 3,equipped := ← gear incoming}
    pure ((scene.put 0 src).put 2 dst)
  let run := fun a hit => resolve book 500 a [.hit ⟨0,2,hit⟩]
  let h := physicalHit
  let a ← both ["FullEnergyAttack"] ["DefensiveMode"]
  let b ← expect (run a h)
  let order := b.trace.reverse.filterMap fun e => match e with
    | .rawAction i _ _ (.spendAP _) => some i
    | .hpChanged i _ _ => some (i+10)
    | _ => none
  ensure (order == [0,2,12] && (← expect (b.get 0)).ap == 4 && (← expect (b.get 2)).ap == 2 &&
    (← expect (b.get 2)).hp == 99) "outgoing cost before incoming cost before final HP"
  ensure ((run a {h with defensePaid := none}).toOption.isNone) "no inferred AP payment"
  let miss := {h with amount := 0,connected := some false,criticalHit := some false}
  let early ← expect (run a {miss with enteredRaw := some false})
  let late ← expect (run a miss)
  ensure ((rawTrace early).isEmpty && rawTrace late == rawTrace b) "miss before or after raw damage"
  let shielded := fun (state : Arena) => do
    let target ← expect (state.get 2)
    pure (state.put 2 {target with shields := 3,statuses := [⟨.mark,1,none⟩]})
  let strip ← shielded (← both ["MarkBreakShields"] ["DefensiveMode"])
  let after ← expect (run strip h)
  ensure (rawTrace after == [.strip false 3,.spendAP 1,.factor 70 100]) "exposed before AP check"
  let steal ← shielded (← both ["CanStealShield"] ["ShieldAffinity"])
  ensure ((run steal h).toOption.isNone &&
    (run steal {h with shieldBroadcast := none}).toOption.isNone) "competing listeners need host order"
  let first ← expect (run steal {h with shieldListeners := some true})
  let last ← expect (run steal {h with shieldListeners := some false})
  ensure ((← expect (first.get 0)).shields == 1 && (← expect (last.get 0)).shields == 3 &&
    (← expect (first.get 2)).shields == 0 && (← expect (last.get 2)).shields == 0)
    "listener before or after remaining shield removal"
  let grab := fun keys => do
    let start ← shielded (← both keys [])
    let result ← expect (run start h)
    pure (← expect (result.get 0)).shields
  ensure ((← grab ["CanStealShield","MarkBreakShields"]) == 3 &&
    (← grab ["MarkBreakShields","CanStealShield"]) == 0) "snapshot at the actual listener"
  let frames := fun name reason => do
    let start ← both name []
    let hit := fun frame => Event.hit ⟨0,2,{h with frame := some frame,reason := some reason}⟩
    let result ← expect (resolve book 500 start [hit 3,hit 3,hit 4,hit 4])
    ensure ((run result {h with frame := some 3,reason := some reason}).toOption.isNone) "stale frame"
    let reset ← expect (resolve book 500 result [.endTurn 0,hit 5])
    ensure (rawTrace reset == rawTrace result) "end-turn counter reset"
    pure (rawTrace result)
  ensure ((← frames ["Frenzy","SecondHitDontConsumeMark"] 1) ==
    [.factor 11 10,.preserveMark,.factor 11 10,.preserveMark]) "same-frame skill recipients"
  ensure ((← frames ["FrenzyAttack"] 4) == [.factor 200 100,.factor 300 100]) "base reads before increment"
  let frenzy ← both ["Frenzy","DamageBonusPerHit"] []
  let series := [3,4,5].map fun frame => Event.hit ⟨0,2,{h with frame := some frame}⟩
  let combo ← expect (resolve book 500 frenzy series)
  ensure (rawTrace combo == [.factor 11 10,.factor 11 10,.factor 121 100,.factor 121 100])
    "skill and mixed counters use a power on the third frame"
  let fire ← both ["LightDamageBurn"] []
  ensure ((run fire {h with lightFireTurns := none}).toOption.isNone &&
    !(← expect ((← expect (run fire {h with lightFireTurns := some 0})).get 2)).has .burning)
    "native activation can fail even after a positive random roll"
  let shots ← both ["TriggerHappy"] []
  let shot := {h with reason := some 3}
  ensure ((run shots {shot with shotFactor := none}).toOption.isNone &&
    (run shots {shot with shotFactor := some 200}).toOption.isNone) "require observed switch arm"
  let parry := fun keys => do
    let start ← both keys []
    pure (parryCredit book (← expect (start.get 0)) 1).toOption
  ensure ((← parry ["ManOfParry"]) == some 2 && (← parry ["PowerOfPain"]) == some 0 &&
    (← parry ["ManOfParry","PowerOfPain"]).isNone) "parry AP conflict"
  let random ← both ["Roulette"] ["RandomDefense"]
  ensure ((run random {h with roulette := none}).toOption.isNone &&
    (run random {h with randomDefense := some (49,false)}).toOption.isNone) "random facts required"
  IO.println "Raw listener ordering, shield snapshots, AP, misses and per-frame counters passed."

def statusChains (c : Catalog) : IO Unit := do
  let book := c.book
  let find := fun name => lookup c.passives (·.key == name)
  let equip := fun slots => scene.put 0 {hero with equipped := slots,ap := 0}
  let run := fun (a : Arena) facts events => resolve book 400 {a with buffReports := facts} events
  let target := fun (a : Arena) => expect (a.get 2)
  let player := fun (a : Arena) => expect (a.get 0)
  let attempt := fun tag => Event.status 0 2 ⟨tag,1,some 3⟩ false
  for (name,rule) in BuffOrder.rules do
    let id ← find name
    ensure (((book[id]?.join).bind Rule.intercept) == some rule) name
    if rule == .markBurn then continue
    let some kind := BuffOrder.replacementClass rule | continue
    let some tag := BuffOrder.sourceClass rule | throw <| IO.userError name
    let state := equip [id]
    let longer := BuffOrder.extendsBuff rule
    let turns := if longer then 5 else 3
    let outer : BuffOrder.Report :=
      {serial := 0,src := 0,dst := 2,effect := ⟨tag,1,some 3⟩,order := [(0,id)],
       selectedDuration := if longer then some 5 else none,result := .prevented}
    let inner : BuffOrder.Report :=
      {serial := 1,src := 0,dst := 2,parent := some 0,effect := ⟨kind,1,some turns⟩,result := .admitted}
    let events := [attempt tag]
    let b ← expect (run state [outer,inner] events)
    let dst ← target b
    ensure (b.buffReports.isEmpty && b.addStack.isEmpty && dst.has tag && dst.has kind &&
      dst.statuses == [⟨kind,1,some turns⟩]) name
    let rejected ← expect (run state [outer,{inner with result := .rejected}] events)
    ensure (!(← target rejected).has tag && rejected.buffReports.isEmpty) s!"{name} rejected child"
    ensure ((run state [outer] events).toOption.isNone &&
      (run state [outer,{inner with parent := none}] events).toOption.isNone &&
      (run state [{outer with result := .admitted},inner] events).toOption.isNone) s!"{name} nested holds"
  let auto ← find "AutoDispelEnergy"
  let paid ← find "DispelOnAPConsume"
  let cold : BuffOrder.Report :=
    {serial := 0,src := 2,dst := 0,effect := ⟨.frozen,1,some 2⟩,
     order := [(0,auto),(0,paid)],result := .prevented}
  let freeze := Event.effect 2 0 .freeze 2
  let a := equip [auto,paid]
  let first ← expect (run a [cold] [freeze])
  ensure ((← player first).ap == 1 && !(← player first).has .frozen &&
    (← player first).spent == [auto]) "a veto does not skip the second listener"
  let reverseCold := {cold with order := cold.order.reverse}
  let rev ← expect (run (equip [paid,auto]) [reverseCold] [freeze])
  ensure ((← player rev).ap == 2) "paid listener saw zero AP before refund"
  let second ← expect (run first [{cold with serial := 1}] [freeze])
  let third ← expect (run second [{cold with serial := 2,result := .admitted}] [freeze])
  ensure ((← player third).ap == 0 && (← player third).has .frozen) "once per battle and AP exhaustion"
  let saved ← expect (run a [{cold with order := [],result := .resisted}] [freeze])
  ensure ((← player saved).spent.isEmpty && !(← player saved).has .frozen) "failed roll skips listeners"
  ensure ((run a [] [freeze]).toOption.isNone && (run a [reverseCold] [freeze]).toOption.isNone &&
    (run a [{cold with order := [(0,paid)]}] [freeze]).toOption.isNone &&
    (run a [{cold with order := [(0,paid),(0,paid)]}] [freeze]).toOption.isNone &&
    (run first [cold] [freeze]).toOption.isNone) "missing, reordered, omitted, duplicate or stale listener"
  -- The receiver can veto the original Slow after its replacement has
  -- completed. The dispel list contains the base class, not Greater Slow.
  let stronger ← find "GreaterSlow"
  let gifted := (equip [auto]).put 2 {enemy with equipped := [stronger]}
  let slow : BuffOrder.Report :=
    {serial := 0,src := 2,dst := 0,effect := ⟨.slow,1,some 3⟩,
     order := [(2,stronger),(0,auto)],result := .prevented}
  let replacement : BuffOrder.Report :=
    {serial := 1,parent := some 0,src := 2,dst := 0,effect := ⟨.greaterSlow,1,some 3⟩,result := .admitted}
  let slowEvents := [Event.effect 2 0 .slow 3]
  let slowA ← expect (run gifted [slow,replacement] slowEvents)
  let slowB ← expect (run gifted [{slow with order := slow.order.reverse},replacement] slowEvents)
  ensure ((← player slowA).ap == 2 && (← player slowA).has .greaterSlow &&
    (← player slowB).has .greaterSlow && (← player slowB).ap == 2 &&
    (run gifted [slow,{replacement with order := [(0,auto)]}] slowEvents).toOption.isNone)
    "a parent veto cannot roll back a completed child or cancel later listeners"
  let shell ← find "GreaterShell"
  let extendShell ← find "LongerShell"
  let parent : BuffOrder.Report :=
    {serial := 0,src := 0,dst := 0,effect := ⟨.shell,1,some 3⟩,result := .prevented,
     order := [(0,shell),(0,extendShell)],selectedDuration := some 5}
  let child : BuffOrder.Report :=
    {serial := 1,parent := some 0,src := 0,dst := 0,effect := ⟨.greaterShell,1,some 5⟩,result := .admitted}
  let shield ← expect (run (equip [shell,extendShell]) [parent,child] [.effect 0 0 .shell 3])
  ensure ((← player shield).statuses == [⟨.greaterShell,1,some 5⟩] &&
    (shield.trace.filter (· == .signal 0 0 .appliedShell)).length == 1)
    "parent duration edits after activation cannot extend the child again"
  let markBurn ← find "MarkIsBurn"
  let extend ← find "BurnDurationIncrease"
  let twice ← find "DoubleMark"
  let mark := Event.effect 0 2 .mark 1
  let outer : BuffOrder.Report :=
    {serial := 0,src := 0,dst := 2,effect := ⟨.mark,1,none⟩,castOK := some true,
     order := [(0,markBurn),(0,twice)],result := .prevented}
  let inner : BuffOrder.Report :=
    {serial := 1,parent := some 0,src := 0,dst := 2,effect := ⟨.burning,3,some 3⟩,
     order := [(0,extend)],result := .admitted}
  let fire ← expect (run (equip [markBurn,twice,extend]) [outer,inner] [mark])
  let flow := fire.trace.reverse.filterMap fun e => match e with
    | .buffVisit _ _ id => some id
    | .buffFinish serial => some (1000+serial)
    | _ => none
  ensure (flow == [markBurn,extend,1001,twice,1000] &&
    (← target fire).statuses == [⟨.burning,3,some 5⟩] &&
    !fire.trace.contains (.signal 0 2 .appliedMark) && fire.trace.contains (.signal 0 2 .appliedBurn))
    "nested Burn finishes before remaining parent listeners"
  let markReport := {outer with order := [(0,twice)],result := .admitted}
  let marked ← expect (run (equip [twice]) [markReport] [mark])
  let hit := fun why check removed =>
    Event.hit ⟨0,2,{physicalHit with reason := some why,markCheck := some check,removedMark := some removed}⟩
  let regular := MarkCheck.broadcast true false
  let excluded ← expect (run marked [] [hit 2 regular false,hit 6 regular false,
    hit 1 (.broadcast false false) false,hit 1 (.broadcast true true) false,hit 1 .noBroadcast false])
  ensure ((← target excluded).stacks .doubleMark == 2) "excluded reasons, zero input and preservation"
  let one ← expect (run excluded [] [hit 1 regular false])
  let two ← expect (run one [] [hit 1 regular true])
  ensure ((← target one).stacks .doubleMark == 1 && (← target one).has .mark &&
    !(← target two).has .mark && (run marked [] [hit 1 regular true]).toOption.isNone &&
    (run marked [] [.hit ⟨0,2,physicalHit⟩]).toOption.isNone) "Mark debit and removal differ"
  let retain ← find "SecondHitDontConsumeMark"
  let preserve ← expect (run (equip [twice,retain]) [markReport] [mark])
  let prime ← expect (run preserve [] [hit 1 regular false])
  let later := fun ignored => Event.hit ⟨0,2,
    {physicalHit with frame := some 11,markCheck := some (.broadcast true ignored)}⟩
  ensure ((run prime [] [later false]).toOption.isNone &&
    (← target (← expect (run prime [] [later true]))).stacks .mark == 1)
    "ignore flag protects the remaining Mark charge"
  let longer ← find "LongerBreak"
  let stun : BuffOrder.Report :=
    {serial := 0,src := 0,dst := 2,effect := ⟨.stunned,1,some 3⟩,
     order := [(0,longer)],result := .admitted,breakReference := some true}
  let broken ← expect (run (equip [longer]) [stun] [attempt .stunned])
  ensure ((← target broken).statuses == [⟨.stunned,1,some 4⟩] && (← target broken).breakBlocked &&
    (run broken [] [.effect 0 2 .breakTarget 1]).toOption.isNone &&
    (run (equip [longer]) [{stun with breakReference := none}] [attempt .stunned]).toOption.isNone)
    "longer break and blocker reference"
  IO.println "All 13 status interceptors passed combat replay, including nested replacements and Mark debits."

def lifeChecks (c : Catalog) : IO Unit := do
  let book := c.book
  let find := fun name => lookup c.passives (·.key == name)
  let equip := fun slots => scene.put 0 {hero with equipped := slots}
  let run := fun a es => resolve book 300 a es
  let player := fun (a : Arena) => expect (a.get 0)
  let lethal := Event.hit ⟨2,0,{amount := 10}⟩
  let start := [Event.signal 0 0 .battle]
  for (name,tag) in [("ReviveWithRegen",Status.regen),("ReviveWithPower",.powerful),
      ("ReviveWithShell",.shell),("ReviveWithRush",.rush)] do
    let id ← find name
    let revived ← expect (run (equip [id]) [lethal,.effect 1 0 .revive 50])
    ensure (revived.delayed == [⟨0,0,id⟩] && (← player revived).statuses.isEmpty &&
      (run revived [.resumeStatus 0 0 399]).toOption.isNone &&
      (run revived [.resumeStatus 0 1 400]).toOption.isNone) name
    let b ← expect (run revived [.resumeStatus 0 0 400])
    ensure ((← player b).statuses == [⟨tag,1,some 3⟩] && b.delayed.isEmpty &&
      (run b [.resumeStatus 0 0 401]).toOption.isNone) name
  let clea ← find "CleasDeath"
  for (name,tag) in [("LastStandPowerful",Status.powerful),("LastStandShell",.shell),
      ("LastStandSpeed",.rush)] do
    let id ← find name
    let solo := {roster := #[{hero with equipped := [id]},enemy] : Arena}
    ensure ((← player (← expect (run solo start))).statuses == [⟨tag,1,some 3⟩]) name
    let a := (equip [clea,← find "SecondChance"]).put 1 {hero with equipped := [id]}
    let b ← expect (run a [.signal 1 1 .battle,lethal])
    let survivor ← expect (b.get 1)
    let order := b.trace.reverse.filterMap fun e => match e with
      | .status _ _ effect _ => some effect.tag
      | .effect _ 1 op _ => if op == .powerful || op == .shell || op == .rush then some tag else none
      | _ => none
    ensure (order == [.clea,tag] && survivor.has tag && survivor.has .clea &&
      b.revivals.length == 1) s!"{name} before queued resurrection"
    let hit := Event.hit ⟨1,2,{amount := 1,enteredRaw := some true}⟩
    let d ← expect (run b [.completeRevive 0 0,hit,.hit ⟨2,1,{amount := 10}⟩])
    ensure (rawTrace d == [.bonus 25] && !(← expect (d.get 1)).has .clea) "Clea removal"
  let one ← find "TheOne"
  let chosen := equip [one]
  ensure ((run chosen start).toOption.isNone &&
    (run {chosen with oneChecks := [(0,1,0)]} start).toOption.isNone) "The One needs both switch results"
  let single ← player (← expect (run {chosen with oneChecks := [(0,1,1)]} start))
  ensure (single.hp == 1 && single.maxHP == 1 && single.baseHP == some 1) "The One"
  let media ← find "InMediasRes"
  ensure (run (equip [media]) start).toOption.isNone "unobserved base HP"
  let stats := scene.put 0 {hero with hp := 99,baseHP := some 81,equipped := [media]}
  let sos ← find "Solidifying"
  ensure (run (stats.put 0 {hero with baseHP := some 81,equipped := [media,sos]}) start).toOption.isNone
    "manual HP broadcast requires threshold evidence"
  let clamped ← player (← expect (run stats start))
  ensure (clamped.hp == 41 && clamped.maxHP == 41 && clamped.shields == 3) "base HP round and cap"
  let fate ← find "Foretell_HealSelfOnConsume"
  let marked := scene.put 0 {sciel with equipped := [fate]}
  let spent ← expect (run marked [.effect 0 2 .skillForetell 4,.collect 0 2 (some 3) .plain])
  ensure ((← player spent).hp == 16 && (← expect (spent.get 2)).stacks .foretell == 1)
    "heal only consumed Foretell"
  for (name,tag,dst,duration) in [("PowerBreakerDodge",Status.defenseless,2,3),
      ("SpeedSterDodge",.initiative15,0,5)] do
    let id ← find name
    let a := equip [id]
    let dodge := [Event.signal 0 2 .dodge]
    ensure ((run a dodge).toOption.isNone &&
      (run {a with dodgeChecks := [(0,id,2499)]} dodge).toOption.isNone) name
    let r : BuffOrder.Report := {serial := 0,src := 0,dst,effect := ⟨tag,1,some duration⟩,result := .admitted}
    let b ← expect (run {a with dodgeChecks := [(0,id,2499)],buffReports := [r]} dodge)
    let resisted ← expect (run {a with dodgeChecks := [(0,id,0)],buffReports := [{r with result := .resisted}]} dodge)
    let miss ← expect (run {a with dodgeChecks := [(0,id,2500)]} dodge)
    ensure ((← expect (b.get dst)).statuses == [r.effect] && !(← expect (miss.get dst)).has tag &&
      !(← expect (resisted.get dst)).has tag) name

def healChecks (c : Catalog) : IO Unit := do
  let book := c.book
  let find := fun name => lookup c.passives (·.key == name)
  let run := fun a es => resolve book 300 a es
  let player := fun (a : Arena) => expect (a.get 0)
  let share ← find "HealingShare"
  let care ← find "SharedCare"
  let cure ← find "GradientCure"
  let healer ← find "EmpoweredHealer"
  let source := {hero with equipped := [care,share]}
  let target := {hero with hp := 99,equipped := [share]}
  let a : Arena := {roster := #[source,target,{hero with equipped := [share]}]}
  let r : Recovery.Report :=
    {src := 0,dst := 1,reason := 1,order := [((0,care),true),((2,share),true),((0,share),true)]}
  let cast := [Event.effect 0 1 .heal 20]
  let play := fun report => run {a with healReports := [report]} cast
  let b ← expect (play r)
  let heals := b.trace.reverse.filterMap fun e => match e with
    | .recover _ j n => some (j,n)
    | _ => none
  ensure (heals == [(0,1000),(2,300),(0,300)] && (← player b).hp == 23 &&
    (← expect (b.get 1)).hp == 100 && (← expect (b.get 2)).hp == 13 &&
    b.healReports.isEmpty) "share pre-clamp, one generation, host cross-actor order"
  ensure ((run a cast).toOption.isNone && (play {r with order := r.order.reverse}).toOption.isNone &&
    (play {r with order := r.order.drop 1}).toOption.isNone &&
    (play {r with reason := 2}).toOption.isNone &&
    (← player (← expect (play {r with reason := 2,order := []}))).hp == 10) "healing reason and order"
  let blocked ← expect (play {r with order := r.order.map fun x => (x.1,false)})
  ensure ((← player blocked).hp == 10) "CheckCanRecoverHP veto"
  let tagged := {scene with gauge := some ⟨0,300⟩}
  let armed := tagged.put 0 {hero with equipped := [cure,healer]}
  let after ← expect (run armed [.signal 0 0 .healPre,.effect 0 1 .heal 10])
  ensure ((← player after).cureArmed && after.gauge.any (·.points == 0)) "armed on recipient only"
  let used ← expect (run after [.effect 0 0 .heal 10,.effect 0 0 .heal 10,
    .hit ⟨0,2,{amount := 1,enteredRaw := some true}⟩])
  ensure (!(← player used).cureArmed && used.gauge.any (·.points == 50) &&
    rawTrace used == [.factor 150 100]) "one Gradient Cure per arm and Empowered Healer"
  let counter ← find "GradientCounterCharge"
  for reason in [:12] do
    let fuel := tagged.put 0 {hero with equipped := [counter]}
    let d ← expect (run fuel [.hit ⟨0,2,{amount := 1,enteredRaw := some true,reason := some reason}⟩])
    let points := if [5,8,9,10,11].contains reason then 5 else 0
    ensure (d.gauge.any (·.points == points)) "Gradient Counter reason"
  let ice ← find "FreezeSelfOnLowHP2"
  let ready := scene.put 0 {hero with hp := 31,equipped := [ice]}
  let contact := fun n fired => Event.hit ⟨2,0,{amount := n,enteredRaw := some true,shieldBroadcast := fired}⟩
  let cold ← expect (run ready [contact 1 (some true)])
  ensure ((← player cold).has .frozen && (run cold [contact 0 none]).toOption.isNone) "freeze at 30%"
  let thawed ← expect (run cold [contact 0 (some false),contact 0 (some true),contact 1 (some true)])
  ensure (rawTrace thawed == [.factor 0 100,.factor 0 100] && !(← player thawed).has .frozen &&
    (← player thawed).hp == 29) "thaw on broadcast and no second crossing"
  for (grade,rate,threshold) in [("Low",40,20),("Medium",60,40),("High",80,50)] do
    let id ← find ("Weapon_ATKLifesteal" ++ grade)
    let base := scene.put 0 {hero with equipped := [id]}
    let hit := fun reason input => Event.hit
      ⟨0,2,{amount := 0,reason := some reason,shieldBroadcast := some true,inputDamage := input}⟩
    ensure (run base [hit 4 none]).toOption.isNone grade
    let no ← expect (run base [hit 4 (some threshold),hit 1 (some 1000)])
    let yes ← expect (run no [hit 4 (some (threshold+1))])
    ensure ((← player no).hp == 10 && (← player yes).hp == 10+rate) grade
  let low ← find "Weapon_ATKLifestealLow"
  let frozen := (scene.put 0 {hero with equipped := [low]}).put 2
    {enemy with statuses := [⟨.frozen,1,some 1⟩]}
  let strike := fun order => Event.hit ⟨0,2,
    {amount := 0,reason := some 4,inputDamage := some 500,shieldBroadcast := some true,publicOrder := order}⟩
  ensure ((run frozen [strike none]).toOption.isNone &&
    (run frozen [strike (some [(0,low),(0,low)])]).toOption.isNone) "mixed damage listeners need exact order"
  for first in [true,false] do
    let order := [(0,low),(2,book.size)]
    let replay ← expect (run frozen [strike (some (if first then order else order.reverse))])
    let actions := replay.trace.reverse.filterMap fun e => match e with
      | .recover .. => some true
      | .thaw .. => some false
      | _ => none
    ensure (actions == [first,!first]) "cross-actor public listener order"
  IO.println "22 life rules passed recovery, revival, threshold, dodge, and damage tests."

def burnChecks (c : Catalog) : IO Unit := do
  let book := c.book
  let find := fun name => lookup c.passives (·.key == name)
  let thunder ← find "ThunderSkillConsumeBurn"
  let mask ← find "AlmightyConsumeBurn"
  let twice ← find "AlmightyDoubleBurn"
  let spread ← find "AttackPropagatesBurn"
  let self ← find "SelfBurnButDmg+"
  let actor := fun slots => {hero with equipped := slots}
  let burnt := fun n => {enemy with statuses := [⟨.burning,n,some 3⟩]}
  let run := fun a events => resolve book 400 a events
  let flame := fun (a : Arena) i => (expect (a.get i)).map (·.stacks .burning)
  let turn := Event.signal 0 0 .turn
  let fire := fun target amount removed =>
    Event.hit ⟨0,target,
      {amount,reason := some 1,finalElement := some 4,enteredRaw := some true,thunderRemoved := removed}⟩
  let a : Arena := {roster := #[actor [thunder],burnt 132,burnt 8]}
  ensure ((run a [fire 1 1 none]).toOption.isNone && (run a [fire 1 1 (some 101)]).toOption.isNone &&
    (run a [fire 2 1 (some 9)]).toOption.isNone) "removal requires an output bounded by both limits"
  let hit ← expect (run a [fire 1 1 (some 73),fire 2 1 none])
  ensure (rawTrace hit == [.spendBurn 73,.bonus 146,.bonus 146] && (← flame hit 1) == 59 &&
    (← flame hit 2) == 8 && (run hit [fire 2 1 (some 1)]).toOption.isNone) "first target debit only"
  let again ← expect (run hit [.endTurn 0,turn,fire 2 1 (some 8)])
  ensure ((← flame again 2) == 0 && (rawTrace again).drop 3 == [.spendBurn 8,.bonus 16])
    "Burn listener reset at turn end"
  let miss ← expect (run a [fire 2 0 (some 0),fire 1 0 none])
  let dry ← expect (run (a.put 1 enemy) [fire 1 1 none,fire 2 1 none])
  ensure (rawTrace miss == [.spendBurn 0] && (rawTrace dry).isEmpty && (← flame dry 2) == 8)
    "a zero result is cached"
  let wrongElement := Event.hit ⟨0,1,
    {amount := 1,reason := some 1,enteredRaw := some true,inputElement := some 4,finalElement := some 7}⟩
  let delayed ← expect (run a [wrongElement,fire 2 1 (some 3)])
  ensure (rawTrace delayed == [.spendBurn 3,.bonus 6]) "final element selects the first eligible hit"
  let dual := a.put 0 (actor [mask,thunder])
  let pre := Event.preVisit 0 mask {maskComponentSizes := some [2,1]}
  let both := Event.hit ⟨0,2,
    {amount := 1,reason := some 1,enteredRaw := some true,finalElement := some 4,
     maskRemoved := some 6,thunderRemoved := some 2}⟩
  let combined ← expect (run dual [pre,both])
  ensure ((← flame combined 2) == 0 &&
    rawTrace combined == [.spendBurn 6,.bonus 12,.spendBurn 2,.bonus 4]) "competing Burn listeners"
  ensure ((run dual [both]).toOption.isNone && (run dual [.preVisit 0 mask {}]).toOption.isNone &&
    (run dual [.preVisit 0 mask {maskComponentSizes := some [2]},both]).toOption.isNone &&
    (run combined [.endTurn 0,both]).toOption.isNone) "mask component and reset"
  let enter := Event.signal 0 0 .almighty
  let stacks ← expect (run (a.put 0 (actor [twice])) [enter,enter,wrongElement])
  ensure ((← flame stacks 1) == 528 && (← flame stacks 2) == 32 && rawTrace stacks == [.bonus 100])
    "Almighty doubles stacks and accumulates bonus"
  let swing := Event.hit ⟨0,1,{amount := 0,enteredRaw := some true,reason := some 4}⟩
  let victims := (a.put 0 (actor [spread])).put 2 enemy
  ensure ((run victims [turn,swing]).toOption.isNone &&
    (run {victims with spreadReports := [(0,1,some 1,true)]} [turn,swing]).toOption.isNone)
    "propagation excludes original victim"
  let spreadOut ← expect (run {victims with spreadReports := [(0,1,some 2,false),(0,1,some 2,true)]}
    [turn,swing,swing,swing])
  ensure ((← flame spreadOut 1) == 132 && (← flame spreadOut 2) == 100 &&
    rawTrace spreadOut == [.spread 100,.spread 100]) "failed activation preserves propagation"
  let ignited ← expect (run (a.put 0 (actor [self])) [turn,swing,
    .hit ⟨0,1,{amount := 1,reason := some 2,enteredRaw := some true}⟩])
  ensure ((← flame ignited 0) == 1 && ignited.trace.contains (.selfFire 0 5 3) &&
    rawTrace ignited == [.bonus 10]) "self Burn duration, multiplier and reason exclusion"
  IO.println "Burn consumption, mask snapshots, doubling and spread checks passed."

def elementChecks (c : Catalog) : IO Unit := do
  let book := c.book
  let find := fun name => lookup c.passives (·.key == name)
  let alt ← find "DMG+OnAlternatingPhysicalLight"
  let cycle ← find "Stains_ElementalCyclingDMG+"
  let physical ← find "PhysicalFighter"
  let cheap ← find "InflictMarkIfSkillLess4Ap"
  let overload ← find "GradientOvercharge"
  let shot ← find "ShotApplyAttackConsumeForetell"
  let equip := fun ids => scene.put 0 {hero with equipped := ids}
  let run := fun a events => resolve book 500 a events
  let turn := Event.signal 0 0 .turn
  let hit := fun reason element =>
    Event.hit ⟨0,2,{amount := 1,reason := some reason,enteredRaw := some true,inputElement := some element}⟩
  let t := hit 1
  let changes ← expect (run (equip [alt]) [turn,t 1,t 7,turn,t 1,t 1,turn,t 7])
  ensure (rawTrace changes == [.bonus 50,.bonus 50,.bonus 50]) "alternate activates on next turn"
  let history ← expect (run (equip [cycle]) [turn,t 2,turn,t 7,t 7,t 4,turn,t 2,t 2,turn,t 2])
  ensure (rawTrace history == [.bonus 0,.bonus 20,.bonus 20,.bonus 0]) "repeated element clears history"
  let fighter := {hero with equipped := [physical]}
  ensure ((← expect (converted book fighter enemy .skill .fire)) == .physical &&
    (← expect (converted book fighter enemy .base .physical)) == .physical) "physical conversion"
  let dead := {enemy with hp := 0,life := .dead}
  let enemies : Arena := {roster := #[{hero with equipped := [cheap]},enemy,dead,enemy]}
  let prepare := fun kind cost => Event.preVisit 0 cheap {kindAndCost := some (kind,cost)}
  let no ← expect (run enemies [prepare 2 1,prepare 1 4])
  let tagged ← expect (run no [prepare 1 3])
  ensure (no.roster.all (!·.has .mark) && (← expect (tagged.get 1)).has .mark &&
    !(← expect (tagged.get 2)).has .mark && (← expect (tagged.get 3)).has .mark &&
    (run enemies [.preVisit 0 cheap {}]).toOption.isNone) "cost ceiling, native type and living targets"
  let a := equip [overload]
  let pending ← expect (run a [turn])
  ensure (pending.gauge.any (·.points == 0) && pending.pendingGradient == [(0,0)] &&
    outcome pending == .wait && (start pending 2 0 0 [0]).toOption.isNone &&
    (run pending [.resumeGradient 0 0 999]).toOption.isNone &&
    (run pending [.resumeGradient 0 1 1000]).toOption.isNone &&
    (run pending [.endTurn 0]).toOption.isNone) "overcharge delay"
  let b ← expect (run pending [.resumeGradient 0 0 1000,t 2,.endTurn 0,turn,t 2])
  ensure (rawTrace b == [.factor 300 100] && (run b [.resumeGradient 0 0 1000]).toOption.isNone)
    "overcharge expires next turn"
  let fate := scene.put 0 {sciel with equipped := [shot,← find "Foretell_HealSelfOnConsume"]}
  let result ← expect (run fate [turn,hit 3 0,hit 3 0,hit 4 0,hit 4 0])
  let u ← expect (result.get 0)
  ensure (u.style.sun == 1 && u.style.moon == 1 && u.hp == 14 && !(← expect (result.get 2)).has .foretell &&
    rawTrace result == [.putFate,.sun,.putFate,.spendFate 2,.moon,.factor 200 100,.factor 200 100])
    "two shots, one Sun and a single Moon conversion before repeated bonuses"
  IO.println "Element history, skill cost, Gradient delay and Foretell shot checks passed."

def stainListenerChecks (c : Catalog) : IO Unit := do
  let book := c.book
  let find := fun name => lookup c.passives (·.key == name)
  let dark ← find "Stains_GenerateDarkStainRandom"
  let light ← find "Stains_GenerateLightStainRandom"
  let either ← find "Stains_GenerateLightOrDarkStainRandom"
  let fire ← find "Stains_AdditionalFire"
  let convert ← find "BaseAttackToDarkStain"
  let snapshot ← find "Stains_ConsumeFourDarkStainsDMG+OnSkills"
  let live ← find "DamageBonusDarkStains"
  let equip := fun ids xs => scene.put 0 {hero with equipped := ids,style.stains := xs}
  let run := fun a events => resolve book 500 a events
  let stains := fun (a : Arena) => (expect (a.get 0)).map (·.style.stains)
  let base := Event.hit ⟨0,2,{amount := 1,reason := some 4,enteredRaw := some true}⟩
  let skill := Event.hit ⟨0,2,{amount := 1,reason := some 1,enteredRaw := some true}⟩
  let spend := Event.consume 0 [.fire,.ice]
  let batch := Event.skillBatch 0 [.ice,.fire]
  let a := equip [dark,light,either,fire] [.fire,.ice]
  ensure ((run a [spend]).toOption.isNone &&
    (run {a with stainRolls := [(0,light,true,some .light)]} [spend]).toOption.isNone &&
    (run {a with stainRolls := [(0,dark,true,some .fire)]} [spend]).toOption.isNone)
    "reject missing, reordered and impossible stain results"
  let rolls := [(0,dark,true,some Stain.dark),(0,light,false,none),(0,either,true,some .light)]
  let added ← expect (run {a with stainRolls := rolls} [spend,skill])
  ensure ((← stains added) == [.dark,.light] && added.stainRolls.isEmpty &&
    rawTrace added == [.factor 150 100,.factor 150 100]) "random branch once per consumed map"
  let used := Event.consume 0 [.light]
  let again := [(0,dark,true,none),(0,light,true,some Stain.light),(0,either,false,none)]
  let gated ← expect (run {added with stainRolls := again} [used])
  ensure ((← stains gated) == [.dark,.light] && gated.stainRolls.isEmpty) "one Dark generation per turn"
  let next ← expect (run {gated with stainRolls := rolls} [.signal 1 1 .turn,used])
  ensure ((← stains next) == [.dark,.dark,.light]) "unguarded reset on another actor's turn"
  let one ← expect (run (equip [fire] []) [batch,.skillBatch 0 []])
  ensure ((← stains one) == [.ice,.fire,.fire]) "one extra Fire per nonempty batch, no recursion"
  let src := equip [convert] [.fire,.light,.dark]
  ensure ((run src [base]).toOption.isNone &&
    (run {src with darkSlots := [(0,0,3)]} [base]).toOption.isNone) "host stain queue position"
  let swapped ← expect (run {src with darkSlots := [(0,0,0),(0,1,1)]} [base,base])
  ensure ((← stains swapped) == [.dark,.dark,.dark] && swapped.darkSlots.isEmpty &&
    rawTrace swapped == [.convertStains]) "only first base hit converts"
  let reordered ← expect (run {src with darkSlots := [(0,0,2)]} [base])
  ensure ((← stains reordered) == [.light,.dark,.dark]) "re-read queue after each replacement"
  let allDark := List.replicate 4 Stain.dark
  let atStart := Event.preVisit 0 snapshot {}
  let noSnapshot := equip [snapshot] allDark
  ensure (run noSnapshot [skill]).toOption.isNone "no inferred pre-execution dark count"
  let prior ← expect (run (equip [snapshot,live] allDark) [atStart,skill,skill])
  let other ← expect (run (equip [live,snapshot] allDark) [atStart,skill])
  ensure (run prior [.finishSkill 0,skill]).toOption.isNone "expired pre-execution snapshot"
  ensure ((← stains prior).isEmpty && rawTrace prior ==
      [.clearStains,.factor 400 100,.clearStains,.factor 400 100] &&
    rawTrace other == [.factor 300 100,.clearStains,.clearStains,.factor 400 100])
    "snapshot and live count with opposite modifier order"
  let mixed ← expect (run (equip [dark,either] allDark) [skill])
  ensure (rawTrace mixed == [.factor 300 100]) "four Dark excludes only the Dark-only listener"
  IO.println "Stain batch, activation gates, dynamic queue and four-Dark order checks passed."

namespace Observed
open Listeners

def v : View := {owner := 0, allies := [2,0,1], foes := [3,4], roster := [0,2,3], choice := some 4}
def hit : Listeners.Hit := {source := 0, target := 3, raw := 40, critical := true}
def inc : Listeners.Hit := {source := 3, target := 0, raw := 100, element := 5}
def shot : Listeners.Hit := {hit with reason := 3, finalElement := 7}

abbrev Cases := List (Listeners.Event × List Request)

def exampleTape : Listener → Cases
  | .contamination => [(.propose 0 2,[.gainAP 2 9]), (.propose 0 2,[]), (.turn 3 2,[]),
      (.propose 0 1,[]), (.propose 0 2,[.gainAP 2 9])]
  | .statusAP => [(.propose 0 2,[]), (.turn 0 1,[]), (.propose 0 1,[.gainAP 3 9]), (.propose 0 2,[])]
  | .gradientTint => [(.itemEffect,[.gradient (1/20)])]
  | .bramble => [(.incoming inc,[.reflect 0 3 (1/10) 1 6]), (.incoming {inc with source := 0},[])]
  | .earthBurst => [(.breakStun 0 3,[.damage 0 3 5 5 1 0 6])]
  | .critical => [(.kill,[]), (.element 2,[]), (.element 0,[.forceCritical]), (.element 0,[])]
  | .cleanTurns => [(.turn 3 2,[]), (.turn 0 1,[]), (.outgoing hit,[.bonus (1/5)]),
      (.received inc,[]), (.outgoing hit,[]), (.turn 0 1,[]), (.outgoing hit,[.bonus 0])]
  | .share => [(.incoming inc,[.factor (1/2),.damage 3 2 5 (1/4) 1 0 6,.damage 3 1 5 (1/4) 1 0 6]),
      (.incoming {inc with reason := 6},[])]
  | .fireStain => [(.stains 1 2,[.addFire 2 2]), (.stains 2 1,[])]
  | .shotFate => [(.outgoing shot,[.foretell 3 1 8 false])]
  | .doubleRank => [(.points true true 1 8 2,[.replacePoints 10]), (.points true false 1 8 2,[])]
  | .doubleHit => [(.outgoing hit,[.arm 250]),
      (.resume 250 hit [4,3],[.damage 0 4 7 1 1 40 6,.damage 0 3 7 1 1 40 6])]
  | .feint => [(.turn 0 1,[.resetStacks [4], .activate 0 .barbapapa .permanent])] ++
      List.replicate 4 (.outgoing hit,[.factor 1]) ++ [(.outgoing hit,[.factor 7])]
  | .twilightFate => [(.twilight true 3,[.foretell 3 3 15 true,.foretell 4 3 15 true])]
  | .twilightDamage => [(.twilight true 3,[.damage 0 3 7 (3/2) (3/2) 0 6,.damage 0 4 7 (3/2) (3/2) 0 6])]
  | .chargeTempo => [(.charge 1 1 0 1,[.activate 3 .greaterSlow .permanent,
      .activate 4 .greaterSlow .permanent,.removeOwn .greaterRush]),
      (.twilight true 2,[.removeOwn .greaterSlow,.removeOwn .greaterRush])]
  | .twilightTempo => [(.twilight true 2,[.activate 2 .greaterRush .permanent,
      .activate 0 .greaterRush .permanent,.activate 1 .greaterRush .permanent,
      .activate 3 .greaterSlow .permanent,.activate 4 .greaterSlow .permanent]),
      (.twilight false 0,[.removeOwn .greaterSlow,.removeOwn .greaterRush])]
  | .phaseAura => [(.phase 0 2,[.activate 0 .shell .permanent]), (.phase 1 0,[.activate 0 .powerful .permanent]),
      (.twilight true 2,[.removeOwn .shell,.removeOwn .powerful,.activate 0 .rush .permanent]),
      (.twilight false 0,[.removeOwn .rush])]
  | .deathCard => [(.card 1,[.activate 0 .defenseless (.turns 99),.activate 2 .defenseless (.turns 99),
      .activate 3 .defenseless (.turns 99)]), (.card 2,[.removeOwn .defenseless])]
  | .foolMap => [(.collected 9,[.overrideMap 4 1]), (.collected 8,[.clearMap])]
  | .empressCard => [(.card 6,[.activate 0 .powerful (.turns 99)]), (.card 2,[.removeOwn .powerful])]
  | .evenCard => [(.turn 0 1,[.overrideNext]), (.turn 0 1,[]), (.turn 0 1,[.overrideNext])]
  | .spread => [(.applied 3 1 4 true,[.foretell 4 4 15 false]), (.applied 3 15 4 true,[])]
  | .spreadKill => [(.killedWith 3 2,[.foretell 4 2 15 false])]
  | .twinShot => [(.outgoing shot,[.damage 0 4 7 (3/20) (1/2) 0 6])]
  | .inverted => [(.battle,[.activate 0 .inverted (.turns 3)])]
  | .queuedHit => [(.received hit,[.scheduleTick]), (.received {hit with target := 4, raw := 33},[.scheduleTick]),
      (.nextTick,[.damage 0 3 7 1 0 40 6,.damage 0 4 7 1 0 33 6]), (.nextTick,[])]
  | .unlock => [(.attach,[.addRef]), (.detach,[.dropRef])]
  | .reverseRank => [(.attach,[.allowGains [18],.allowLoss [18]]),
      (.incoming inc,[.gainRankPoints 1 18]), (.defended,[.loseRankPoints 3 18])]
  | .cappedRank => [(.attach,[.cap 16]), (.points true true 3 9 1,[.replacePoints 10]),
      (.points true true 4 13 1,[])]
  | .healthRank => [(.attach,[.allowGains [18],.allowLoss [18]]), (.hp 100 19 100 false 1,[.setRank 5 18]),
      (.hp 19 20 100 false 5,[.setRank 4 18]), (.hp 20 100 100 false 1,[])]
  | .rankShare => [(.multipliers [(1,1),(2,3/2)],[.clearBonuses,
      .shareBonuses 2 [(1,1),(2,5/4)],.shareBonuses 1 [(1,1),(2,5/4)]])]
  | .healLoss => [(.attach,[.allowLoss [17]])]
  | .rankPower => [(.rankUp 3,[.activate 0 .powerful .permanent]), (.proposePower true,[.prevent]),
      (.rankDown 2,[.markOwn .powerful]), (.proposePower true,[])]
  | .rankRush => [(.rankUp 5,[.activate 0 .rush (.turns 99)]), (.rankDown 4,[.markOwn .rush])]
  | .retreat => [(.flee,[.fleeSuccess])]
  | .emergencyTint => [(.hp 60 50 100 false 0,[]), (.hp 50 49 100 false 0,[.inspectTint]),
      (.inventory 1 [7],[.consumeTint,.dispatchTint,.useTint 7 0]), (.hp 49 0 100 false 0,[])]
  | .soulEater => [(.turnHP 0 9 100,[.setHP 1]), (.turnHP 0 1 100,[]), (.outgoing hit,[.factor (13/10)]),
      (.outgoing {hit with reason := 2},[])]
  | .highShell => [(.hp 79 80 100 false 0,[.activate 0 .shell .permanent])]
  | .lightning => [(.outgoing hit,[.scheduleTick]), (.nextTick,[.damage 0 3 4 (1/2) (1/10) 0 6]),
      (.outgoing {hit with reason := 6},[])]
  | .weaponPower => [(.apChange 7 4,[.replaceAP 4]), (.outgoing {hit with reason := 4},[.bonus (3/10)])]
  | .weaponSpeed => [(.apChange 7 4,[.replaceAP 4]), (.outgoing {hit with reason := 4},[.initiative 300])]
  | .delayedMark => [(.received hit,[.arm 100]), (.resume 100 hit [],[.activate 3 .mark .classDefault]),
      (.received hit,[.arm 100]), (.resume 135 hit [],[]), (.turnEnd,[])]
  | .noClass | .inherited | .forwardRaw | .emptyEvent | .permeateProbe => []

def check (c : Catalog) : IO Unit := do
  let mut active := 0
  let mut markers := 0
  for id in [:c.passives.size] do
    let some p := c.passives[id]? | throw <| IO.userError "passive lookup"
    ensure (p.rule.isSome != p.listener.isSome) p.key
    let some k := p.listener | continue
    if k.marker then
      ensure ((mount c 0 id).isNone && (exampleTape k).isEmpty) p.key
      markers := markers + 1
    else
      let some slot := mount c 0 id | throw <| IO.userError p.key
      if k == .critical then
        ensure (p.key == "CriticalHavoc") "Havoc identity"
        let some (charged,[]) := dispatch [slot] ⟨0,v,.kill⟩ | throw <| IO.userError "Havoc kill"
        let [armed] := charged | throw <| IO.userError "Havoc instance"
        let run := Havoc.process
        let some other := run armed ⟨2,2,false⟩ | throw <| IO.userError "Havoc other"
        let some forced := run other.slot ⟨0,2,false⟩ | throw <| IO.userError "Havoc owner"
        let some spent := run forced.slot ⟨0,2,false⟩ | throw <| IO.userError "Havoc next"
        let some denied := run armed ⟨0,3,false⟩ | throw <| IO.userError "Havoc locked"
        let history := ["earlier"]
        let rolled := fun r flag => Havoc.compareRoll r flag 33 history "critical" 0 1
        ensure (!other.requested && other.slot == armed && forced.requested && forced.preset &&
          rolled forced true == some (true,history) && (rolled forced false).isNone &&
          !spent.requested && rolled spent false == some (false,history ++ ["critical"]) &&
          denied.requested && !denied.preset && !denied.slot.memory.armed &&
          (run armed ⟨0,4,false⟩).isNone) "critical setter, consumption and threshold bypass"
      let tape := exampleTape k
      let inputs := tape.map fun t => Invocation.mk 0 v t.1
      let claims := tape.map fun t => (0, t.2)
      ensure (tape.any (fun t => !t.2.isEmpty) && accepts [slot] inputs claims &&
        !accepts [slot] inputs claims.dropLast && !accepts [{slot with actor := 1}] inputs claims) p.key
      active := active + 1
  ensure (active == 44 && markers == 20) "observed contracts"
  let has := fun id => (mount c 0 id).isSome
  ensure ((c.pictos.filter fun p => p.passive.any has).size == 15 &&
    (c.weapons.map fun w => (w.slots.filter fun x => has x.2).size).toList.sum == 27)
    "observed equipment"
  let held := fun (k : Listener) (events : List Listeners.Event) =>
    (replay [⟨0,k,initial k⟩] (events.map fun e => ⟨0,v,e⟩)).isNone
  ensure (held .delayedMark [.received hit,.resume 99 hit []] &&
    held .delayedMark [.received hit,.resume 100 {hit with target := 4} []] &&
    held .doubleHit [.outgoing hit,.resume 249 hit [4]] &&
    held .doubleHit [.outgoing hit,.outgoing hit] &&
    held .lightning [.nextTick] && held .emergencyTint [.inventory 1 [7]] &&
    held .unlock [.attach,.attach] && held .unlock [.detach]) "unsolicited or overlapping callbacks"
  ensure ((step .spread {} {v with choice := some 3} (.applied 3 1 1 true)).isNone &&
    (step .spreadKill {} {v with choice := none} (.killedWith 3 2)).isNone &&
    (step .twinShot {} {v with choice := some 5} (.outgoing shot)).isNone &&
    (step .share {} {v with allies := [1,2,1]} (.incoming inc)).isNone &&
    (step .healthRank {} v (.hp 1 1 0 false 1)).isNone) "invalid callback queries"
  let low := Listeners.Event.hp 90 79 100 false 1
  ensure ((step .highShell {} {v with buffs := [.shell,.greaterShell]} low).map Prod.snd ==
      some [.removeFirst .shell] &&
    (step .inverted {} {v with buffs := [.inverted]} (.outgoing hit)).map Prod.snd == some [.bonus (1/2)])
    "class lookup"
  let two := [Slot.mk 0 .critical {}, Slot.mk 0 .critical {}]
  let events := [Invocation.mk 1 v .kill, ⟨0,v,.element 0⟩, ⟨1,v,.element 0⟩]
  ensure (accepts two events [(1,[]),(0,[]),(1,[.forceCritical])] &&
    !accepts two events [(1,[]),(0,[.forceCritical]),(1,[])]) "instance isolation"
  let shared := [Slot.mk 0 .share {}]
  let damage := [Invocation.mk 0 v (.incoming inc)]
  ensure (!accepts shared damage [(0,[.damage 3 2 5 (1/4) 1 0 6,.factor (1/2),.damage 3 1 5 (1/4) 1 0 6])])
    "modifier before redistribution"
  IO.println s!"Lean exercised {active} observed callbacks and kept {markers} markers out of prediction."


/-- Match one activating example per observed contract against the projected
native effects of a pinned path. Use one visit per recipient loop. -/
def effectName (k : Listener) : Request → String
  | .gainAP .. => "GainAP"
  | .replaceAP .. | .cap .. | .replacePoints .. => "Let"
  | .gradient .. => "ChangeGradientGauge"
  | .initiative .. => "AddInitiative"
  | .bonus .. | .factor .. => "AddDamageModifier"
  | .forceCritical => "SetIsCriticalHit"
  | .damage .. => "DealDamages"
  | .reflect .. => "ReceiveDamage"
  | .arm .. => "Delay"
  | .scheduleTick => if k == .lightning then "DelayUntilNextTick" else "K2_SetTimerForNextTickDelegate"
  | .cancelTick => "K2_ClearAndInvalidateTimerHandle"
  | .setHP .. => "SetHP"
  | .inspectTint => "FindBattleItemCount"
  | .consumeTint => "ConsumeBattleItem"
  | .dispatchTint => "CallMulticastDelegate"
  | .useTint .. => "OnActionEffect"
  | .activate _ .greaterSlow _ => "SpawnSlowBuff"
  | .activate _ .greaterRush _ => "SpawnSpeedBuff"
  | .activate .. | .shareBonuses .. => "ActivateBuff"
  | .removeOwn .greaterSlow => "DispellAllSlowBuffs"
  | .removeOwn .greaterRush => "DispellAllSpeedBuffs"
  | .removeOwn .. | .removeFirst .. => "RemoveBuffInstance"
  | .markOwn .. => "MarkBuffForRemoval"
  | .prevent => "PreventAddBuff"
  | .resetStacks .. => "ChangeStackCount"
  | .addRef => "AddReference"
  | .dropRef => "RemoveReference"
  | .fleeSuccess => "FleeSuccessActivation"
  | .addFire .. => "CreateStainByType"
  | .foretell .. => "ApplyForetell"
  | .overrideMap .. => "OverrideCardMap"
  | .clearMap => "ClearOverrideCardMap"
  | .overrideNext => "OverrideNextTurnCard"
  | .allowGains .. => "OverridePerfectionGainReasons"
  | .allowLoss .. => "OverridePerfectionLossReasons"
  | .gainRankPoints .. => "AddPerfection"
  | .loseRankPoints .. => "RemoveXPerfection"
  | .setRank .. => "SetSpecificRank"
  | .clearBonuses => "UpdatePerfectionFinalDamageMultipliers"

def firstEffects (k : Listener) : Option (List String) := do
  let single := {v with
    allies := if k == .chargeTempo || k == .twilightTempo then [0] else [0,2],
    foes := if [.spread,.spreadKill,.twinShot].contains k then [3,4] else [3], roster := [0]}
  let mut memory := initial k
  for (e,_) in exampleTape k do
    let (next, calls) ← step k memory single e
    memory := next
    if calls != [] && calls != [.inspectTint] then return calls.map (effectName k)
  none

def selectedCall (k : Listener) (stmt : Flow.Statement) : Option String := do
  if stmt.op == .CallMulticastDelegate then return "CallMulticastDelegate"
  if stmt.op == .Let && ((k == .doubleRank && stmt.pc == 686) ||
      (k == .cappedRank && stmt.pc == 149) ||
      ((k == .weaponSpeed || k == .weaponPower) && stmt.pc == 56)) then return "Let"
  stmt.calls.find? fun call => [
    "GainAP","ChangeGradientGauge","AddInitiative","AddDamageModifier","SetIsCriticalHit",
    "DealDamages","ReceiveDamage","Delay","DelayUntilNextTick","K2_SetTimerForNextTickDelegate",
    "K2_ClearAndInvalidateTimerHandle","SetHP","ConsumeBattleItem","OnActionEffect","ActivateBuff",
    "SpawnSlowBuff","SpawnSpeedBuff","DispellAllSlowBuffs","DispellAllSpeedBuffs","RemoveBuffInstance",
    "MarkBuffForRemoval","PreventAddBuff","ChangeStackCount","AddReference","RemoveReference",
    "FleeSuccessActivation","AddTurnSkip","CreateStainByType","ApplyForetell","OverrideCardMap",
    "ClearOverrideCardMap","OverrideNextTurnCard","OverridePerfectionGainReasons",
    "OverridePerfectionLossReasons","AddPerfection","RemoveXPerfection","SetSpecificRank",
    "UpdatePerfectionFinalDamageMultipliers"].contains call

def effectsAt (k : Listener) (f : Flow.Script) (entry : Nat) (guards : PassiveOrder.Guards) :
    Option (List String) := do
  let sites := f.body.toList.filterMap fun s => (selectedCall k s).map fun name => (s.pc,name)
  let path ← DamageOrder.path f entry guards (sites.map Prod.fst)
  path.mapM fun pc => sites.lookup pc

def orders (c : Catalog) (handlers : Array PassiveOrder.Handler) (lib : Flow.Library) : IO Unit := do
  let mut count := 0
  for p in c.passives do
    let some k := p.listener | continue
    if k.marker then continue
    let some effects := firstEffects k | throw <| IO.userError p.key
    let mut observed := []
    if k == .retreat then
      let some f := lib.find? (·.name == "ExecuteUbergraph_BP_BattleBuff_Flee") |
        throw <| IO.userError p.key
      ensure (effectsAt k f 2330 [(2457,true)] == some ["AddTurnSkip"]) "retreat without passive"
      observed := [effectsAt k f 2330 [(2457,false)]]
    else
      for h in handlers do
        if !h.keys.contains p.key || h.pins.isEmpty then continue
        let some f := lib.find? (fun f => f.owner == h.owner && f.name == h.name) |
          throw <| IO.userError p.key
        for (guards,_) in h.pins do
          observed := effectsAt k f h.start guards :: observed
    ensure (observed.contains (some effects)) s!"{p.key} expected {repr observed}, got {repr effects}"
    count := count+1
  ensure (count == 44) "listener order checks"
  IO.println s!"Lean matched {count} activating listener examples to ordered native calls."

end Observed

def rules (c : Catalog) : IO Unit := do
  Observed.check c
  stainListenerChecks c
  burnChecks c
  elementChecks c
  lifeChecks c
  healChecks c
  revivalChecks c
  hitChains c
  hitInteractions c
  statusChains c
  callbackChains c
  let book := c.book
  let mut count := 0
  let mut modifiers := 0
  let mut ranks := 0
  let mut fates := 0
  let mut techniques := 0
  let mut skillCount := 0
  let mut lifeCount := 0
  let mut buffCount := 0
  let mut hitCount := 0
  let mut wheelRules := 0
  for i in [:c.passives.size] do
    let some p := c.passives[i]? | throw <| IO.userError "passive index"
    let some r := p.rule | do
      ensure (p.contractOf.unresolved && !supported book (scene.put 0 {hero with equipped := [i]})) p.key
      continue
    for m in r.modifiers do witness book i p.key m
    if r.skillRule.isSome then
      skillCount := skillCount+1
      continue
    if r.reaction.isSome then
      lifeCount := lifeCount+1
      continue
    if r.intercept.isSome then
      buffCount := buffCount+1
      continue
    if r.hitRule.isSome then
      hitCount := hitCount+1
      continue
    if let some kind := r.draw then
      try drawCheck book i r kind p.key
      catch e => throw <| IO.userError s!"{p.key}: {e}"
      count := count+1
      continue
    if r.op == .modifier then
      modifiers := modifiers+1
      continue
    if r.op == .longerStep || r.op == .randomStep then
      ensure ((← expect (stepDelta 3 (r.op == .longerStep) (r.op == .randomStep)
        (if r.op == .randomStep then some (-2) else none))) == (if r.op == .randomStep then 1 else 4)) p.key
      wheelRules := wheelRules+1
      continue
    if r.op == .stanceRule then
      let some t := r.technique | throw <| IO.userError p.key
      try techniqueTest book i t p.key
      catch e => throw <| IO.userError s!"{p.key}: {e}"
      techniques := techniques+1
      continue
    if r.op == .fateRule then
      let some talent := r.talent | throw <| IO.userError p.key
      ensure (!supported book (scene.put 0 {hero with equipped := [i]})) p.key
      try talentTest book i talent p.key
      catch e => throw <| IO.userError s!"{p.key}: {e}"
      fates := fates+1
      continue
    if r.op == .rankRule then
      let some perk := r.perk | throw <| IO.userError p.key
      try perkTest book i perk p.key
      catch e => throw <| IO.userError s!"{p.key}: {e}"
      ranks := ranks+1
      continue
    let source := if [Op.startB,.setRank,.raiseRank,.rankBurn,.healAtD,.aureoleOnS].contains r.op then verso 0 else sciel
    let actor := {source with equipped := [i],ap := 0,style.sun := 1}
    let actor := if [Op.reverseWheel,.spinOne,.parrySpin,.maskOnBase].contains r.op then
        {actor with ap := 1,style.wheel := some ⟨1,false⟩,style.mask := some .balanced}
      else if r.op == .almightyRevive then {actor with style.mask := some .almighty} else actor
    let scene := if [Op.linkedPower,.linkedRush,.linkedShell].contains r.op then
        scene.put 1 {hero with statuses := [⟨.shell,1,some 3⟩,⟨.powerful,1,some 3⟩,⟨.rush,1,some 3⟩]} else scene
    let scene := if r.op == .doubleShields then scene.put 1 {hero with shields := 1} else scene
    let a := scene.put 0 (if r.trigger == .death then {actor with hp := 0,life := .dead} else actor)
    let target := if r.scope == .target && [.energyTint,.healthTint,.reviveTint,.healingAlly,.appliedShield,.appliedShell,.appliedRush,
      .appliedPowerful].contains r.trigger then 1 else 2
    let inputs := {a with
        almightyChecks := [(0,true)],switchHits := [(0,r.op,[⟨0,if r.op == .switchSelf then 0 else 2,{amount := 1,connected := some true}⟩])],
        chargeDraws := [(0,true)],blasts := [⟨0,2,{amount := 1}⟩],
        draws := [(0,.ice),(0,.earth)],stainTargets := [(0,r.op,if r.op == .rushDraw then 1 else 2)]}
    let b ← expect (resolve book 80 inputs [.signal 0 target r.trigger])
    ensure (b.trace.any fun e => match e with
      | .effect _ _ op n => op == (if r.op == .almightyRevive then .revive else r.op) && n == r.amount
      | _ => false) p.key
    if r.op == .almightyRevive then
      ensure (b.roster[0]?.any (fun v => v.hp == 0 && v.spent.contains i) && outcome b == .wait) p.key
      ensure (resolve book 80 a [.signal 0 0 .death]).toOption.isNone "unreported revive gate"
      let blocked ← expect (resolve book 80 {a with almightyChecks := [(0,false)]} [.signal 0 0 .death])
      ensure (blocked.roster[0]?.any (fun v => v.life == .dead && !v.spent.contains i)) p.key
      let again ← expect (resolve book 80 b [.completeRevive 0 0,.hit ⟨2,0,{amount := 101}⟩])
      ensure (again.roster[0]?.any (·.life == .dead)) "once per battle"
    if r.op == .reverseWheel then
      ensure (b.roster[0]?.any (·.style.mask == some .agile)) "reverse wheel"
    count := count+1
  let id := fun key => lookup c.passives (·.key == key)
  let heal ← id "HealingDeath"
  let shield ← id "ShieldingDeath"
  let chance ← id "SecondChance"
  let aegis ← id "AegisRevival"
  let bomb ← id "DeathBombPhysical"
  let pic ← lookup c.pictos (·.key == "HealingDeath")
  let gear ← expect (equip c {pictos := [pic],luminas := [heal,shield,chance,aegis]} [heal,shield,chance,aegis])
  let alive := scene.put 0 {hero with equipped := gear}
  let h := fun i => Event.hit ⟨2,i,{amount := 80}⟩
  let pending ← expect (resolve book 120 alive [h 0,h 1])
  ensure (pending.roster[0]?.any (fun u => u.hp == 0 && u.shields == 0) &&
    pending.roster[1]?.any (fun u => u.hp == 100 && u.shields == 2) &&
    outcome pending == .wait) "ally protected before queued revive"
  let b ← expect (resolve book 120 pending [.completeRevive 0 0])
  ensure (b.roster[1]?.any (fun u => u.hp == 100 && u.shields == 2)) "ally saved between hits"
  ensure (b.roster[0]?.any (fun u => u.hp == 100 && u.shields == 1)) "revive before Aegis"
  let first ← expect (resolve book 120 alive [h 1,h 0])
  ensure (first.roster[1]?.any (·.life == .dead)) "callbacks cannot revive a fallen ally by healing"
  let wi ← lookup c.weapons (·.key == "Brulerum")
  let burn ← id "AttackBurn"
  let burnGear ← expect (equip c {weapon := some (wi,[3]),luminas := [burn]} [burn])
  let seared ← expect (resolve book 50 (scene.put 0 {hero with equipped := burnGear}) [.signal 0 2 .base])
  ensure (seared.roster[2]?.any (·.statuses == [⟨.burning,2,none⟩])) "duplicate weapon and Lumina source"
  let startScene := (scene.put 0 {hero with equipped := [bomb]}).put 2 {enemy with activeSkill := true}
  let queued ← expect (resolve book 50 {startScene with blasts := [⟨0,2,{amount := 120}⟩]} [h 0])
  ensure (outcome queued == .wait && queued.roster[2]?.any (·.life == .queued)) "bomb queued"
  let e ← id "Stains_EarthStart"
  let shieldStain ← id "Stains_EarthAppliesShield"
  let ap ← id "Stains_APOnConsumption"
  let styleScene := scene.put 0 {hero with ap := 0,equipped := [e,shieldStain,ap]}
  let spent ← expect (resolve book 60 styleScene [.signal 0 0 .battle,.consume 0 [.earth]])
  ensure (spent.roster[0]?.any fun u => u.ap == 1 && u.shields == 1 && u.style.stains.isEmpty)
    "consume and activate"
  ensure (resolve book 20 spent [.consume 0 [.earth]]).toOption.isNone "cannot consume twice"
  let agile ← id "Masks_StartAgile"
  let rush ← id "Masks_RushOnAgile"
  let masked ← expect (resolve book 60 (scene.put 0 {hero with equipped := [agile,rush]}) [.signal 0 0 .battle])
  ensure (masked.roster[0]?.any fun u => u.style.mask == some .agile && u.has .rush) "mask cascade"
  let moon ← id "Foretell_AttackGainMoonCharge"
  let bonus ← id "Foretell_GivesAPOnConsumingCharge"
  let charged ← expect (resolve book 60 (scene.put 0 {hero with ap := 0,equipped := [moon,bonus]})
    [.signal 0 2 .base,.spendCharge 0 false])
  ensure (charged.roster[0]?.any fun u => u.style.moon == 0 && u.ap == 1) "moon charge"
  ensure (buffCount == 13 && hitCount == 34 && techniques == 7 && wheelRules == 2 && count == 275 && skillCount == 18 && lifeCount == 22 && modifiers == 163 && ranks == 24 && fates == 35) "passive programs"
  IO.println s!"Lean exercised {count} callbacks, {lifeCount} life events, {skillCount} skill listeners, {hitCount} ordered hit rules, {buffCount} status interceptors, {modifiers} modifiers, {ranks} Perfection, {fates} Foretell, {techniques} stance and {wheelRules} wheel rules across {c.passives.size} passives and held every host-only passive out of arena prediction."

def modifierChains (c : Catalog) : IO Unit := do
  let book := c.book
  let id := fun key => lookup c.passives (·.key == key)
  let base : BaseValues := ⟨100,40,5,1⟩
  let fire := {enemy with statuses := [⟨.burning,4,none⟩]}
  let boost ← id "AugmentedAttack"
  let affinity ← id "BurnAffinity"
  let actor := {hero with equipped := [boost,affinity]}
  let predict := fun policy => projectValues book actor fire {mode := .base} base policy
  ensure (predict none).toOption.isNone "unknown stacking policy"
  ensure ((← expect (predict (some .additive))).damage == 175) "additive"
  ensure ((← expect (predict (some .compound))).damage == 187) "compound rounds once"
  let hit := Event.hit ⟨0,2,{amount := 5}⟩
  let a := (scene.put 0 actor).put 2 fire
  let replay ← expect (resolve book 40 a [hit])
  ensure (replay.roster[2]?.any (·.hp == 95)) "do not reapply damage modifiers"
  let breaker ← id "BreakSpecialist"
  let crit ← id "AlwaysCritOnCounterDamage"
  let shield ← id "ShieldBreaker"
  let stats ← expect (projectValues book {hero with equipped := [breaker,crit,shield]} enemy
    {mode := .counter} base)
  ensure (stats == ⟨80,60,100,2⟩) "Break, damage, critical and shield channels"
  let third ← id "DoubleThird"
  let owner := {hero with equipped := [third]}
  let byIndex := fun n => projectValues book owner enemy {mode := .skill,ordinal := n} base
  ensure ((byIndex none).toOption.isNone && (byIndex (some 0)).toOption.isNone) "unknown hit index"
  for n in [1,2,3,4,5,6] do
    let out ← expect (byIndex (some n))
    ensure (out.damage == if n == 3 || n == 6 then 200 else 100) "every third hit"
  let healing ← id "HealingFire"
  let each ← id "HealOnBurn"
  let first := a.put 0 {hero with equipped := [healing,each]}
  let double ← expect (resolve book 100 first [hit,hit])
  ensure (double.roster[0]?.any (·.hp == 39)) "turn reward once, hit reward twice"
  let endTurn ← expect (resolve book 100 double [.endTurn 0,hit])
  ensure (endTurn.roster[0]?.any (·.hp == 66)) "burn reward after turn boundary"
  let defrost ← id "DefreezeAndHealOnTurnStart"
  let thaw := {hero with equipped := [defrost],statuses := [⟨.frozen,1,none⟩]}
  let thawed ← expect (resolve book 60 (scene.put 0 thaw) [.signal 0 0 .turn,.signal 0 0 .turn])
  ensure (thawed.roster[0]?.any (fun u => u.hp == 70 && !u.has .frozen)) "healing requires frozen"
  let protect ← id "ProtectingHeal"
  let effective ← id "EffectiveHeal"
  let extra ← id "DoubleAP"
  let allies := (scene.put 0 {hero with equipped := [protect]}).put 1
    {hero with equipped := [effective,extra],ap := 0}
  let buff ← expect (resolve book 80 allies [.effect 0 1 .heal 20,.effect 0 1 .ap 2,.effect 0 1 .ap 0])
  ensure (buff.roster[1]?.any (fun u => u.hp == 50 && u.has .shell && u.ap == 3)) "ally support"
  let burnAP ← id "APOnBurn"
  let stacks ← id "Stance_OffensiveBurnStacks"
  let resist ← id "AntiBurn"
  let offensive := scene.put 0 {hero with equipped := [burnAP,stacks],style.stance := .offensive,ap := 0}
  let burns := [Event.effect 0 2 .burn 3]
  let burned ← expect (resolve book 60 offensive burns)
  let blocked ← expect (resolve book 60 (offensive.put 2 {enemy with equipped := [resist]}) burns)
  ensure (burned.roster[2]?.any (fun u => u.stacks .burning == 6) && burned.roster[0]?.any (·.ap == 1)
    && blocked.roster[0]?.any (·.ap == 0)) "blocked burn has no application reward"
  let some shot := c.skills.find? (·.key == "MarkingShot_Gustave") | throw <| IO.userError "shot"
  let cheaper ← id "PhysicalAPCost-"
  let ready := scene.put 0 {hero with equipped := [cheaper],ap := 1}
  let cast : Cast := {actor := 0,targets := [2],hits := [⟨0,2,{amount := 5,connected := some true}⟩]}
  let fireShot := fun tag => project book ready shot {cast with tags.element := tag} 1 100
  ensure ((fireShot none).toOption.isNone && (fireShot (some .fire)).toOption.isNone) "AP tag check"
  let (paid,_) ← expect (fireShot (some .physical))
  ensure (paid.roster[0]?.any (·.ap == 0) && paid.roster[2]?.any (·.has .mark)) "discount before payment"
  IO.println "Conditional adjustments, immunity, payment and inter-hit reactions passed."

def resources (c : Catalog) : IO Unit := do
  let book := c.book
  let id := fun key => lookup c.passives (·.key == key)
  let parry ← id "GradientChargesOnParry"
  let burn ← id "GradientOnBurn"
  let gain ← id "GradientEnergy"
  let heal ← id "GradientHeal"
  let actor := {hero with equipped := [parry,burn,gain,heal],ap := 1}
  let a := {scene with gauge := some ⟨170,300⟩}
  let first ← expect (resolve book 80 (a.put 0 actor)
    [.signal 0 2 .parry,.effect 0 2 .burn 1,.effect 0 2 .burn 1])
  ensure (first.gauge == some ⟨195,300⟩) "parry and one burn reward per turn"
  let some sk := c.skills.find? (·.key == "Sanctuary") | throw <| IO.userError "missing Sanctuary"
  let cast : Cast := {actor := 0,targets := [0,1]}
  ensure (project book first sk cast 0 100).toOption.isNone "partial charge cannot pay"
  let ready ← expect (resolve book 80 first [.signal 0 2 .parry])
  let (paid,_) ← expect (project book ready sk cast 0 100)
  ensure (paid.gauge == some ⟨0,300⟩ && paid.roster[0]?.any (fun u =>
    u.ap == 3 && u.hp == 30 && u.shields == 2 && u.has .regen)) "two spend notifications"
  let cap ← expect (resolve book 80 {first with gauge := some ⟨299,300⟩} [.signal 0 2 .parry])
  ensure (cap.gauge == some ⟨300,300⟩) "gradient cap"
  ensure (resolve book 80 {first with gauge := none} [.signal 0 2 .parry]).toOption.isNone
    "missing gauge"
  let solid ← id "Solidifying"
  let target := {hero with hp := 60,equipped := [solid]}
  let hit := fun n => Event.hit ⟨2,0,{amount := n}⟩
  let boundary ← expect (resolve book 60 (scene.put 0 target) [hit 10])
  ensure (boundary.roster[0]?.any (·.shields == 0)) "at half"
  let under ← expect (resolve book 60 boundary [hit 1,hit 90])
  ensure (under.roster[0]?.any (fun u => u.hp == 49 && u.shields == 1)) "below half saves the next hit"
  let counter ← id "GradientCounterCharge"
  ensure ((book[counter]?.join).bind Rule.reaction == some .counterCharge) "counter reason listener"

/-- Use two enemies to distinguish a per-recipient last hit from the end of
the whole group, and consumption before damage from consumption after it. -/
def foretellOrder (book : Book) (sk : Skill) (cast : Cast) : IO Unit := do
  let foe := {enemy with statuses := [⟨.foretell,6,none⟩]}
  let start := {scene with roster := #[sciel,hero,foe,foe]}
  let strikes := cast.hits.flatMap fun h => [h,{h with target := 3}]
  let multi := {cast with targets := [2,3],hits := strikes,flushed := some (1,2)}
  let (after,_) ← expect (project book start sk multi 1 120)
  let order := after.trace.reverse.filterMap fun e => match e with
    | .hit s => some (s.target,false)
    | .effect _ i .loseForetell _ | .effect _ i .clearForetell _ => some (i,true)
    | _ => none
  let firing := sk.program == .firing
  let expected := if firing then (List.replicate 3 [(2,true),(2,false),(3,true),(3,false)]).flatten
    else [(2,false),(3,false),(2,false),(3,false),(2,false),(2,true),(3,false),(3,true)]
  ensure (order == expected) sk.key
  for i in [2,3] do
    ensure ((← expect (after.get i)).stacks .foretell == if firing then 3 else 0) sk.key
  ensure (after.roster[0]?.any (fun u => u.style.sun == 1 && u.style.moon == 2)) "flush once"
  ensure (project book start sk {multi with flushed := none} 1 120).toOption.isNone "missing charge deltas"

def monoco (w : Wheel) : Fighter :=
  {hero with style.wheel := some w,style.mask := some w.mask,style.lampCasts := some 0}

def startWheel (sk : Skill) : Wheel :=
  if sk.wheel.any (·.required == .balanced) then ⟨2,false⟩ else ⟨0,false⟩

def withWheel (sk : Skill) (w : Wheel) (cast : Cast) : Cast :=
  let after := if sk.program == .mighty then some Mask.almighty else
    sk.wheel.map fun spec => (w.spin (Int.ofNat spec.advance)).mask
  {cast with overcharge := sk.wheel.any (·.enhanced w),maskAfter := after}

def chargedCast (sk : Skill) (cast : Cast) : Cast :=
  let charged := withWheel sk ⟨4,false⟩ cast
  {charged with maskReport := {cast.maskReport with
    draws := if sk.program == .trumpet then cast.targets.map (fun t => (t,[.rush,.shell])) else [],
    recoverable := some [0,1],beforeBonk := some (80,100)}}

def skillBranches (book : Book) (a b : Arena) (sk : Skill) (cast : Cast) : IO Unit := do
  let run := fun start input q => project book start sk input q 120
  let foe ← expect (b.get 2)
  if sk.program.needsContact then
    let bare := cast.hits.map fun h => {h with hit.connected := none}
    let invalid := cast.hits.map fun h => {h with hit.connected := some false}
    ensure (run a {cast with hits := bare} 0).toOption.isNone "unobserved skill contact"
    ensure (run a {cast with hits := invalid} 0).toOption.isNone "inconsistent miss"
    let missed := cast.hits.map fun h =>
      {h with hit := {amount := 0,connected := some false,criticalHit := some false,brokeTarget := some false,actionEffect := h.hit.actionEffect}}
    let (safe,_) ← expect (run a {cast with hits := missed,foretellTargets := some []} 0)
    ensure (safe.roster[2]? == some enemy) "missed hit has no target effects"
  if let some k := sk.triggerEffect then
    let numbered := fun j => cast.hits.map fun h => {h with hit.brokeTarget := some (h.hit.actionEffect == some j)}
    let unknown := cast.hits.map fun h => {h with hit.actionEffect := none}
    ensure (run a {cast with hits := unknown} 1).toOption.isNone "unobserved action number"
    if sk.program == .shot then
      let fail := cast.hits.map fun h =>
        if h.hit.actionEffect != some k then h else
          {h with hit := {amount := 0,actionEffect := some k,connected := some false}}
      let (miss,_) ← expect (run a {cast with hits := fail} 1)
      ensure (foe.has .mark && miss.roster[2]?.any (fun u => !u.has .mark)) "Mark requires indexed contact"
    else
      let (broken,_) ← expect (run a {cast with hits := numbered k} 1)
      ensure (broken.roster[2]?.any (·.broken) &&
        (run a {cast with hits := numbered 0} 1).toOption.isNone) "Break requires indexed contact"
  if sk.evidence.calls.contains "AddMeterFromSkill" then
    ensure (run a {cast with maskAfter := none} 1).toOption.isNone "missing wheel result"
    ensure (b.roster[0]?.any (·.style.mask == cast.maskAfter)) "observed mask"
  if sk.evidence.calls.contains "GenerateStainsFromSkill" then
    ensure (run a {cast with stains := none} 1).toOption.isNone "missing stain result"
  match sk.program with
  | .unleash =>
    let actor := {hero with style.chargeCap := some 10,style.charges := 10}
    let start := a.put 0 actor
    let (spent,_) ← expect (run start cast 1)
    let miss := cast.hits.map fun h => {h with hit := {amount := 0,connected := some false,brokeTarget := some false}}
    let (kept,_) ← expect (run start {cast with hits := miss} 1)
    ensure (spent.roster[0]?.any (·.style.charges == 0) && kept.roster[0]?.any (·.style.charges == 10))
      "Unleash Charge spends only on contact"
    ensure ((← expect (unleashRatio actor 2 (some true))) == (2700,400) &&
      (unleashRatio actor 2 none).toOption.isNone &&
      (unleashRatio {actor with style.charges := 9} 2 (some true)).toOption.isNone)
      "charge coefficient and unresolved switch"
  | .oldLight =>
    let (full,_) ← expect (run a {cast with overcharge := true} 0)
    ensure (full.roster[0]?.any (·.ap == 9) &&
      (run a {cast with hits := cast.hits.reverse} 0).toOption.isNone) "ordered legacy actions"
    ensure (oldLightRatio hero == (350,1000) && oldLightRatio {hero with hp := 100} == (800,1000))
      "current HP coefficient"
  | .light =>
    let held := a.put 0 {hero with style.stains := [.ice,.light]}
    let spend := {cast with stains := some ([.ice],[.earth]),overcharge := true}
    let (after,_) ← expect (run held spend 2)
    ensure (after.roster[0]?.any (·.style.stains == [.light,.earth])) "stain payment and generation"
    ensure (run a spend 2).toOption.isNone "missing required stain"
    ensure (run held {spend with overcharge := false} 2).toOption.isNone "unexpected consumption"
  | .firing | .wave => foretellOrder book sk cast
  | .omen => ensure (foe.stacks .foretell == 4) "Bad Omen both hits"
  | .finalPath => ensure (foe.stacks .foretell == 10) "Final Path"
  | .shadowMark => ensure (foe.stacks .foretell == 3 && foe.has .mark) "Shadow Targeting"
  | .spark =>
    let (charged,_) ← expect (run a {cast with overcharge := true} 1)
    ensure (foe.stacks .burning == 3 && charged.roster[2]?.any (fun u => u.stacks .burning == 5)) "Spark"
    ensure (run a {cast with stanceAfter := none} 1).toOption.isNone "missing stance result"
  | .strip =>
    let (stripped,_) ← expect (run (a.put 2 {enemy with shields := 3}) cast 1)
    ensure (stripped.roster[2]?.any (fun u => u.shields == 0 && u.hp == 95)) "Tremor strips before damage"
  | .phantom =>
    let (charged,_) ← expect (run {a with gauge := some ⟨0,300⟩} cast 1)
    ensure (charged.gauge == some ⟨35,300⟩) "Phantom Strike gains once"
  | .replayAttack =>
    let poor := a.put 0 {monoco ⟨4,false⟩ with ap := 0}
    let (free,_) ← expect (run poor (chargedCast sk cast) 1)
    let normal := a.put 0 {monoco (startWheel sk) with ap := 0}
    ensure (free.roster[0]?.any (·.immediateTurn) && (run normal cast 1).toOption.isNone) "free replay"
  | .shellParty =>
    let (team,_) ← expect (run (a.put 0 (monoco ⟨4,false⟩)) {chargedCast sk cast with targets := [0,1]} 1)
    for i in [0,1] do
      ensure (team.roster[i]?.any (fun u => u.shields == 1 && u.has .shell)) "party protection"
  | .perfectShield =>
    let perfect := {chargedCast sk cast with perfectCount := some 1}
    let (protectedTeam,_) ← expect (run ((a.put 1 {hero with ap := 0}).put 0 (monoco ⟨4,false⟩)) perfect 1)
    ensure (b.roster[1]?.any (·.shields == 1) &&
      protectedTeam.roster[1]?.any (fun u => u.shields == 2 && u.ap == 2)) "Cruler Shield"
    ensure ((run (a.put 0 (monoco ⟨4,false⟩)) perfect 0).toOption.isNone && (run a {cast with perfectCount := none} 1).toOption.isNone)
      "invalid perfect count"
  | .partyAP =>
    let (party,_) ← expect (run ((a.put 1 {hero with ap := 0}).put 0 (monoco ⟨4,false⟩)) (chargedCast sk cast) 2)
    ensure (party.roster[0]?.any (·.ap == 9) && party.roster[1]?.any (·.ap == 4)) "Potier party gain"
    ensure (run a cast 3).toOption.isNone "too many successes"
  | _ => pure ()

def versoBranches (book : Book) (a b : Arena) (sk : Skill) (cast : Cast) : IO Unit := do
  let run := fun start input q => project book start sk input q 180
  let u ← expect (b.get 0)
  let before ← points a
  let after ← points b
  ensure (run (a.put 0 hero) cast (if sk.qte then 1 else 0)).toOption.isNone "missing meter"
  if sk.program.damages then
    let absent := cast.hits.map fun h => {h with hit.gain := none}
    ensure (run a {cast with hits := absent} 1).toOption.isNone "ordinary gain not reported"
  if let some price := sk.costOverride then
    let (discounted,_) ← expect (run a {cast with overcharge := true,exactRank := some .b} 1)
    ensure (discounted.roster[0]?.any (fun ally => ally.ap + price == 9)) "rank cost override"
  match sk.program with
  | .angels =>
    ensure (u.aureole && after == before+8) "one point per connected hit and Aureole"
    let lethal := Event.hit ⟨2,0,{amount := 100,loss := some 0}⟩
    ensure (resolve book 60 b [lethal]).toOption.isNone "resurrection eligibility missing"
    let delayed ← expect (resolve book 60 {b with aureoleChecks := [(0,0,false)]} [lethal])
    ensure (outcome delayed == .wait) "unresolved Aureole blocks settlement"
    let revived ← expect (resolve book 60 delayed [.testAureole 0 true])
    ensure (revived.roster[0]?.any (fun ally => ally.hp == 100 && !ally.aureole)) "Aureole consumption"
    ensure (resolve book 60 revived [.testAureole 0 true]).toOption.isNone "no duplicate revival"
  | .burden =>
    ensure (u.has .poison && after == 15 && b.roster[1]?.any (fun ally => !ally.has .poison && ally.has .shell))
      "transfer only negative effects then gain one rank"
    ensure ((run a {cast with transfers := some []} 0).toOption.isNone &&
      (run a {cast with transfers := some [(1,⟨.poison,1,some 3⟩)]} 0).toOption.isNone)
      "missing or stale transfer"
  | .endBringer =>
    let stunned := a.put 2 {enemy with statuses := [⟨.stunned,1,some 2⟩]}
    let (extended,_) ← expect (run stunned {cast with overcharge := true} 1)
    ensure (extended.roster[2]?.any (fun v => v.statuses == [⟨.stunned,1,some 3⟩])) "extend stun only once"
  | .fromFire =>
    let burning := a.put 2 {enemy with statuses := [⟨.burning,1,none⟩]}
    let (healed,_) ← expect (run burning cast 1)
    let misses := cast.hits.map fun h => {h with hit := {amount := 0,connected := some false}}
    let (missed,_) ← expect (run burning {cast with hits := misses} 1)
    ensure (u.hp == 10 && healed.roster[0]?.any (·.hp == 30) && healed.burningContact.isNone &&
      missed.roster[0]?.any (·.hp == 10)) "From Fire needs contact and heals only once"
  | .blitz =>
    let low := a.put 2 {enemy with hp := 9}
    let boundary := a.put 2 {enemy with hp := 10}
    let lethal := cast.hits.map fun h => {h with hit.amount := 9}
    let (killed,_) ← expect (run low {cast with executionEligible := some true,hits := lethal} 1)
    ensure (u.immediateTurn && killed.roster[2]?.any (·.life == .dead) &&
      (run low cast 1).toOption.isNone && (run boundary cast 1).toOption.isSome &&
      (run low {cast with executionEligible := some false} 1).toOption.isSome) "Blitz threshold and exceptions"
  | .versoCritical =>
    let ordinary := cast.hits.map fun h => {h with hit.gain := some ⟨.skill,1⟩,hit.criticalHit := some false}
    let (normal,_) ← expect (run a {cast with hits := ordinary} 1)
    ensure (after == before + (if sk.key == "Combo1" then 5 else 10) &&
      (← points normal) == before + 5) "ordinary and critical Perfection are independent"
  | .versoBreak =>
    let broken := cast.hits.map fun h => {h with hit.brokeTarget := some true}
    let (rewarded,_) ← expect (run a {cast with hits := broken} 1)
    ensure (after == before && (← points rewarded) == 20) "S requires actual Break"
  | .quick =>
    let (charged,_) ← expect (run a {cast with overcharge := true} 1)
    ensure (after == before && (← points charged) == before+10) "Quick Strike overcharge"
  | .lightHolder =>
    let (charged,_) ← expect (run a {cast with overcharge := true} 1)
    ensure (after == 15 && charged.roster[0]?.any (·.ap == 7)) "Light Holder final reward"
  | .defiant =>
    let (low,_) ← expect (run (a.put 0 {verso 10 with hp := 1}) cast 1)
    ensure (u.hp == 7 && b.roster[2]?.any (·.has .mark) && low.roster[0]?.any (·.hp == 1)) "Defiant Strike"
    let misses := cast.hits.map fun h => {h with hit := {amount := 0,connected := some false}}
    let (missed,_) ← expect (run a {cast with hits := misses} 1)
    ensure (missed.roster[0]?.any (·.hp == 7) && missed.roster[2]?.any (fun v => !v.has .mark))
      "Defiant Strike pays HP even when Mark fails"
  | .overcharge =>
    ensure (u.hp == 1 && u.ap == 9 && after == 15) "Overcharge sets A, HP and AP"
  | .leadership =>
    let start := a.put 1 {hero with ap := 0}
    let (team,_) ← expect (run start {cast with overcharge := true} 2)
    ensure (after == 5 && team.roster[1]?.any (·.ap == 5) && team.roster[0]?.any (·.ap == 6)) "Leadership"
    ensure (run (start.put 0 (verso 0)) cast 1).toOption.isNone "cannot pay a rank at D"
  | .versoRecovery | .cleanseSelf =>
    let sick := a.put 0 {verso 10 with statuses := [⟨.burning,1,none⟩]}
    let (cleared,_) ← expect (run sick {cast with overcharge := true} 2)
    ensure (cleared.roster[0]?.any (fun ally => !ally.has .burning)) "self cleanse"
    if sk.program == .versoRecovery then
      ensure (after == 11 && u.hp == 60 && (← points cleared) == 12 &&
        cleared.roster[0]?.any (·.hp == 100)) "Perfect Recovery"
  | .versoPower =>
    let perfect := {cast with perfectCount := some 1,overcharge := true,targets := [1]}
    let (team,_) ← expect (run a perfect 1)
    ensure (after == 10 && u.has .powerful && (← points team) == 11 &&
      team.roster[1]?.any (fun ally => ally.statuses == [⟨.powerful,1,some 5⟩])) "Powerful split"
    ensure (run a {perfect with targets := [0,1]} 1).toOption.isNone "perfect is not an extra recipient"
  | .phantomStars =>
    ensure (run a {cast with exactRank := none} 1).toOption.isNone "missing exact rank"
    let premature := cast.hits.map fun h => {h with hit.brokeTarget := some true}
    ensure (run a {cast with hits := premature} 1).toOption.isNone "only last hit can Break"
  | .steeled =>
    let charging := {verso 10 with windup := some .charging,ap := 0}
    ensure (u.ap == 0 && u.windup.isNone && b.roster[2]?.any (·.hp == 35)) "thirteen hits paid once"
    ensure ((run (a.put 0 charging) cast 1).toOption.isNone && (run b cast 1).toOption.isNone)
      "no early or duplicate release"
    let pending := a.put 0 charging
    let hurt := Event.hit ⟨2,0,{amount := 1,loss := some 0}⟩
    let interrupted ← expect (resolve book 60 pending [hurt,.signal 0 0 .turn])
    ensure (run interrupted cast 1).toOption.isNone "damage interrupts Steeled Strike"
    let (cancelled,_) ← expect (run a {cast with hits := [],forced := some .cancel} 0)
    ensure (cancelled.roster[0]?.any (·.windup.isNone) && cancelled.roster[2]? == some enemy) "native cancel"
  | _ => pure ()

def scielChains (c : Catalog) : IO Unit := do
  let book := c.book
  let id := fun k => lookup c.passives (·.key == k)
  let draws ← id "RandomChargeTurnStart"
  let mark ← id "Foretell_OnTwilightSwitchApplyMarkAOE"
  let twice ← id "Foretell_ChariotPlayTwice"
  let justice ← id "Foretell_Justice+AP"
  let reset ← id "Foretell_ResetCurseOnTwilight"
  let curse ← id "Foretell_CurseSelfButDMG+"
  let u := {sciel with ap := 0,style.sun := 1,style.moon := 2,equipped := [mark,twice,justice,curse,reset]}
  let a := scene.put 0 u
  let start := [Event.signal 0 0 .battle,.phase 0 (some 1) 20,.draw 0 .chariot,.draw 0 .justice]
  let b ← expect (resolve book 120 a start)
  let owner ← expect (b.get 0)
  ensure (owner.style.cycle.any (fun p => p.bonus == 75 && p.card == some .justice) &&
    owner.statuses.any (fun s => s.tag == .curse && s.remaining == some 6) && owner.ap == 1 &&
    owner.immediateTurn && b.roster[2]?.any (·.has .mark)) "phase and card effects"
  ensure ((resolve book 80 b [.phase 0 (some 1) 20]).toOption.isNone &&
    (resolve book 80 b [.phase 0 none 21]).toOption.isNone) "invalid phase transitions"
  let expired ← expect (resolve book 80 b [.phase 0 none 10])
  ensure (expired.roster[0]?.any (fun v => v.style.cycle.any (fun p => p.bonus == 0 && p.turns == 0)))
    "expired Twilight"
  let chargeAP ← id "Foretell_GivesAPOnConsumingCharge"
  let deck := scene.put 0 {u with equipped := [draws,chargeAP]}
  let turn := [Event.signal 0 0 .turn]
  let rolled ← expect (resolve book 80 {deck with chargeDraws := [(0,false)]} turn)
  ensure (rolled.chargeDraws.isEmpty && rolled.roster[0]?.any (fun v => v.style.sun == 0 && v.style.moon == 1 && v.ap == 2)
    && (resolve book 80 deck turn).toOption.isNone) "missing or stale charge draw"
  let near := (scene.put 0 sciel).put 2 {enemy with statuses := [⟨.foretell,19,none⟩]}
  let capped ← expect (resolve book 80 near [.effect 0 2 .skillForetell 5,.collect 0 2 (some 3) .plain])
  let some cy := (← expect (capped.get 0)).style.cycle | throw <| IO.userError "missing Sciel state"
  ensure (cy.applied == 1 && cy.consumed == 3 && endSliceRatio cy == (80,5) &&
    (← expect (capped.get 2)).stacks .foretell == 17) "Foretell cap and historical credit"
  IO.println "Foretell caps, Twilight entry, expiry, draws and chained effects passed."

def scielBranches (cat : Catalog) (a b : Arena) (sk : Skill) (cast : Cast) : IO Unit := do
  let run := fun scene input => project cat.book scene sk input 0 220
  let replay := fun scene input => expect ((run scene input).map Prod.fst)
  let foe := {enemy with statuses := [⟨.foretell,5,none⟩]}
  let loaded := a.put 2 foe
  let misses := cast.hits.map fun h =>
    {h with hit := {amount := 0,connected := some false,criticalHit := some false,brokeTarget := some false}}
  ensure ((run a {cast with tags := {}}).toOption.isNone &&
    (run a {cast with tags := {sunSkill := some true,moonSkill := some true}}).toOption.isNone &&
    (run (a.put 0 hero) cast).toOption.isNone && (run a {cast with flushed := none}).toOption.isNone)
    "missing affinity, phase or charge data"
  match sk.program with
  | .allSet =>
    for j in [0,1] do
      let v ← expect (b.get j)
      ensure (v.has .powerful && v.has .rush && v.has .shell) sk.key
  | .fortunefury =>
    let v ← expect (b.get 1)
    ensure (v.has .fury && (← expect (adjustments cat.book .dealt v foe {mode := .skill})) == [100]) sk.key
  | .cleanDark =>
    let dirty := a.put 1 {hero with statuses := [⟨.poison,1,some 2⟩,⟨.rush,1,some 1⟩]}
    let clean ← replay dirty {cast with sharedBuffs := some [.rush],observedAP := some 3}
    ensure (clean.roster[1]?.any (fun v => !v.has .poison && v.has .rush) &&
      clean.roster[0]?.any (fun v => v.has .rush && v.ap == 6) &&
      (run dirty {cast with observedAP := none}).toOption.isNone &&
      (run dirty {cast with sharedBuffs := some [.shell]}).toOption.isNone &&
      (run dirty {cast with sharedBuffs := none}).toOption.isNone) sk.key
  | .focus =>
    let withStacks ← replay loaded cast
    ensure ((← expect (b.get 2)).stacks .foretell == 5 &&
      (← expect (withStacks.get 2)).stacks .foretell == 7) sk.key
  | .bringer =>
    let two := {a with roster := #[sciel,hero,enemy,enemy]}
    let different := {cast with targets := [2,3],foretellTargets := some (List.replicate 10 3)}
    let result ← replay two different
    ensure (result.roster[2]?.any (fun v => v.hp == 50 && !v.has .foretell) &&
      result.roster[3]?.any (fun v => v.hp == 100 && v.stacks .foretell == 10) &&
      (run two {different with foretellTargets := none}).toOption.isNone &&
      (run two {different with foretellTargets := some (List.replicate 10 1)}).toOption.isNone &&
      (run two {different with foretellTargets := some [3]}).toOption.isNone) sk.key
  | .weaver =>
    let two := {a with roster := #[sciel,hero,foe,enemy]}
    let result ← replay two cast
    ensure ((← expect (result.get 3)).stacks .foretell == 5 && (← expect (result.get 0)).immediateTurn) sk.key
  | .searing =>
    let burning := {enemy with statuses := [⟨.burning,1,none⟩]}
    let two := {a with roster := #[sciel,hero,enemy,burning,enemy]}
    let also := cast.hits ++ cast.hits.map fun h => {h with target := 3}
    let result ← replay two {cast with hits := also}
    ensure ((← expect (result.get 3)).stacks .foretell == 5 && result.roster[4]? == some enemy &&
      (run two cast).toOption.isNone && (run a {cast with hits := also}).toOption.isNone) sk.key
  | .sweep | .sealedFate =>
    let some first := cast.hits.head? | throw <| IO.userError sk.key
    let sweep := sk.program == .sweep
    let high := if sweep then 6 else 7
    let make := fun n => {cast with resolvedHits := some n,hits := List.replicate n first}
    let crit ← replay loaded (make high)
    let plain := cast.hits.map fun h => {h with hit.criticalHit := some false}
    let noCrit ← replay loaded {cast with hits := plain}
    let unknown := cast.hits.map fun h => {h with hit.criticalHit := none}
    ensure ((← expect (crit.get 2)).stacks .foretell == (if sweep then 17 else 5) &&
      (← expect (noCrit.get 2)).stacks .foretell == (if sweep then 7 else 0) &&
      (run loaded {cast with hits := unknown}).toOption.isNone &&
      (run loaded {cast with resolvedHits := none}).toOption.isNone &&
      (run loaded (make (high+1))).toOption.isNone && (run loaded (make (sk.value-1))).toOption.isNone) sk.key
    if !sweep then
      let fourth ← lookup cat.passives (·.key == "FourthHitForetell")
      let main := a.put 0 {sciel with equipped := [fourth]}
      let timed := cast.hits.zipIdx.map fun (h,j) => {h with hit.frame := some (j/2)}
      let distinct := cast.hits.zipIdx.map fun (h,j) => {h with hit.frame := some j}
      let short ← replay main {cast with hits := timed}
      let long ← replay main {cast with hits := distinct}
      ensure (!(← expect (short.get 2)).has .foretell && (← expect (long.get 2)).stacks .foretell == 5 &&
        (run main cast).toOption.isNone) "same-frame hits"
  | .plentiful =>
    let poor := loaded.put 1 {hero with ap := 0}
    let result ← replay poor {cast with apOrder := some [1,0]}
    ensure ((← expect (result.get 1)).ap == 3 && (← expect (result.get 0)).ap == 7 &&
      result.harvestPool == 0 && (run poor {cast with apOrder := some [0,0]}).toOption.isNone &&
      (run poor {cast with apOrder := none}).toOption.isNone) sk.key
  | .doom =>
    let v ← expect (b.get 2)
    ensure (v.has .powerless && v.has .defenseless && v.has .slow &&
      (run a {cast with hits := cast.hits.reverse}).toOption.isNone) sk.key
  | .absorption | .harvest =>
    let result ← replay loaded cast
    let missed ← replay loaded {cast with hits := misses}
    let party := sk.program == .absorption
    ensure ((← expect (result.get 0)).hp == (if party then 65 else 75) &&
      (← expect (result.get 1)).hp == (if party then 65 else 10) &&
      (← expect (missed.get 2)).has .foretell == !party && (← expect (missed.get 0)).hp == 10) sk.key
  | .dance | .delayed =>
    let active := loaded.put 0 {sciel with style.cycle := some {limit := 20,turns := 1}}
    let partialHits := cast.hits.take 1 ++ misses.drop 1
    let result ← replay active {cast with hits := partialHits}
    let v ← expect (result.get 2)
    let dance := sk.program == .dance
    ensure (!v.has .foretell && v.initiativeRemoved == (if dance then 0 else 500) &&
      (← expect (result.get 0)).style.cycle.any (·.turns == if dance then 2 else 1)) sk.key
  | .sacrifice | .grim | .drop =>
    let result ← replay loaded cast
    ensure (!(← expect (result.get 2)).has .foretell &&
      (← expect (result.get 1)).hp == (if sk.program == .sacrifice then 1 else 10)) sk.key
  | .endSlice =>
    let maxSun ← lookup cat.passives (·.key == "Foretell_ApplyMaxForetellOnSunSkills")
    let equipped := a.put 0 {sciel with equipped := [maxSun]}
    let result ← replay equipped cast
    let neutral ← replay equipped {cast with tags := {sunSkill := some false,moonSkill := some false}}
    ensure ((← expect (result.get 2)).stacks .foretell == 10 &&
      !(← expect (neutral.get 2)).has .foretell) sk.key
  | _ => pure ()

def stainChains (c : Catalog) : IO Unit := do
  let book := c.book
  let id := fun k => lookup c.passives (·.key == k)
  let ring ← ["Stains_LightningOnFire","Stains_EarthOnLightning","Stains_IceOnEarth",
    "Stains_FireOnIce"].mapM id
  let spend ← id "Stains_APOnConsumption"
  let start := scene.put 0 {hero with equipped := spend :: ring,ap := 0}
  let proc := [Event.generateStain 0 .fire]
  let run := resolve book 150
  ensure ((run start proc).toOption.isNone &&
    (run {start with flushes := [(0,.ice,1)]} proc).toOption.isNone &&
    (run {start with flushes := [(0,.fire,4)]} proc).toOption.isNone) "fifth stain needs matching slot"
  let b ← expect (run {start with flushes := [(0,.fire,0)]} proc)
  let v ← expect (b.get 0)
  ensure (v.ap == 0 && v.style.stains == [.lightning,.earth,.ice,.fire] &&
    v.thisTurn.length == 4 && b.flushes.isEmpty) "finite generation chain and eviction without spending"
  let d ← expect (run b [.consume 0 v.style.stains,.generateStain 0 .fire])
  ensure (d.roster[0]?.any (fun u => u.ap == 1 && u.style.stains == [.fire])) "one proc per turn"
  let aim ← id "Stains_RandomGeneration"
  let attack ← id "Stains_RandomGenerationOnAttack"
  let empty ← id "Stains_TurnStart+StainsIfNoStain"
  let draw := scene.put 0 {hero with equipped := [aim,attack,empty]}
  let shot := [Event.signal 0 2 .aim]
  ensure ((run draw shot).toOption.isNone && (run {draw with draws := [(0,.dark)]} shot).toOption.isNone &&
    (run {draw with draws := [(1,.ice)]} shot).toOption.isNone) "invalid random stain evidence"
  let random ← expect (run {draw with draws := [(0,.ice),(0,.lightning),(0,.earth)]}
    (shot ++ [.signal 0 0 .turn,.signal 0 2 .base]))
  ensure (random.draws.isEmpty && random.roster[0]?.any (·.style.stains == [.ice,.lightning,.earth]))
    "turn-start guard and exact draws"
  let fire ← id "Stains_FireAppliesBurn"
  let rush ← id "Stains_LightningAppliesRush"
  let slow ← id "Stains_IceAppliesSlow"
  let queue := [Stain.fire,.light,.fire,.lightning]
  let pay := scene.put 0 {hero with style.stains := queue,equipped := [fire,slow,rush]}
  let es := [Event.consume 0 queue]
  let targets := [(0,Op.slowDraw,2),(0,.rushDraw,1),(0,.burnDraw,2)]
  let settled ← expect (run {pay with stainTargets := targets} es)
  ensure (settled.stainTargets.isEmpty && settled.roster[2]?.any (fun u => u.has .slow && u.stacks .burning == 2) &&
    settled.roster[1]?.any (·.has .rush) && (run pay es).toOption.isNone &&
    (run {pay with stainTargets := targets.reverse} es).toOption.isNone) "grouped fire stacks and random recipients"
  let ice ← id "Stains_Ice+IfSelfFrozen"
  let heal ← id "Stains_HealEfficiencyIceStains"
  let crit ← id "Stains_IncreaseCritChancePerFireStain"
  let chilled := scene.put 0 {hero with ap := 0,equipped := [ice,heal,crit]}
  let boosted ← expect (run chilled [.status 2 0 ⟨.frozen,1,some 2⟩ false,.effect 0 1 .heal 10])
  let owner ← expect (boosted.get 0)
  ensure (owner.ap == 3 && owner.style.stains == [.ice,.ice] && boosted.roster[1]?.any (·.hp == 26) &&
    (← expect (adjustments book .criticalChance owner enemy {mode := .skill})) == [60])
    "Ice boosts outgoing healing and crit chance"
  let each ← id "SimonimOvercharge"
  let snap ← expect (run (scene.put 0 {hero with equipped := [each],style.stains := elements})
    [.signal 0 0 .turn,.consume 0 elements])
  let prior ← expect (snap.get 0)
  let again ← expect (run snap [.signal 0 0 .turn])
  ensure ((← expect (adjustments book .dealt prior enemy {mode := .skill})) == [100] &&
    (← expect (adjustments book .dealt (← expect (again.get 0)) enemy {mode := .skill})).isEmpty)
    "four-element snapshot"
  let dark ← id "Stains_ConsumeDarkStainsOnAttackDMG+"
  let base := {hero with equipped := [dark],style.stains := [.dark,.earth]}
  let debit ← expect (run (scene.put 0 base) [.signal 0 2 .base])
  ensure ((← expect (adjustments book .dealt base enemy {mode := .base})) == [200] &&
    debit.roster[0]?.any (·.style.stains == [.earth])) "dark debit"
  let over ← id "Stains_OverchargeDMG+"
  let plain ← id "NoOverchargeSkillBuff"
  let streak := (List.range 7).foldl (fun (h : StainHistory) _ => h.play true false) {}
  let striker := {hero with equipped := [over,plain],style.history := streak}
  let reset := {striker with style.history := streak.play false false}
  let mayhem := {reset with style.history := reset.style.history.play false true}
  let adjust := fun u => expect (adjustments book .dealt u enemy {mode := .skill})
  ensure ((← adjust striker) == [100] && (← adjust reset) == [20] && (← adjust mayhem).isEmpty)
    "overcharge cap, reset and Mayhem exception"
  IO.println "Stain overflow, chained passives, recipient draws and turn snapshots passed."

def spellChecks (book : Book) (sk : Skill) (a b : Arena) (cast : Cast) : IO Unit := do
  let run := resolve book 150
  let strikes : List Strike := [⟨0,2,{amount := 1,connected := some true,stormProc := some false}⟩]
  let tick := fun n => Event.pulse 0 n .start strikes
  let boostedStart := a.put 0 {hero with style.stains := [.light]}
  let boostedCast := {cast with overcharge := true,stains := some ([.light],[])}
  let (boosted,_) ← expect (project book boostedStart sk boostedCast 1 180)
  ensure ((run b [.pulse 0 0 .start []]).toOption.isNone &&
    (run b [.pulse 0 1 .start strikes]).toOption.isNone) "missing strike or wrong serial"
  let killed ← expect (run b [.hit ⟨2,0,{amount := 999,reason := some 1}⟩])
  ensure (killed.fields.isEmpty) "caster death removes spells"
  match sk.program with
  | .storm =>
    let hit := fun proc => Event.hit ⟨0,2,{amount := 1,connected := some true,stormProc := proc}⟩
    let react := Event.pulse 0 0 .reaction strikes
    let twice := Event.pulse 0 0 .finish (strikes ++ strikes)
    ensure ((run b [react]).toOption.isNone && (run b [hit none]).toOption.isNone &&
      (run b [tick 0]).toOption.isNone && (run b [twice]).toOption.isNone) "storm callback evidence"
    let waiting ← expect (run b [hit (some true)])
    ensure (outcome waiting == .wait && (run waiting [.pulse 0 0 .finish strikes]).toOption.isNone &&
      (project book waiting sk cast 1 180 matches .error .pending))
      "delayed storm response"
    let answered ← expect (run waiting [react])
    ensure (answered.fields.head?.any (fun f => f.remaining == some 3 && f.pending == 0) &&
      (run answered [react]).toOption.isNone && (run answered [.pulse 0 1 .reaction strikes]).toOption.isNone)
      "exactly one response without aging the buff"
    let done ← expect (run answered ([1,2,3].map fun n => .pulse 0 n .finish strikes))
    let charged ← expect (run boosted [twice])
    ensure (done.fields.isEmpty && done.roster[2]?.any (·.hp == 95) &&
      charged.roster[2]?.any (·.hp == 98)) "three turns and enhanced double strike"
  | .rage =>
    let again ← expect (run b [tick 0,tick 1])
    ensure ((project book again sk cast 1 100).toOption.isNone &&
      (run again [.hit ⟨2,0,{amount := 1}⟩]).toOption.isNone) "forced rage continuation and damage reason"
    let unhurt ← expect (run again [.hit ⟨2,0,{amount := 1,reason := some 2}⟩])
    let stopped ← expect (run unhurt [.hit ⟨2,0,{amount := 1,reason := some 1}⟩])
    ensure (!unhurt.fields.isEmpty && stopped.fields.isEmpty && stopped.roster[0]?.any (·.has .stunned) &&
      (run stopped [tick 2]).toOption.isNone) "Fire Rage single interruption"
  | .typhoon | .quake =>
    let done ← expect (run b [tick 0,tick 1,tick 2])
    let extended ← expect (run boosted [tick 0,tick 1,tick 2,tick 3,tick 4])
    ensure (done.fields.isEmpty && extended.fields.isEmpty && (run done [tick 3]).toOption.isNone &&
      (run b [tick 0,tick 0]).toOption.isNone) "pulse expiry and replay"
    if sk.program == .typhoon then
      ensure (done.roster[1]?.any (·.hp == 90) && extended.roster[1]?.any (·.hp == 100)) "tide heals"
    else
      ensure ((← expect (quakeBreakPercent b 2)) == 150 &&
        (← expect (quakeBreakPercent done 2)) == 100) "Terraquake exposure"
  | _ => throw <| IO.userError sk.key

def luneBranches (c : Catalog) (sk : Skill) (a b : Arena) (cast : Cast) : IO Unit := do
  let run := fun start data q => (project c.book start sk data q 300).map Prod.fst
  let replay := fun start data q => expect (run start data q)
  let p := sk.program
  let foe ← expect (b.get 2)
  let ready := fun xs => a.put 0 {hero with style.stains := xs}
  let strike := fun n => (⟨0,2,{
    amount := 5,actionEffect := some n,connected := some true,criticalHit := some false,brokeTarget := some false}⟩ : Strike)
  if p.luneDamage || p == .storm then
    ensure ((run a {cast with stains := none} 2).toOption.isNone) "missing stain input"
  if p.luneDamage then
    let unknown := cast.hits.map (fun h => {h with hit.connected := none})
    ensure ((run a {cast with hits := unknown} (if p.backfire then 2 else 0)).toOption.isNone)
      "missing Lune contact"
  match p with
  | .light =>
    let extra ← lookup c.passives (·.key == "InstantReplayOnOverchargedHealSkills")
    let payer := a.put 0 {hero with equipped := [extra],style.stains := [.ice]}
    let paid ← replay payer {cast with overcharge := true,stains := some ([.ice],[])} 1
    ensure (paid.roster[0]?.any (fun u => u.immediateTurn && u.ap == 9) &&
      (run payer {cast with overcharge := true} 1).toOption.isNone) "free heal needs a real debit"
  | .electrify | .thunderfall | .lightningDance =>
    let crit := {(strike 0) with hit.criticalHit := some true}
    let boosted := [crit,crit] ++ cast.hits.drop 1
    let pair ← replay a {cast with hits := boosted} 0
    ensure (pair.roster[2]?.any (·.hp == 95-5*sk.value) &&
      (run a {cast with hits := crit :: cast.hits.drop 1} 0).toOption.isNone &&
      (run a {cast with hits := crit :: boosted} 0).toOption.isNone &&
      (run a {cast with hits := {(strike 0) with hit.criticalHit := none} :: cast.hits.drop 1} 0).toOption.isNone)
      "one bonus per primary critical"
    if p == .thunderfall then
      let three := {a with roster := #[hero,hero,enemy,enemy,enemy]}
      for q in [0,1,2] do
        let chain := (List.range (thunderCount q)).map fun j => {(strike j) with target := 2+j%3}
        let combo := {cast with targets := [2,3,4],hits := chain}
        let _ ← replay three combo q
        ensure ((run three {combo with hits := chain.dropLast} q).toOption.isNone) "QTE attack count"
      ensure ((run three {cast with targets := [2,3,4]} 0).toOption.isNone)
        "Thunderfall excludes previous target while three live"
    if p == .electrify then
      let charged ← replay (ready [.light]) {cast with stains := some ([.light],[]),overcharge := true} 0
      ensure (charged.roster[0]?.any (fun u => u.style.stains == [.light] && u.style.history.boosted == 1))
        "Electrify extra Light"
  | .genesis =>
    let wild := [Stain.earth,.fire,.light,.light]
    let valid := {cast with stains := some (wild,[])}
    let result ← replay (ready wild) valid 1
    let invalid := [Stain.earth,.fire,.fire,.light]
    let two := {a with roster := #[{hero with style.stains := wild},hero,enemy,enemy]}
    let fan := cast.hits.flatMap (fun h => [h,{h with target := 3}])
    let both := {valid with hits := fan,targets := [2,3]}
    let _ ← replay two both 1
    let mixed := fan.map (fun h => if h.target == 3 then {h with hit.stainElement := some .earth} else h)
    ensure (result.roster[0]?.any (·.style.stains.isEmpty) &&
      (run two {both with hits := mixed} 1).toOption.isNone &&
      (run (ready invalid) {cast with stains := some (invalid,[])} 1).toOption.isNone)
      "one Light per missing element and one roll per wave"
  | .trick =>
    let noFire := cast.hits.map (fun h =>
      if h.hit.stainElement == some .fire then {h with hit.criticalHit := some false} else h)
    let partialResult ← replay a {cast with hits := noFire} 1
    let repeated := cast.hits.map (fun h => {h with hit.stainElement := some .ice})
    ensure (b.roster[0]?.any (·.style.stains == elements) &&
      partialResult.roster[0]?.any (·.style.stains == [.ice,.lightning,.earth]) &&
      (run a {cast with hits := repeated} 1).toOption.isNone) "one stain per critical element"
  | .mayhem =>
    let xs := [Stain.fire,.ice,.earth,.fire]
    let stack := xs.reverse.zipIdx.map (fun (s,j) => {(strike j) with
      hit.stainElement := some s,hit.brokeTarget := some (j == 3)})
    let ok ← replay (ready xs) {cast with hits := stack} 1
    let premature := stack.map (fun h => {h with hit.brokeTarget := some true})
    ensure (ok.roster[2]?.any (·.broken) && ok.roster[0]?.any (·.style.stains.isEmpty) &&
      (run (ready xs) {cast with hits := premature} 1).toOption.isNone &&
      (run a {cast with hits := [{(strike 0) with hit.stainElement := some .fire,hit.brokeTarget := some true}]} 1).toOption.isNone &&
      (run (ready []) cast 1).toOption.isNone && (run (ready [.dark]) cast 1).toOption.isNone)
      "last-slot consumption and four-stain Break"
  | .skyBreak =>
    let meteor := fun s => {cast with hits := [{(strike 0) with hit.stainElement := some s}]}
    let tie := ready [.fire,.ice]
    ensure ((run tie (meteor .ice) 1).toOption.isSome && (run tie (meteor .fire) 1).toOption.isSome &&
      (run (ready [.fire,.ice,.ice]) (meteor .fire) 1).toOption.isNone &&
      (run (ready []) (meteor .earth) 1).toOption.isNone) "dominant stain and tie"
  | .hell | .wildfire =>
    let recoil := {(strike 0) with target := 0}
    let failed ← replay a {cast with hits := [recoil]} 1
    let first := cast.hits.take 1
    let misses := cast.hits.map fun h => {h with hit.amount := 0,hit.connected := some false,hit.criticalHit := some false}
    let safe ← replay a {cast with hits := misses} 2
    ensure (failed.roster[0]?.any (·.hp == 5) && failed.roster[2]? == some enemy &&
      foe.stacks .burning == (if p == .hell then 10 else 3) && safe.roster[2]? == some enemy &&
      (run a cast 0).toOption.isNone && (run a {cast with hits := first} 3).toOption.isNone)
      "self-hit and enemy branches are exclusive"
  | .immolation =>
    let marked ← replay (a.put 2 {enemy with statuses := [⟨.mark,1,none⟩]}) cast 1
    ensure (foe.stacks .burning == 3 && marked.roster[2]?.any (·.stacks .burning == 5)) "Mark bonus"
  | .iceGust => ensure (foe.statuses.any (fun s => s.tag == .slow && s.remaining == some 3)) sk.key
  | .rockSlide =>
    let early := [{(strike 0) with hit.brokeTarget := some true},strike 1]
    let late := [strike 0,{(strike 1) with hit.brokeTarget := some true}]
    let last ← replay a {cast with hits := late} 1
    ensure (last.roster[2]?.any (·.broken) && (run a {cast with hits := early} 1).toOption.isNone)
      "Rock Slide last hit only"
  | .thermal =>
    let hot := (a.put 0 {hero with ap := 2,style.stains := [.ice]}).put 2 {enemy with statuses := [⟨.burning,1,none⟩]}
    let paid ← replay hot {cast with overcharge := true,stains := some ([.ice],[])} 1
    let missed := cast.hits.map fun h => {h with hit.amount := 0,hit.connected := some false,hit.criticalHit := some false}
    let cold ← replay hot {cast with hits := missed} 1
    ensure (paid.roster[0]?.any (fun u => u.ap == 4 && u.immediateTurn) &&
      cold.roster[0]?.any (fun u => u.ap == 0 && !u.immediateTurn)) "one thermal payout per action"
  | _ => pure ()

def maelleBranches (c : Catalog) (sk : Skill) (a b : Arena) (cast : Cast) : IO Unit := do
  let run := fun start input q => project c.book start sk input q 240
  let u ← expect (b.get 0)
  let v ← expect (b.get 2)
  let p := sk.program
  let q := if sk.qte then 1 else 0
  if p != .mezzo then
    ensure (cast.stanceAfter == some u.style.stance) "wrong stance"
    ensure (run a {cast with stanceAfter := none} q).toOption.isNone "absent stance"
    let other := if u.style.stance == .offensive then Stance.defensive else .offensive
    ensure (run a {cast with stanceAfter := some other} q).toOption.isNone "unrelated stance"
  if p.maelleDamage then
    let unknown := cast.hits.map fun h => {h with hit.connected := none}
    ensure (run a {cast with hits := unknown} q).toOption.isNone "missing contact"
    let stale := cast.hits.map fun h => {h with hit.actionEffect := some 42}
    ensure (run a {cast with hits := stale} q).toOption.isNone "wrong action index"
    let misses := cast.hits.map fun h =>
      {h with hit := {amount := 0,connected := some false,criticalHit := some false,
                      brokeTarget := some false,actionEffect := h.hit.actionEffect}}
    let (missed,_) ← expect (run a {cast with hits := misses} q)
    ensure (missed.roster[2]? == some enemy) "miss triggered contact effect"
  if [.fleuret,.payback,.revenge].contains p then
    let final := cast.hits.map fun h => {h with hit.brokeTarget := some (h.hit.actionEffect == some (sk.value-1))}
    let (broken,_) ← expect (run a {cast with hits := final} 1)
    ensure (broken.roster[2]?.any (·.broken)) "confirmed Break"
  let marked := {enemy with statuses := [⟨.mark,1,none⟩]}
  let heated := {enemy with statuses := [⟨.burning,12,none⟩]}
  let boosted := {maelle with style.stance := .virtuose}
  let observed : Hit := {amount := 5,actionEffect := some 7,criticalHit := some true}
  match p with
  | .rulesBreak =>
    let guarded := {enemy with shields := 10,statuses := [⟨.greaterDefenseless,1,some 3⟩]}
    let (d,_) ← expect (run ((a.put 2 guarded).put 0 {maelle with ap := 3}) cast 1)
    ensure (d.roster[0]?.any (fun w => w.ap == 9 && w.immediateTurn) &&
      d.roster[2]?.any (fun w => w.hp == 95 && w.shields == 0)) "ninth shield cap and extra turn"
    ensure (!u.immediateTurn && u.ap == 6) "no free turn or refund"
  | .canvas =>
    ensure (v.stacks .burning == 5 && (← expect (maellePercent p u heated observed)) == 220) "Burn per hit"
  | .degagement =>
    ensure (v.statuses.contains ⟨.weakFire,1,some 2⟩) "fire weakness duration"
  | .egide =>
    ensure (u.egide == 2 && u.style.stance == .defensive) "Égide target"
    ensure (run b {cast with stanceAfter := some .none} 0).toOption.isNone "overlapping protection"
  | .flurry =>
    ensure (v.statuses.contains ⟨.defenseless,1,some 1⟩) "one-turn exposure"
    let wide := {a with roster := a.roster.push enemy}
    let extra := cast.hits.map fun h => {h with target := 3}
    let (d,_) ← expect (run wide {cast with targets := [2,3],hits := cast.hits ++ extra} 1)
    ensure (d.roster[3]?.any (·.has .defenseless)) "second target"
  | .rise =>
    let hot := a.put 2 heated
    let (d,_) ← expect (run hot {cast with stanceAfter := some .virtuose} 2)
    ensure (d.roster[0]?.any (fun w => w.style.stance == .virtuose && w.ap == 8) && u.ap == 7)
      "Fire Rise AP and burning contact"
    ensure (run hot cast 1).toOption.isNone "missing Virtuose"
  | .fleuret =>
    let early := cast.hits.map fun h => {h with hit.brokeTarget := some true}
    ensure (run a {cast with hits := early} 1).toOption.isNone "premature Break"
    let held := a.put 0 boosted
    ensure (run held cast 1).toOption.isNone "cannot drop forced Virtuose"
    let (d,_) ← expect (run held {cast with stanceAfter := some .virtuose} 1)
    ensure (d.roster[0]?.any (·.style.stance == .virtuose)) "Virtuose retained"
  | .gommage =>
    let lethal := {cast with executionEligible := some true,hits := cast.hits.map fun h => {h with hit.amount := 100}}
    ensure (run a {cast with targetBoss := none} 1).toOption.isNone "unknown boss"
    ensure (run a {lethal with targetBoss := some true} 1).toOption.isNone "boss execution"
    ensure (run a {cast with executionEligible := some true} 1).toOption.isNone "nonfatal execution"
    let (d,_) ← expect (run a lethal 1)
    ensure (d.roster[2]?.any (·.life == .dead)) "eligible execution"
  | .guardUp =>
    ensure (u.statuses.contains ⟨.shell,1,some 3⟩) "ordinary success"
    let perfect := {cast with perfectCount := some 1}
    ensure (run a perfect 1).toOption.isNone "perfect is a separate counter"
    let (d,_) ← expect (run a {perfect with targets := [1]} 1)
    ensure (d.roster[1]?.any (·.has .shell) && d.roster[0]?.any (!·.has .shell)) "single target"
  | .memoire =>
    let (d,_) ← expect (run (a.put 2 marked) cast 1)
    ensure (d.roster[2]?.any (·.has .mark) && (← expect (maellePercent p u marked observed)) == 300 &&
      (← expect (maellePercent p u marked {observed with actionEffect := some 6})) == 150) "marked finisher"
    let loss := cast.hits.map fun h => {h with hit.removedMark := some true}
    ensure (run (a.put 2 marked) {cast with hits := loss} 1).toOption.isNone "Mark protected"
  | .invigorate =>
    let (d,_) ← expect (run (a.put 2 heated) cast 1)
    ensure (d.roster[2]?.any (fun w => w.stacks .burning == 2) &&
      (← expect (maellePercent p u heated observed (some 10))) == 500) "Burn reservation"
    ensure (maellePercent p u heated observed (some 11)).toOption.isNone "overdrawn Burn"
  | .lastChance => ensure (u.hp == 1 && u.ap == 9 && u.alive) "Last Chance"
  | .momentum | .percee =>
    let price := if p == .momentum then 4 else 2
    let start := (a.put 0 {boosted with ap := price}).put 2 marked
    ensure (run start cast 1).toOption.isNone "missing Mark outcome"
    let hits := cast.hits.map fun h => {h with hit.removedMark := some true}
    let (d,_) ← expect (run start {cast with hits} 1)
    ensure (d.roster[0]?.any (·.ap == 0) && d.roster[2]?.any (!·.has .mark) &&
      (← expect (maellePercent p u marked observed)) == 200) "Virtuose cost and Mark"
  | .switchAttack =>
    ensure (v.has .defenseless) "Offensive Switch"
    let id ← lookup c.passives (·.key == "Stance_DefensiveGradientCharges")
    let start := a.put 0 {maelle with equipped := [id],style.stance := .defensive}
    let (d,_) ← expect (run {start with gauge := some ⟨0,300⟩} cast 1)
    ensure (d.gauge == some ⟨5,300⟩) "Defensive Gradient uses stance at payment"
  | .payback | .revenge =>
    ensure (run (a.put 0 hero) cast 1).toOption.isNone "unreported turn history"
    if p == .payback then
      let (d,_) ← expect (run (a.put 0 {maelle with ap := 0,style.sinceTurn := some ⟨12,0⟩}) cast 1)
      ensure (d.roster[0]?.any (·.ap == 0)) "discount floor"
  | .pyrolyse | .rain =>
    let (d,_) ← expect (run a {cast with overcharge := true} 1)
    ensure (v.stacks .burning == (if p == .rain then 6 else 15) &&
      d.roster[2]?.any (fun w => w.stacks .burning == (if p == .rain then 10 else 21))) "enhanced Burn"
  | .stendhal =>
    let (d,_) ← expect (run (a.put 0 {boosted with shields := 3}) cast 1)
    ensure (d.roster[0]?.any fun w => w.style.stance == .none && w.shields == 0 &&
      w.statuses.contains ⟨.defenseless,1,some 5⟩) "Stendhal self-debuff"
  | .ballet =>
    ensure ((← expect (maellePercent p u v observed)) == 200) "Sword Ballet critical"
    let hits := cast.hits.map fun h => {h with hit.criticalHit := none}
    ensure (run a {cast with hits} 1).toOption.isNone "unreported critical"
  | _ => pure ()

def tintChecks (c : Catalog) (a : Arena) (sk : Skill) (cast : Cast) : IO Unit := do
  let run := fun start input => project c.book start sk input 0 140
  ensure (run a {cast with pool := ⟨0⟩}).toOption.isNone "empty Tint"
  if !sk.conflict then return
  ensure (run a {cast with itemRecipient := none}).toOption.isNone "Tint needs target observation"
  ensure (run a {cast with itemRecipient := some 0}).toOption.isNone "stale Tint target"
  ensure (run a {cast with targets := [2],itemRecipient := some 2}).toOption.isNone "Tint on enemy"
  let passive := fun id => lookup c.passives (·.key == id)
  if sk.program == .reviveTint then
    ensure (run scene cast).toOption.isNone "revive on living target"
    let aura ← passive "ReviveTintEnergy"
    let (d,_) ← expect (run ((a.put 0 {hero with equipped := [aura]}).put 1
      {hero with life := .dead,hp := 0,ap := 0}) cast)
    ensure (d.roster[1]?.any (fun t => t.hp == sk.value && t.ap == 3)) "AP after resurrection"
  else
    ensure (run (a.put 1 {hero with hp := 0,life := .dead}) cast).toOption.isNone "heal on fallen target"
    ensure (run a {cast with canRecover := none}).toOption.isNone "missing healing gate"
    ensure (run a {cast with canRecover := some false}).toOption.isNone "blocked healing"
    let ids ← ["CleansingTint","HealingTintEnergy","PowerfulTint","ShellTint","SpeedTint","ShieldingTint"].mapM passive
    let start := (a.put 0 {hero with equipped := ids}).put 1 {hero with ap := 0,statuses := [⟨.poison,1,none⟩]}
    let (d,_) ← expect (run start cast)
    let recipient ← expect (d.get 1)
    ensure (recipient.ap == 1 && recipient.shields == 2 && !recipient.has .poison &&
      recipient.has .powerful && recipient.has .shell && recipient.has .rush) "Tint effects on ally"
    ensure (d.roster[0]?.any (fun v => v.shields == 0 && v.hp == 10)) "Tint user unaffected"

def maskChecks (c : Catalog) (a b : Arena) (sk : Skill) (cast : Cast) : IO Unit := do
  let p := sk.program
  let u ← expect (b.get 0)
  let v ← expect (b.get 2)
  let run := fun start input => project c.book start sk input 1 260
  let charged := chargedCast sk cast
  let enhanced := a.put 0 (monoco ⟨4,false⟩)
  if let some spec := sk.wheel then
    ensure (run (a.put 0 hero) cast).toOption.isNone "missing wheel"
    ensure (run a {cast with overcharge := true}).toOption.isNone "incorrect upgrade"
    let wrong := if cast.maskAfter == some .caster then Mask.heavy else .caster
    ensure (run a {cast with maskAfter := some wrong}).toOption.isNone "wrong wheel result"
    let (d,_) ← expect (run enhanced charged)
    let after ← expect (d.get 0)
    let foe ← expect (d.get 2)
    ensure (after.style.wheel == some ((Wheel.mk 4 false).spin (Int.ofNat spec.advance)) &&
      after.style.maskChain == 1 && u.style.maskChain == 0) "wheel moved once"
    ensure (monocoDamagePercent spec (startWheel sk) == 100 &&
      monocoDamagePercent spec ⟨4,false⟩ == spec.boostedDamage) "upgrade coefficient"
    match p with
    | .burningLight => ensure (v.stacks .burning == 8 && foe.stacks .burning == 12) "Light Burn"
    | .hexga => ensure (v.statuses.contains ⟨.defenseless,1,some 3⟩ &&
        foe.statuses.contains ⟨.defenseless,1,some 5⟩) "Hexga duration"
    | .bonk =>
      ensure (!v.breakFull && foe.breakFull) "Bonk 20 percent"
      ensure (run enhanced {charged with maskReport.beforeBonk := none}).toOption.isNone "missing Break Bar"
    | .sapling => ensure (u.hp == 25 && after.hp == 40) "healing per connected hit"
    | .glaise => ensure (u.has .powerful && b.roster[1]?.any (!·.has .powerful) &&
        d.roster[1]?.any (·.has .powerful)) "Glaise team buff"
    | .jar => ensure (u.has .shell && b.roster[1]?.any (!·.has .shell) && d.roster[1]?.any (·.has .shell)) "Jar Shell"
    | .orphelin =>
      let (e,_) ← expect (run (enhanced.put 1 {hero with ap := 0}) charged)
      ensure (e.roster[1]?.any (fun t => t.ap == 3 && t.has .powerful)) "Orphelin"
      ensure (run a {cast with targets := [1]}).toOption.isNone "missing ordinary success"
    | .freshAir =>
      ensure (u.has .regen && b.roster[1]?.any (·.has .regen) && after.hp == 50) "party Regen"
      let (e,_) ← expect (run enhanced {charged with perfectCount := some 1,maskReport.recoverable := some [1]})
      ensure (e.roster[0]?.any (·.hp == 10) && e.roster[1]?.any (·.hp == 54)) "heal gate and perfect"
      ensure (run enhanced {charged with maskReport.recoverable := none}).toOption.isNone "healing eligibility"
    | .trumpet =>
      ensure (d.roster[1]?.any (fun t => t.has .rush && t.has .shell)) "two distinct effects"
      let duplicate := {charged with maskReport.draws := [(1,[.rush,.rush]),(0,[.shell,.rush])]}
      ensure (run enhanced duplicate).toOption.isNone "duplicate random buff"
      ensure (run a {cast with perfectCount := some 1}).toOption.isNone "ordinary successes only"
      ensure (run a {cast with maskReport.draws := []}).toOption.isNone "no guessed draws"
    | _ => pure ()
  if !p.monocoDamage then return
  let invalid := cast.hits.map fun h => {h with hit.actionEffect := some 8}
  ensure (run a {cast with hits := invalid}).toOption.isNone "wrong action"
  let missing := cast.hits.map fun h => {h with hit.connected := none}
  ensure (run a {cast with hits := missing}).toOption.isNone "missing contact"
  let missed := cast.hits.map fun h =>
    {h with hit := {amount := 0,connected := some false,criticalHit := some false,
                    brokeTarget := some false,actionEffect := h.hit.actionEffect}}
  let (safe,_) ← expect (run a {cast with hits := missed})
  ensure (safe.roster[2]? == some enemy) "contact effect on miss"
  let observed : Hit := {amount := 5,criticalHit := some true}
  let factor := fun target => expect (maskFactor p u target observed)
  match p with
  | .thunderThrows =>
    let [one,two,three] := cast.hits | throw <| IO.userError "thunder fixture"
    let wide := {a with roster := a.roster.push enemy}
    let critical := {one with hit.criticalHit := some true}
    let chain := {cast with targets := [2,3],hits := [critical,one,{two with target := 3},{three with target := 3}]}
    let (d,_) ← expect (run wide chain)
    ensure (d.roster[2]?.any (·.hp == 90) && d.roster[3]?.any (·.hp == 90)) "one critical bonus"
    ensure (run a {cast with hits := [critical,two,three]}).toOption.isNone "missing bonus"
    ensure (run wide {cast with targets := [2,3]}).toOption.isNone "shuffled pool"
    ensure (run a {cast with hits := [critical,critical,one,two,three]}).toOption.isNone "recursive bonus"
  | .relentless =>
    let cut := {cast with hits := cast.hits.take 2,maskReport.completed := some 2}
    let (d,_) ← expect (run a cut)
    ensure (d.roster[2]?.any (·.hp == 90) && d.roster[0]?.any (·.style.wheel == u.style.wheel)) "early stop"
    ensure (run a {cut with hits := cast.hits}).toOption.isNone "post-interrupt damage"
    ensure (run a {cast with maskReport.completed := none}).toOption.isNone "missing stop"
  | .breakPoint | .vendange | .bonk =>
    let hit := cast.hits.map fun h => {h with hit.brokeTarget := some (h.hit.actionEffect == some (sk.value-1))}
    let (d,_) ← expect (run a {cast with hits := hit})
    ensure (d.roster[2]?.any (fun t => t.broken && !t.breakFull)) "final Break"
    if p == .breakPoint then ensure v.breakFull "unbroken full bar"
  | .mortar =>
    let start := a.put 2 {enemy with statuses := [⟨.mark,1,none⟩]}
    let hits := cast.hits.map fun h => {h with hit.removedMark := some (h.hit.actionEffect == some 1)}
    let (d,_) ← expect (run start {cast with hits,maskAfter := some .almighty})
    ensure (d.roster[0]?.any (·.style.mask == some .almighty)) "Mark sampled before loss"
  | .chevalB => ensure ((← factor v) == 250) "critical setting"
  | .chevalPierce =>
    let shields := {enemy with shields := 3}
    let (d,_) ← expect (run (a.put 2 shields) cast)
    ensure (d.roster[2]?.any (fun t => t.hp == 70 && t.shields == 3) && (← factor shields) == 190) "shield pierce"
  | .chevalIce | .estoc => ensure (v.has .slow) "Slow"
  | .balletCharm | .enfeeble | .spear => ensure (v.has .powerless) "Powerless"
  | .angry =>
    let wide := {a with roster := a.roster.push enemy}
    let both := cast.hits ++ cast.hits.map fun h => {h with target := 3}
    let (d,_) ← expect (run wide {cast with targets := [2,3],hits := both})
    ensure (u.hp == 20 && d.roster[1]?.any (·.hp == 30)) "10 percent per enemy"
  | .fromVoid =>
    let wide := {a with roster := a.roster.push enemy}
    let (d,_) ← expect (run wide {cast with targets := [2,3]})
    ensure (d.roster[3]?.any (·.hp == 100)) "single target drawn three times"
    let distinct ← expect (creationFactors [2,3] cast.hits (some [3,2,3]))
    let repeated ← expect (creationFactors [2,3] cast.hits (some [2,2,2]))
    ensure (distinct == [100,100,150] && repeated == [100,150,200]) "independent history writes"
    ensure (run a {cast with maskReport.credited := none}).toOption.isNone "missing second draws"
    ensure (run (a.put 2 {enemy with hp := 5}) cast).toOption.isNone "dead random target"
  | .wing => ensure ((← factor {enemy with statuses := [⟨.burning,1,none⟩]}) == 150) "burn bonus"
  | .echassier | .gault => ensure (v.has .mark) "final Mark"
  | .flying => ensure ((← factor v) == 325) "missing HP bonus"
  | .wrecking => ensure (v.has .defenseless) "late exposure"
  | .hammer | .fireShots => ensure (v.stacks .burning == 3*sk.value) "Burn per strike"
  | .bloodSword =>
    ensure (u.hp == 1 && u.alive) "Blood Sword survival"
    let damageOnCost := cast.hits.map fun h => {h with hit.actionEffect := h.hit.actionEffect.map (·-1)}
    ensure (run a {cast with hits := damageOnCost}).toOption.isNone "action zero is HP payment"
  | .demineur =>
    ensure (demineurBreakPercent true == 1000 && demineurBreakPercent false == 500) "Break bonus"
  | .lamp =>
    ensure (u.style.lampCasts == some 1 && (← factor v) == 300) "cast count"
    let unknown := a.put 0 {monoco (startWheel sk) with style.lampCasts := none}
    ensure (run unknown cast).toOption.isNone "missing previous casts"
  | .luster =>
    ensure (u.has .rush) "Rush"
    let realigned ← expect (resolve c.book 20 (a.put 0 (monoco ⟨1,false⟩)) [.effect 0 0 .balanced 1])
    ensure (realigned.roster[0]?.any (fun t => t.style.wheel == some ⟨0,false⟩ && t.style.maskChanges == 0))
      "same-mask override moves to first matching position without counting a change"
    let random ← lookup c.passives (·.key == "Masks_BestialMeterRandomIncrementOnSkillCast")
    let plus ← lookup c.passives (·.key == "Masks_BestialMeter+OnSkillCast")
    let user := monoco ⟨0,false⟩
    let start := a.put 0 {user with equipped := [random]}
    let chosen := {cast with maskReport.randomStep := some (-3),maskAfter := some .balanced}
    ensure (run start cast).toOption.isNone "no predicted wheel spin"
    ensure (run start {chosen with maskReport.randomStep := some (-4)}).toOption.isNone "out-of-range draw"
    let (stayed,_) ← expect (run start chosen)
    ensure (stayed.roster[0]?.any (·.style.wheel == some ⟨0,false⟩)) "net zero"
    let extra := a.put 0 {user with equipped := [plus]}
    let (next,_) ← expect (run extra {cast with maskAfter := some .almighty})
    ensure (next.roster[0]?.any (·.style.maskChanges == 1)) "extra wheel step"
    let first := a.put 0 {user with equipped := [random,plus]}
    ensure (run first chosen).toOption.isNone "ambiguous overrides"
  | .mighty | .thunderEstoc =>
    ensure ((← factor {enemy with statuses := [⟨.stunned,1,none⟩]}) == (if p == .mighty then 200 else 600))
      "stun bonus"
    if p == .mighty then ensure (u.style.mask == some .almighty) "forced Almighty"
  | .obscur => ensure ((← factor {enemy with statuses := [⟨.powerless,1,none⟩]}) == 200) "Powerless bonus"
  | .slam => ensure ((← factor {enemy with statuses := [⟨.mark,1,none⟩]}) == 200) "marked bonus"
  | _ => pure ()

def skills (c : Catalog) : IO Unit := do
  let book := c.book
  let mut count := 0
  for sk in c.skills do
    if sk.program == .native then
      ensure (sk.contractOf.unresolved && (project book scene sk {actor := 0,targets := [1]} 0 100).toOption.isNone)
        sk.key
      continue
    let a := if sk.program == .rebirth || sk.program == .phoenix || sk.program == .reviveTint then
      scene.put 1 {hero with hp := 0,life := .dead} else scene
    let a := if sk.program == .energy then a.put 1 {hero with ap := 0} else a
    let a := if sk.program == .burden then
      a.put 1 {hero with statuses := [⟨.poison,1,some 2⟩,⟨.shell,1,some 1⟩]} else a
    let ranked := sk.character.endsWith "Verso"
    let a := a.put 0 (if ranked then verso 10 else if sk.character == "Sciel" then sciel
      else if sk.character == "Monoco" then monoco (startWheel sk)
      else if sk.isMaelle then maelle else {hero with style.chargeCap := some 10})
    let a := if sk.program == .genesis then a.put 0 {hero with style.stains := elements}
      else if sk.program == .mayhem then a.put 0 {hero with style.stains := [.fire]} else a
    let targets := if sk.conflict then [1] else match sk.target with
      | .unspecified => [0]
      | .allies => [0,1]
      | .oneAlly => if [.versoPower,.guardUp,.orphelin,.trumpet].contains sk.program then [1,0] else [1]
      | .oneFoe | .foes => [2]
      | _ => [1]
    let hits : List Strike := if sk.program.damages then
      (List.range sk.value).map fun j =>
        ⟨0,2,{amount := 5,connected := some true,criticalHit := some (!sk.program.lightningChain && sk.program != .thunderThrows),
              stainElement := if sk.program == .trick then elements[j]? else some .fire,
              gain := if ranked then some ⟨.skill,0⟩ else none,
              actionEffect := some (if sk.program == .rulesBreak then j+1 else maskHitIndex sk.program j),brokeTarget := some (sk.program == .lightningBreak)}⟩
      else []
    let cast : Cast :=
      {actor := 0,targets,hits,pool := ⟨1⟩,perfectCount := some 0,refreshNotifies := some false,
       transfers := if sk.program == .burden then some [(1,⟨.poison,1,some 2⟩)] else none,
       tags := {sunSkill := some true,moonSkill := some false},resolvedHits := some sk.value,observedAP := some 0,
       apOrder := some [0,1],sharedBuffs := some [],foretellTargets := some (List.replicate sk.value 2),
       exactRank := some .s,canRecover := some true,itemRecipient := if sk.conflict then some 1 else none,
       maskReport := {
         completed := some sk.value,
         credited := if sk.program == .fromVoid then some [2,2,2] else none,
         draws := if sk.program == .trumpet then [(1,[.rush]),(0,[.shell])] else []},
       stanceAfter := if !sk.isMaelle then some .defensive else if sk.program == .rise then some .none
         else some (stanceCommand sk.program .none).1,
       targetBoss := some false,executionEligible := if sk.program == .gommage then some false else none,
       stains := some ((if sk.program == .genesis then elements else []),[]),flushed := some (0,0)}
    let cast := if sk.character == "Monoco" then withWheel sk (startWheel sk) cast else cast
    let (a,cast) ← if sk.program == .steeled then do
      let (paid,_) ← expect (project book a sk {cast with forced := some .prepare,hits := []} 0 100)
      let armed ← expect (resolve book 40 paid [.signal 0 0 .turn])
      pure (armed,{cast with forced := some .release})
    else pure (a,cast)
    let successes := if sk.program.backfire then 2 else if sk.program == .thunderfall then 0
      else if sk.qte then 1 else 0
    let projected := project book a sk cast successes 160
    if let .error e := projected then throw <| IO.userError s!"{sk.key}: {repr e}"
    let (b,pool) ← expect projected
    let u ← expect (b.get 0)
    let v ← expect (b.get 1)
    let cost := sk.price.getD 0
    ensure (b.valid && !u.activeSkill) sk.key
    try
      skillBranches book a b sk cast
      if sk.cost == .item then tintChecks c a sk cast
      if sk.character == "Monoco" then maskChecks c a b sk cast
      if sk.isMaelle then maelleBranches c sk a b cast
      if sk.character == "Lune" then luneBranches c sk a b cast
      if [.typhoon,.quake,.storm,.rage].contains sk.program then spellChecks book sk a b cast
      if ranked then versoBranches book a b sk cast
      if sk.character == "Sciel" then scielBranches c a b sk cast
    catch e => throw <| IO.userError s!"{sk.key}: {e}"
    ensure (match sk.cost with
      | .item => pool.stock == 0 && (if sk.program == .energy then v.ap == sk.value else
        v.alive && v.hp == min 100 (sk.value + (if sk.program == .healingTint then 10 else 0)))
      | .gradient => b.gauge.any (fun g => g.points + 100*cost == 300) && u.ap == 9
      | .ap => pool == cast.pool && ([.shift,.mezzo,.partyAP,.overcharge,.rise,.lastChance].contains sk.program || u.ap + cost == 9)) sk.key
    if sk.program == .light then
      ensure (v.hp == 45) "Healing Light QTE"
      let payer := a.put 0 {hero with style.stains := [.ice]}
      let (free,_) ← expect (project book payer sk {cast with overcharge := true,stains := some ([.ice],[])} 4 100)
      ensure (free.roster[0]?.any (·.ap == 9) && free.roster[1]?.any (·.hp == 60)) "overcharge"
    if sk.program == .rebirth then ensure (v.alive && v.hp == 40) "Rebirth QTE"
    if sk.program == .phoenix then ensure (v.alive && v.hp == 60) "Phoenix Flame QTE"
    if sk.program == .criticalCharge || sk.program == .lightningBreak then
      let expected := if sk.key == "Combo1_Gustave" then 5 else 10
      ensure (u.style.charges == expected) sk.key
      let bare := hits.map fun h => {h with hit.criticalHit := none,hit.brokeTarget := none}
      ensure (project book a sk {cast with hits := bare} 0 100).toOption.isNone "unobserved result"
      let misses := hits.map fun h => {h with hit.criticalHit := some false,hit.brokeTarget := some false}
      let (missed,_) ← expect (project book a sk {cast with hits := misses} 0 100)
      ensure (missed.roster[0]?.any (·.style.charges == 0)) "no critical or break"
    if sk.program == .recovery then
      ensure (u.hp == 60 && u.style.charges == 1) "Perfect Recovery"
      ensure (project book a sk {cast with targets := [1]} 1 100).toOption.isNone "self only"
    if sk.program == .powerful then
      ensure (v.has .powerful && u.style.charges == 1) "Powerful"
      let (perfect,_) ← expect (project book a sk {cast with perfectCount := some 1} 1 100)
      ensure (perfect.roster[0]?.any (·.style.charges == 0)) "ordinary successes only"
      ensure (project book a sk {cast with perfectCount := none} 1 100).toOption.isNone "unknown grade"
    if sk.program == .mezzo then
      let (refreshed,_) ← expect (project book (a.put 0 {maelle with ap := 1,style.stance := .defensive})
        sk {cast with refreshNotifies := some true} 2 100)
      ensure (refreshed.roster[0]?.any (fun p => p.ap == 4 && p.style.stance == .defensive))
        "Mezzo Forte"
      ensure (project book a sk {cast with refreshNotifies := none} 1 100).toOption.isNone "missing stance callback"
    if !hits.isEmpty then
      ensure (b.roster[2]?.any (·.hp == 100-5*sk.value)) sk.key
      ensure (project book a sk {cast with hits := []} 0 100).toOption.isNone "missing damage"
    ensure (project book a sk {cast with targets := []} 0 100).toOption.isNone "missing target"
    count := count+1
  let versoSkills := c.skills.filter (·.character.endsWith "Verso")
  ensure (versoSkills.size == 27 && versoSkills.all (·.program != .native)) "Verso skill coverage"
  let gustave := c.skills.filter (fun sk => sk.character.splitOn " | " |>.contains "Gustave")
  ensure (gustave.size == 22 && gustave.all (·.program != .native)) "Gustave skill coverage"
  let scielSkills := c.skills.filter (·.character == "Sciel")
  ensure (scielSkills.size == 26 && scielSkills.all (·.program != .native)) "Sciel skill coverage"
  let lune := c.skills.filter (·.character == "Lune")
  ensure (lune.size == 25 && lune.all (·.program != .native)) "Lune skill coverage"
  let maelleSkills := c.skills.filter Skill.isMaelle
  ensure (maelleSkills.size == 27 && maelleSkills.all (·.program != .native)) "Maelle and Alicia coverage"
  let masks := c.skills.filter (·.character == "Monoco")
  ensure (masks.size == 49 && (masks.filter (·.wheel.isSome)).size == 46) "Monoco coverage"
  ensure (count == 174) "skill programs"
  IO.println s!"Lean exercised {count}/{c.skills.size} skill and item programs, including six guarded Tint selectors."

/-- Exercise the entire path from a controller's report through a real
skill row to a committed log, payment, heal, cleanse and triggered effect. -/
def guestSkill (c : Catalog) : IO Unit := do
  let guest : Room.Pad := ⟨1,0⟩
  let s : Room.State :=
    {session := 7, checkpoint := ⟨0,2,4⟩, rules := {title := "Test",capacity := 2},
     phase := .playing, unlocked := [0,1], clients := [0,1],
     seats := [⟨⟨0,0⟩,some ⟨"Host",.physical⟩⟩,⟨guest,some ⟨"Guest",.controller⟩⟩],
     grants := [⟨guest,.hero 1⟩]}
  let mk := fun n =>
    let w : Prompts.Window := ⟨1,3,n,.attack 1 .x,150,350⟩
    let id := Prompts.key s n w
    let r : Prompts.Report := ⟨id,1,guest,.hero 1,349,.strike .x⟩
    let batch : Prompts.Batch := ⟨id,s.clients.map (⟨·,id⟩),[r],[],false⟩
    Cue.mk w batch Room.host 800
  let first := mk 0
  let second := mk 1
  let windows := [first.expected,second.expected]
  let sk ← lookup c.skills (·.key == "HealingLight")
  let perk ← lookup c.passives (·.key == "EnergizingHeal")
  let patient := {hero with ap := 1,statuses := [⟨.burning,2,none⟩,⟨.shell,1,some 2⟩]}
  let caster := {hero with equipped := [perk]}
  let a : Arena := {roster := #[patient,caster,enemy]}
  let cast : Cast := {actor := 1,targets := [0],stains := some ([],[])}
  let run := fun arena inputs => playSkill c sk arena cast s {} windows inputs 100
  let (log,after,_) ← expect (run a [first,second])
  let healed ← expect (after.get 0)
  let paid ← expect (after.get 1)
  ensure (log.serial == 2 && paid.ap == 6 && healed.hp == 50 && healed.ap == 3 &&
    healed.has .shell && !healed.has .burning) "guest QTE and linked passive"
  let cure ← lookup c.passives (·.key == "GradientCure")
  let boost ← lookup c.passives (·.key == "EmpoweredHealer")
  let ready := a.put 1 {caster with equipped := [perk,cure,boost]}
  ensure (run ready [first,second]).toOption.isNone "missing pre-execution skill tag"
  let cheap ← lookup c.passives (·.key == "InflictMarkIfSkillLess4Ap")
  let equipped := ready.put 1 {caster with equipped := [cure,cheap,boost]}
  let start := {cast with healingTag := some true,skillStart.kindAndCost := some (1,3)}
  let (_,marked,_) ← expect (playSkill c sk equipped start s {} windows [first,second] 160)
  let hooks := marked.trace.reverse.filterMap fun e => match e with
    | .callback _ _ .healPre id | .preVisit _ id _ => some id
    | _ => none
  ensure (hooks == [cure,cheap,boost] && (← expect (marked.get 2)).has .mark)
    "guest skill listeners follow reported order"
  let (_,tagged,_) ← expect (playSkill c sk ready {cast with healingTag := some true}
    s {} windows [first,second] 150)
  let observed ← expect (tagged.get 1)
  ensure (observed.cureArmed && observed.has .empowered && (← expect (tagged.get 0)).hp == 50)
    "pre-execution tag on guest Healing Light"
  let (later,delayed,_) ← expect (run a [first,{second with now := 9000}])
  ensure (later.serial == 2 && delayed.roster == after.roster) "delayed guest result"
  ensure (run a [first,{second with batch.events := []}]).toOption.isNone "silent guest"
  ensure (run a [first,{second with batch.ready := []}]).toOption.isNone "missing acknowledgment"
  ensure (run a [first,first]).toOption.isNone "duplicate QTE"
  ensure (run (a.put 1 {caster with ap := 2}) [first,second]).toOption.isNone "insufficient AP"
  ensure (run (a.put 0 {patient with hp := 0,life := .dead}) [first,second]).toOption.isNone
    "wrong target life"
  IO.println "Guest QTE, late delivery, cleanse, payment and linked passive checks passed."

def timings (c : Catalog) : IO Unit := do
  let mut ok := 0
  let mut hold := 0
  let mut review := 0
  for s in c.sequences do
    for b in s.beats do
      let f := s.forecast b baseline
      ensure (f == b.baseline && (s.atTick b.tick).any (·.uses.contains .hit)) s.key
      match f with
      | .fits => ok := ok+1
      | .hold => hold := hold+1
      | .review => review := review+1
  ensure (ok == 870 && hold == 26 && review == 881) "timing labels"
  let ei ← lookup c.enemies (·.key == "MF_GrossTete")
  let mi ← lookup c.moves (fun m => m.owner == "BP_EnemyBattle_GrossTete" && m.name == "Skill1_HeavyBounce")
  let si ← lookup c.sequences (·.key == "SEQ_MF_GrossTete_Skill1_HeavyBounce_15")
  let some seq := c.sequences[si]? | throw <| IO.userError "missing bounce"
  let interrupts := seq.points.filter (·.handler == "InterruptSkill")
  ensure (interrupts.size == 11 && moveLinked c ei mi si) "boss move"
  for point in interrupts do
    ensure (branchAt seq point.tick scene 3 (some 3) == .interrupt &&
      branchAt seq point.tick scene 3 (some 4) == .proceed &&
      branchAt seq point.tick {roster := #[enemy]} 3 (some 4) == .interrupt &&
      branchAt seq point.tick scene 3 none == .needHost) "interrupt branch"
  let bound : Bound := ⟨true,true,true⟩
  ensure (query c scene ei mi si 96400 baseline == .review) "missing attestations"
  ensure (query c scene ei mi si 96400 baseline bound == .fits) "second hit"
  ensure (query c scene ei mi si 96400 {baseline with roundTripMs := 217} bound == .hold)
    "interrupt before third hit"
  IO.println s!"Lean matched all 1777 baseline forecasts ({ok} fits, {hold} hold, {review} review) and 11 interrupt markers."

/-- Compare the activating combat replay with the actual calls on the
corresponding pinned native path, independently of the PC checks. -/
def hitOrders (c : Catalog) (handlers : Array PassiveOrder.Handler) (lib : Flow.Library)
    (tags : PassiveOrder.Tags) : IO Unit := do
  for id in [:c.passives.size] do
    let some p := c.passives[id]? | throw <| IO.userError "passive index"
    let some rule := p.rule.bind Rule.hitRule | continue
    let calls ← try checkHitRule c.book id p.key rule
      catch e => throw <| IO.userError s!"{p.key}: {e}"
    let graph := [.steal,.cheater,.initiative].contains rule
    let handler := if rule.listens .dealt then "ProcessDealtRawDamages" else "ProcessReceivedRawDamages"
    let some h := handlers.find? (fun h => h.keys.contains p.key && !h.pins.isEmpty &&
      (if graph then h.name.startsWith "ExecuteUbergraph_" else h.name == handler)) |
        throw <| IO.userError p.key
    let some (gs,_) := h.pins.head? | throw <| IO.userError p.key
    let requests ← expect (PassiveOrder.program lib tags p.key h gs)
    let core := requests.filterMap fun (_,kind,name) =>
      if [PassiveOrder.Kind.status,.modifier,.damage,.ap,.hp,.shields,.turn].contains kind then
        some name else none
    ensure (core == calls) s!"{p.key} expected {repr core}, replayed {repr calls}"
  IO.println "Lean matched 34 activating combat replays to the native effect calls."

def buffOrders (handlers : Array PassiveOrder.Handler) (lib : Flow.Library)
    (tags : PassiveOrder.Tags) : IO Unit := do
  let sample : BuffOrder.Attempt :=
    {matchesClass := true,wearerIsTarget := true,wearerIsSource := true,targetTeam := 2,ap := 1,
     triggered := false,duration := 3,permanent := false,castOK := some true,selectedDuration := some 5}
  let mut count := 0
  for (key,rule) in BuffOrder.rules do
    let some h := handlers.find? (fun h => h.keys.contains key && h.name.startsWith "ExecuteUbergraph_") |
      throw <| IO.userError key
    for (_,guards) in h.routes do
      let commands ← expect (PassiveOrder.program lib tags key h guards)
      let first := guards.head?.any Prod.snd
      let second := guards[1]?.any Prod.snd
      let a := {sample with
        matchesClass := if rule == .burn then second else first,
        wearerIsSource := if rule == .burn then first else true,
        castOK := some second,permanent := second}
      let result ← expect (BuffOrder.changes rule a)
      ensure (result.map BuffOrder.Change.label == commands.map (·.2.2)) s!"{key} replacement order"
      count := count+1
    if BuffOrder.extendsBuff rule then
      ensure ((BuffOrder.changes rule {sample with selectedDuration := none}).toOption.isNone &&
        (BuffOrder.changes rule {sample with selectedDuration := some 4}).toOption.isNone &&
        (← expect (BuffOrder.changes rule sample)).contains (.setDuration 5)) key
  ensure ((← expect (BuffOrder.changes .spendAP {sample with ap := 0})).isEmpty &&
    (← expect (BuffOrder.changes .autoDispel {sample with triggered := true})).isEmpty &&
    (← expect (BuffOrder.changes .longerBreak {sample with targetTeam := 1})).isEmpty &&
    (BuffOrder.changes .doubleMark {sample with castOK := none}).toOption.isNone &&
    (← expect (BuffOrder.changes .markBurn sample)) ==
      [.prevent,.spawn .markBurn,.stacks 3,.activate,.notify]) "status interception guards"
  ensure (count == 31) "buff routes"
  IO.println s!"Lean matched all {count} paths through 13 status interceptors."

def passiveOrder (c : Catalog) (json : Lean.Json) (lib : Flow.Library) : IO Unit := do
  let review ← IO.ofExcept (json.getObjVal? "passiveReview")
  let handlers : Array PassiveOrder.Handler ← IO.ofExcept (review.getObjValAs? _ "entries")
  let tags : PassiveOrder.Tags ← IO.ofExcept (review.getObjValAs? _ "tags")
  let batch : List String ← IO.ofExcept (review.getObjValAs? _ "batch")
  Observed.orders c handlers lib
  hitOrders c handlers lib tags
  buffOrders handlers lib tags
  let mut linked := []
  let mut count := 0
  let mut continuations := 0
  let mut routes := 0
  let mut pins := 0
  for h in handlers do
    let label := s!"{h.owner}.{h.name} at {h.start}"
    let some f := lib.find? (fun f => f.owner == h.owner && f.name == h.name) |
      throw <| IO.userError label
    ensure (PassiveOrder.checked f h) label
    let some key := h.keys.head? | throw <| IO.userError label
    for k in h.keys do
      ensure (batch.contains k) k
      if !linked.contains k then linked := k :: linked
    ensure (h.routes.length == h.expected.length) label
    for (_,guards) in h.routes, expected in h.expected do
      let actual ← expect (PassiveOrder.program lib tags key h guards)
      ensure (actual == expected) s!"{label} typed effects"
      if !guards.isEmpty then
        ensure ((PassiveOrder.program lib tags key h guards.dropLast).toOption.isNone) label
      count := count + actual.length
      continuations := continuations + (actual.filter (fun (_,kind,_) => kind == .delayed)).length
    for (answers,sites) in h.pins do
      if sites.length > 1 then
        ensure (!PassiveOrder.checked f {h with pins := [(answers,sites.reverse)]}) s!"reversed {label}"
    routes := routes + h.routes.length
    pins := pins + h.pins.length
  ensure (handlers.size == 445 && routes == 755 && pins == 136) "passive paths"
  ensure (batch.length == 148 && batch.eraseDups.length == 148 && linked.length == 134 &&
    count == 1045 && continuations == 7) "passive request coverage"
  IO.println s!"Lean matched {count} typed requests across {linked.length} passives. {batch.length-linked.length} lack a linked handler."
  IO.println s!"Lean replayed {routes} passive paths from {handlers.size} entries and checked {pins} reviewed orders."

def engineOrder (lib : Flow.Library) : IO Unit := do
  let get := fun owner name => do
    let some f := lib.find? (fun f => f.owner == owner && f.name == name) | throw <| IO.userError name
    pure f
  let stats := get "AC_jRPG_CharacterBattleStats"
  let manager := get "AC_jRPG_BattleManager"
  for w in SkillPaths.witnesses do
    let f ← get w.owner w.handler
    ensure (w.matches f) s!"{w.owner} {w.handler} entry {w.start} guards {w.guards}"
  for thunder in [true,false] do
    let first := SkillPaths.burn thunder true true true
    let f ← get first.owner first.handler
    let (debit,bonus) := if thunder then (753,1207) else (562,1012)
    let swapped := {f with body := f.body.map fun s =>
      if s.pc == debit then {s with pc := bonus} else if s.pc == bonus then {s with pc := debit} else s}
    ensure (!first.matches swapped && !(SkillPaths.burn thunder false false true).matches swapped)
      "reject a bonus before removal or a repeated removal"
  IO.println s!"Lean checked {SkillPaths.witnesses.length} skill listener paths."
  for w in Recovery.witnesses do
    let f ← get w.owner w.handler
    ensure (w.matches f) s!"{w.owner} {w.handler} entry {w.start} guards {w.guards}"
  let heal ← stats "RecoverHP"
  let reordered := {heal with body := heal.body.map fun s =>
    if s.pc == 1529 then {s with pc := 3165} else if s.pc == 3165 then {s with pc := 1529} else s}
  ensure (!(Recovery.healPath true).matches reordered) "healing broadcast before HP write"
  IO.println s!"Lean checked {Recovery.witnesses.length} life event paths."
  let action ← stats "ActivateBuff"
  ensure (BuffOrder.paths action) "roll, parent link, listeners, pop, veto and component admission"
  let altered := {action with body := action.body.map fun s =>
    if s.pc == 4109 then {s with dest := action.body.findIdx? (·.pc == 4114)} else s}
  ensure (!BuffOrder.paths altered) "one listener cannot skip the next"
  let mark ← get "BP_BattleBuff_Marked" "ExecuteUbergraph_BP_BattleBuff_Marked"
  ensure (BuffOrder.markPaths mark) "native mark gates, decrement and removal"
  let damage ← stats "ReceiveDamageFromObject"
  ensure (DamageOrder.nonpositiveHPChecked damage) "nonpositive HP cancels before damage"
  let bypass := {damage with body := damage.body.map fun s =>
    if s.pc == 10544 then {s with dest := damage.body.findIdx? (·.pc == 10558)} else s}
  ensure (!DamageOrder.nonpositiveHPChecked bypass) "positive HP route used for a dead target"
  ensure (DamageOrder.defensePaths damage) "successful parry and dodge returns"
  let lostCallback := {damage with body := damage.body.map fun s =>
    if s.pc == 13927 then {s with dest := damage.body.findIdx? (·.pc == 14290)} else s}
  ensure (!DamageOrder.defensePaths lostCallback) "parry cancellation skipped the team callback"
  ensure (PassiveOrder.rawCalls damage) "attacker, defender, modifiers, final damage"
  let swapped := {damage with body := damage.body.map fun s =>
    if s.pc == 10828 then {s with calls := #["ProcessReceivedRawDamages"]} else s}
  ensure (!PassiveOrder.rawCalls swapped) "missing outgoing phase"
  ensure (DamageOrder.guardPaths damage) "shield, HP, Break, public damage, death and cleanup order"
  -- A reordering of the continuation stack must fail even when all calls remain.
  let some target := damage.body.find? (·.pc == 16630) | throw <| IO.userError "missing death continuation"
  let wrong := {damage with body := damage.body.map fun s =>
    if s.pc == 16640 then {s with dest := target.dest} else s}
  ensure (!DamageOrder.guardPaths wrong) "reordered death continuation"
  ensure (DamageOrder.resurrectionPaths (← stats "Resurrect")) "queued and immediate revival paths"
  ensure (DamageOrder.playerDeathPaths (← manager "OnPlayerCharacterKilled")) "killed broadcast"
  let managerGraph ← manager "ExecuteUbergraph_AC_jRPG_BattleManager"
  let sites := [67996,68070,37644,10523,10559]
  ensure (DamageOrder.path managerGraph 68198 [(67982,true)] sites == some [67996,68070,37644])
    "dequeue before latent continuation"
  ensure (DamageOrder.path managerGraph 10081 [] sites == some [10523,10559])
    "resume revival separately"
  IO.println "Lean checked the nonpositive HP exit, parry and dodge exits, 16 damage routes, four death broadcasts, both revival paths and latent dequeue."

def controlFlow (c : Catalog) (lib : Flow.Library) : IO Unit := do
  engineOrder lib
  ensure (lib.size == 8553 && Flow.valid lib c) "function graph references"
  let mut statements := 0
  let mut branches := 0
  let mut delayed := 0
  let mut dispatch := 0
  for f in lib do
    for i in [:f.body.size] do
      let some instr := f.body[i]? | throw <| IO.userError "statement index"
      statements := statements+1
      if instr.op == .JumpIfNot || instr.op == .PopExecutionFlowIfNot then
        branches := branches+1
        ensure (Flow.step {index := i} instr.op instr.dest none == .waitForGuard) "guard required"
      if let some e := instr.graph then
        let trace := Flow.record {} instr
        if instr.op == .CallMath then
          delayed := delayed+1
          ensure (trace.deferred == [e] && trace.dispatches.isEmpty) "latent route"
        else
          dispatch := dispatch+1
          ensure (trace.dispatches == [e] && trace.deferred.isEmpty) "event route"
  ensure (statements == 178052 && branches == 12668 && delayed == 2831 && dispatch == 5239)
    "statement coverage"
  let idx ← lookup lib (fun f => f.owner == "BP_EnemyBattle_GrossTete" && f.name == "InterruptSkill")
  let some fn := lib[idx]? | throw <| IO.userError "missing handler"
  let trace ← expect (Flow.walk fn 10 {} [] {})
  let [entry] := trace.dispatches | throw <| IO.userError "missing graph entry"
  ensure (Flow.enter lib entry [] 30).toOption.isNone "unknown branch"
  ensure (Flow.enter lib entry [(187,true)] 30).toOption.isNone "wrong guard offset"
  ensure (Flow.enter lib entry [(188,true)] 2).toOption.isNone "fuel bound"
  for living in [0,1,2,3] do
    for turn in [1,2] do
      let stop := heavyBounce living turn 2 == .interrupt
      let result ← expect (Flow.enter lib entry [(188,stop)] 30)
      ensure (result.calls.contains "GetAllAliveHeroes" && result.calls.contains "BooleanOR" &&
        result.calls.contains "InterruptSequence" == stop &&
        result.calls.contains "On Action Finished" == stop) "Grosse Tête control flow"
  IO.println s!"Lean checked {statements} statements in {lib.size} scripts, {branches} guards, {dispatch} graph entries and {delayed} continuations."

open Coop.Combat.Operands

def operandChecks (c : Catalog) (lib : Flow.Library) (sites : Array Site) : IO Unit := do
  let mut guards := 0
  let mut values := 0
  let mut withInputs := 0
  let mut holes := 0
  for site in sites do
    ensure (Operands.valid c lib site) s!"bad operand reference {site.fn}/{site.pc}"
    let constant := Operands.run c.settings absent site.code
    if site.name == "guard" then guards := guards+1
    if site.code.any (·.op == .unknown) then
      holes := holes+1
      ensure constant.isNone "opaque expression"
    else if site.code.any (·.op == .input) then
      withInputs := withInputs+1
      ensure constant.isNone "missing input"
    else if constant.isSome then values := values+1
  ensure (guards == 12668) "guard inventory"
  let amount := fun (owner name : String) (pc expected : Nat) => do
    let fn ← lookup lib (fun f => f.owner == owner &&
      (if name == "ChangeCharge" then f.name == "OnActionEffect" else f.name.startsWith "ExecuteUbergraph_"))
    let [site] := (sites.filter fun s => s.fn == fn && s.pc == pc && s.name == name &&
      s.position == 0).toList | throw <| IO.userError s!"missing {owner}/{name}"
    ensure (Operands.run c.settings absent site.code == some (.integer expected)) owner
  amount "BP_LU_EnergyDeath" "GainAP" 775 4
  amount "BP_LU_ShieldingDeath" "AddShieldPoints" 666 3
  amount "BP_LU_ReviveCheer" "GainAP" 447 3
  amount "BP_LU_AegisOnRes" "AddShieldPoints" 194 1
  amount "BP_Battle_SkillScript_Gustave_Combo1" "ChangeCharge" 1627 1
  amount "BP_Battle_SkillScript_Gustave_StrikeStorm" "ChangeCharge" 1642 2
  amount "BP_Battle_SkillScript_Gustave_PerfectBreak" "ChangeCharge" 1482 10
  let fidx ← lookup lib (fun f => f.owner == "BP_EnemyBattle_GrossTete" && f.name == "InterruptSkill")
  let some f := lib[fidx]? | throw <| IO.userError "missing handler"
  let root ← expect (Flow.walk f 10 {} [] {})
  let [entry] := root.dispatches | throw <| IO.userError "missing graph"
  let [site] := (sites.filter (fun s => s.fn == entry.fn && s.pc == 188)).toList
    | throw <| IO.userError "missing Heavy Bounce guard"
  ensure (site.code == bounceCode) s!"changed Heavy Bounce operands {repr site.code}"
  ensure (Operands.replay c lib sites entry [⟨188,absent⟩] 30).toOption.isNone "missing turn"
  for living in [0,1,2,3,6] do
    for turn in [1,2,3] do
      let facts := bounceFacts living turn 2
      let trace ← expect (Operands.replay c lib sites entry [⟨188,facts⟩] 30)
      let stop := heavyBounce living turn 2 == .interrupt
      ensure (trace.calls.contains "InterruptSequence" == stop &&
        trace.calls.contains "On Action Finished" == stop) "operand-derived branch"
      let incomplete := fun pc name => if pc == 61 then none else facts pc name
      ensure (guardAt c.settings incomplete site == none) "missing living roster"
  IO.println s!"Lean checked {guards} guards and {sites.size-guards} effect arguments. {values} static values, {withInputs} need input, {holes} opaque."

end Check

def main (args : List String) : IO Unit := do
  let [file,flow,operands] := args | throw <| IO.userError "expected catalog, flow and operand paths"
  let raw ← IO.FS.readFile file
  let json ← IO.ofExcept (Lean.Json.parse raw)
  let c : Catalog ← IO.ofExcept (Lean.fromJson? json)
  Check.sizes c
  Check.rules c
  Check.maelleChains c
  Check.stainChains c
  Check.scielChains c
  Check.rankChains c
  Check.modifierChains c
  Check.resources c
  Check.skills c
  Check.guestSkill c
  Check.timings c
  let graphs ← IO.ofExcept (Lean.Json.parse (← IO.FS.readFile flow))
  let lib : Flow.Library ← IO.ofExcept (Lean.fromJson? graphs)
  Check.passiveOrder c json lib
  Check.controlFlow c lib
  let rawSites ← IO.ofExcept (Lean.Json.parse (← IO.FS.readFile operands))
  let sites : Array Operands.Site ← IO.ofExcept (Lean.fromJson? rawSites)
  Check.operandChecks c lib sites
