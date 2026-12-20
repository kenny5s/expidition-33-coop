import Coop.Campaign

/-! A backup receipt represents a completed, verified, durable copy of a whole
slot and its index. Disk I/O and issuance of receipts belong to the host. -/
namespace Coop.Profiles

inductive Mode | solo | multiplayer deriving DecidableEq, Repr

structure Image where
  file : Campaign.Save
  mode : Mode
  generation : Nat
  deriving DecidableEq, Repr

structure Store where
  current : Image
  backups : List Image := []
  deriving DecidableEq, Repr

/-- A same-mode reopen can reuse its current image. A mode change fails
closed if the host did not back up this exact version, including the index. -/
def enter (s : Store) (target : Mode) (verified : Option Image) : Option Store :=
  if s.current.mode = target then some s
  else if verified = some s.current then
    some ⟨{s.current with mode := target, generation := s.current.generation + 1},
      s.current :: s.backups⟩
  else none

theorem crossing {s t : Store} {target verified}
    (different : s.current.mode ≠ target) (ok : enter s target verified = some t) :
    verified = some s.current ∧ t.backups = s.current :: s.backups ∧
    t.current.file = s.current.file ∧ t.current.mode = target ∧
    t.current.generation = s.current.generation + 1 := by
  simp only [enter, if_neg different] at ok
  split at ok
  · rename_i exactCopy
    cases ok
    exact ⟨exactCopy,rfl,rfl,rfl,rfl⟩
  · contradiction

theorem failed_backup (s : Store) (toMode : Mode) (proof : Option Image)
    (switch : s.current.mode ≠ toMode) (bad : proof ≠ some s.current) :
    enter s toMode proof = none := by simp [enter, switch, bad]

theorem entered {s t : Store} {target proof} (h : enter s target proof = some t) :
    t.current.mode = target ∧ ∀ old ∈ s.backups, old ∈ t.backups := by
  by_cases same : s.current.mode = target
  · simp [enter, same] at h
    subst t
    exact ⟨same, fun _ old => old⟩
  · obtain ⟨_, copies, _, mode, _⟩ := crossing same h
    exact ⟨mode, fun _ old => by rw [copies]; exact List.mem_cons_of_mem _ old⟩

/-- A later load in solo mode archives the multiplayer revision as well.
There may have been any number of host writes to the active slot in between. -/
theorem return_to_solo {s m t : Store} {a b} (solo : s.current.mode = .solo)
    (opened : enter s .multiplayer a = some m)
    (saved : Campaign.Save) (back : enter {m with current.file := saved} .solo b = some t) :
    t.backups = {m.current with file := saved} :: s.current :: s.backups := by
  obtain ⟨_, copies, _, mode, _⟩ := crossing (by simp [solo]) opened
  obtain ⟨_, result, _⟩ := crossing (by simp [mode]) back
  simpa [copies] using result

end Coop.Profiles
