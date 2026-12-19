import Lean
import Coop

open Lean

-- Inspect transitive axiom dependencies in the checked environment.
-- This rejects sorryAx, compiler trust from native_decide, and custom axioms.
run_cmd do
  let env ← getEnv
  let mut roots := #[]
  for (name, info) in env.constants do
    if (`Coop).isPrefixOf name then
      match info with
      | .thmInfo _ | .axiomInfo _ => roots := roots.push name
      | _ => pure ()
  if roots.isEmpty then throwError "No Coop declarations found"
  let (_, deps) := ((roots.forM CollectAxioms.collect).run env).run {}
  for ax in deps.axioms do
    unless [`propext, `Classical.choice, `Quot.sound].contains ax do
      throwError "Unapproved axiom dependency {ax}"
  logInfo m!"Coop proof audit passed. Axioms used {deps.axioms}"
