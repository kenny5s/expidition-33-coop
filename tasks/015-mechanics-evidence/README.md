# T015 · Close one combat-model coverage gap

[Project plan](../project-management.md#task-list) · [Requirement R04](../project-management.md#requirements) · [Invariants I05, I06](../project-management.md#invariants)

Reduce uncertainty in the combat model one mechanic at a time. Start with a passive that currently requires an observed host result or a Picto whose passive link is unresolved.

## Acceptance checks

- [x] Choose one entry from the local coverage report. Identify its trigger, prerequisites, early returns, affected actors and any dependencies on prior effects.
- [x] Match the relevant game code to a model rule. Include a positive execution and a negative or interrupted path. Keep unknown native behavior explicit.
- [x] Regenerate coverage. Record the previous and new classification and any remaining need for host evidence. Create a follow-up task for a separate mechanic when needed.

## Verification

On the changes over `1f9c3b3`, the private Steam 23765773 atlas changed CriticalHavoc from `observed callback` to `conditional critical preset`. The script checks follow the owner's armed flag, early exit, setter permission, consumption and damage object up to RollCriticalHit. Altering any of the charge reset, edit permission or damage identity failed review. See [Havoc.lean](../../Formal/Coop/Combat/Havoc.lean) for the proof connecting listener requests to this projection.

The atlas replay tested the kill, a different source, the owner, a second uncharged attack, a denied setter and an intervening field change. Lean verified all 657 passive records and the library axiom audit. The synthetic Lua trace matched the host receipt. Actual invocation order, the starting flag and the edit state still need runtime evidence. A preset skips the shared draw even if native code samples an unused random value. [T006](../006-combat-randomness/README.md) covers the separate random passive decision.

Run the applicable atlas and trace checks. Cite the game build and summarized finding. Keep decoded assets, exported game data and raw player traces outside Git.

## Relevant files

- [Formal/Combat.md](../../Formal/Combat.md)
- [Formal/Coop/Combat/PassiveOrder.lean](../../Formal/Coop/Combat/PassiveOrder.lean)
- [Formal/Coop/Combat/Operands.lean](../../Formal/Coop/Combat/Operands.lean)
- [Tools/CombatAtlas/README.md](../../Tools/CombatAtlas/README.md)
- [Formal/VerifyTrace.ps1](../../Formal/VerifyTrace.ps1)
