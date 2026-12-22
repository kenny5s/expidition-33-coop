# T003 · Commit one host-ordered combat event

[Project plan](../project-management.md#task-list) · [Requirement R03](../project-management.md#requirements) · [Invariants I01, I02, I03, I05](../project-management.md#invariants)

Turn a supported single-target enemy hit into the first host-decided state change that a guest can reproduce. Start with an offline fixture using one attacker, one defender and no passive chain.

## Acceptance checks

- [x] Specify the starting revision, encounter, turn, action, hit ordinal, target, assigned controller and result. Distinguish the player's report from the host's committed outcome.
- [x] Apply the same host outcome to two simulated copies with different arrival schedules. Compare the ordered effects, HP, AP, shields, life state and next revision.
- [x] Prove one application per committed event. Exercise duplicate delivery, a missing report, a stale load, a wrong target and contradictory evidence. No case may silently advance twice.

## Verification

The host-impact change after `24187a2` adds [the typed decision](../../NativeCoop/HostImpact.cs) and [Lean model](../../Formal/Coop/HostImpact.lean). The session authenticates the source. The key includes map and load, encounter, turn, action and effect, both opening samples, prior receipt revision, damage ordinal, actor slots and seat. Only the assigned seat's connected hit with corroborating evidence can settle an ordinary positive-to-positive HP difference. Release consumes the held key, advances one revision and preserves AP, shields and life. The guest verifies the exact acknowledged proposal before writing.

`Formal/Verify.ps1 -NoRestore -Kismet` passed 817 regression checks, 22,832 Lean comparisons including 360 decision cases, the axiom audit, script and trace mutations, clean and delayed paired processes, an 800 ms interruption and the 600 ms stall case. Both the clean run and 40/80 ms delay with ±15 ms jitter and seed 42 settled provisional guest HP 6.75 to host HP 8. Both sides then agreed on the next shield absorption, ordered results, life events and serials. Duplicate release after a later native HP change had no effect. Missing, stale, disowned and contradictory observations failed closed.

This covers the specified offline fixture. The [callback boundary](../../NativeCoop/README.md#confirming-an-enemy-hit) still allows synchronous native effects before settlement. The proof assumes the bridge sees the same live actors and a current one-shot hold. A live damage test remains separate from this result.

Add a Lean example, a production-code comparison and a delayed two-process test. Identify which native effects currently happen before the bridge can intervene. A matching post-hit report alone does not close this task.

## Relevant files

- [Formal/Coop/Combat/HitSync.lean](../../Formal/Coop/Combat/HitSync.lean)
- [Formal/Coop/Replica.lean](../../Formal/Coop/Replica.lean)
- [NativeCoop/HitReceipt.cs](../../NativeCoop/HitReceipt.cs)
- [NativeCoop/Bridge/battle.lua](../../NativeCoop/Bridge/battle.lua)
- [NativeCoop.Tests/PairedLobby.cs](../../NativeCoop.Tests/PairedLobby.cs)
