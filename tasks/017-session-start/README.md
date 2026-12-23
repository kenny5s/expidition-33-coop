# T017 · Download the host checkpoint at session start

[Project plan](../project-management.md#task-list) · [Requirement R01](../project-management.md#requirements) · [Invariants I01, I03, I07](../project-management.md#invariants)

Start every private campaign with the host's current checkpoint. Disclose automatic sharing before the host copies the invite. Independent-save sessions and private solo play stay separate.

## Acceptance checks

- [x] Opening the lobby alone sends no data. An authenticated campaign connection with a completed roster starts one load without a second menu command.
- [x] An empty guest receives the selected slot and its index. Check their bytes against the private host snapshot. A wrong profile or a repeated start cannot issue a second transfer.
- [x] Keep gameplay disarmed through a one-sided completion. Confirm startup with two private game instances and allow later host reloads through the existing path.

## Verification

A [complete automated private trial](../014-two-pc-trial/README.md#complete-automated-trial-on-one-pc) checked both the initial transfer and a different post-victory save. The host's normal reload handler ran after synchronized exploration. The guest read both newly installed files back from its private profile, and both reports agreed through the second control grant. The [room gate](../../NativeCoop/RoomGate.cs) recognizes the same-map reload notification from the last granted world only at the immediately following load. Each guest must agree on the original source, destination and spawn tag. The next scripted event must confirm the new map before controls can resume.

[CampaignReport](../../NativeCoop/CampaignReport.cs) records the validated envelope digest only on a transition to joint readiness. The offline `check-loads` comparison verifies the build, controller layout and consecutive confirmed loads. Both real games reported the same transfer for a guest-owned Follow Up trial. The lobby regression verifies different digests for the first checkpoint and changed host reload, with agreement across PCs on both. The negative tests cover missing, duplicate, changed, wrong-role and truncated reports.

In [RoomTests](../../NativeCoop.Tests/RoomTests.cs), the third TLS endpoint disconnected during transfer. Neither guest installed a partial checkpoint. Fresh enrollment installed both files for each guest from the same preserved host snapshot. One guest then reported a different critical result under the same victory key. No game was allowed to commit. A new enrollment downloaded both files again.

The integrated campaign test encountered a Windows sharing violation in the simulated guest's order reader while the host published a load. It now permits replacement, like the two-game driver, and treats a brief sharing conflict as an empty sample. The Lua profile probe retries when its first poll sees no order. A test starts each probe with an absent order and checks that no status or load is produced until the order appears.

During private checkpoint tests, two games exited unexpectedly during launch or load. The logs did not identify a cause. The bridge now suppresses world reads from the instant it requests a load through the post-travel callback, including the gap before the engine's pre-travel hook. The fixture checks the full interval. In the next private two-instance test both copies loaded and agreed on the first two damage outcomes, then stopped safely on a turn approval timeout. This confirms the guarded load path without establishing the cause of the earlier exits.

A Windows sharing conflict on an isolated dual run stopped the test driver as the guest's campaign order changed. The driver now opens a read-only handle that permits replacement. The publisher waits at most ten 10 ms intervals on a sharing conflict when renaming the already flushed campaign order. A persistent lock leaves the previous order intact. An unavailable order never confirms a load. This retry does not apply to save files or bypass the two-file comparison.

On the campaign-5 changes over `8d41f2b`, the two real Steam games confirmed their profiles and the same roles. The guest began with an empty slot and installed a byte-identical slot and index before either game reached Live. The dual driver staggered the loads by 15 seconds. Both reached Clea’s Tower and matched turn two after guest P2 performed Follow Up. Both closed and the harness removed its private content link. The initial trace check expected two damage notifications. [The corrected check](../002-live-combat-guards/README.md) verifies the observed noncritical branch as well.

Both versions of the Windows overlay ZIP passed the disposable installation checks. Both PCs must update together. The automated local test uses a private runtime directory and requires no system mount. The player ZIP includes [Campaign-NoMount.cmd](../../NativeCoop/START-HERE.md#campaign-without-a-system-mount) for Steam installations with the original mod already present. The regular overlay still needs Windows approval. Both private launcher builds confirmed guest input settings in the fresh folder with no campaign checkpoint present before joining. The small ZIP test used a path with spaces.

[CampaignAdmission](../../NativeCoop/CampaignAdmission.cs) checks both private profiles again after exchanging players. In campaign protocol 5 the guest confirms the ordered roster on its authenticated connection. The host waits for every confirmation before capturing a checkpoint for transfer. A guest whose marker disappeared during the delayed handshake prevented capture and could connect to the same listener after recovery. The launcher still checks the local profile again before installation and world acknowledgment.

[CampaignRoom](../../Formal/Coop/CampaignRoom.lean) proves `admission_requires_every_profile` for one to five guests. The Lean and C# checks compare all 254 combinations of host status and guest confirmations from zero to six guest streams. Profile checks rely on each local game reporting honestly.

The isolated two-game test on `aa5bbef` repeated the empty guest installation and verified the byte comparison. The assigned guest earned a Perfect on Follow Up with 40/80 ms simulated delay and ±15 ms jitter. Both games reached turn two. After normal exit and private cleanup, Lean checked all five transitions and a single dispatch of the pending skill effect on both instances’ logs.

The room test uses the real enrollment and transfer code across all TLS connections. There is no manual startup trigger in the test. Every confirmed roster requests the first capture exactly once, even with duplicate names. A guest cannot start a second transfer with the same enrollment. The release check also requires all clients to have processed the last host acknowledgment before changing the type of the next network frame.

The follow-up profile checks require Unreal's own input settings marker even when Steam reports the active account. The host cannot capture a slot before connection. The guest checks the active private folder again after download and both peers check it before acknowledging the world. Negative controls cover a missing marker and a second account appearing between download and installation. The latter leaves the first installed pair unchanged, writes no save to the new folder and issues no second load.

Repeat on `d6ffaca` with Steam 23765773 and 40/80 ms simulated delay, ±15 ms jitter, seed 42. A fresh guest received byte-identical copies of both files. The host waited for the guest before both reported `Level_Side_CleasTower@1`. Both reached the second combat turn. Lean accepted the five transition records. The test restored the bridge and detached the temporary content junction.

[CampaignRoom](../../NativeCoop/CampaignRoom.cs) now supplies the pair lobby and a test with up to five guest connections. [The Lean room proof](../../Formal/Coop/CampaignRoom.lean) extends the per-link theorem to a fixed roster. The host withholds every completion header until all guests have confirmed the current load. [RoomTests](../../NativeCoop.Tests/RoomTests.cs) checks the slow-guest condition on every individual connection, including during reload. This is a group transfer test. See [T012](../012-multiple-clients/README.md) for remaining multi-PC gameplay work.

The changes over `9870dd0` start campaign load 1 after authenticated roster exchange and a fresh local isolation check. Both peers require the updated campaign build. [The player guide](../../NativeCoop/START-HERE.md) and the launcher disclose sharing before an invite is copied.

Lean 4.24 checked `startup_disarmed` with the existing ready-agreement proof. The 868 regression checks include a profile change during the handshake, a duplicate start, guest-only join, refused solo sharing, exact initial and reload images, a delayed guest and interruption. On Steam 23765773 the two-instance driver connected two fresh private profiles without issuing a menu load. The empty guest received the exact host slot and index. Both games entered Clea's Tower on load 1 and reached live control. A later inventory probe failed independently. Both games closed, the bridge was restored and the junction detached. The test used loopback on one machine. [T014](../014-two-pc-trial/README.md) covers the physical network.

The dual-instance test must start directly after both sides connect. Assert the guest starts with an empty slot and compare both transferred files at the load command. Confirm both games report the same map and campaign load.

## Relevant files

- [Campaign startup](../../NativeCoop/Lobby.cs)
- [Private profile and installation](../../NativeCoop/CampaignGame.cs)
- [Transfer protocol](../../NativeCoop/CampaignLink.cs)
- [Session model](../../Formal/Coop/Campaign.lean)
- [Two-game driver](../../NativeCoop.Tests/DualLive.cs)
- [Campaign regressions](../../NativeCoop.Tests/CampaignTests.cs)
