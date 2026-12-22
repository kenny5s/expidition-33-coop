# T006 · Bind remaining random choices to combat events

[Project plan](../project-management.md#task-list) · [Requirement R03](../project-management.md#requirements) · [Invariants I02, I03, I05](../project-management.md#invariants)

Extend the current event-specific critical rolls and forced targeting to one enemy choice and one random passive. Keep a list of unresolved sources of divergence.

## Acceptance checks

- [ ] Find the decision point and document the actual candidates, weights, draw count and effects that follow. Distinguish a shared deterministic draw from a recorded host choice.
- [ ] Bind the decision to the action and occurrence. Reorder unrelated local draws and vary the native random stream on the guest without changing the selected outcome.
- [ ] Reject mismatched eligible sets or unknown draw semantics. Preserve guaranteed outcomes and scripted overrides. Confirm that repeated events do not reroll.

## Verification

Include paired traces or fixtures showing identical decisions despite unrelated draws, plus a negative case with different candidates. State which kinds of randomness still run independently.

## Relevant files

- [NativeCoop/Bridge/rolls.lua](../../NativeCoop/Bridge/rolls.lua)
- [Formal/Coop/Rolls.lean](../../Formal/Coop/Rolls.lean)
- [Formal/Coop/Combat/Chance.lean](../../Formal/Coop/Combat/Chance.lean)
- [Formal/CheckRollSites.py](../../Formal/CheckRollSites.py)
- [NativeCoop.Tests/BattleTests.cs](../../NativeCoop.Tests/BattleTests.cs)
