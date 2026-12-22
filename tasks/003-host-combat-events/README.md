# T003 · Commit one host-ordered combat event

[Project plan](../project-management.md#task-list) · [Requirement R03](../project-management.md#requirements) · [Invariants I01, I02, I03, I05](../project-management.md#invariants)

Turn a supported single-target enemy hit into the first host-decided state change that a guest can reproduce. Start with an offline fixture using one attacker, one defender and no passive chain.

## Acceptance checks

- [ ] Specify the starting revision, encounter, turn, action, hit ordinal, target, assigned controller and result. Distinguish the player's report from the host's committed outcome.
- [ ] Apply the same host outcome to two simulated copies with different arrival schedules. Compare the ordered effects, HP, AP, shields, life state and next revision.
- [ ] Prove one application per committed event. Exercise duplicate delivery, a missing report, a stale load, a wrong target and contradictory evidence. No case may silently advance twice.

## Verification

Add a Lean example, a production-code comparison and a delayed two-process test. Identify which native effects currently happen before the bridge can intervene. A matching post-hit report alone does not close this task.

## Relevant files

- [Formal/Coop/Combat/HitSync.lean](../../Formal/Coop/Combat/HitSync.lean)
- [Formal/Coop/Replica.lean](../../Formal/Coop/Replica.lean)
- [NativeCoop/HitReceipt.cs](../../NativeCoop/HitReceipt.cs)
- [NativeCoop/Bridge/battle.lua](../../NativeCoop/Bridge/battle.lua)
- [NativeCoop.Tests/PairedLobby.cs](../../NativeCoop.Tests/PairedLobby.cs)
