import Coop.Relay

/-! A proposed host decision log. The existing game bridge only observes
parts of this state. No claim is made that Unreal executes this reducer. -/
namespace Coop.Authority

open Side

structure Stats where
  hp : Nat
  ap : Nat
  initiative : Int
  deriving DecidableEq, Repr

inductive Phase
  | explore
  | choose (actor : Nat)
  | incoming (target skill effect : Nat) (parried : Bool)
  | between
  | victory
  | defeat
  deriving DecidableEq, Repr

structure Ability where
  cost : Nat
  damage : Nat

structure Game where
  layout : Layout
  leader : Nat
  party : Nat → Stats
  /-- Server-side lookup by actor and skill. Unavailable skills return none. -/
  lookup : Nat → Nat → Option Ability
  enemyHP : Nat
  phase : Phase

/-- Target choice and effect resolution originate with the host. Parry
represents an input already adjudicated inside its timing window. -/
inductive Intent
  | lead (player : Nat)
  | useSkill (player skill : Nat)
  | parry (player skill effect : Nat)
  | beginTurn (player : Nat)
  | windup (target skill effect : Nat)
  | hit (damage : Nat)
  deriving DecidableEq, Repr

def authorized (layout : Layout) (sender : Side) : Intent → Bool
  | .lead p | .useSkill p .. | .parry p .. => owns layout sender p
  | .beginTurn .. | .windup .. | .hit .. => decide (sender = host)

def living (s : Game) (p : Nat) : Prop :=
  p < s.layout.hosts + s.layout.guests ∧ 0 < (s.party p).hp

instance (s p) : Decidable (living s p) := by unfold living; infer_instance

def replace (s : Game) (p : Nat) (value : Stats) : Game :=
  {s with party := fun i => if i = p then value else s.party i}

def damage (s : Game) (p amount : Nat) : Game :=
  replace s p {s.party p with hp := (s.party p).hp - amount}

def transition (s : Game) (cmd : Intent) : Option Game :=
  match s.phase, cmd with
  | .explore, .lead p =>
    if living s p then some {s with leader := p} else none
  | .explore, .beginTurn p | .between, .beginTurn p =>
    if living s p then some {s with phase := .choose p} else none
  | .choose a, .useSkill p skill =>
    match s.lookup p skill with
    | none => none
    | some ability =>
      if a = p ∧ living s p ∧ ability.cost ≤ (s.party p).ap then
        let t := replace s p {s.party p with ap := (s.party p).ap - ability.cost}
        let hp := s.enemyHP - ability.damage
        some {t with enemyHP := hp, phase := if hp = 0 then .victory else .between}
      else none
  | .between, .windup p skill effect =>
    if living s p then some {s with phase := .incoming p skill effect false} else none
  | .incoming a k e false, .parry p skill effect =>
    if a = p ∧ k = skill ∧ e = effect then
      some {s with phase := .incoming p skill effect true}
    else none
  | .incoming p _ _ defended, .hit amount =>
    let t := if defended then s else damage s p amount
    let alive := (List.range (s.layout.hosts + s.layout.guests)).any fun i => decide (living t i)
    some {t with phase := if alive then .between else .defeat}
  | _, _ => none

theorem damage_local (s p amount) :
    ((damage s p amount).party p).hp = (s.party p).hp - amount ∧
    ∀ q, q ≠ p → (damage s p amount).party q = s.party q := by
  simp [damage, replace]
  grind

theorem parry_protects (s t : Game) (p k e amount : Nat)
    (phase : s.phase = .incoming p k e true) (h : transition s (.hit amount) = some t) :
    t.party = s.party := by
  simp [transition, phase] at h
  subst t
  rfl

theorem skill_cost (s t : Game) (a p skill : Nat)
    (phase : s.phase = .choose a) (h : transition s (.useSkill p skill) = some t) :
    ∃ ability, s.lookup p skill = some ability ∧ a = p ∧ living s p ∧
      (t.party p).ap + ability.cost = (s.party p).ap ∧
      t.enemyHP = s.enemyHP - ability.damage := by
  simp only [transition, phase] at h
  cases known : s.lookup p skill with
  | none => simp [known] at h
  | some ability =>
    refine ⟨ability, rfl, ?_⟩
    simp only [known] at h
    split at h
    · rename_i pre
      simp only [Option.some.injEq] at h
      subst t
      simp [replace, pre.1, pre.2.1, Nat.sub_add_cancel pre.2.2]
    · contradiction

/-- Only the visible battle key reaches State.Matches. This example holds the
reported action fixed while the two independent simulations select targets. -/
def sample : Game :=
  ⟨.pair, 0, fun _ => ⟨10,2,0⟩, fun _ _ => none, 100, .between⟩

def afterEnemy (target : Nat) : Game :=
  let result := (transition sample (.windup target 7 1)).bind (transition · (.hit 10))
  result.getD sample

def observed (s : Game) : Relay.Frame :=
  let party := [0,1].map fun p => Relay.Row.mk p (decide ((s.party p).hp = 0)) false
  ⟨1, 1, .fight ⟨3, party ++ [⟨2,false,true⟩], .act 2 (some 7) 1⟩⟩

theorem independent_targets_diverge :
    ((afterEnemy 0).party 0).hp = 0 ∧ ((afterEnemy 1).party 0).hp = 10 ∧
    Relay.compatible (observed (afterEnemy 0)) (observed (afterEnemy 1)) = false := by
  decide

/-- Even a deterministic predictor that sees the full pre-hit battle key
cannot give the correct post-hit HP for both locally chosen targets. -/
theorem hidden_choice (predict : Relay.Frame → Nat) :
    ∃ target, target < 2 ∧ predict (observed sample) ≠ ((afterEnemy target).party 0).hp := by
  obtain ⟨first, second, _⟩ := independent_targets_diverge
  by_cases h : predict (observed sample) = 0
  · exact ⟨1, by decide, by rw [h,second]; decide⟩
  · exact ⟨0, by decide, by rwa [first]⟩

structure Snapshot where
  epoch : Nat
  seq : Nat
  game : Game

structure Request where
  epoch : Nat
  base : Nat
  sender : Side
  intent : Intent

/-- The host commits. Player requests carry skill IDs, not cost or damage. -/
def commit (s : Snapshot) (r : Request) : Option Snapshot :=
  if r.epoch = s.epoch ∧ r.base = s.seq ∧ authorized s.game.layout r.sender r.intent then
    (transition s.game r.intent).map fun g => ⟨s.epoch, s.seq + 1, g⟩
  else none

theorem committed (s r t) (h : commit s r = some t) :
    r.epoch = s.epoch ∧ r.base = s.seq ∧ authorized s.game.layout r.sender r.intent = true ∧
    t.epoch = s.epoch ∧ t.seq = s.seq + 1 ∧ transition s.game r.intent = some t.game := by
  unfold commit at h
  split at h
  · rename_i checks
    cases action : transition s.game r.intent <;> simp [action] at h
    subst t
    exact ⟨checks.1, checks.2.1, checks.2.2, rfl, rfl, rfl⟩
  · contradiction

theorem duplicate_request (s r t) (h : commit s r = some t) : commit t r = none := by
  obtain ⟨_,hb,_,_,ht,_⟩ := committed s r t h
  have diff : r.base ≠ t.seq := by omega
  simp [commit, diff]

theorem guest_cannot_resolve_hit (s : Snapshot) (epoch base amount : Nat) :
    commit s ⟨epoch,base,guest,.hit amount⟩ = none := by
  simp [commit, authorized]

theorem assigned_player_only (s t : Snapshot) (epoch base p skill : Nat) (side : Side)
    (h : commit s ⟨epoch,base,side,.useSkill p skill⟩ = some t) : owns s.game.layout side p = true :=
  (committed _ _ _ h).2.2.1

/-- Only install a full host result in the currently loaded epoch. The
transport is assumed to authenticate sender and keep an epoch's host unique. -/
def install (sender : Side) (s msg : Snapshot) : Snapshot :=
  if sender = host ∧ msg.epoch = s.epoch ∧ msg.seq > s.seq then msg else s

theorem no_guest_write (s m) : install guest s m = s := by simp [install]

theorem old_load (s m) (ne : m.epoch ≠ s.epoch) : install host s m = s := by
  simp [install, ne]

theorem no_rollback (s m) : s.seq ≤ (install host s m).seq := by
  unfold install
  split <;> omega

theorem duplicate_result (s m) :
    install host (install host s m) m = install host s m := by
  unfold install
  split <;> simp_all

def deliver (s : Snapshot) (msgs : List Snapshot) := msgs.foldl (install host) s

theorem before_latest (s last : Snapshot) (msgs : List Snapshot)
    (same : s.epoch = last.epoch) (lt : s.seq < last.seq)
    (older : ∀ m ∈ msgs, m.seq < last.seq) :
    (deliver s msgs).epoch = last.epoch ∧ (deliver s msgs).seq < last.seq := by
  induction msgs generalizing s with
  | nil => exact ⟨same, lt⟩
  | cons m ms ih =>
    have h := older m (by simp)
    apply ih (install host s m)
    · unfold install; split <;> grind
    · unfold install; split <;> assumption
    · exact fun x hx => older x (List.mem_cons_of_mem m hx)

theorem after_latest (last : Snapshot) (msgs : List Snapshot)
    (bound : ∀ m ∈ msgs, m.seq ≤ last.seq) : deliver last msgs = last := by
  induction msgs with
  | nil => rfl
  | cons m ms ih =>
    have le := bound m (by simp)
    change deliver (install host last m) ms = last
    have skip : install host last m = last := by simp [install, Nat.not_lt.mpr le]
    rw [skip]
    exact ih fun x hx => bound x (List.mem_cons_of_mem m hx)

/-- No FIFO assumption. Drop or reorder older results, and repeat any result
after the first copy of the newest. The newest full snapshot must arrive. -/
theorem converges (s last : Snapshot) (prior later : List Snapshot)
    (same : s.epoch = last.epoch) (lt : s.seq < last.seq)
    (older : ∀ m ∈ prior, m.seq < last.seq) (bound : ∀ m ∈ later, m.seq ≤ last.seq) :
    deliver s (prior ++ last :: later) = last := by
  obtain ⟨e,n⟩ := before_latest s last prior same lt older
  unfold deliver
  rw [List.foldl_append, List.foldl_cons]
  change deliver (install host (deliver s prior) last) later = last
  have take : install host (deliver s prior) last = last := by simp [install, e, n]
  rw [take]
  exact after_latest last later bound

end Coop.Authority
