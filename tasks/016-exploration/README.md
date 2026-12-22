# T016 · Keep exploration smooth across a transition

[Project plan](../project-management.md#task-list) · [Requirement R02](../project-management.md#requirements) · [Invariants I02, I03, I07](../project-management.md#invariants)

Keep the shared leader responsive during exploration without letting local movement start a battle, map change or interaction ahead of host agreement.

## Acceptance checks

- [ ] Measure guest position and camera corrections on the same route with clean, jittered and interrupted delivery. Reproduce visible pulls near a trigger.
- [ ] Check stale corrections after a reload, map change or menu transition. Ensure movement cannot authorize an interaction, first strike or encounter.
- [ ] Compare smoothing changes on the same route. Keep any prediction bounded to reversible movement. Do not rewind a committed trigger, battle or save.

## Verification

Record observed drift, correction magnitude and time to settle, plus whether each crossing produced exactly one authorized transition. Use shared input traces for comparisons.

## Relevant files

- [NativeCoop/Bridge/sync.lua](../../NativeCoop/Bridge/sync.lua)
- [NativeCoop/Bridge/encounter.lua](../../NativeCoop/Bridge/encounter.lua)
- [NativeCoop/State.cs](../../NativeCoop/State.cs)
- [NativeCoop/Session.cs](../../NativeCoop/Session.cs)
- [NativeCoop.Tests/EncounterTests.cs](../../NativeCoop.Tests/EncounterTests.cs)
