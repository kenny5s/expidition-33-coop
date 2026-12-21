import Coop.Combat.Effects

/-! Typed local atlas. Indices are zero-based inside one build only. Missing
links and unresolved scripts stay visible. Labels never become executable code. -/
namespace Coop.Combat
open Lean (FromJson)

inductive Domain | life | resource | targeting | damageStatus | defense | timing | other
  deriving DecidableEq, Repr, FromJson
inductive Target | oneFoe | foes | oneAlly | fallen | allies | unspecified
  deriving DecidableEq, Repr, FromJson
inductive Cost | ap | gradient | item deriving DecidableEq, Repr, FromJson
inductive Program
  | healingTint | reviveTint
  | burningLight | balletCharm | mortar | breakPoint | relentless | chevalB | chevalPierce | chevalIce
  | enfeeble | angry | fromVoid | wing | demineur | echassier | spear | flying | gault | glaise | wrecking
  | hammer | bloodSword | hexga | jar | lamp | estoc | luster | mighty | vendange | obscur | orphelin
  | freshAir | fireShots | slam | bonk | sapling | thunderEstoc | thunderThrows | trumpet
  | native | light | rebirth | phoenix | shot | tsunami | shift | fire
  | energy | revitalize
  | sanctuary | tree | guardDown | intervention | speedUp | damageOnly
  | criticalCharge | lightningBreak | recovery | powerful | mezzo
  | omen | firing | wave | finalPath | shadowMark | strip | phantom | spark
  | allSet | fortunefury | cleanDark | doom | endSlice | weaver | harvest | plentiful
  | sealedFate | searing | bringer | sweep | dance | delayed | focus | grim | drop | absorption | sacrifice
  | electrify | lightningDance | thunderfall | genesis | trick | mayhem | skyBreak
  | rage | hell | wildfire | iceGust | immolation | rockSlide | thermal
  | storm | quake | typhoon
  | rulesBreak | canvas | degagement | egide | flurry | rise | fleuret | gommage | guardUp
  | memoire | invigorate | lastChance | momentum | switchAttack | payback | percee
  | pyrolyse | rain | revenge | stendhal | ballet
  | unleash | oldLight
  | angels | burden | endBringer | fromFire | blitz
  | versoCritical | versoBreak | quick | defiant | cleanseSelf | leadership | overcharge
  | versoRecovery | versoPower | lightHolder | phantomStars | steeled
  | replayAttack | shellParty | perfectShield | partyAP
  deriving DecidableEq, Repr, FromJson

structure Setting where
  family : String
  key : String
  decimal : String
  deriving FromJson

structure Evidence where
  functions : Array Nat
  sequences : Array Nat
  settings : Array Nat
  calls : Array String
  domains : Array Domain
  missing : Array String
  deriving FromJson

structure Handler where
  owner : String
  name : String
  calls : Array String
  sequences : Array Nat
  settings : Array Nat
  deriving FromJson

structure Skill where
  key : String
  character : String
  cost : Cost
  price : Option Nat
  target : Target
  program : Program
  value : Nat
  bonus : Option Nat
  triggerEffect : Option Nat
  wheel : Option MaskSkill
  costOverride : Option Nat
  conflict : Bool
  hitHint : Option Nat
  qte : Bool
  evidence : Evidence
  deriving FromJson

/-- Observed callback contracts use their own interpreter. They need events
and recipient lists that an ordinary combat step does not supply. -/
inductive Listener
  | contamination | gradientTint | forwardRaw | bramble | earthBurst
  | inherited | critical | cleanTurns | share | permeateProbe
  | noClass | fireStain | shotFate | doubleRank | doubleHit
  | feint | twilightFate | chargeTempo | twilightTempo | phaseAura
  | twilightDamage | deathCard | foolMap | empressCard | evenCard
  | spread | spreadKill | twinShot | statusAP | emptyEvent
  | inverted | queuedHit | unlock | reverseRank | cappedRank
  | healthRank | rankShare | healLoss | rankPower | rankRush
  | retreat | emergencyTint | soulEater | highShell | lightning
  | weaponPower | weaponSpeed | delayedMark
  deriving Repr, DecidableEq, FromJson

def Listener.marker : Listener → Bool
  | .noClass | .inherited | .forwardRaw | .emptyEvent | .permeateProbe => true
  | _ => false

structure Passive where
  listener : Option Listener := none
  key : String
  rule : Option Rule
  conflict : Bool
  triggers : Array String
  evidence : Evidence
  deriving FromJson

structure Picto where
  key : String
  passive : Option Nat
  cost : Option Nat
  deriving FromJson

structure Weapon where
  key : String
  slots : Array (Nat × Nat)
  deriving FromJson

structure Enemy where
  key : String
  boss : Bool
  flying : Bool
  level : Option Nat
  hpScale : String
  speedScale : String
  affinity : String
  actions : Array Nat
  sequences : Array Nat
  deriving FromJson

structure Move where
  owner : String
  name : String
  allHeroes : Bool
  cues : Array String
  evidence : Evidence
  deriving FromJson

structure Notify where
  key : String
  position : String
  offset : String
  duration : String
  deriving FromJson

structure Clip where
  key : String
  montage : Bool
  duration : String
  rate : String
  sections : String
  notifies : Array Notify
  deriving FromJson

structure Section where
  clip : Option Nat
  startUs : Int
  stopUs : Int
  reversed : Bool
  active : Bool
  rate : String
  deriving FromJson

structure Speed where
  tick : Int
  ppm : Nat
  interpolation : Nat
  active : Bool
  deriving FromJson

inductive KeyState | keyed | disabled | outside deriving DecidableEq, Repr, FromJson

structure Marker where
  tick : Int
  state : KeyState
  category : String
  handlers : Array String
  calls : Array String
  deriving FromJson

inductive Consumer | hit | target | counter | life | status | unknown | boundary
  deriving Repr, DecidableEq, FromJson

def Consumer.use : Consumer → Deadline.Use
  | .hit => .hit | .target => .target | .counter => .counter | .life => .life
  | .status => .status | .unknown => .unknown | .boundary => .boundary

structure Point where
  tick : Int
  handler : String
  uses : Array Consumer
  calls : Array String
  evidence : String
  channel : String
  actionIndex : Option Int
  deriving FromJson

structure Dependency where
  kind : Consumer
  afterTick : Option Int
  deriving FromJson

inductive Forecast | fits | hold | review deriving Repr, DecidableEq, FromJson
structure Beat where
  tick : Int
  edges : Array Dependency
  baseline : Forecast
  deriving FromJson

structure Sequence where
  key : String
  startTick : Int
  endTick : Int
  hz : Nat
  groupAttack : Bool
  sections : Array Section
  speeds : Array Speed
  markers : Array Marker
  points : Array Point
  beats : Array Beat
  deriving FromJson

structure Catalog where
  build : String
  settings : Array Setting
  handlers : Array Handler
  passives : Array Passive
  pictos : Array Picto
  weapons : Array Weapon
  skills : Array Skill
  enemies : Array Enemy
  moves : Array Move
  clips : Array Clip
  sequences : Array Sequence
  deriving FromJson

def Catalog.book (c : Catalog) : Book :=
  c.passives.map fun p => if p.conflict then none else p.rule

structure Gear where
  /-- Active slots, not a guessed level threshold. The host supplies unlocks. -/
  weapon : Option (Nat × List Nat) := none
  pictos : List Nat := []
  luminas : List Nat := []
  deriving Repr

def equip (c : Catalog) (g : Gear) (order : List Nat) : Except Err (List Nat) := do
  let mut ids := g.luminas
  for idx in g.pictos do
    let some p := c.pictos[idx]? | throw .unverified
    let some linked := p.passive | throw .unverified
    ids := linked :: ids
  if let some (idx,active) := g.weapon then
    let some w := c.weapons[idx]? | throw .unverified
    for slot in active do
      let some (_,linked) := w.slots.find? (·.1 == slot) | throw .unverified
      ids := linked :: ids
  if !order.Nodup || order.length != ids.eraseDups.length || !ids.all (order.contains ·) then
    throw .stale
  let book := c.book
  for id in order do
    if (book[id]?.join).isNone then throw (.unknownPassive id)
  return order

def Evidence.valid (c : Catalog) (e : Evidence) : Bool :=
  e.functions.all (· < c.handlers.size) && e.sequences.all (· < c.sequences.size) &&
  e.settings.all (· < c.settings.size)

def Catalog.valid (c : Catalog) : Bool :=
  c.handlers.all (fun f => f.sequences.all (· < c.sequences.size) &&
    f.settings.all (· < c.settings.size)) &&
  c.passives.all (fun p => p.evidence.valid c && (!p.conflict || p.rule.isNone) &&
    p.rule.all (fun r =>
      (r.skillRule.isSome == (r.op == .skillRule)) &&
      (r.op != .skillRule || (r.trigger == .other && r.scope == .owner && r.amount == 0 &&
        r.limit == .always && r.draw.isNone && r.modifiers.isEmpty)) &&
      (r.reaction.isSome == (r.op == .lifeRule)) &&
      (r.op != .lifeRule || (r.trigger == .other && r.scope == .owner && r.amount == 0 &&
        r.limit == .always && r.draw.isNone && r.modifiers.isEmpty)) &&
      (r.intercept.isSome == (r.op == .buffRule)) &&
      (r.op != .buffRule || (r.trigger == .other && r.scope == .owner && r.amount == 0 &&
        r.limit == .always && r.draw.isNone && r.modifiers.isEmpty)) &&
      (r.hitRule.isSome == (r.op == .hitRule)) &&
      (r.op != .hitRule || (r.trigger == .other && r.scope == .owner && r.amount == 0 &&
        r.limit == .always && r.draw.isNone)) &&
      (r.technique.isSome == (r.op == .stanceRule)) &&
      (r.op != .stanceRule || (r.amount == 0 && r.trigger == .other && r.limit == .always)) &&
      (r.talent.isSome == (r.op == .fateRule)) &&
      (r.op != .fateRule || (r.amount == 0 && r.trigger == .other && r.limit == .always)) &&
      (r.perk.isSome == (r.op == .rankRule || (r.op == .setRank && r.perk == some .sealed))) &&
      (r.op != .rankRule || (r.amount == 0 && r.trigger == .other && r.limit == .always)) &&
      (r.draw.isNone || (r.limit == .always && (r.scope == .owner || r.scope == .target) &&
        r.op != .modifier && r.trigger != .other)) &&
      ((r.draw == some .slot) == (r.op == .wheelDraw)) &&
      ((r.draw != some .delayedMark && r.draw != some .aimMark) || (r.scope == .target && r.op == .mark)) &&
      ((r.op == .modifier || (r.draw == some .native && r.trigger == .dodge && r.op == .ap)) ==
        !r.modifiers.isEmpty) &&
      (r.op != .modifier || (r.amount == 0 && r.trigger == .other && r.limit == .always)) &&
      r.modifiers.all (fun m => m.delta != 0 &&
        (m.axis != .immunity || (m.gate == .always && m.delta == 1 && m.units == .one)) &&
        (![Axis.extraAP,.extraShieldsBroken,.criticalChance,.discount].contains m.axis || m.delta > 0) &&
        ((m.axis == .immunity || m.gate == .targetStatus || m.gate == .selfStatus) == m.status.isSome) &&
        ((m.gate == .element || m.gate == .skillElement) == m.element.isSome)))) &&
  c.pictos.all (fun p => p.passive.all (· < c.passives.size)) &&
  c.weapons.all (fun w => (w.slots.toList.map Prod.fst).Nodup &&
    w.slots.all (·.2 < c.passives.size)) &&
  c.skills.all (fun s => s.evidence.valid c && (s.conflict == (s.program == .healingTint || s.program == .reviveTint)) &&
    (!s.conflict || (s.cost == .item && s.target == .oneFoe && [30,65,100].contains s.value)) &&
    (s.wheel.isSome == (s.character == "Monoco" && s.cost == .ap)) &&
    s.wheel.all (fun w => w.advance > 0 && w.advance ≤ 6 && w.boostedDamage ≥ 100) &&
    (s.triggerEffect.isNone || s.program == .shot ||
      (s.program == .damageOnly && s.evidence.calls.contains "TryPerformBreakStun"))) &&
  c.enemies.all (fun e => e.sequences.all (· < c.sequences.size) && e.actions.all (· < c.moves.size)) &&
  c.moves.all (fun m => m.evidence.valid c) &&
  c.sequences.all (fun s => s.hz > 0 && s.startTick ≤ s.endTick &&
    s.sections.all (fun t => t.clip.all (· < c.clips.size)) &&
    s.beats.all (fun b => !b.edges.isEmpty && b.edges.all fun d =>
      d.afterTick.all (b.tick ≤ ·) && (d.afterTick.isSome || d.kind == .boundary)))

end Coop.Combat
