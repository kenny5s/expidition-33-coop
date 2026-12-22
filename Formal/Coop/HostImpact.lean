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

end Coop.HostImpact
