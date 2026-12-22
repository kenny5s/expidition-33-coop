# T009 · Present late reactions without visible rollback

[Project plan](../project-management.md#task-list) · [Requirement R05](../project-management.md#requirements) · [Invariants I04, I05, I06](../project-management.md#invariants)

Keep parry and dodge timing predictable for the responding player. Allow spectators to see and hear late outcomes without rewinding an attack or replaying gameplay effects.

## Acceptance checks

- [ ] Measure recent latency and jitter before a sequence. Pick an on-time or delayed presentation for each remote track. Test a sudden spike after a prompt opens.
- [ ] Replay late parries, dodges, jumps and impacts in beat order. Align reactions to the same hit across characters. Compare original speed with fitting to a configurable playback duration.
- [ ] Test recovery slowdown only outside active input windows. Release a synchronized counter after outcomes settle and required presentation completes. Verify a death or revive appears once.

## Verification

Record beat timestamps, visible waits, audio and time to counter. Compare host viewing guest, guest viewing host and simulated guest-to-guest cases. Confirm that visual delay never delays a required gameplay effect.

## Relevant files

- [Formal/Coop/Presentation.lean](../../Formal/Coop/Presentation.lean)
- [Formal/Coop/Deadline.lean](../../Formal/Coop/Deadline.lean)
- [Formal/Coop/Shadow.lean](../../Formal/Coop/Shadow.lean)
- [NativeCoop/Shadow.cs](../../NativeCoop/Shadow.cs)
- [NativeCoop/Bridge/battle.lua](../../NativeCoop/Bridge/battle.lua)
