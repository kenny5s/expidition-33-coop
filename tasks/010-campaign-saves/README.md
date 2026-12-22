# T010 · Verify save isolation and mode changes

[Project plan](../project-management.md#task-list) · [Requirement R01](../project-management.md#requirements) · [Invariants I01, I07](../project-management.md#invariants)

Keep normal saves, private campaign progress and temporary guest data distinct. Verify the existing checkpoint flow and identify any missing backup behavior when switching modes.

## Acceptance checks

- [ ] Use disposable slots and indices for two profiles. Verify a backup preserves both files before switching modes and that a same-mode reopen preserves earlier backups.
- [ ] Exercise first import, continue, guest automatic load and host reload. Ordinary autosaves must not trigger a guest reload. Reject an ambiguous account or mismatched slot and index.
- [ ] Interrupt transfer and launch, then recover. Compare the original files and overlay paths before and after cleanup. Document which copy owns the next session.

## Verification

Use synthetic profiles for interruption tests. For a private runtime check, record only anonymized outcomes and file equivalence. Keep actual saves and account identifiers out of task folders.

## Relevant files

- [NativeCoop/START-HERE.md](../../NativeCoop/START-HERE.md)
- [NativeCoop/CampaignGame.cs](../../NativeCoop/CampaignGame.cs)
- [NativeCoop/CampaignLink.cs](../../NativeCoop/CampaignLink.cs)
- [Formal/Coop/Profiles.lean](../../Formal/Coop/Profiles.lean)
- [NativeCoop.Tests/CampaignTests.cs](../../NativeCoop.Tests/CampaignTests.cs)
- [NativeCoop.Tests/Test-Overlay.ps1](../../NativeCoop.Tests/Test-Overlay.ps1)
