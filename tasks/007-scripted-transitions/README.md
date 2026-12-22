# T007 · Find and gate the next scripted transition

[Project plan](../project-management.md#task-list) · [Requirement R02](../project-management.md#requirements) · [Invariants I02, I03, I07](../project-management.md#invariants)

Expand host authority beyond the reviewed tower, trigger and ordinary encounter paths. Start with one direct travel or cinematic path that can currently run before agreement.

## Acceptance checks

- [ ] Classify the selected caller and every branch from trigger to its first irreversible effect. Mark what is already mutated at the proposed hold point.
- [ ] Bind a local continuation before the effect. Check world, load, destination and serial again on release. Reject a stale command after world replacement.
- [ ] Verify the new arrival and nested events. Record paths that can only be observed after dispatch and identify the next uncovered family.

## Verification

Add the caller and build to a coverage note, a regression that reproduces the early transition, and a positive once-only release case. Extend the extracted graph check where the script is available.

## Relevant files

- [Tools/TransitionAtlas/README.md](../../Tools/TransitionAtlas/README.md)
- [NativeCoop/Bridge/transitions.lua](../../NativeCoop/Bridge/transitions.lua)
- [NativeCoop/Bridge/encounter.lua](../../NativeCoop/Bridge/encounter.lua)
- [NativeCoop/Transitions.cs](../../NativeCoop/Transitions.cs)
- [NativeCoop.Tests/EncounterTests.cs](../../NativeCoop.Tests/EncounterTests.cs)
