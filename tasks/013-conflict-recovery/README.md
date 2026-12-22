# T013 · Recover safely after a mismatch or disconnect

[Project plan](../project-management.md#task-list) · [Requirement R08](../project-management.md#requirements) · [Invariants I01, I03, I05, I07](../project-management.md#invariants)

Distinguish a temporary network stall from contradictory outcomes. Allow an agreed resumption or an explicit return to a known host checkpoint without duplicating gameplay effects.

## Acceptance checks

- [ ] Interrupt traffic during prepare, commit, verification and retirement. Neutralize remote controls, release temporary speed changes and prevent callbacks from firing twice.
- [ ] Inject mismatched parry, critical, target, turn and reward histories. Show the first conflicting event. A later matching screen alone must not clear the conflict.
- [ ] Verify the supported restart or reload path. Invalidate earlier grants and serials, restore the intended controller layout and verify both games agree before input resumes.

## Verification

Run the delay and interruption scenarios in the test guide. Record the last agreed event, first divergent evidence, recovery action and post-recovery state. Include lost acknowledgments and previous-load traffic.

## Relevant files

- [NativeCoop/Session.cs](../../NativeCoop/Session.cs)
- [NativeCoop/Transitions.cs](../../NativeCoop/Transitions.cs)
- [NativeCoop/NetworkSimulation.cs](../../NativeCoop/NetworkSimulation.cs)
- [Formal/Coop/Campaign.lean](../../Formal/Coop/Campaign.lean)
- [NativeCoop.Tests/Testing.md](../../NativeCoop.Tests/Testing.md)
- [NativeCoop.Tests/NetworkSimulationTests.cs](../../NativeCoop.Tests/NetworkSimulationTests.cs)
