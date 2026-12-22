# T017 · Download the host checkpoint at session start

[Project plan](../project-management.md#task-list) · [Requirement R01](../project-management.md#requirements) · [Invariants I01, I03, I07](../project-management.md#invariants)

Start every private campaign with the host's current checkpoint. Disclose automatic sharing before the host copies the invite. Independent-save sessions and private solo play stay separate.

## Acceptance checks

- [x] Opening the lobby alone sends no data. An authenticated campaign connection with a completed roster starts one load without a second menu command.
- [x] An empty guest receives the selected slot and its index. Check their bytes against the private host snapshot. A wrong profile or a repeated start cannot issue a second transfer.
- [x] Keep gameplay disarmed through a one-sided completion. Confirm startup with two private game instances and allow later host reloads through the existing path.

## Verification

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
