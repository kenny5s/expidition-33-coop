namespace Coop.HostImpact

/- A single connected nonlethal blow in one authenticated session.
   Health uses fixed-point units. The session owns the state and the two
   opening numbers refer to independent clocks. A new load changes world.
   Native effects already dispatched before the hold are outside this model. -/

structure Key where
  world : String
  encounter : Nat
  turn : Nat
  action : String
  hostOpening : Nat
  guestOpening : Nat
  revision : Nat
  ordinal : Nat
  source : Nat
  target : Nat
  seat : Nat
  deriving DecidableEq, Repr

structure Report where
  key : Key
  fromHost : Bool
  connected : Bool
  deriving DecidableEq, Repr

structure Decision where
  key : Key
  before : Nat
  loss : Nat
  deriving DecidableEq, Repr

def orderHit (k : Key) (report : Option Report) (hosts before loss : Nat) : Option Decision :=
  if hosts ∈ [1,2] ∧ 0 < k.ordinal ∧ k.seat ∈ [1,2,3] ∧ k.target ≠ k.source ∧
      report = some ⟨k, decide (k.seat ≤ hosts), true⟩ ∧ 0 < loss ∧ loss < before then
    some ⟨k,before,loss⟩
  else none

theorem authentic {k report hosts before loss d}
    (ok : orderHit k report hosts before loss = some d) :
    report = some ⟨k, decide (k.seat ≤ hosts), true⟩ ∧ d.key = k ∧
    d.before - d.loss > 0 ∧ d.before - d.loss < before := by
  unfold orderHit at ok
  split at ok
  · rename_i valid
    obtain ⟨_,_,_,_,owner,positive,live⟩ := valid
    cases ok
    exact ⟨owner,rfl, Nat.sub_pos_of_lt live,Nat.sub_lt (Nat.lt_trans positive live) positive⟩
  · contradiction

inductive Effect where
  | connected (target : Nat)
  | damage (loss : Nat)
  | settled (hp : Nat)
  deriving DecidableEq, Repr

structure Copy where
  held : Option Key
  revision : Nat
  hp : Nat
  ap : Nat
  shields : Nat
  alive : Bool
  history : List Effect
  deriving DecidableEq, Repr

def finish (s : Copy) (d : Decision) : Copy :=
  { s with
    held := none, revision := s.revision + 1, hp := d.before - d.loss
    history := s.history ++ [.connected d.key.target, .damage d.loss, .settled (d.before-d.loss)] }

def release (s : Copy) (d : Decision) : Copy :=
  if s.held = some d.key ∧ s.revision = d.key.revision ∧ s.alive = true ∧
      0 < s.hp ∧ s.hp < d.before ∧ 0 < d.loss ∧ d.loss < d.before
    then finish s d else s

theorem atMostOnce (s : Copy) (d : Decision) :
    release (release s d) d = release s d := by
  simp only [release]
  split <;> simp_all [finish]

theorem onlyCurrent {s d} (changed : release s d ≠ s) :
    s.held = some d.key ∧ s.revision = d.key.revision ∧
    (release s d).revision = s.revision + 1 ∧
    (release s d).history = s.history ++ [.connected d.key.target, .damage d.loss,
      .settled (d.before-d.loss)] := by
  unfold release at *
  split at changed
  · rename_i h
    simp only [if_pos h]
    exact ⟨h.1,h.2.1,rfl,rfl⟩
  · contradiction

theorem preserves (s : Copy) (d : Decision) :
    (release s d).ap = s.ap ∧ (release s d).shields = s.shields ∧
    (release s d).alive = s.alive := by
  unfold release
  split <;> simp [finish]

theorem converge (s : Copy) (d : Decision) (a b : Nat)
    (held : s.held = some d.key) (rev : s.revision = d.key.revision)
    (alive : s.alive = true) (la : 0 < a ∧ a < d.before) (lb : 0 < b ∧ b < d.before)
    (damage : 0 < d.loss ∧ d.loss < d.before) :
    release {s with hp := a} d = release {s with hp := b} d := by
  simp [release, held, rev, alive, la, lb, damage, finish]

def sample (seat : Nat) : Key := ⟨"A@1",1,3,"act:Boss:Wave:1",7,11,0,1,1,2,seat⟩

example :
    let d : Decision := ⟨sample 2,1000,200⟩
    let s : Copy := ⟨some d.key,0,675,1,1,true,[]⟩
    release (release s d) d =
      ⟨none,1,800,1,1,true,[.connected 2,.damage 200,.settled 800]⟩ := by decide

/- An enemy may run a latent Delay independently of the sequence player.
   The watchdog uses elapsed real time. Both gameplay clocks use game time.
   This projection assumes an acknowledged world pause stops game time.
   An expired or lost pause invalidates the ticket even if the peer replies. -/
namespace Barrier

structure Clocks where
  realMs : Nat
  gameMs : Nat
  sequenceMs : Nat
  deriving DecidableEq

def elapse (c : Clocks) (worldHeld : Bool) (wallDelta cameraDelta : Nat) : Clocks :=
  ⟨c.realMs + wallDelta, c.gameMs + (if worldHeld then 0 else wallDelta),
    c.sequenceMs + (if worldHeld then 0 else cameraDelta)⟩

-- Even a stationary camera cannot keep a latent timer from firing.
example : elapse ⟨1300,1300,1300⟩ false 160 0 = ⟨1460,1460,1300⟩ := by decide

def waitForPeer (c : Clocks) (polls : List (Nat × Nat)) : Clocks :=
  polls.foldl (fun clock delta => elapse clock true delta.1 delta.2) c

theorem elapsed_while_held (c : Clocks) (polls : List (Nat × Nat)) :
    waitForPeer c polls =
      ⟨c.realMs + (polls.map Prod.fst).sum, c.gameMs, c.sequenceMs⟩ := by
  induction polls generalizing c with
  | nil => simp [waitForPeer]
  | cons d ds ih =>
    change waitForPeer (elapse c true d.1 d.2) ds = _
    rw [ih]
    simp [elapse, Nat.add_assoc]

theorem latent_deadline_preserved (c : Clocks) (polls : List (Nat × Nat)) (due : Nat)
    (early : c.gameMs < due) : (waitForPeer c polls).gameMs < due := by
  rw [elapsed_while_held]
  exact early

def grant (s : Copy) (d : Decision) (c : Clocks) (expires : Nat) (ownsPause : Bool) : Copy :=
  if ownsPause && c.realMs < expires then release s d else s

theorem grant_requires_pause_and_live_ticket {s d c expires owned}
    (changed : grant s d c expires owned ≠ s) :
    owned = true ∧ c.realMs < expires ∧ s.held = some d.key ∧ s.revision = d.key.revision := by
  unfold grant at changed
  split at changed
  · rename_i h
    simp only [Bool.and_eq_true, decide_eq_true_eq] at h
    have current := onlyCurrent changed
    exact ⟨h.1,h.2,current.1,current.2.1⟩
  · contradiction

end Barrier

/- The same enemy can deal damage from a latent camera or during a
   synchronous ActivateActionEffect. Only the latter has a qualified
   post-return increment. A different actor supplies no such evidence. -/
namespace EffectReturn

structure Call where
  owner : Nat
  turn : Nat
  skill : String
  effect : Nat
  deriving DecidableEq

def completed (c : Call) : Call := { c with effect := c.effect + 1 }

def accepts (start poll : Call) (returns : List Call) (finished : Bool) : Prop :=
  finished = true ∧ (returns = [] ∧ poll = start ∨
    returns = [completed start] ∧ poll = completed start)

theorem changed_requires_one_callback {start poll rs finished}
    (a : accepts start poll rs finished) (changed : poll ≠ start) :
    finished = true ∧ rs = [poll] ∧ poll.owner = start.owner ∧
    poll.turn = start.turn ∧ poll.skill = start.skill ∧ poll.effect = start.effect + 1 := by
  rcases a with ⟨ready, ⟨_, h⟩ | ⟨h, rfl⟩⟩
  · exact False.elim (changed h)
  · exact ⟨ready, h, rfl, rfl, rfl, rfl⟩

theorem repeated_blocked (start poll a b : Call) (done : Bool) :
    ¬ accepts start poll [a,b] done := by simp [accepts]

end EffectReturn

namespace QueuedRevival

structure Request where
  target : Nat
  source : Nat
  amount : String
  deriving DecidableEq

structure Snapshot where
  dead : Bool
  hp : Nat
  queue : List Request
  deriving DecidableEq

/-- Exact matching queued callbacks permit the current contact to finish.
    The native manager still owns consumption and the revived HP. -/
def confirm (target : Nat) (pending : Request) (h g : Snapshot) : Option Snapshot :=
  if h = g ∧ pending.target = target ∧ h.dead ∧ h.hp = 0 ∧ h.queue = [pending]
  then some h else none

theorem leaves_dead_and_queued {t p h g s} (ok : confirm t p h g = some s) :
    s = h ∧ s = g ∧ s.dead = true ∧ s.hp = 0 ∧ p.target = t ∧ s.queue = [p] := by
  unfold confirm at ok
  split at ok
  · rename_i evidence
    obtain ⟨eq,who,dead,zero,one⟩ := evidence
    cases ok
    exact ⟨rfl,eq,dead,zero,who,one⟩
  · contradiction

theorem mismatch_waits {t p h g} (changed : h.queue ≠ g.queue) :
    confirm t p h g = none := by
  have ne : h ≠ g := fun e => changed (congrArg Snapshot.queue e)
  simp [confirm,ne]

end QueuedRevival

end Coop.HostImpact
