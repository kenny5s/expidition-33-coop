import Coop.Combat.PassiveOrder
import Coop.Combat.Listeners

/-! The UE4SS observer reports completed Blueprint calls. These are projections
of the pinned scripts. Never infer nesting from consecutive global events. -/
namespace Coop.Combat.Live

def core := ["dealt","received","active","init","final","absorb","notify","clamp",
  "public","deathcheck","finish","modifier"]

def notes := ["ReduceHP","RecoverHP","ActivateBuff","GainAP","AddShieldPoints","Resurrect","ResurrectInternal",
  "OnDeathPublic","OnResurrectedPublic","OnHealedPublic","OnParrySuccess","OnDodgeSuccess"]

def boundaries := ["battle.start","battle.new","battle.trigger","battle.ready","battle.ending",
  "battle.stop","turn.manager","turn.skip","turn.start","turn.end","sequence.start","sequence.end","sequence.effect"]

/-- Conservative coverage check. The manager returns after the acting
character's OnTurnStart. A battle can end without a final OnTurnEnded.
Other patterns remain available for per-damage checks. -/
inductive TurnCoverage where
  | idle | opening (actor : Nat) | active (actor : Nat) | ended | incomplete
  deriving DecidableEq, Repr

def TurnCoverage.step (s : TurnCoverage) (tag : String) (subject : Nat) : TurnCoverage :=
  match tag, s with
  | "turn.start", .idle => .opening subject
  | "turn.manager", .opening actor => .active actor
  | "turn.end", .active actor => if actor == subject then .idle else .incomplete
  | "turn.start", _ | "turn.manager", _ | "turn.end", _ => .incomplete
  | "battle.stop", .idle | "battle.stop", .active _ => .ended
  | "battle.stop", _ => .incomplete
  | _, _ => s

theorem matching_turn_end (actor subject : Nat) :
    (TurnCoverage.active actor).step "turn.end" subject = .idle ↔ actor = subject := by
  simp [TurnCoverage.step]

theorem consecutive_turns_same_actor (actor manager : Nat) :
    (((TurnCoverage.active actor).step "turn.end" actor).step "turn.start" actor).step
      "turn.manager" manager = .active actor := by
  simp [TurnCoverage.step]

def extraProbe (tag : String) : Bool :=
  match tag.splitOn "." with
  | ["probe", owner, name] =>
      ["stats","actor","manager","damage","buffs"].contains owner &&
      name.length ≤ 96 && name.toList.head?.any Char.isAlpha &&
      name.toList.all (fun c => c.isAlphanum || c == '_')
  | _ => false

def rawLabels := [(10828,"dealt"),(10895,"received"),(10954,"active"),(10990,"init"),(11026,"final")]
def tailLabels := [(16167,"absorb"),(17502,"notify"),(16240,"clamp"),(17447,"public"),(17362,"deathcheck")]

/-- UE4SS reports returns. Inside the call at 10990, BP_BattleDamages
unconditionally invokes ApplyActiveModifiers on self at offset 5, before
reading its base input. ListenerEvidence checks this nested entry. -/
def raw := PassiveOrder.rawSites.flatMap fun (pc,_) =>
  (if pc == 10990 then ["active"] else []) ++ (rawLabels.lookup pc).toList
def tail (shield : Bool) :=
  (DamageOrder.Route.expected ⟨true,shield,true,false⟩).filterMap (fun pc => tailLabels.lookup pc)

theorem all_tail_paths (r : DamageOrder.Route) :
    r.expected.filterMap (fun pc => tailLabels.lookup pc) = tail (r.testShields && r.absorbed) := by
  obtain ⟨a,b,c,d⟩ := r
  cases a <;> cases b <;> cases c <;> cases d <;> rfl

structure Row where
  seq : Nat
  tick : Nat
  tag : String
  key : Nat
  source : Nat
  target : Nat
  reason : Nat
  crit : Bool
  slot : Nat
  deriving Repr

def outgoing (tag : String) := tag.startsWith "D.BP_" || tag == "D.Foretell_FreeAimShotsConsumeForDMG+"
def incoming (tag : String) := tag.startsWith "R.BP_"
def passive (tag : String) := outgoing tag || incoming tag

/-- Use only predicates whose inputs are observable. The amount, eligible
recipients and attribution of modifiers to individual scripts remain unknown. -/
def requiresModifier (row : Row) : Bool := Id.run do
  let some kind := (match row.tag with
    | "D.BP_LU_Feint" => some Listener.feint
    | "D.BP_LU_SoulEater" => some .soulEater
    | "D.BP_LU_Weapon_Attack_DamageUpButNoAPGain" => some .weaponPower
    | _ => none) | return false
  let hit : Listeners.Hit := {
    source := row.source, target := row.target,
    reason := row.reason, critical := row.crit}
  let result := Listeners.step kind (Listeners.initial kind) {owner := row.source} (.outgoing hit)
  return result.any fun (_,requests) => requests.any fun r => match r with
    | .factor .. | .bonus .. => true
    | _ => false

structure Segment where
  source : Nat
  target : Nat
  first : Nat
  phases : List String := []
  rawSeen : Bool := false
  committed : Bool := false
  modifiers : Nat := 0
  cancelReason : Option Nat := none
  deriving Repr

/-- ApplyActiveModifiers also runs before and after the raw block. Only
the direct and nested returns between received and init are modeled. -/
def advance (s : Segment) (r : Row) : Except String Segment := do
  let tag := r.tag
  if s.source != r.source || s.target != r.target then throw "damage object changed actors"
  if tag == "cancel" then
    if s.cancelReason.isSome then throw "duplicate cancellation"
    return {s with cancelReason := some r.reason}
  if tag == "modifier" then return {s with modifiers := s.modifiers + 1}
  if outgoing tag then
    if s.phases != [] then throw "outgoing passive returned after the dealt phase"
    if requiresModifier r && s.modifiers == 0 then throw "missing preceding AddDamageModifier"
    return {s with rawSeen := true, modifiers := if requiresModifier r then s.modifiers-1 else s.modifiers}
  if incoming tag then
    if s.phases != ["dealt"] then throw "incoming passive outside the received phase"
    return {s with rawSeen := true}
  if tag == "active" && (s.phases.isEmpty || s.phases.contains "final") then return s
  if tag == "finish" then return s
  let nested := tag == "active" && s.phases == ["dealt","received","active"]
  if !nested && s.phases.contains tag then throw s!"duplicate phase {tag}"
  if s.phases.length ≥ 11 then throw "unexpected extra phase"
  return {s with
    phases := s.phases ++ [tag], rawSeen := s.rawSeen || raw.contains tag,
    committed := s.committed || (tail true).contains tag}

def expected (s : Segment) :=
  (if s.rawSeen then raw else []) ++ (if s.committed then tail (s.phases.contains "absorb") else [])

def agrees (s : Segment) : Bool :=
  (s.rawSeen || s.committed) && s.phases == expected s

theorem accepted_order (s : Segment) (ok : agrees s = true) :
    s.phases = (if s.rawSeen then raw else []) ++
      (if s.committed then tail (s.phases.contains "absorb") else []) := by
  exact eq_of_beq (Bool.and_eq_true_iff.mp ok).2

theorem reversed_raw_rejected :
    agrees ⟨1,2,1,["received","dealt","active","active","init","final"],true,false,0,none⟩ = false := by
  decide

theorem exactly_two_modifier_returns (n : Nat) :
    agrees ⟨1,2,1,["dealt","received"] ++ List.replicate n "active" ++
      ["init","final"],true,false,0,none⟩ = true ↔ n = 2 := by
  constructor
  · intro h
    have lengths := congrArg List.length (accepted_order _ h)
    change (["dealt","received"] ++ List.replicate n "active" ++ ["init","final"]).length = 6 at lengths
    simp at lengths
    omega
  · rintro rfl
    decide

/-- A narrow, per-actor observation. Keep the request return, the public
death return and complete Cancel(0) exits separate from the later internal
return. These callbacks do not identify which passive initiated revival. -/
structure RevivalWindow where
  request : Nat
  death : Nat := 0
  firstExit : Nat := 0
  lastExit : Nat := 0
  exits : Nat := 0
  deriving Repr, Inhabited

def RevivalWindow.matches (w : RevivalWindow) (completion : Nat) : Bool :=
  decide (0 < w.request ∧ w.request < w.death ∧ w.death < w.firstExit ∧
    w.firstExit ≤ w.lastExit ∧ w.lastExit < completion ∧ 0 < w.exits)

theorem queued_sample_order (w : RevivalWindow) (completion : Nat)
    (ok : w.matches completion = true) :
    w.request < w.death ∧ w.death < w.firstExit ∧ w.lastExit < completion ∧
    w.request < completion ∧ 0 < w.exits := by
  unfold RevivalWindow.matches at ok
  have := of_decide_eq_true ok
  omega

structure Audit where
  pending : Std.HashMap Nat Segment := {}
  closed : Std.HashSet Nat := {}
  count : Nat := 0
  tick : Nat := 0
  hits : Nat := 0
  rawHits : Nat := 0
  committed : Nat := 0
  shield : Nat := 0
  skipped : Nat := 0
  reviveRequests : Nat := 0
  internalReturns : Nat := 0
  windows : Std.HashMap Nat RevivalWindow := {}
  queued : Array (Nat × RevivalWindow × Nat) := #[]
  earlyReasons : Std.HashMap Nat Nat := {}
  callbacks : Nat := 0
  modifiers : Nat := 0
  deriving Inhabited

def observeLife (a : Audit) (r : Row) : Audit := Id.run do
  let k := r.target
  if r.tag == "Resurrect" then
    -- Overlapping requests have no correlation ID. Suppress this sample.
    let start := if a.windows.contains k then 0 else r.seq
    return {a with
      reviveRequests := a.reviveRequests+1,
      windows := a.windows.insert k {request := start}}
  let a := if r.tag == "ResurrectInternal" then {a with internalReturns := a.internalReturns+1} else a
  let some w := a.windows[k]? | return a
  if r.tag == "OnDeathPublic" then
    if w.death != 0 then return {a with windows := a.windows.erase k}
    return {a with windows := a.windows.insert k {w with death := r.seq}}
  if r.tag == "ResurrectInternal" then
    let samples := if w.matches r.seq then a.queued.push (k,w,r.seq) else a.queued
    return {a with windows := a.windows.erase k, queued := samples}
  return a

def observeExit (a : Audit) (s : Segment) (r : Row) : Audit := Id.run do
  let some code := s.cancelReason | return a
  let counts := a.earlyReasons.insert code (a.earlyReasons.getD code 0 + 1)
  let next := {a with earlyReasons := counts}
  let some w := a.windows[r.target]? | return next
  if code != 0 || w.death == 0 || s.first ≤ w.death then return next
  let w := {w with
    exits := w.exits+1, firstExit := if w.exits == 0 then r.seq else w.firstExit, lastExit := r.seq}
  return {next with windows := a.windows.insert r.target w}

def observe (a : Audit) (r : Row) : Except String Audit := do
  if r.seq != a.count+1 || r.tick < a.tick then throw "gap, duplicate or decreasing tick"
  let next := {a with count := r.seq, tick := r.tick}
  if boundaries.contains r.tag || extraProbe r.tag then
    if r.key != 0 || r.source != 0 || r.target == 0 || r.slot != 0 || r.reason != 0 || r.crit then
      throw "invalid boundary or probe identity"
    return next
  if notes.contains r.tag then
    if r.key != 0 || r.target == 0 || r.slot != 0 then throw "invalid actor observation"
    return observeLife next r
  if r.key == 0 || (passive r.tag != (r.slot > 0)) then throw "bad damage or passive identity"
  if a.closed.contains r.key then throw "damage ID reused after return"
  let s := a.pending.getD r.key {source := r.source, target := r.target, first := r.seq}
  let s ← advance s r
  if r.tag != "finish" then
    if a.pending.size > 512 then throw "too many unfinished hits"
    return {next with
      pending := a.pending.insert r.key s,
      callbacks := a.callbacks + (if passive r.tag then 1 else 0),
      modifiers := a.modifiers + (if requiresModifier r then 1 else 0)}
  let done := {next with pending := a.pending.erase r.key, closed := a.closed.insert r.key}
  -- Even a matching cancellation code does not reveal the guard value.
  -- Keep these exits out of the positive damage-path count.
  if !s.rawSeen && !s.committed then
    return observeExit {done with skipped := a.skipped+1} s r
  if !agrees s then
    throw s!"from #{s.first} expected {expected s}, observed {s.phases}"
  return {done with
    hits := a.hits+1, rawHits := a.rawHits + (if s.rawSeen then 1 else 0),
    committed := a.committed + (if s.committed then 1 else 0),
    shield := a.shield + (if s.phases.contains "absorb" then 1 else 0)}

end Coop.Combat.Live
