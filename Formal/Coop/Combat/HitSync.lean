import Coop.Combat.TraceHit

/-! One enemy damage object, from a committed defense window to the next
branch. Only the connected, projected, shared-critical path is admitted.
The host provides native inputs. A failed check exposes no intermediate state. -/
namespace Coop.Combat.HitSync
open Prompts

/-- Frozen for one attack. Actor names are stable bridge identities indexed
by Arena slot, never process-local addresses or trace numbers. -/
structure Config where
  room : Room.State
  book : Book
  actors : Array String
  seed : Nat
  mapLoad : String
  turn : Nat
  action : String

structure State where
  attack : Attack
  log : Log := {}
  draws : List String := []

structure Draw where
  occurrence : Nat
  word : Nat
  /-- Exact nonnegative threshold as a fraction of a percent. -/
  threshold : Nat
  scale : Nat
  critical : Bool
  deriving DecidableEq, Repr

def Draw.valid (d : Draw) (seed : Nat) (history : List String) (key : String) : Prop :=
  seed < Rolls.modulus ∧ history.length < 4096 ∧ d.occurrence = history.count key ∧
  d.word = Rolls.sample seed history key ∧ 0 < d.scale ∧ d.threshold ≤ 100*d.scale ∧
  d.critical = Rolls.critical d.word d.threshold d.scale

instance (d s h k) : Decidable (Draw.valid d s h k) := by unfold Draw.valid; infer_instance

/-- Check all fighters, including allies affected by a death listener. -/
structure Vitals where
  hp : Nat
  shields : Nat
  ap : Nat
  life : Life
  deriving DecidableEq, Repr

def snapshot (a : Arena) : List Vitals :=
  a.roster.toList.map fun u => ⟨u.hp,u.shields,u.ap,u.life⟩

structure Receipt where
  cue : Cue
  intended : Actor
  input : Input
  draw : Draw
  /-- Host's selected base after native operations outside projectValues.
  Only the actual arm is required, never a hypothetical second roll. -/
  base : BaseValues
  context : Context
  hit : Hit
  impact : ImpactRecord
  phases : List String
  /-- Only observed queue completions are legal continuations. -/
  resumes : List (Nat × Actor)
  after : List Vitals
  branch : Branch

def Receipt.verdict (p : Receipt) : Verdict :=
  {target := p.intended, input := p.input, reaction := .connect p.hit}

def strike (s : State) (p : Receipt) : Strike := ⟨s.attack.caster,p.intended,p.hit⟩

def program (s : State) (p : Receipt) : List Event :=
  .hit (strike s p) :: p.resumes.map fun (serial,i) => .completeRevive serial i

def eventKey (c : Config) (s : State) (p : Receipt) : String :=
  let name := fun i : Nat => c.actors[i]?.getD ""
  Rolls.Event.text ⟨c.mapLoad,s.attack.encounter,c.turn,c.action,name s.attack.caster,
    name p.impact.target,p.hit.reason.getD 0,"crit"⟩

def clean (name : String) : Bool :=
  !name.isEmpty && name.toList.all (fun ch => ch.toNat < 128 && ch != '|')

/-- The raw and committed damage returns on one object, projected to the
labels the UE4SS tracer can observe. -/
def phases (i : ImpactRecord) := Live.raw ++ Live.tail (i.result == .absorbed)

/-- No guess for a native modifier, missing guard, omitted target or
unidentified actor. Evaluate critical chance without feeding its result
back into its own inputs. -/
def project (c : Config) (s : State) (p : Receipt) : Except Err BaseValues := do
  let t := s.attack
  let a := t.arena
  if outcome a != .fighting || !a.delayed.isEmpty then throw .pending
  if !clean c.mapLoad || !clean c.action || c.actors.size != a.roster.size ||
      !c.actors.all clean || !c.actors.toList.Nodup then throw .invalidActor
  let routed ← routeStrike a (strike s p)
  let src ← a.get t.caster
  let dst ← a.get routed.target
  if !src.activeSkill || src.team != .enemy || !dst.alive ||
      p.impact.source != t.caster || p.impact.target != routed.target then throw .invalidTarget
  if p.hit.enteredRaw != some true || p.hit.connected != some true ||
      !p.hit.reason.any (· < 256) || p.hit.brokeTarget != some false || p.base.breakPower != 0 ||
      p.hit.amount == 0 || p.hit.burnRecovery.isSome then throw .unverified
  if p.context.mode != .skill || p.context.critical.isSome then throw .unverified
  let chance ← adjustments c.book .criticalChance src dst p.context
  if chance.sum < 0 then throw .unverified
  let threshold := min 100 (p.base.criticalChance + chance.sum.toNat)
  let projected ← projectValues c.book src dst {p.context with critical := some p.draw.critical}
    p.base a.stacking
  if projected.criticalChance != threshold then throw .stale
  return projected

/-- Separate the evidence contract from the interpreter. The roll is
bound to the routed actor. The prompt remains owned by the intended one. -/
def admitted (c : Config) (s : State) (p : Receipt) (es : List Event) (v : BaseValues) : Prop :=
  es = [.hit (strike s p)] ∧ v.damage = p.hit.amount ∧ v.shieldsRemoved = p.hit.shieldsRemoved ∧
  p.draw.threshold = v.criticalChance * p.draw.scale ∧
  p.draw.valid c.seed s.draws (eventKey c s p) ∧
  p.hit.criticalHit = some p.draw.critical ∧ p.phases = phases p.impact

instance (c s p es v) : Decidable (admitted c s p es v) := by unfold admitted; infer_instance

/-- The next hit needs an affirmative host branch and a live caster.
An interrupt may also close a terminal battle. A queued active-caster
death needs a separate finish-skill transition and is outside this path. -/
def settled (s : State) (p : Receipt) (a : Arena) : Prop :=
  a.impacts = p.impact :: s.attack.arena.impacts ∧ snapshot a = p.after ∧
  a.delayed = [] ∧ outcome a ≠ .wait ∧
  (p.branch = .interrupt ∨ (p.branch = .proceed ∧ {s.attack with arena := a}.ready = true))

instance (s p a) : Decidable (settled s p a) := by unfold settled; infer_instance

def publish (c : Config) (s : State) (p : Receipt) (l : Log) (a : Arena) : State :=
  {log := l, draws := s.draws ++ [eventKey c s p],
   attack := {s.attack with
     arena := a, beat := s.attack.beat+1,
     history := [p.verdict] :: s.attack.history,
     phase := if p.branch = .proceed then .awaiting else .stopped}}

def gate (c : Config) (s : State) (p : Receipt) :=
  defenseProgram c.book c.room s.log s.attack p.cue [p.verdict]

def step (c : Config) (fuel : Nat) (s : State) (p : Receipt) : Except Err State :=
  match gate c s p, project c s p with
  | .error e, _ | _, .error e => .error e
  | .ok (l,es), .ok v =>
    if admitted c s p es v then
      match resolve c.book fuel s.attack.arena (program s p) with
      | .error e => .error e
      | .ok a => if settled s p a then .ok (publish c s p l a) else .error .pending
    else .error .stale

theorem accepted {c fuel s p z} (ok : step c fuel s p = .ok z) :
    ∃ l es v a, gate c s p = .ok (l,es) ∧ project c s p = .ok v ∧
      admitted c s p es v ∧ resolve c.book fuel s.attack.arena (program s p) = .ok a ∧
      settled s p a ∧ z = publish c s p l a := by
  unfold step at ok
  split at ok <;> try contradiction
  split at ok <;> try contradiction
  split at ok <;> try contradiction
  split at ok <;> try contradiction
  cases ok
  exact ⟨_,_,_,_,by assumption,by assumption,by assumption,by assumption,by assumption,rfl⟩

/-- A successful replay is a complete, ordered derivation from exactly
one authorized strike. Everything after the strike is either a generated
child or an explicitly reported resurrection completion. -/
theorem execution {c fuel s p z} (ok : step c fuel s p = .ok z) :
    receive c.room s.log p.cue = some z.log ∧ z.log.serial = s.log.serial+1 ∧
    z.attack.beat = s.attack.beat+1 ∧ z.draws = s.draws ++ [eventKey c s p] ∧
    p.hit.criticalHit = some (Rolls.critical (Rolls.sample c.seed s.draws (eventKey c s p))
      p.draw.threshold p.draw.scale) ∧
    (∃ values, project c s p = .ok values ∧ values.damage = p.hit.amount ∧
      p.draw.threshold = values.criticalChance * p.draw.scale) ∧
    p.phases = phases p.impact ∧ settled s p z.attack.arena ∧ z.attack.arena.valid = true ∧
    ∃ log, Ordered c.book s.attack.arena (program s p) log z.attack.arena ∧
      z.attack.arena.trace = log.reverse ++ s.attack.arena.trace ∧
      ∀ ys b, Ordered c.book s.attack.arena (program s p) ys b → ys = log ∧ b = z.attack.arena := by
  obtain ⟨l,es,v,a,g,q,h,r,done,rfl⟩ := accepted ok
  obtain ⟨_,amount,_,chance,draw,crit,order⟩ := h
  obtain ⟨_,_,_,word,_,_,result⟩ := draw
  have auth := program_received g
  exact ⟨auth,(receive_safe auth).2.2.2.2,rfl,rfl,by rw [crit,result,word],
    ⟨v,q,amount,chance⟩,order,done,(result_valid r).2.2,(deterministic_resolution r r).2⟩

theorem no_unfinished_revival {c fuel s p z} (ok : step c fuel s p = .ok z) :
    z.attack.arena.revivals = [] ∧ z.attack.arena.delayed = [] ∧
    z.attack.arena.pendingRevives = 0 := by
  obtain ⟨_,_,_,_,_,_,_,_,⟨_,_,empty,ready,_⟩,rfl⟩ := accepted ok
  refine ⟨?_,empty,?_⟩
  · apply Classical.byContradiction
    intro h
    exact ready (revival_queue_blocks _ (by simpa [publish] using h))
  · exact Nat.eq_zero_of_not_pos fun h => ready (pending_blocks _ h)

theorem next_hit_ready {c fuel s p z} (ok : step c fuel s p = .ok z)
    (next : z.attack.phase = .awaiting) :
    p.branch = .proceed ∧ z.attack.ready = true := by
  obtain ⟨_,_,_,_,_,_,_,_,⟨_,_,_,_,branch⟩,rfl⟩ := accepted ok
  rcases branch with stop | go
  · simp [publish,stop] at next
  · exact go

theorem next_hit_eligible {c fuel s p z} (ok : step c fuel s p = .ok z)
    (next : z.attack.phase = .awaiting) :
    p.branch = .proceed ∧ outcome z.attack.arena = .fighting ∧
    z.attack.arena.roster[z.attack.caster]?.any Fighter.alive = true := by
  obtain ⟨go,ready⟩ := next_hit_ready ok next
  cases h : z.attack.arena.roster[z.attack.caster]? <;>
    simp [Attack.ready,h] at ready ⊢
  exact ⟨go,ready.1.1,ready.2.1.1⟩

theorem unique_step {c m n s p x y} (a : step c m s p = .ok x)
    (b : step c n s p = .ok y) : x = y := by
  obtain ⟨l,_,_,_,g,_,_,r,_,rfl⟩ := accepted a
  obtain ⟨k,_,_,_,h,_,_,t,_,rfl⟩ := accepted b
  rw [g] at h
  cases h
  rw [(deterministic_resolution r t).1]

theorem script_tail {c fuel s p z} (ok : step c fuel s p = .ok z)
    (f : Flow.Script) (checked : DamageOrder.guardPaths f = true) (r : DamageOrder.Route)
    (path : (r.testShields && r.absorbed) = (p.impact.result == .absorbed)) :
    ∃ pcs, DamageOrder.path f 15804 r.answers DamageOrder.milestones = some pcs ∧
      p.phases = Live.raw ++ pcs.filterMap (fun pc => Live.tailLabels.lookup pc) := by
  obtain ⟨_,_,_,_,_,_,⟨_,_,_,_,_,_,order⟩,_⟩ := accepted ok
  exact ⟨_,DamageOrder.checked_damage_order f checked r,
    by rw [Live.all_tail_paths,path]; exact order⟩

/-- Abstract authenticated log. The host cannot put two different receipts
at one serial. Transport may lose, repeat or reorder deliveries. -/
abbrev Ledger := Nat → Option Receipt

structure Delivery where
  sender : Room.PC
  serial : Nat
  fuel : Nat
  deriving Repr

def deliver (c : Config) (host : Ledger) (s : State) (d : Delivery) : State :=
  if d.sender = Room.host ∧ d.serial = s.log.serial then
    match host d.serial with
    | none => s
    | some p => (step c d.fuel s p).toOption.getD s
  else s

theorem wrong_delivery (c host s d) (bad : d.sender ≠ Room.host ∨ d.serial ≠ s.log.serial) :
    deliver c host s d = s := by
  have h : ¬(d.sender = Room.host ∧ d.serial = s.log.serial) := by grind
  simp [deliver,h]

theorem rejected_unchanged {c host s d p e}
    (entry : host d.serial = some p) (bad : step c d.fuel s p = .error e) :
    deliver c host s d = s := by simp [deliver,entry,bad,Except.toOption]

theorem duplicate_unchanged {c host s d p z}
    (current : d.serial = s.log.serial)
    (ok : step c d.fuel s p = .ok z) :
    deliver c host z d = z := by
  have inc := (execution ok).2.1
  exact wrong_delivery _ _ _ _ (.inr (by omega))

/-- Prefix length counts only successful commits, regardless of how many
transport attempts occurred or how much local replay fuel each PC used. -/
inductive Prefix (c : Config) (host : Ledger) (start : State) : Nat → State → Prop
  | base : Prefix c host start 0 start
  | next {n s p fuel z} :
      Prefix c host start n s → host s.log.serial = some p →
      step c fuel s p = .ok z → Prefix c host start (n+1) z

theorem Prefix.serial {c host start n z} (ok : Prefix c host start n z) :
    z.log.serial = start.log.serial + n := by
  induction ok with
  | base => rfl
  | next _ _ ok ih => rw [(execution ok).2.1,ih,Nat.add_assoc]

theorem Prefix.unique {c host start n x y} (one : Prefix c host start n x)
    (two : Prefix c host start n y) : x = y := by
  induction one generalizing y with
  | base => cases two; rfl
  | next _ hp a ih =>
    cases two with
    | next prev hq b =>
      cases ih prev
      rw [hp] at hq
      cases hq
      exact unique_step a b

theorem delivered_prefix {c host start n s} (prev : Prefix c host start n s)
    (packets : List Delivery) :
    ∃ k, Prefix c host start k (packets.foldl (deliver c host) s) := by
  induction packets generalizing n s with
  | nil => exact ⟨_,prev⟩
  | cons d ds ih =>
    rw [List.foldl_cons]
    unfold deliver
    split
    · rename_i current
      cases entry : host d.serial with
      | none => exact ih prev
      | some p =>
        simp only
        cases h : step c d.fuel s p with
        | error => exact ih prev
        | ok z => exact ih (.next prev (current.2 ▸ entry) h)
    · exact ih prev

/-- Safety, with no delivery or timing assumption. Two replicas may lag by
any number of hits. At the same serial their entire modeled states agree,
including loadouts, latent work, the event trace and future draw counters. -/
theorem same_revision (c : Config) (host : Ledger) (start : State) (xs ys : List Delivery)
    (same : (xs.foldl (deliver c host) start).log.serial =
      (ys.foldl (deliver c host) start).log.serial) :
    xs.foldl (deliver c host) start = ys.foldl (deliver c host) start := by
  obtain ⟨m,x⟩ := delivered_prefix (Prefix.base (c := c) (host := host) (start := start)) xs
  obtain ⟨n,y⟩ := delivered_prefix (Prefix.base (c := c) (host := host) (start := start)) ys
  rw [x.serial,y.serial] at same
  cases Nat.add_left_cancel same
  exact x.unique y

/-! A trace supplies a subset of a receipt. Its actor map is local to
this recording. Require a unique nonzero ID for every modeled actor.
The exact admitted threshold is integral for projectValues. Check the
rounded display against it, never use the display to decide a critical. -/
def agrees (ids : Array Nat) (s : State) (p : Receipt) (hit : Live.Contact) : Prop :=
  ids.size = s.attack.arena.roster.size ∧ ids.toList.Nodup ∧ 0 ∉ ids.toList ∧
  ids[s.attack.caster]? = some hit.source ∧ ids[p.impact.target]? = some hit.target ∧
  p.hit.reason = some hit.reason ∧ hit.word = p.draw.word ∧ hit.critical = p.draw.critical ∧
  hit.millionths * p.draw.scale = (p.draw.threshold : Int) * 1000000 ∧ hit.phases = p.phases

instance (ids s p hit) : Decidable (agrees ids s p hit) := by unfold agrees; infer_instance

def observedStep (c : Config) (fuel : Nat) (s : State) (p : Receipt)
    (ids : Array Nat) (hit : Live.Contact) : Except Err State :=
  if agrees ids s p hit then step c fuel s p else .error .stale

theorem observed_refines {c fuel s p ids hit z}
    (ok : observedStep c fuel s p ids hit = .ok z) :
    step c fuel s p = .ok z ∧ hit.word = Rolls.sample c.seed s.draws (eventKey c s p) ∧
    hit.critical = Rolls.critical hit.word p.draw.threshold p.draw.scale ∧
    hit.phases = phases p.impact ∧ snapshot z.attack.arena = p.after := by
  unfold observedStep at ok
  split at ok <;> try contradiction
  rename_i bound
  obtain ⟨_,_,_,_,_,_,word,crit,_,order⟩ := bound
  obtain ⟨_,_,_,_,_,_,⟨_,_,_,_,⟨_,_,_,sample,_,_,result⟩,_,path⟩,_,⟨_,post,_⟩,rfl⟩ := accepted ok
  exact ⟨ok,word.trans sample,by rw [crit,result,word],order.trans path,post⟩

/-- Split a successful derivation at a root-event boundary, after all
recursively emitted children of the first part have finished. -/
private theorem split_order {book a todo log z} (run : Ordered book a todo log z)
    (first rest : List Event) (eq : todo = first ++ rest) :
    ∃ mid xs ys, Ordered book a first xs mid ∧ Ordered book mid rest ys z ∧ log = xs ++ ys := by
  induction run generalizing first with
  | done =>
    cases first with
    | nil =>
      simp at eq
      subst rest
      exact ⟨_,_,_,.done _,.done _,rfl⟩
    | cons => simp at eq
  | @step a b z e todo children log h run ih =>
    cases first with
    | nil =>
      simp only [List.nil_append] at eq
      subst rest
      exact ⟨_,_,_,.done _,.step h run,rfl⟩
    | cons head tail =>
      simp only [List.cons_append,List.cons.injEq] at eq
      obtain ⟨rfl,rfl⟩ := eq
      obtain ⟨mid,xs,ys,left,right,rfl⟩ := ih (children ++ tail) (List.append_assoc ..).symm
      exact ⟨mid,_ :: xs,ys,.step h left,right,rfl⟩

/-- Every reported completion, including the first one after a lethal
hit, must consume the real head built by the preceding callbacks.
An invented revival or a skipped victim cannot appear in an accepted log. -/
theorem revival_after_children {c fuel s p z} (ok : step c fuel s p = .ok z)
    {earlier serial actor later} (atIndex : p.resumes = earlier ++ (serial,actor) :: later) :
    ∃ mid xs r rs, Ordered c.book s.attack.arena
      (.hit (strike s p) :: earlier.map (fun (n,i) => .completeRevive n i)) xs mid ∧
      mid.revivals = r :: rs ∧ r.serial = serial ∧ r.actor = actor := by
  obtain ⟨_,_,_,_,_,_,_,resolved,_,_⟩ := accepted ok
  obtain ⟨_,run,_⟩ := resolve_ordered resolved
  let resume := fun (x : Nat × Actor) => Event.completeRevive x.1 x.2
  obtain ⟨mid,xs,_,before,after,_⟩ := split_order run
    (.hit (strike s p) :: earlier.map resume) (.completeRevive serial actor :: later.map resume)
    (by simp [program,atIndex,resume])
  cases after with
  | step h _ =>
    have q : completeRevival mid serial actor = _ := h
    obtain ⟨r,rs,head⟩ := only_queue_head q
    exact ⟨mid,xs,r,rs,before,head⟩

theorem synchronized_before_commit {c fuel s p z} (ok : step c fuel s p = .ok z) :
    p.cue.sender = Room.host ∧ p.cue.expected.closes ≤ p.cue.now ∧
    p.cue.batch.pending = [] ∧
    ∀ pc ∈ c.room.clients, (⟨pc,p.cue.batch.id⟩ : Ack) ∈ p.cue.batch.ready := by
  have receipt := (execution ok).1
  obtain ⟨_,closed,empty,_⟩ := receive_safe receipt
  unfold receive at receipt
  split at receipt <;> try contradiction
  obtain ⟨sender,_,ready,_⟩ := (committed receipt).1
  exact ⟨sender,closed,empty,fun _ connected => unanimous ready connected⟩

/-- Conditional progress. If the host successfully executed this receipt,
delivery at the expected serial with sufficient fuel reaches that state.
A lost receipt requires redelivery. -/
theorem retry_succeeds {c fuel s p z} (ok : step c fuel s p = .ok z)
    {host : Ledger} (entry : host s.log.serial = some p)
    {budget} (enough : fuel ≤ budget) :
    deliver c host s ⟨Room.host,s.log.serial,budget⟩ = z := by
  obtain ⟨l,es,v,a,g,q,h,r,done,rfl⟩ := accepted ok
  have replay := extra_budget_preserves_result r enough
  simp only [deliver,entry,step,g,q,if_pos h,replay,if_pos done,and_self,ite_true]
  rfl

end Coop.Combat.HitSync
