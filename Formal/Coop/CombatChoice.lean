import Coop.Transitions

namespace Coop.CombatChoice
open Transitions

/-- A quiet window is reported by the owner's end callback. It does not
add a button result to the Blueprint action history. -/
inductive Grade where
  | perfect | success | failedPress | expired
  deriving DecidableEq, Repr

def token (grade : Grade) (track : Nat) : String :=
  (match grade with
   | .perfect => "p" | .success => "s" | .failedPress => "f" | .expired => "m") ++ toString track

def observed (prior : String) (grade : Grade) (track : Nat) : String :=
  if grade = .expired then prior else
    (if prior = "-" then "" else prior ++ ",") ++ token grade track

def history (prior actual : String) (grade : Grade) (track : Nat) : Bool :=
  decide (track ≤ 255 ∧ actual = observed prior grade track)

structure Window where
  world : String
  encounter : Nat
  turn : Nat
  actor : Nat
  skill : String
  targets : List Nat
  hostStart : Nat
  guestStart : Nat
  seat : Nat
  ordinal : Nat
  track : Nat
  deriving DecidableEq, Repr

/-- Scope includes both local opening revisions. The receiver checks the
local ordinal and track before preparing its own matching event. -/
def prepare (hosts total : Nat) (receiverHost : Bool) (a b : Window)
    (prior actual : String) (grade : Grade) : Bool :=
  decide (a = b ∧ 0 < a.seat ∧ a.seat ≤ total ∧ receiverHost ≠ decide (a.seat ≤ hosts) ∧
    0 < a.ordinal ∧ a.ordinal ≤ 128 ∧ history prior actual grade a.track = true)

theorem owner_and_history (h n : Nat) (side : Bool) (a b : Window)
    (prior actual : String) (g : Grade) (ok : prepare h n side a b prior actual g = true) :
    a = b ∧ side ≠ decide (a.seat ≤ h) ∧ a.track ≤ 255 ∧ actual = observed prior g a.track := by
  simp only [prepare, history, decide_eq_true_eq] at ok
  exact ⟨ok.1,ok.2.2.2.1,ok.2.2.2.2.2.2⟩

theorem distinct_grades (prior : String) (t : Nat) :
    observed prior .perfect t ≠ observed prior .success t := by
  intro eq
  have lists := congrArg String.toList eq
  simp [observed, token] at lists

/-- Both types of combat continuation are deferred until verification.
The committed host still needs an applied guest before starting. The guest
requires a verified host. Compare the native selection again on release. -/
def fire (side fresh rechecked : Bool) (a b : Report) (serial first now ticket : Nat) : Bool :=
  decide (rechecked = true ∧ a.serial = serial ∧ current first now ticket = true ∧
    issue side fresh a b = .verify)

theorem verified_only (side fresh same : Bool) (a b : Report) (s f n t : Nat)
    (ok : fire side fresh same a b s f n t = true) :
    same = true ∧ a.serial = s ∧ current f n t = true ∧ fresh = true ∧
    a.serial = b.serial ∧ a.key = b.key ∧
    ((side = true ∧ a.phase = .committed ∧ b.phase = .applied) ∨
     (side = false ∧ a.phase = .applied ∧ b.phase = .verified)) := by
  simp only [fire, decide_eq_true_eq] at ok
  obtain ⟨eq,serial,age,cmd⟩ := ok
  unfold issue at cmd
  split at cmd
  · rename_i h
    refine ⟨eq,serial,age,h.1,h.2.1,h.2.2,?_⟩
    cases side <;> cases ha : a.phase <;> cases hb : b.phase <;> simp_all [decision]
  · contradiction

def executions (host : Bool) (phase : Phase) : List Command → Nat
  | [] => 0
  | cmd :: cs =>
    let next := (consume host phase cmd).1
    (if next = .verified ∧ phase ≠ .verified then 1 else 0) + executions host next cs

theorem at_most_once (host : Bool) (phase : Phase) (cmds : List Command) :
    executions host phase cmds ≤ if phase = .verified then 0 else 1 := by
  induction cmds generalizing phase with
  | nil => simp [executions]
  | cons cmd cmds ih =>
    have h := ih (consume host phase cmd).1
    cases host <;> cases phase <;> cases cmd <;> simp_all [executions, consume]

end Coop.CombatChoice
