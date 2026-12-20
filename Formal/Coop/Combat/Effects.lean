import Coop.Combat.Modifiers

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

inductive Event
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
  | generateStain (actor : Actor) (stain : Stain)
  | consume (actor : Actor) (stains : List Stain)
  | spendCharge (actor : Actor) (sun : Bool)
  | finishSkill (actor : Actor)
  | endTurn (actor : Actor)
  deriving Repr, DecidableEq

structure Arena where
  roster : Array Fighter
  /-- One entry per Death Bomb victim in actual order, after all modifiers. -/
  blasts : List Strike := []
  pendingRevives : Nat := 0
  /-- Ordered host reports, with insertion index in the equipped callback list. -/
  aureoleChecks : List (Actor × Nat × Bool) := []
  burningContact : Option Actor := none
  gauge : Option Gauge := none
  stacking : Option Stacking := none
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
  a.roster.all Fighter.valid && a.gauge.all (fun g => g.points ≤ g.cap)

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
  if after.rank.code > before.rank.code then [signal .rankUp]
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

def applyHit (book : Book) (a : Arena) (s : Strike) : Expansion := do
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
  let next := a.put s.target v
  let send := fun sig => Event.signal s.target s.source sig
  match outcome with
  | .lethal => return (next,gain ++ changes ++ deathEvents s.target (some s.source))
  | .deferred => return (a.put s.target {v with killer := some s.source},gain ++ changes)
  | .survived | .hurt =>
    let crossed := u.hp*2 ≥ u.maxHP && v.hp*2 < v.maxHP
    let marks := if u.has .mark then [Event.signal s.source s.target .hitMarked] else []
    let stuns := if u.has .stunned then [Event.signal s.source s.target .hitStunned] else []
    let onHit := fun (tag : Status) sig =>
      if u.has tag then [Event.signal s.source s.target sig] else []
    let skill := if attacker.activeSkill then onHit .stunned .hitSkillStunned else []
    let children := [send .damaged] ++ (if crossed then [send .belowHalf] else []) ++ marks ++
      stuns ++ skill ++ onHit .burning .hitBurning ++ onHit .frozen .hitFrozen
    return (next,gain ++ changes ++ children)
  | .absorbed => return (next,gain ++ [send .shieldLost,.signal s.source s.target .brokeShield])
  | .ignored => return (next,gain)

/-- The cleanse set is an explicit modeling assumption. -/
def negative : Status → Bool
  | .powerful | .rush | .regen | .shell => false
  | _ => true

def generate (u : Fighter) (element : Stain) : Except Err Fighter :=
  if u.style.stains.length < 4 then
    .ok {u with style.stains := u.style.stains ++ [element]}
  else .error .missingBranch

theorem fifth_requires_host (u : Fighter) (s) (full : u.style.stains.length = 4) :
    generate u s = .error .missingBranch := by simp [generate,full]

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

def afterDefiant (hp : Nat) : Nat := max 1 ((7*hp+5)/10)

theorem defiant_safe {hp : Nat} (living : 0 < hp) :
    1 ≤ afterDefiant hp ∧ afterDefiant hp ≤ hp := by
  unfold afterDefiant
  omega

/-- Percentages use floor division, with a minimum of one HP on revival.
Sun and Moon count deltas before any host-specific phase transition. -/
def applyEffect (book : Book) (a : Arena) (src i : Actor) (op : Op) (n : Nat) : Expansion := do
  let fromUnit ← a.get src
  let u ← a.get i
  let set := fun v => (a.put i v, ([] : List Event))
  let buff := fun tag => inflict book u ⟨tag,1,some n⟩ false
  let notify := fun v sig => (a.put i v,[Event.signal src i sig])
  let switchMask := fun m sig =>
    if u.style.mask == some m then (a,[]) else
    (a.put i {u with style.mask := some m},[Event.signal i i .maskChange,.signal i i sig])
  let switchStance := fun stance =>
    if u.style.stance == stance then (a,[]) else
    let entered := match stance with
      | .virtuose => [Event.signal i i .virtuose]
      | .offensive => [Event.signal i i .offensive]
      | .defensive => [Event.signal i i .defensive]
      | .none => []
    (a.put i {u with style.stance := stance},Event.signal i i .stanceChange :: entered)
  let applyBurn := fun amount => do
    if amount == 0 || immune book u .burning then return (a,[])
    let increases ← adjustments book .burnStacks fromUnit u {mode := .other}
    let count ← scaled amount increases a.stacking
    return notify (inflict book u ⟨.burning,count,none⟩ true) .appliedBurn
  let grant := fun amount => do
    if amount == 0 then return set u
    let extra ← adjustments book .extraAP u u {mode := .other}
    return set (u.gain (amount+extra.sum.toNat))
  if op == .revive then
    if n == 0 then throw .invalidLife
    let some v := u.revive (max 1 (u.maxHP*n/100)) | throw .invalidLife
    return (a.put i {v with killer := none},[.signal i i .revived])
  if !u.alive then return (a,[])
  if [Op.shield,.doubleShields,.shieldIfEmpty,.shieldIfSun,.heal].contains op &&
      (← perks book u).contains .sealed then return (a,[])
  match op with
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
  | .earthStain => return set (← generate u .earth)
  | .fireStain => return set (← generate u .fire)
  | .iceStain => return set (← generate u .ice)
  | .lightningStain => return set (← generate u .lightning)
  | .lightStain => return set (← generate u .light)
  | .sun => return set {u with style.sun := u.style.sun+n}
  | .moon => return set {u with style.moon := u.style.moon+n}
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
  | .defiantCost => return set {u with hp := afterDefiant u.hp}
  | .modifier | .rankRule => throw .unverified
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
  | .powerless => return set (buff .powerless)
  | .clearShields =>
    if u.shields == 0 then return (a,[])
    return (a.put i {u with shields := 0},[.signal i src .shieldLost,.signal src i .brokeShield])
  | .clearForetell => return set (u.remove .foretell)
  | .loseForetell =>
    let left := (u.stacks .foretell) - n
    if left == 0 then return set (u.remove .foretell)
    return set (u.applyStatus ⟨.foretell,left,none⟩ false)
  | .thaw =>
    if !u.has .frozen then return (a,[])
    return (a.put i (u.remove .frozen),[.effect i i .heal n])
  | .heavyAP =>
    if u.style.mask == some .heavy then grant n else return (a,[])
  | .stancelessPower =>
    if u.style.stance != .none then return (a,[])
    return (a,[.effect src i .powerful n])
  | .heal =>
    let bonuses ← adjustments book .healReceived u fromUnit {mode := .other}
    let percentage ← scaled (u.maxHP*n) bonuses a.stacking
    let v := u.heal (percentage/100)
    if src != i && fromUnit.team == u.team && v.hp > u.hp then
      return notify v .healingAlly
    return set v
  | .resetCharges =>
    if u.style.chargeCap.isNone then throw .missingBranch
    return set {u with style.charges := 0}
  | .addCharge =>
    let some cap := u.style.chargeCap | throw .missingBranch
    return set {u with style.charges := min cap (u.style.charges+n)}
  | .breakTarget => return set {u with broken := true,breakFull := false}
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
  | .shell => return notify (buff .shell) .appliedShell
  | .powerful => return notify (buff .powerful) .appliedPowerful
  | .rush => return notify (buff .rush) .appliedRush
  | .regen => return set (buff .regen)
  | .slow => return set (buff .slow)
  | .mark => return notify (u.applyStatus ⟨.mark,1,none⟩ false) .appliedMark
  | .defenseless => return set (buff .defenseless)
  | .foretell => return set (u.applyStatus ⟨.foretell,n,none⟩ true)
  | .cleanse => return set {u with statuses := u.statuses.filter (!negative ·.tag)}
  | .recharge => return set {u with breakFull := true}
  | .play => return set {u with immediateTurn := true}
  | .survivor => return set {u with survivor := true}
  | .setOne => return set {u with hp := 1}
  | .suicide => return (a.put i {u with life := .dead, hp := 0,windup := none},deathEvents i none)
  | .bomb =>
    let b :: rest := a.blasts | throw (.missingDamage src i)
    if b.source != src || b.target != i then throw .stale
    return ({a with blasts := rest},[.hit b])
  | .revive => throw .invalidLife

def tryAureole (u : Fighter) (eligible : Bool) : Except Err Fighter :=
  if !u.aureole then .error .stale
  else if !eligible then .ok u
  else match u.revive u.maxHP with
    | none => .error .invalidLife
    | some v => .ok {v with aureole := false,killer := none}

theorem aureole_consumed {u v} (success : tryAureole u true = .ok v) :
    v.aureole = false ∧ tryAureole v true = .error .stale := by
  cases h : u.aureole <;> cases r : u.revive u.maxHP <;> simp [tryAureole,h,r] at success
  subst v
  simp [tryAureole]

def expand (book : Book) (a : Arena) : Event → Expansion
  | .testAureole i eligible => do
    let u ← a.get i
    let v ← tryAureole u eligible
    return (a.put i v, if eligible then [.signal i i .revived] else [])
  | .transfer donor receiver status => do
    let u ← a.get donor
    let v ← a.get receiver
    let some old := u.statuses.find? (·.tag == status.tag) | throw .stale
    if donor == receiver || u.team != v.team || !u.alive || !v.alive then throw .invalidTarget
    if !negative status.tag || status.remaining != old.remaining || status.stacks == 0 then throw .stale
    if v.has status.tag then throw .missingBranch
    let cleared := a.put donor (u.remove status.tag)
    return (cleared.put receiver (inflict book v status false),[])
  | .checkBurn src i => do
    let u ← a.get i
    if u.has .burning then return ({a with burningContact := some src},[])
    return (a,[])
  | .finishFire src => do
    if let some i := a.burningContact then
      if i != src then throw .stale
      return ({a with burningContact := none},[.effect src src .heal 20])
    return (a,[])
  | .hit s => applyHit book a s
  | .gain i target g crit => applyGain book a i target g crit
  | .status src i condition stack => do
    let _ ← a.get src
    let u ← a.get i
    if condition.stacks == 0 || condition.remaining == some 0 then throw .unverified
    if condition.tag == .burning then
      if condition.remaining.isSome || !stack then throw .unverified
      applyEffect book a src i .burn condition.stacks
    else
      return (a.put i (inflict book u condition stack),[])
  | .effect src i op n => applyEffect book a src i op n
  | .signal i target sig => do
    let u ← a.get i
    let a := if sig == .turn && u.windup == some .charging && u.alive then
      a.put i {u with windup := some .ready} else a
    let events := u.equipped.map (.callback i target sig ·)
    if sig == .death && u.aureole then
      let (actor,index,canRevive) :: rest := a.aureoleChecks | throw .missingBranch
      if actor != i || index > events.length then throw .stale
      return ({a with aureoleChecks := rest},
        events.take index ++ [.testAureole i canRevive] ++ events.drop index)
    return (a,events)
  | .callback i target sig id => do
    let u ← a.get i
    let some (some r) := book[id]? | throw (.unknownPassive id)
    if r.op == .modifier || r.op == .rankRule || sig != r.trigger then return (a,[])
    if r.op == .revive && sig == .death && u.alive then return (a,[])
    let some v := claim u id r.limit | return (a,[])
    let ids := recipients a u.team i target r.scope
    return (a.put i v, ids.map fun j => .effect i j r.op r.amount)
  | .generateStain i stain => do
    let u ← a.get i
    if !u.alive then throw .invalidLife
    return (a.put i (← generate u stain),[])
  | .consume i stains => do
    let u ← a.get i
    if stains.isEmpty || !u.alive then throw .invalidCost
    let some rest := consume u.style.stains stains | throw .invalidCost
    let more := stains.filterMap fun stain =>
      match stain with
      | .earth => some (Event.signal i i .earthUse)
      | .light => some (Event.signal i i .lightUse)
      | _ => none
    let spent := List.replicate stains.length (Event.signal i i .stainSpent)
    return (a.put i {u with style.stains := rest},.signal i i .stainUse :: (more ++ spent))
  | .spendCharge i sun => do
    let u ← a.get i
    if !u.alive || (if sun then u.style.sun else u.style.moon) == 0 then throw .invalidCost
    let v := if sun then {u with style.sun := u.style.sun-1} else {u with style.moon := u.style.moon-1}
    return (a.put i v,[.signal i i .chargeUse])
  | .finishSkill i => do
    let u ← a.get i
    let (v,died) := finish u
    return (a.put i {v with killer := none}, if died then deathEvents i u.killer else [])
  | .endTurn i => do
    let u ← a.get i
    if u.activeSkill then throw .wrongPhase
    return (a.put i u.turnEnd,[])

/-- The budget is an event count, not milliseconds. Exhaustion rejects the
whole calculation. Repeated effects cannot loop indefinitely. -/
def drain (book : Book) : Nat → Arena → List Event → Except Err Arena
  | _, a, [] => .ok a
  | 0, _, _ :: _ => .error .overflow
  | n+1, a, e :: rest => do
    let (b,children) ← expand book a e
    drain book n {b with trace := e :: b.trace} (children ++ rest)

def supported (book : Book) (a : Arena) : Bool :=
  a.roster.all fun u => (perks book u).toOption.isSome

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
  if a.pendingRevives > 0 || a.pendingAureole || a.roster.any (·.life == .queued) then .wait
  else match (a.members .expedition).isEmpty, (a.members .enemy).isEmpty with
    | false,false => .fighting
    | false,true => .victory
    | true,false => .defeat
    | true,true => .simultaneous

theorem aureole_blocks (a : Arena) (pending : a.pendingAureole = true) :
    outcome a = .wait := by simp [outcome,pending]

theorem pending_blocks (a : Arena) (h : 0 < a.pendingRevives) : outcome a = .wait := by
  simp [outcome,h]

end Coop.Combat
