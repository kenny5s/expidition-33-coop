# T010 · Verify save isolation and mode changes

[Project plan](../project-management.md#task-list) · [Requirement R01](../project-management.md#requirements) · [Invariants I01, I07](../project-management.md#invariants)

Keep normal saves, private campaign progress and temporary guest data distinct. Verify the existing checkpoint flow and identify any missing backup behavior when switching modes.

## Acceptance checks

- [x] Use disposable slots and indices for two profiles. Verify a backup preserves both files before switching modes and that a same-mode reopen preserves earlier backups.
- [x] Exercise first import, continue, guest automatic load and host reload. Ordinary autosaves must not trigger a guest reload. Reject an ambiguous account or mismatched slot and index.
- [x] Interrupt transfer and launch, then recover. Compare the original files and overlay paths before and after cleanup. Document which copy owns the next session.

## Verification

The private solo switch following `57cd622` uses [mode receipts](../../NativeCoop/CampaignArchive.cs). Importing a normal slot creates a verified solo backup. **Campaign → 4** creates a fresh private solo profile from the last confirmed host copy and preserves the multiplayer pair. **1** switches back to hosting. The confirmed private run owns continuation. Opening the same mode again retains earlier backups. Normal Steam play stays separate.

831 checks passed with disposable save data, including two accounts, a changed index, wrong slot selection, a launch interrupted before confirmation, failure between slot and index writes, lost transfer bytes, retry, guest load and subsequent host reloads. A partial second block left the previous pair untouched. Fresh transfer of another image succeeded and still required both load acknowledgments. The full and small ZIP installation checks left both Steam fixtures unchanged.

On Steam build 23765773, [Solo](../../NativeCoop.Tests/Testing.md#automated-windows-test-without-a-mount) loaded a fresh copy of the private tower campaign, verified its backup and previous source before and after loading, then confirmed the new continuation. The other instance stayed at its title. Both processes exited, the bridge was restored and the junction removed. No private data is checked in. File equivalence checks bind a captured pair. The game checks the selected slot name. The launcher cannot prove the internal consistency of arbitrary preexisting opaque save data.

Use synthetic profiles for interruption tests. For a private runtime check, record only anonymized outcomes and file equivalence. Keep actual saves and account identifiers out of task folders.

## Relevant files

- [NativeCoop/START-HERE.md](../../NativeCoop/START-HERE.md)
- [NativeCoop/CampaignGame.cs](../../NativeCoop/CampaignGame.cs)
- [NativeCoop/CampaignLink.cs](../../NativeCoop/CampaignLink.cs)
- [Formal/Coop/Profiles.lean](../../Formal/Coop/Profiles.lean)
- [NativeCoop.Tests/CampaignTests.cs](../../NativeCoop.Tests/CampaignTests.cs)
- [NativeCoop.Tests/Test-Overlay.ps1](../../NativeCoop.Tests/Test-Overlay.ps1)
