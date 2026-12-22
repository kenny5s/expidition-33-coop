# T007 · Find and gate the next scripted transition

[Project plan](../project-management.md#task-list) · [Requirement R02](../project-management.md#requirements) · [Invariants I02, I03, I07](../project-management.md#invariants)

Expand host authority beyond the reviewed tower, trigger and ordinary encounter paths. Start with one direct travel or cinematic path that can currently run before agreement.

## Acceptance checks

- [x] Classify the selected caller and every branch from trigger to its first irreversible effect. Mark what is already mutated at the proposed hold point.
- [x] Bind a local continuation before the effect. Check world, load, destination and serial again on release. Reject a stale command after world replacement.
- [x] Verify the new arrival and nested events. Record paths that can only be observed after dispatch and identify the next uncovered family.

## Verification

Changes over `260a8ad` cover the base map teleport point on Steam build 23765773. The [focused scan](../../Tools/TransitionAtlas/README.md) read 27 packages and 474 functions. It verified 32 branch assignments, both overlap outcomes and a mutation that dispatches a failure wrapper when only the first guard is held. [The branch notes](../../NativeCoop/TRANSITIONS.md#base-map-teleport-point) list earlier condition and platform calls, the late missing-row failure and unsupported travel families.

Lean built `Coop.Transitions`. Its portal theorem requires a current local admission for either effect. All 858 regression checks passed. Simulated host and guest released once, kept the nested named-travel evidence through world replacement and observed map arrival. Negative cases covered changed target, tag, eligibility, load, fallback, overlap and stale approval. This is script and simulation evidence. A real crossing still needs to confirm UE4SS supplies both outputs.

Add the caller and build to a coverage note, a regression that reproduces the early transition, and a positive once-only release case. Extend the extracted graph check where the script is available.

## Relevant files

- [Tools/TransitionAtlas/README.md](../../Tools/TransitionAtlas/README.md)
- [NativeCoop/Bridge/transitions.lua](../../NativeCoop/Bridge/transitions.lua)
- [NativeCoop/Bridge/encounter.lua](../../NativeCoop/Bridge/encounter.lua)
- [NativeCoop/Transitions.cs](../../NativeCoop/Transitions.cs)
- [NativeCoop.Tests/EncounterTests.cs](../../NativeCoop.Tests/EncounterTests.cs)
