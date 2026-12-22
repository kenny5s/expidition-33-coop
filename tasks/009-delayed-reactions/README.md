# T009 · Present late reactions without visible rollback

[Project plan](../project-management.md#task-list) · [Requirement R05](../project-management.md#requirements) · [Invariants I04, I05, I06](../project-management.md#invariants)

Keep parry and dodge timing predictable for the responding player. Allow spectators to see and hear late outcomes without rewinding an attack or replaying gameplay effects.

## Acceptance checks

- [ ] Measure recent latency and jitter before a sequence. Pick an on-time or delayed presentation for each remote track. Test a sudden spike after a prompt opens.
- [ ] Replay late parries, dodges, jumps and impacts in beat order. Align reactions to the same hit across characters. Compare original speed with fitting to a configurable playback duration.
- [ ] Test recovery slowdown only outside active input windows. Release a synchronized counter after outcomes settle and required presentation completes. Verify a death or revive appears once.

## Verification

[PresentationTests](../../NativeCoop.Tests/PresentationTests.cs) checks 32 RTT samples, frozen p90, a mid-window spike and three viewing directions. A spectator with p90 of 780 ms gets a 120 ms lead and 300 ms of recovery after a 600 ms sequence. Six characters share four presentation times at 1020, 1170, 1320 and 1470 ms, or 1020, 1095, 1170 and 1245 ms fitted to 300 ms. Each cue is consumed once, including death and revival. The counter gate requires an earned result and every viewer’s completion after its own plan.

This is an event schedule and pollable output. Native animation, sound and recovery playback need live integration and audiovisual checks.

Record beat timestamps, visible waits, audio and time to counter. Compare host viewing guest, guest viewing host and simulated guest-to-guest cases. Confirm that visual delay never delays a required gameplay effect.

## Relevant files

- [Formal/Coop/Presentation.lean](../../Formal/Coop/Presentation.lean)
- [Formal/Coop/Deadline.lean](../../Formal/Coop/Deadline.lean)
- [Formal/Coop/Shadow.lean](../../Formal/Coop/Shadow.lean)
- [NativeCoop/Shadow.cs](../../NativeCoop/Shadow.cs)
- [NativeCoop/Bridge/battle.lua](../../NativeCoop/Bridge/battle.lua)
