# T016 · Keep exploration smooth across a transition

[Project plan](../project-management.md#task-list) · [Requirement R02](../project-management.md#requirements) · [Invariants I02, I03, I07](../project-management.md#invariants)

Keep the shared leader responsive during exploration without letting local movement start a battle, map change or interaction ahead of host agreement.

## Acceptance checks

- [x] Measure guest position and camera corrections on the same route with clean, jittered and interrupted delivery. Reproduce visible pulls near a trigger.
- [x] Check stale corrections after a reload, map change or menu transition. Ensure movement cannot authorize an interaction, first strike or encounter.
- [x] Compare smoothing changes on the same route. Keep any prediction bounded to reversible movement. Do not rewind a committed trigger, battle or save.

## Verification

The stop correction after `5040900` was tested by [the route fixture](../../NativeCoop.Tests/ExplorationRoute.cs) with the production predictor, Lua correction, contact predicate and enemy entry adapter. The simulated leader dashes 15 m, stops at an encounter and turns the camera across the ±180° boundary. Both versions use the same 50 ms input and delivery schedule. The interruption queues packets and releases the held stick. Settling requires both position within 12 cm and camera yaw within 0.5°. Each run blocked contact until host authorization, then admitted exactly one transition.

| Delivery | Peak drift in both runs | Peak pull after stop, before → after | Peak camera step | Settling time in both runs |
| --- | ---: | ---: | ---: | ---: |
| Clean | 14.45 cm | 3.61 → 3.61 cm | 12° | 600 ms |
| Jitter | 220 cm | 30 → 20 cm | 12° | 1,300 ms |
| Interrupted | 416.88 cm | 30 → 30 cm | 12° | 2,000 ms |

The original experiment capped all projection at 75 cm and took 200 ms longer after the interruption. The selected approach only softens a recent reverse correction after stopping. The bridge invalidates pending corrections across shared screens, missing frames and scripted transitions. 841 checks passed, including stale menu, controller, map and same-map reload cases. `lake build Coop.Relay` checked the ideal whole-centimetre bound for a stationary sample. Real movement between polls can still reach the normal 30 cm limit. These are simulated measurements, not live player ratings.

Record observed drift, correction magnitude and time to settle, plus whether each crossing produced exactly one authorized transition. Use shared input traces for comparisons.

## Relevant files

- [NativeCoop/Bridge/sync.lua](../../NativeCoop/Bridge/sync.lua)
- [NativeCoop/Bridge/encounter.lua](../../NativeCoop/Bridge/encounter.lua)
- [NativeCoop/State.cs](../../NativeCoop/State.cs)
- [NativeCoop/Session.cs](../../NativeCoop/Session.cs)
- [NativeCoop.Tests/EncounterTests.cs](../../NativeCoop.Tests/EncounterTests.cs)
