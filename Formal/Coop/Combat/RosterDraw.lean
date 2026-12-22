import Coop.Rolls
import Coop.Combat.Listeners

/-! Replay two reviewed Array_Random sites. Lists preserve the query's
order. The shared sample is independent of Unreal's global generator.
The scope stores the complete event, not just its 32-bit output. -/
namespace Coop.Combat.RosterDraw

inductive Site
  | sirene (living charmed : List Nat)
  | foretellKill (enemies : List Nat) (victim stacks : Nat)
  deriving DecidableEq, Repr

def Site.candidates : Site → List Nat
  | .sirene living charmed =>
    let free := living.filter (fun hero => !charmed.contains hero)
    if free.isEmpty then living else free
  | .foretellKill enemies victim _ => enemies.filter (· != victim)

def Site.skip : Site → Bool
  | .foretellKill foes _ n => n == 0 || foes.isEmpty
  | _ => false

structure Request where
  event : Rolls.Event
  occurrence : Nat
  site : Site
  scripted : Option Nat := none
  deriving DecidableEq, Repr

def Request.label (r : Request) : String :=
  let site := match r.site with
    | .sirene .. => "Sirene"
    | .foretellKill .. => "ForetellKill"
  s!"{r.event.text}|{site}|{r.occurrence}"

inductive Result
  | skipped
  | select (actor draws : Nat)
  deriving DecidableEq, Repr

def sample (seed : Nat) (key : String) (pool : List Nat) (draw : Nat) : Nat → Option Result
  | 0 => none
  | remaining + 1 =>
    let n := pool.length
    let x := Rolls.word seed key draw
    if n = 0 then none
    else if x < Rolls.modulus - Rolls.modulus % n then
      pool[x % n]?.map (fun actor => .select actor (draw+1))
    else sample seed key pool (draw+1) remaining

def decideChoice (seed : Nat) (r : Request) : Option Result := do
  let pool := r.site.candidates
  if r.site.skip then
    guard r.scripted.isNone
    return .skipped
  if let some t := r.scripted then
    guard (pool.contains t)
    return .select t 0
  sample seed r.label pool 0 8

def agree (hosts guests : Nat) (h g : Request) : Option Result :=
  if h = g ∧ hosts = guests then decideChoice hosts h else none

private def fixture : Rolls.Event :=
  ⟨"Tower@1",1,2,"act:Heart:Ballet:1","Heart","Party",0,"selector"⟩

#guard decideChoice 92731 ⟨fixture,0,.sirene [3,1,2] [1],none⟩ == some (.select 2 1)
#guard decideChoice 92731 ⟨fixture,0,.foretellKill [2,4,6] 4 3,none⟩ == some (.select 6 1)
#guard decideChoice 92731 ⟨fixture,0,.foretellKill [4] 4 3,none⟩ == none
#guard decideChoice 92731 ⟨fixture,0,.foretellKill [2,4] 4 0,none⟩ == some .skipped

theorem accepted {a b h g value} (ok : agree a b h g = some value) :
    h = g ∧ a = b ∧ decideChoice a h = some value ∧ decideChoice b g = some value := by
  unfold agree at ok
  split at ok
  · rename_i cond
    exact ⟨cond.1,cond.2,ok,by rw [← cond.1, ← cond.2]; exact ok⟩
  · contradiction

theorem different_candidates {h g : Request} (a b : Nat)
    (change : h.site.candidates ≠ g.site.candidates) : agree a b h g = none := by
  have neq : h ≠ g := by intro eq; exact change (by rw [eq])
  simp [agree,neq]

theorem sample_is_member {seed key pool draw fuel who count}
    (picked : sample seed key pool draw fuel = some (.select who count)) :
    who ∈ pool := by
  induction fuel generalizing draw with
  | zero => simp [sample] at picked
  | succ remaining ih =>
    simp only [sample] at picked
    split at picked
    · contradiction
    split at picked
    · obtain ⟨actor,ok,eq⟩ := Option.map_eq_some_iff.mp picked
      cases eq
      exact List.mem_of_getElem? ok
    · exact ih picked

theorem override_preserved {r : Request} {t : Nat} (seed : Nat)
    (forced : r.scripted = some t) (active : r.site.skip = false)
    (eligible : t ∈ r.site.candidates) : decideChoice seed r = some (.select t 0) := by
  simp [decideChoice,forced,active,eligible,guard]

theorem all_charmed (living charmed : List Nat)
    (all : ∀ a ∈ living, a ∈ charmed) : (Site.sirene living charmed).candidates = living := by
  have empty : living.filter (fun a => !charmed.contains a) = [] := by
    apply List.filter_eq_nil_iff.mpr
    intro a mem
    simp [all a mem]
  simp only [Site.candidates,empty]
  rfl

open Listeners in
theorem propagate_target (s : Memory) (v : View) (victim n target : Nat)
    (eligible : target ∈ (Site.foretellKill v.foes victim n).candidates) :
    propagate s {v with choice := some target} victim n =
      some (s,[.foretell target n 15 false]) := by
  simp [Site.candidates] at eligible
  simp [propagate,another,eligible.1,eligible.2,guard]

end Coop.Combat.RosterDraw
