# T008 · Synchronize shared menu selection and confirmation

[Project plan](../project-management.md#task-list) · [Requirement R02](../project-management.md#requirements) · [Invariants I02, I03, I07](../project-management.md#invariants)

Keep both copies on the same selectable row through a full menu action. Start with an inventory page, then record which other choice screens need separate adapters.

## Acceptance checks

- [x] Identify the screen, page, stable row identity, availability and selection revision. Exercise controller navigation, keyboard navigation and focus changes.
- [x] Require host selection and matching guest evidence before accepting confirm, cancel or a nested choice. A guest-only keypress must not cause a shared action.
- [x] Reproduce a dropped navigation input, a stale cursor and a changed option list. Check the actual highlight and enabled state in both private windows.

## Verification

On Steam 23765773, two isolated games initially disagreed on the second of 88 items after a verified identical save download. The bridge built on `20237c0` now orders the initial Items list by local definition ID. It reports the real focused button, its enabled state and the ordered list fingerprint. Only a fresh host revision can request a local item. Both games recheck the evidence before the native action.

The [inventory test](../../NativeCoop.Tests/Testing.md#automated-windows-test-without-a-mount) entered Items and changed selection only on the host. Both native lists highlighted Abysseram, then Algueron. Both returned to the overview on the host Back edge. Lean checked all six tickets and rejected an edited capture with the wrong guest ordinal. Earlier runs exposed lost focus and a crash during simultaneous loading. The one-GPU fixture staggers map loads.

The Lua tests exercise keyboard Back, controller Confirm, an unapproved guest key, a lost focus update, stale revisions, changed availability and reordered entries. These inputs are simulated. The live test used a scripted host input and native button observations. Physical controls and the native Edit destination still need live coverage. Sorting and filtering, Weapons, Pictos, formation and save-point choices need their own adapters. Pause and system settings remain independent.

Include a fixture where identical page IDs hide different highlighted rows. Record the visible selection and resulting action in both windows. Label local settings that intentionally remain independent.

## Relevant files

- [NativeCoop/Bridge/menu.lua](../../NativeCoop/Bridge/menu.lua)
- [NativeCoop/Bridge/encounter.lua](../../NativeCoop/Bridge/encounter.lua)
- [NativeCoop/State.cs](../../NativeCoop/State.cs)
- [Formal/Coop/SharedControl.lean](../../Formal/Coop/SharedControl.lean)
- [NativeCoop.Tests/MenuFixture.lua](../../NativeCoop.Tests/MenuFixture.lua)
