# T002 · Verify the combat hooks in Unreal

[Project plan](../project-management.md#task-list) · [Requirement R03](../project-management.md#requirements) · [Invariants I02, I03, I04, I05](../project-management.md#invariants)

Check whether the reviewed output parameters and candidate arrays are writable at the expected point in the actual Unreal call stack. Use isolated private profiles for both copies.

## Acceptance checks

- [ ] Capture a forced auto-attack with multiple eligible targets and a queued skill. Check that the queue survives the wait, priority is preserved, both copies select the same target and only one action executes.
- [ ] Exercise a player-owned skill with the owner on each side. Record Perfect, ordinary success, failed press and real expiry. Delay one grade across a due effect key.
- [ ] Check matching serials and ordered outcomes on both sides. Confirm no early key removal or double effect, and no leaked pause after recovery. Record any unreachable scenario as untested.

## Verification

Steam build 23765773 with the original co-op mod v0.9.6 and the private bridge based on `bfb7476`. The [unattended launcher](../../NativeCoop.Tests/Testing.md#automated-windows-test-without-a-mount) verified 39 runtime files, two separate title screens and separate profile handshakes. The first trial exposed a missing output argument on the real `HasForcedAutoAttack` hook. The bridge now re-reads the pure predicate under a reentry guard. The retry reached Verso on turn 1 on both sides. Lean checked map arrival, trial selection and battle entry in order. Both test processes closed, the bridge was restored and the junction detached.

The trial stopped before the first player choice. It did not exercise a positive forced action, queue mutation, QTE or enemy hit. Those checks remain open.

Record the game and mod builds, scenario, first differing callback if any, and a sanitized summary of both traces. Keep raw traces local. A post-dispatch warning alone cannot establish prevention.

## Relevant files

- [NativeCoop/Bridge/transitions.lua](../../NativeCoop/Bridge/transitions.lua)
- [NativeCoop.Tests/Testing.md](../../NativeCoop.Tests/Testing.md)
- [Formal/Tracing.md](../../Formal/Tracing.md)
- [Formal/CheckTransitions.lean](../../Formal/CheckTransitions.lean)
