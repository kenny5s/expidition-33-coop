import Coop.Combat.PassiveOrder
import Coop.Combat.Listeners

/-! The UE4SS observer reports completed Blueprint calls. These are projections
of the pinned scripts. Never infer nesting from consecutive global events. -/
namespace Coop.Combat.Live

def core := ["dealt","received","active","init","final","absorb","notify","clamp",
  "public","deathcheck","finish","modifier"]

def notes := ["ReduceHP","RecoverHP","ActivateBuff","GainAP","AddShieldPoints","Resurrect","ResurrectInternal",
  "OnDeathPublic","OnResurrectedPublic","OnHealedPublic","OnParrySuccess","OnDodgeSuccess"]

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
  cancelZeroExits : Nat := 0
  reviveRequests : Nat := 0
  internalReturns : Nat := 0
  callbacks : Nat := 0
  modifiers : Nat := 0
  deriving Inhabited

def observe (a : Audit) (r : Row) : Except String Audit := do
  if r.seq != a.count+1 || r.tick < a.tick then throw "gap, duplicate or decreasing tick"
  let next := {a with count := r.seq, tick := r.tick}
  if notes.contains r.tag then
    if r.key != 0 || r.target == 0 || r.slot != 0 then throw "invalid actor observation"
    return {next with
      reviveRequests := a.reviveRequests + (if r.tag == "Resurrect" then 1 else 0),
      internalReturns := a.internalReturns + (if r.tag == "ResurrectInternal" then 1 else 0)}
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
    return {done with
      skipped := a.skipped+1,
      cancelZeroExits := a.cancelZeroExits + (if s.cancelReason == some 0 then 1 else 0)}
  if !agrees s then
    throw s!"from #{s.first} expected {expected s}, observed {s.phases}"
  return {done with
    hits := a.hits+1, rawHits := a.rawHits + (if s.rawSeen then 1 else 0),
    committed := a.committed + (if s.committed then 1 else 0),
    shield := a.shield + (if s.phases.contains "absorb" then 1 else 0)}

end Coop.Combat.Live
