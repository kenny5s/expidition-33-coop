# T005 · Resolve dependent effects before the next use

[Project plan](../project-management.md#task-list) · [Requirement R04](../project-management.md#requirements) · [Invariants I03, I04, I05, I06](../project-management.md#invariants)

Settle each hit's gameplay consequences before anything that reads them. Keep the timing of visual feedback separate from the order of damage and passive effects.

## Acceptance checks

- [ ] Reconstruct a multi-hit trace with Healing Death, Shielding Death or automatic revival. Distinguish the death notification, queued request, actual revival and any early return.
- [ ] Compare the next target, shields, HP, AP and life state against the supported Lean rules. Check both a dependent next hit and a hit independent of the preceding effect.
- [ ] Test an attacker dying mid-sequence. Record evidence for continuing or interrupting that specific move. If its rule is unknown, keep the dependent action pending.

## Verification

Add an ordered trace fixture and a mutated version that reverses a dependency. Record which paths are evidenced by game code, which by observed callbacks and which remain assumptions.

## Relevant files

- [Formal/Combat.md](../../Formal/Combat.md)
- [Formal/Coop/Combat/Order.lean](../../Formal/Coop/Combat/Order.lean)
- [Formal/Coop/Combat/LifePaths.lean](../../Formal/Coop/Combat/LifePaths.lean)
- [Formal/Coop/Survival.lean](../../Formal/Coop/Survival.lean)
- [Formal/CheckTrace.lean](../../Formal/CheckTrace.lean)
