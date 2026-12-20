import Coop.Combat.Flow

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
  ensure (c.settings.size == 1914 && c.handlers.size == 7529) "settings and handlers"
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
  ensure (c.passives.any (fun p => p.key == "ReviveWithRegen" && p.conflict && p.rule.isNone))
    "regen conflict"
  ensure (c.moves.all (·.contractOf.unresolved)) "native enemy handlers cannot self-authorize"
  let damage := c.moves.filter (fun m => m.contractOf.observed.contains .damage)
  let links := c.weapons.flatMap (·.slots)
  let book := c.book
  IO.println s!"Lean checked {c.build}, {c.enemies.size} enemies, {damage.size} handlers with damage calls."
  IO.println s!"Mapped {(links.filter (fun slot => (book[slot.2]?.join).isSome)).size}/{links.size} weapon slots to modeled callbacks."

def hero : Fighter := {team := .expedition,hp := 10,maxHP := 100,ap := 9}
def enemy : Fighter := {team := .enemy,hp := 100,maxHP := 100}
def scene : Arena := {roster := #[hero,hero,enemy]}

def rules (c : Catalog) : IO Unit := do
  let book := c.book
  let mut count := 0
  for i in [:c.passives.size] do
    let some p := c.passives[i]? | throw <| IO.userError "passive index"
    let some r := p.rule | do
      ensure (p.contractOf.unresolved && !supported book (scene.put 0 {hero with equipped := [i]})) p.key
      continue
    let actor := {hero with equipped := [i], ap := 0}
    let a := scene.put 0 (if r.trigger == .death then {actor with hp := 0,life := .dead} else actor)
    let target := if r.scope == .target && [.healingAlly,.appliedShield,.appliedShell,.appliedRush,
      .appliedPowerful].contains r.trigger then 1 else 2
    let b ← expect (resolve book 80 {a with blasts := [⟨0,2,{amount := 1}⟩]} [.signal 0 target r.trigger])
    ensure (b.trace.any fun e => match e with
      | .effect _ _ op n => op == r.op && n == r.amount
      | _ => false) p.key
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
  let b ← expect (resolve book 120 alive [h 0,h 1])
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
  ensure (count == 122) "passive programs"
  IO.println s!"Lean exercised {count}/{c.passives.size} passive programs and rejected every opaque passive."

def skills (c : Catalog) : IO Unit := do
  let book := c.book
  let mut count := 0
  for sk in c.skills do
    if sk.program == .native then
      ensure (sk.contractOf.unresolved && (project book scene sk ⟨0,[1],false,[],{}⟩ 0 100).toOption.isNone)
        sk.key
      continue
    let a := if sk.program == .rebirth || sk.program == .phoenix then
      scene.put 1 {hero with hp := 0,life := .dead} else scene
    let a := if sk.cost == .item then a.put 1 {hero with ap := 0} else a
    let targets := match sk.target with
      | .allies => [0,1]
      | .oneFoe | .foes => [2]
      | _ => [1]
    let hits : List Strike := if [.shot,.fire,.shift,.tsunami,.damageOnly].contains sk.program then
      List.replicate sk.value ⟨0,2,{amount := 5}⟩ else []
    let cast : Cast := {actor := 0,targets,hits,pool := ⟨3,1⟩}
    let (b,pool) ← expect (project book a sk cast (if sk.qte then 1 else 0) 100)
    let u ← expect (b.get 0)
    let v ← expect (b.get 1)
    let cost := sk.price.getD 0
    ensure (b.valid && !u.activeSkill) sk.key
    ensure (match sk.cost with
      | .item => pool.stock == 0 && v.ap == sk.value
      | .gradient => pool.gradient + cost == 3 && u.ap == 9
      | .ap => pool == cast.pool && (sk.program == .shift || u.ap + cost == 9)) sk.key
    if sk.program == .light then
      ensure (v.hp == 45) "Healing Light QTE"
      let (free,_) ← expect (project book a sk {cast with overcharge := true} 4 100)
      ensure (free.roster[0]?.any (·.ap == 9) && free.roster[1]?.any (·.hp == 60)) "overcharge"
    if sk.program == .rebirth then ensure (v.alive && v.hp == 40) "Rebirth QTE"
    if sk.program == .phoenix then ensure (v.alive && v.hp == 60) "Phoenix Flame QTE"
    if !hits.isEmpty then
      ensure (b.roster[2]?.any (·.hp == 100-5*sk.value)) sk.key
      ensure (project book a sk {cast with hits := []} 0 100).toOption.isNone "missing damage"
    ensure (project book a sk {cast with targets := []} 0 100).toOption.isNone "missing target"
    count := count+1
  ensure (count == 20) "skill programs"
  IO.println s!"Lean exercised {count}/{c.skills.size} skill and item programs and rejected every opaque skill."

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
  let cast : Cast := {actor := 1,targets := [0]}
  let run := fun arena inputs => playSkill c sk arena cast s {} windows inputs 100
  let (log,after,_) ← expect (run a [first,second])
  let healed ← expect (after.get 0)
  let paid ← expect (after.get 1)
  ensure (log.serial == 2 && paid.ap == 6 && healed.hp == 50 && healed.ap == 3 &&
    healed.has .shell && !healed.has .burning) "guest QTE and linked passive"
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

def controlFlow (c : Catalog) (lib : Flow.Library) : IO Unit := do
  ensure (lib.size == 8544 && Flow.valid lib c) "function graph references"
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
  ensure (statements == 177948 && branches == 12666 && delayed == 2831 && dispatch == 5239)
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

end Check

def main (args : List String) : IO Unit := do
  let [file,flow] := args | throw <| IO.userError "expected catalog and flow paths"
  let raw ← IO.FS.readFile file
  let json ← IO.ofExcept (Lean.Json.parse raw)
  let c : Catalog ← IO.ofExcept (Lean.fromJson? json)
  Check.sizes c
  Check.rules c
  Check.skills c
  Check.guestSkill c
  Check.timings c
  let graphs ← IO.ofExcept (Lean.Json.parse (← IO.FS.readFile flow))
  let lib : Flow.Library ← IO.ofExcept (Lean.fromJson? graphs)
  Check.controlFlow c lib
