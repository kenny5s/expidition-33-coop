# T013 · Recover safely after a mismatch or disconnect

[Project plan](../project-management.md#task-list) · [Requirement R08](../project-management.md#requirements) · [Invariants I01, I03, I05, I07](../project-management.md#invariants)

Distinguish a temporary network stall from contradictory outcomes. Allow an agreed resumption or an explicit return to a known host checkpoint without duplicating gameplay effects.

## Acceptance checks

- [x] Interrupt traffic during prepare, commit, verification and retirement. Neutralize remote controls, release temporary speed changes and prevent callbacks from firing twice.
- [x] Inject mismatched parry, critical, target, turn and reward histories. Show the first conflicting event. A later matching screen alone must not clear the conflict.
- [x] Verify the supported restart or reload path. Invalidate earlier grants and serials, restore the intended controller layout and verify both games agree before input resumes.

## Verification

Tested on the recovery changes over `6412e17`. All 853 regression checks passed. The integrated campaign test paused a jittered TLS connection for 650 ms in each of four phases. Both sides withdrew actions, corrections and pads. The same tickets finished after reconnecting traffic. The Lua tests held, repeated and dropped acknowledgments on each side and counted one continuation per side.

For example, after verified event 1 a mismatch at Rewards 2 remained visible through silence and later matching screens. This compares ordered reward markers, not inventory contents. Other injected conflicts included a different target, parry vs hit, the first critical roll, a QTE grade and 21 vs 17 final turns. The paired processes passed on clean and jittered links with an 800 ms interruption. The 600 ms link stayed paused with normal animation speed. A new matching load restored the three-seat layout after the conflict. A campaign stop requires restarting from the last good host save. These tests used simulated actors.

Run the delay and interruption scenarios in the test guide. Record the last agreed event, first divergent evidence, recovery action and post-recovery state. Include lost acknowledgments and previous-load traffic.

## Relevant files

- [NativeCoop/Session.cs](../../NativeCoop/Session.cs)
- [NativeCoop/Transitions.cs](../../NativeCoop/Transitions.cs)
- [NativeCoop/NetworkSimulation.cs](../../NativeCoop/NetworkSimulation.cs)
- [Formal/Coop/Campaign.lean](../../Formal/Coop/Campaign.lean)
- [NativeCoop.Tests/Testing.md](../../NativeCoop.Tests/Testing.md)
- [NativeCoop.Tests/NetworkSimulationTests.cs](../../NativeCoop.Tests/NetworkSimulationTests.cs)
