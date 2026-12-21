import Coop.Combat.Catalog
import Init.Data.Rat

/-! Per-instance callback interpreter for scripts needing observations outside
Arena. The host supplies the actual invocation, ordered engine queries and
timer resumes. Outputs describe requests, never the result of a native call.
Damage coefficients and HP arithmetic are exact rationals, before native
rounding. Each emitted request inherits the current passive instance. -/
namespace Coop.Combat.Listeners

inductive Aura
  | shell | greaterShell | powerful | greaterPowerful | rush | greaterRush
  | greaterSlow | defenseless | inverted | mark | barbapapa
  deriving Repr, DecidableEq

structure Hit where
  source : Nat
  target : Nat
  reason : Nat := 1
  element : Nat := 1
  finalElement : Nat := 1
  raw : Rat := 0
  inputScale : Rat := 1
  critical : Bool := false
  deriving Repr, DecidableEq

/-- Lists preserve engine order. Only populate queries used by this callback.
'choice' is the actor returned by Array_Random, never a client RNG seed. -/
structure View where
  owner : Nat
  allies : List Nat := []
  foes : List Nat := []
  roster : List Nat := []
  choice : Option Nat := none
  buffs : List Aura := []
  greaterPowerful : Bool := false
  deriving Repr, DecidableEq

inductive Event
  | attach | detach | battle | turn (actor team : Nat) | turnEnd
  | outgoing (hit : Hit) | incoming (hit : Hit) | received (hit : Hit)
  | element (source : Nat) | kill | breakStun (breaker victim : Nat)
  | propose (source kind : Nat) | proposePower (existing : Bool)
  | itemEffect | flee | apChange (reason previous : Nat)
  | turnHP (actor : Nat) (current maximum : Rat)
  | hp (previous current maximum : Rat) (initial : Bool) (currentRank : Nat)
  | inventory (quantity : Nat) (matchingSkills : List Nat)
  | resume (elapsedMs : Nat) (hit : Hit) (targets : List Nat)
  | nextTick | defended
  | points (gain eligible : Bool) (rank newValue delta : Nat)
  | rankUp (rank : Nat) | rankDown (rank : Nat)
  | multipliers (byRank : List (Nat × Rat))
  | stains (reason count : Nat) | card (code : Nat) | collected (stacks : Nat)
  | charge (reason kind oldValue newValue : Nat)
  | twilight (on : Bool) (charges : Nat) | phase (sun moon : Nat)
  | applied (victim reason added : Nat) (twilight : Bool)
  | killedWith (victim stacks : Nat)
  deriving Repr, DecidableEq

inductive Duration | permanent | turns (count : Nat) | classDefault
  deriving Repr, DecidableEq

inductive Request
  | gainAP (amount reason : Nat) | replaceAP (previous : Nat)
  | gradient (amount : Rat) | initiative (amount : Nat)
  | bonus (value : Rat) | factor (value : Rat) | forceCritical
  | damage (source target element : Nat) (power breakScale flat : Rat) (reason : Nat)
  | reflect (source target : Nat) (power : Rat) (element reason : Nat)
  | arm (delayMs : Nat) | scheduleTick | cancelTick
  | setHP (hp : Rat) | inspectTint | consumeTint | dispatchTint | useTint (skill target : Nat)
  | activate (target : Nat) (tag : Aura) (duration : Duration)
  | removeOwn (tag : Aura) | markOwn (tag : Aura) | removeFirst (tag : Aura)
  | prevent | resetStacks (counts : List Nat)
  | addRef | dropRef | fleeSuccess | addFire (kind reason : Nat)
  | foretell (target amount reason : Nat) (special : Bool)
  | overrideMap (card weight : Nat) | clearMap | overrideNext
  | allowGains (reasons : List Nat) | allowLoss (reasons : List Nat)
  | gainRankPoints (amount reason : Nat) | loseRankPoints (amount reason : Nat)
  | cap (points : Nat) | replacePoints (points : Nat) | setRank (rank reason : Nat)
  | clearBonuses | shareBonuses (target : Nat) (byRank : List (Nat × Rat))
  deriving Repr, DecidableEq

structure Memory where
  armed : Bool := false
  count : Nat := 0
  enemyPlayed : Bool := false
  damaged : Bool := false
  pending : List Hit := []
  power : Option Aura := none
  deriving Repr, DecidableEq, Inhabited

def initial (kind : Listener) : Memory := {armed := kind == .contamination}

abbrev Outcome := Option (Memory × List Request)

def idle (s : Memory) : Outcome := some (s, [])

/-- Disambiguate an empty or stale random result from a known skipped path. -/
def another (v : View) (excluded : Nat) : Option Nat := do
  let target ← v.choice
  guard (target != excluded && v.foes.contains target)
  return target

def echo (h : Hit) (target : Nat) (delayed : Bool) : Request :=
  .damage h.source target 7 1 (if delayed then 1 else 0) h.raw 6

def splitDamage (s : Memory) (v : View) (h : Hit) : Outcome := do
  guard (h.target == v.owner)
  if h.reason != 1 || v.allies.length ≤ 1 then return (s, [])
  guard (v.allies.contains h.target && v.allies.Nodup)
  let allies := v.allies.filter (· != h.target)
  let part := h.inputScale / (2 * (allies.length : Rat))
  return (s, .factor (1/2) :: allies.map fun t => .damage h.source t h.element part 1 0 6)

def healthRank (current maximum : Rat) : Option Nat := do
  guard (0 < maximum && 0 ≤ current && current ≤ maximum)
  let slot := (5 * current / maximum).floor.toNat
  -- Serialized rank enumerators 4,3,2,1,0,0 correspond to S,A,B,C,D,D.
  [5,4,3,2,1,1][slot]?

def onHP (k : Listener) (s : Memory) (v : View) (old hp total : Rat) (initialHP : Bool) (currentRank : Nat) : Outcome := do
  guard (0 < total && 0 ≤ hp && hp ≤ total)
  let act := fun tag => Request.activate v.owner tag .permanent
  match k with
  | .emergencyTint =>
    if !initialHP && hp < old && 0 < hp && hp * 2 < total then
      guard (!s.armed)
      return ({s with armed := true}, [.inspectTint])
    return (s, [])
  | .healthRank =>
    let rank ← healthRank hp total
    return (s, if rank == currentRank then [] else [.setRank rank 18])
  | .highShell =>
    if hp * 5 < 4 * total then
      return (s, if initialHP then [] else
        ([Aura.shell, .greaterShell].find? v.buffs.contains).toList.map Request.removeFirst)
    let greater := v.buffs.contains .greaterShell
    if !initialHP && (greater || v.buffs.contains .shell) then return (s, [])
    return (s, [act (if greater then .greaterShell else .shell)])
  | _ => return (s, [])

def turnStart (k : Listener) (s : Memory) (v : View) (actor team : Nat) : Outcome :=
  if k == .contamination || k == .statusAP then some ({s with armed := true}, [])
  else if k == .cleanTurns && !s.enemyPlayed then some ({s with enemyPlayed := team == 2}, [])
  else if actor != v.owner then idle s
  else match k with
  | .cleanTurns =>
    some ({s with damaged := false, count := if s.damaged then 0 else min 5 (s.count + 1)}, [])
  | .evenCard => some ({s with armed := !s.armed}, if s.armed then [] else [.overrideNext])
  | .feint =>
    let n := v.buffs.count .barbapapa
    some ({s with count := 0}, [Request.resetStacks (4 :: List.replicate (n-1) 0)] ++
      (if n == 0 then [.activate actor .barbapapa .permanent] else []))
  | _ => idle s

def dealt (k : Listener) (s : Memory) (v : View) (h : Hit) : Outcome := do
  if h.source != v.owner then return (s, [])
  match k with
  | .cleanTurns => return (s, if s.damaged then [] else [.bonus ((s.count : Rat) / 5)])
  | .feint =>
    if h.reason != 1 then return (s, [])
    let n := s.count + 1
    return ({s with count := n}, [.factor (if n % 5 == 0 then 7 else 1)])
  | .lightning =>
    if h.reason != 6 && h.critical then
      guard s.pending.isEmpty
      return ({s with pending := [h]}, [.scheduleTick])
    else return (s, [])
  | .twinShot =>
    if h.reason != 3 then return (s, [])
    let target ← another v h.target
    return (s, [.damage h.source target h.finalElement (3/20) (1/2) 0 6])
  | .shotFate => return (s, if h.reason == 3 then [.foretell h.target 1 8 false] else [])
  | .doubleHit =>
    if h.reason != 1 then return (s, [])
    guard s.pending.isEmpty
    return ({s with pending := [h]}, [.arm 250])
  | .weaponPower => return (s, if h.reason == 4 then [.bonus (3/10)] else [])
  | .weaponSpeed => return (s, if h.reason == 4 then [.initiative 300] else [])
  | .soulEater => return (s, if [6,2].contains h.reason then [] else [.factor (13/10)])
  | .inverted => return (s, List.replicate (v.buffs.count .inverted) (.bonus (1/2)))
  | _ => return (s, [])


def twilight (k : Listener) (s : Memory) (v : View) (on : Bool) (charges : Nat) : Outcome :=
  let act := fun target tag => Request.activate target tag .permanent
  let dispel := [Request.removeOwn .greaterSlow, .removeOwn .greaterRush]
  match k with
  | .chargeTempo => some (s, if on then dispel else [])
  | .twilightTempo => some (s, if on then
      (v.allies.map fun a => act a .greaterRush) ++ (v.foes.map fun a => act a .greaterSlow)
      else dispel)
  | .phaseAura => some (s, if on then [.removeOwn .shell, .removeOwn .powerful, act v.owner .rush]
      else [.removeOwn .rush])
  | .twilightFate => some (s, if on then v.foes.map (fun a => .foretell a charges 15 true) else [])
  | .twilightDamage =>
    let power := (charges : Rat) / 2
    some (s, if on then v.foes.map (fun a => .damage v.owner a 7 power power 0 6) else [])
  | _ => idle s

def propagate (s : Memory) (v : View) (victim n : Nat) : Outcome := do
  let other ← another v victim
  return (s, [.foretell other n 15 false])

def card (s : Memory) (targets : List Nat) (tag : Aura) (active : Bool) : Outcome :=
  if active then some ({s with armed := true}, targets.map fun t => .activate t tag (.turns 99))
  else some ({s with armed := false}, if s.armed then [.removeOwn tag] else [])

def resumeMark (s : Memory) (v : View) (elapsed : Nat) (h : Hit) : Outcome :=
  if elapsed < 100 || s.pending != [h] then none
  else if !s.armed && h.source == v.owner && h.reason == 1 then
    some ({s with armed := true, pending := []}, [.activate h.target .mark .classDefault])
  else idle {s with pending := []}

/-- One routed callback. 'none' holds for missing observations. A marker has
no modeled local mutation and must still be handled at its consumer. -/
def step (k : Listener) (s : Memory) (v : View) (e : Event) : Outcome :=
  match e with
  | .turn actor team => turnStart k s v actor team
  | .outgoing h => dealt k s v h
  | .hp old hp total init rank => onHP k s v old hp total init rank
  | .twilight on n => twilight k s v on n
  | _ => match k, e with
    | .contamination, .propose source kind | .statusAP, .propose source kind =>
      if s.armed && source == v.owner && (kind == 2 || (k == .statusAP && kind == 1)) then
        some ({s with armed := false}, [.gainAP (if k == .statusAP then 3 else 2) 9])
      else idle s
    | .gradientTint, .itemEffect => some (s, [.gradient (1/20)])
    | .bramble, .incoming h =>
      if h.target != v.owner then none
      else some (s, if h.reason == 1 && h.source != h.target then [.reflect h.target h.source (1/10) 1 6] else [])
    | .earthBurst, .breakStun breaker t =>
      some (s, if breaker == v.owner then [.damage breaker t 5 5 1 0 6] else [])
    | .critical, .kill => some ({s with armed := true}, [])
    | .critical, .element source =>
      if source == v.owner && s.armed then some ({s with armed := false}, [.forceCritical]) else idle s
    | .cleanTurns, .received h =>
      if h.reason == 1 && h.target == v.owner && h.raw > 0 then
        some ({s with damaged := true, count := 0}, [])
      else idle s
    | .share, .incoming h => splitDamage s v h
    | .fireStain, .stains reason n => some (s, if reason == 1 && n > 0 then [.addFire 2 2] else [])
    | .doubleRank, .points gain eligible _ n delta =>
      some (s, if gain && eligible then [.replacePoints (n+delta)] else [])
    | .doubleHit, .resume elapsed h targets =>
      if elapsed < 250 || s.pending != [h] || h.source != v.owner then none
      else some ({s with pending := []}, targets.map fun t => echo h t true)
    | .lightning, .nextTick =>
      match s.pending with
      | [h] => some ({s with pending := []}, [.damage h.source h.target 4 (1/2) (1/10) 0 6])
      | _ => none
    | .queuedHit, .received h =>
      if h.source == v.owner && h.reason == 1 then
        some ({s with pending := s.pending ++ [h]}, [.scheduleTick])
      else idle s
    | .queuedHit, .nextTick =>
      some ({s with pending := []}, s.pending.map fun h => echo h h.target false)
    | .queuedHit, .detach =>
      some ({s with pending := []}, if s.pending.isEmpty then [] else [.cancelTick])
    | .delayedMark, .received h =>
      if !s.pending.isEmpty then none else some ({s with pending := [h]}, [.arm 100])
    | .delayedMark, .resume elapsed h _ => resumeMark s v elapsed h
    | .delayedMark, .turnEnd => some ({s with armed := false}, [])
    | .chargeTempo, .charge reason kind old n =>
      if reason != 1 || n ≤ old then idle s
      else if kind == 2 then some (s,
        (v.allies.map fun a => .activate a .greaterRush .permanent) ++ [.removeOwn .greaterSlow])
      else if kind == 1 then some (s,
        (v.foes.map fun a => .activate a .greaterSlow .permanent) ++ [.removeOwn .greaterRush])
      else idle s
    | .phaseAura, .phase sun moon =>
      some (s, if sun > 0 && moon == 0 then [.activate v.owner .powerful .permanent]
        else if moon > 0 && sun == 0 then [.activate v.owner .shell .permanent] else [])
    | .deathCard, .card n => card s v.roster .defenseless (n == 1)
    | .empressCard, .card n => card s [v.owner] .powerful (n == 6)
    | .foolMap, .collected n => some (s, if n ≥ 9 then [.overrideMap 4 1] else [.clearMap])
    | .spread, .applied victim reason n active =>
      if active && reason == 1 && n > 0 && v.foes.length > 1 then propagate s v victim n else idle s
    | .spreadKill, .killedWith victim n =>
      if n > 0 && !v.foes.isEmpty then propagate s v victim n else idle s
    | .inverted, .battle => some (s, [.activate v.owner .inverted (.turns 3)])
    | .unlock, .attach => if s.armed then none else some ({s with armed := true}, [.addRef])
    | .unlock, .detach => if s.armed then some ({s with armed := false}, [.dropRef]) else none
    | .reverseRank, .attach | .healthRank, .attach => some (s, [.allowGains [18], .allowLoss [18]])
    | .reverseRank, .incoming h => some (s, if h.target == v.owner then [.gainRankPoints 1 18] else [])
    | .reverseRank, .defended => some (s, [.loseRankPoints 3 18])
    | .cappedRank, .attach => some (s, [.cap 16])
    | .cappedRank, .points gain _ rank n _ =>
      some (s, if gain && rank != 4 then [.replacePoints (n+1)] else [])
    | .rankShare, .multipliers values =>
      let shared := values.map fun (rank, factor) => (rank, 1 + (factor-1)/2)
      some (s, .clearBonuses :: ((v.allies.filter (· != v.owner)).map fun t => .shareBonuses t shared))
    | .healLoss, .attach => some (s, [.allowLoss [17]])
    | .rankPower, .rankUp rank | .rankPower, .rankDown rank =>
      if rank == 3 then
        let tag := if v.greaterPowerful then Aura.greaterPowerful else .powerful
        some ({s with power := some tag}, [.activate v.owner tag .permanent])
      else some ({s with power := none}, s.power.toList.map Request.markOwn)
    | .rankPower, .proposePower existing =>
      some (s, if s.power.isSome && existing then [.prevent] else [])
    | .rankRush, .rankUp rank =>
      if rank == 5 then some ({s with armed := true}, [.activate v.owner .rush (.turns 99)]) else idle s
    | .rankRush, .rankDown rank =>
      if rank != 5 && s.armed then some ({s with armed := false}, [.markOwn .rush]) else idle s
    | .retreat, .flee => some (s, [.fleeSuccess])
    | .emergencyTint, .inventory qty skills =>
      if !s.armed then none else
      some ({s with armed := false}, if qty == 0 then [] else
        [.consumeTint, .dispatchTint] ++ skills.map (fun a => .useTint a v.owner))
    | .soulEater, .turnHP actor hp total =>
      if total ≤ 0 || hp < 0 || hp > total then none else
      some (s, if actor == v.owner && hp > 1 then [.setHP (max 1 (hp - total / 5))] else [])
    | .weaponPower, .apChange reason prev | .weaponSpeed, .apChange reason prev =>
      some (s, if reason == 7 then [.replaceAP prev] else [])
    | _, _ => idle s


/-- Index into a host-confirmed list of passive instances. Repeated equipment
on distinct actors never shares timers, turn counters or reference handles. -/
structure Slot where
  actor : Nat
  kind : Listener
  memory : Memory
  deriving Repr, DecidableEq

def mount (c : Catalog) (actor passive : Nat) : Option Slot := do
  let p ← c.passives[passive]?
  guard (!p.conflict && p.rule.isNone)
  let k ← p.listener
  guard (!k.marker)
  return ⟨actor, k, initial k⟩

structure Invocation where
  slot : Nat
  view : View
  event : Event
  deriving Repr, DecidableEq

abbrev Slots := List Slot
abbrev Trace := List (Nat × List Request)

def dispatch (slots : Slots) (i : Invocation) : Option (Slots × List Request) := do
  let slot ← slots[i.slot]?
  guard (slot.actor == i.view.owner && !slot.kind.marker)
  let (memory, calls) ← step slot.kind slot.memory i.view i.event
  return (slots.set i.slot {slot with memory}, calls)

/-- Preserve even empty callbacks and order within a callback. The host
supplies actual nested invocations, never an inferred global delegate order. -/
def replay : Slots → List Invocation → Option (Slots × Trace)
  | slots, [] => some (slots, [])
  | slots, i :: rest => do
    let (next, calls) ← dispatch slots i
    let (last, trace) ← replay next rest
    return (last, (i.slot, calls) :: trace)

def accepts (slots : Slots) (inputs : List Invocation) (claims : Trace) : Bool :=
  (replay slots inputs).any fun result => result.2 == claims

theorem accepted_unique {slots : Slots} {inputs : List Invocation} {a b : Trace}
    (left : accepts slots inputs a = true) (right : accepts slots inputs b = true) : a = b := by
  unfold accepts at *
  cases h : replay slots inputs with
  | none => simp_all
  | some pair =>
    simp_all

theorem missing_stops_suffix (slots : Slots) (i : Invocation) (rest : List Invocation)
    (h : dispatch slots i = none) : replay slots (i :: rest) = none := by
  simp [replay, h]

theorem append_order (xs ys : List Invocation) (a b c : Slots) (p q : Trace)
    (front : replay a xs = some (b, p)) (back : replay b ys = some (c, q)) :
    replay a (xs ++ ys) = some (c, p ++ q) := by
  induction xs generalizing a p with
  | nil =>
    simp [replay] at front
    obtain ⟨rfl, rfl⟩ := front
    exact back
  | cons x xs ih =>
    cases d : dispatch a x with
    | none => simp [replay, d] at front
    | some pair =>
      obtain ⟨next, calls⟩ := pair
      cases r : replay next xs with
      | none => simp [replay, d, r] at front
      | some tail =>
        obtain ⟨last, trace⟩ := tail
        simp [replay, d, r] at front
        obtain ⟨rfl, rfl⟩ := front
        simp [replay, d, ih next trace r]

theorem secondary_cannot_proc_lightning (s : Memory) (v : View) (h : Hit)
    (source : h.source = v.owner) (secondary : h.reason = 6) :
    dealt .lightning s v h = idle s := by
  simp [dealt, source, secondary, idle]

theorem early_mark_holds (s : Memory) (v : View) (h : Hit) (targets : List Nat) (ms : Nat)
    (early : ms < 100) : step .delayedMark s v (.resume ms h targets) = none := by
  change resumeMark s v ms h = none
  simp [resumeMark, early]

theorem queue_order (s : Memory) (v : View) :
    step .queuedHit s v .nextTick =
      some ({s with pending := []}, s.pending.map fun h => echo h h.target false) := by
  rfl

theorem share_modifier_first (s : Memory) (v : View) (h : Hit)
    (owner : h.target = v.owner) (skill : h.reason = 1) (party : 1 < v.allies.length)
    (eligible : v.allies.contains h.target = true) (unique : v.allies.Nodup) :
    ∃ rest, splitDamage s v h = some (s, .factor (1/2) :: rest) := by
  simp [owner] at eligible
  simp [splitDamage, guard, owner, skill, Nat.not_le.mpr party, unique, eligible]

theorem shared_hit_does_not_split_again (s : Memory) (v : View) (h : Hit)
    (owner : h.target = v.owner) (child : h.reason = 6) :
    splitDamage s v h = idle s := by
  simp [splitDamage, guard, owner, child, idle]

theorem confirmed_delay_required (s : Memory) (v : View) (ms : Nat) (h : Hit)
    (stale : s.pending ≠ [h]) : resumeMark s v ms h = none := by
  simp [resumeMark, stale]

end Coop.Combat.Listeners
