# T002 · Verify the combat hooks in Unreal

[Project plan](../project-management.md#task-list) · [Requirement R03](../project-management.md#requirements) · [Invariants I02, I03, I04, I05](../project-management.md#invariants)

Check whether the reviewed output parameters and candidate arrays are writable at the expected point in the actual Unreal call stack. Use isolated private profiles for both copies.

## Acceptance checks

- [ ] Capture a forced auto-attack with multiple eligible targets and a queued skill. Check that the queue survives the wait, priority is preserved, both copies select the same target and only one action executes.
- [ ] Exercise a player-owned skill with the owner on each side. Record Perfect, ordinary success, failed press and real expiry. Delay one grade across a due effect key.
- [ ] Check matching serials and ordered outcomes on both sides. Confirm no early key removal or double effect, and no leaked pause after recovery. Record any unreachable scenario as untested.

## Verification

Record the game and mod builds, scenario, first differing callback if any, and a sanitized summary of both traces. Keep raw traces local. A post-dispatch warning alone cannot establish prevention.

## Relevant files

- [NativeCoop/Bridge/transitions.lua](../../NativeCoop/Bridge/transitions.lua)
- [NativeCoop.Tests/Testing.md](../../NativeCoop.Tests/Testing.md)
- [Formal/Tracing.md](../../Formal/Tracing.md)
- [Formal/CheckTransitions.lean](../../Formal/CheckTransitions.lean)
