# T008 · Synchronize shared menu selection and confirmation

[Project plan](../project-management.md#task-list) · [Requirement R02](../project-management.md#requirements) · [Invariants I02, I03, I07](../project-management.md#invariants)

Keep both copies on the same selectable row through a full menu action. Start with an inventory page, then record which other choice screens need separate adapters.

## Acceptance checks

- [ ] Identify the screen, page, stable row identity, availability and selection revision. Exercise controller navigation, keyboard navigation and focus changes.
- [ ] Require host selection and matching guest evidence before accepting confirm, cancel or a nested choice. A guest-only keypress must not cause a shared action.
- [ ] Reproduce a dropped navigation input, a stale cursor and a changed option list. Check the actual highlight and enabled state in both private windows.

## Verification

Include a fixture where identical page IDs hide different highlighted rows. Record the visible selection and resulting action in both windows. Label local settings that intentionally remain independent.

## Relevant files

- [NativeCoop/Bridge/menu.lua](../../NativeCoop/Bridge/menu.lua)
- [NativeCoop/Bridge/encounter.lua](../../NativeCoop/Bridge/encounter.lua)
- [NativeCoop/State.cs](../../NativeCoop/State.cs)
- [Formal/Coop/SharedControl.lean](../../Formal/Coop/SharedControl.lean)
- [NativeCoop.Tests/MenuFixture.lua](../../NativeCoop.Tests/MenuFixture.lua)
