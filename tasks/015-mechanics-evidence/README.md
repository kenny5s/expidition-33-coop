# T015 · Close one combat-model coverage gap

[Project plan](../project-management.md#task-list) · [Requirement R04](../project-management.md#requirements) · [Invariants I05, I06](../project-management.md#invariants)

Reduce uncertainty in the combat model one mechanic at a time. Start with a passive that currently requires an observed host result or a Picto whose passive link is unresolved.

## Acceptance checks

- [ ] Choose one entry from the local coverage report. Identify its trigger, prerequisites, early returns, affected actors and any dependencies on prior effects.
- [ ] Match the relevant game code to a model rule. Include a positive execution and a negative or interrupted path. Keep unknown native behavior explicit.
- [ ] Regenerate coverage. Record the previous and new classification and any remaining need for host evidence. Create a follow-up task for a separate mechanic when needed.

## Verification

Run the applicable atlas and trace checks. Cite the game build and summarized finding. Keep decoded assets, exported game data and raw player traces outside Git.

## Relevant files

- [Formal/Combat.md](../../Formal/Combat.md)
- [Formal/Coop/Combat/PassiveOrder.lean](../../Formal/Coop/Combat/PassiveOrder.lean)
- [Formal/Coop/Combat/Operands.lean](../../Formal/Coop/Combat/Operands.lean)
- [Tools/CombatAtlas/README.md](../../Tools/CombatAtlas/README.md)
- [Formal/VerifyTrace.ps1](../../Formal/VerifyTrace.ps1)
