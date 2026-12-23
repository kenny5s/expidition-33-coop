# T012 · Extend the session to six connected PCs

[Project plan](../project-management.md#task-list) · [Requirement R07](../project-management.md#requirements) · [Invariants I01, I02, I03, I04, I07](../project-management.md#invariants)

Scale the host from one guest connection to multiple authenticated clients. The initial target is six PCs including the host, with controller counts tracked separately.

## Acceptance checks

- [x] Define capacity, optional password behavior, admission and departure. Bind grants, checkpoints and readiness to the current membership revision.
- [x] Replace two-party acknowledgments with per-peer evidence for each event. A duplicate from one peer cannot satisfy another peer's obligation. Define recovery for a stalled or departing peer.
- [x] Simulate two, three and six PCs with more controllers than PCs. Include direct host responses, guest-owned reactions seen by another guest, and a roster change while a cue is pending.

## Verification

### Campaign room in the player launcher at `7b89975`

[Host Room](../../NativeCoop/START-HERE.md#campaign-rooms-for-two-to-six-pcs) uses a separate v6 invitation. [RoomLobby](../../NativeCoop/RoomLobby.cs) enrolls every authenticated PC and confirms its private profile before the host captures anything. [RoomPlay](../../NativeCoop/RoomPlay.cs) shares one capture per load and one controller sample per poll. [RoomGate](../../NativeCoop/RoomGate.cs) checks each channel's latest decision before publishing a single host command. A missing reply holds the decision. A lost connection stops all links. Start a new room from the host campaign to recover.

[RoomView](../../NativeCoop/RoomView.cs) keeps the clock tickets for each guest. [RoomPlan](../../NativeCoop/RoomPlan.cs) projects another guest's response onto virtual P1 on observing PCs. The assigned controller remains physical only on the owning guest. Membership and assignments stay fixed after enrollment. A layout has either one pad per PC, two on the host, or two on each guest. Standard two-PC sessions retain the Team editor, shared P2 and individual defense.

[The launcher suite](../../NativeCoop.Tests/RoomLobbyTests.cs) exercised two, three and six PCs over loopback TLS with separate Lua save managers, delayed world confirmations and fresh files after a host reload. It tested rejected passwords, named controllers, withholding the final guest's receipts, per-screen HUD labels, an owner Perfect, a parry, an impact, and losing a guest. The [Lean model](../../Formal/Coop/RoomQueue.lean) checks ticket binding, owner projection and unanimity under the validator assumptions.

The first real run stopped when the host saw turn one and the guest was still initializing. Battle admission now waits for comparable turn and action samples and excludes moving initiative from stat equality. A repeat with two local Unreal instances and simulated delays of 40/80 ms ±15 ms verified the automatic checkpoint and index download, map, trial, battle, attack, guest Perfect and equal turn-two stats. This is partial live coverage. Three to six real games and real controllers remain unverified.

### Per-peer evidence in room-6

[RoomEvidence](../../NativeCoop/RoomEvidence.cs) binds the local epoch and loaded map before any response. Prepared inventory rows, battle entry, target selections, forced actions, victory, rewards and results require matching state evidence on every stream. The local check runs again before sending a commit to the game. The room compares a digest of the relevant observations to fit the frame limit. A matching digest only addresses what the adapter observed.

[AttackPrompt](../../NativeCoop/AttackPrompt.cs) uses a separate opening and ordered result, including actor, sequence, track, ordinal, timing and grant revision. The authenticated connection identifies the PC. Delayed reports retain their owner's local timing. One co-controller's expiry cannot discard a valid Perfect from another controller. All peers must acknowledge the result before the host consumes it. [RoomQueue](../../Formal/Coop/RoomQueue.lean) checks agreement and grade deadlines under its readback assumptions. The Lean comparison covered 252 grade vectors.

[RoomTests](../../NativeCoop.Tests/RoomTests.cs) and [RoomScriptTests](../../NativeCoop.Tests/RoomScriptTests.cs) exercised 2, 3 and 6 TLS endpoints. The final guest deliberately delayed verification. A separate three-endpoint test dropped a connection inside the first snapshot. Neither guest installed it. A conflicting critical result under one victory key prevented all commits. New enrollment installed both files on each guest. On disconnect or timeout, discard that session and create a fresh room with the intended members. The host retains the checkpoint.

These earlier checks used the protocol and Lua queue directly. The streaming launcher path is covered separately above.

### Earlier evidence

[RoomScript](../../NativeCoop/RoomScript.cs) now drives the production Lua queue for events that need only an identical local key. Each game must present the next local serial. The host must report its actual commit before requesting guest application. Each guest supplies its own advancing readback for application, verification and retirement. Only then can any controller resume. The host cannot start another decision or a reload during retirement. A mismatch or a timeout closes the room. Reconnect everyone to a new session from the host checkpoint.

[RoomQueue](../../Formal/Coop/RoomQueue.lean) proves the prerequisites for a completed retirement in a history of successful queue readbacks. Each guest application follows the host commit, each receipt occurs at most once and a missing guest prevents release. The identities and readback honesty are assumptions of this model.

[RoomScriptTests](../../NativeCoop.Tests/RoomScriptTests.cs) runs a separate Lua interpreter and clock per endpoint over authenticated loopback TLS. It holds the host commit and final guest retirement during a map arrival and queued zone. Local actions and completion callbacks each execute once. These tests first ran on `room-5`. At this stage the public lobby connected one guest. Multi-PC plans and evidence for target selection, inventory, QTEs, jumps and victory require their own adapters. The generic queue refuses those events.

[RoomDecisionExchange](../../NativeCoop/RoomDecisionExchange.cs) requires the game adapter on every peer to confirm each phase. Local verification leaves the old controller map intact. The host publishes a separate release with the complete decision identity after all receipts. During every roster edit, opening and result in the 2, 3 and 6 endpoint checks, the final guest paused before its verification reply. All other controllers stayed blocked. The release of an opening enables the corresponding defense only. An unrelated event cannot replace the pending response. These earlier checks used `room-4` with the two-PC launcher unchanged. [The playback barrier](../../NativeCoop/RoomCounter.cs) also carries a separate completion from every TLS stream for the same resolved defense. An unfinished sound on the final guest holds all participants past recovery. Duplicate releases, different track contents and unearned counters cannot produce a second action. The two-, three- and six-endpoint checks used simulated game adapters. Applying this to the rest of the actual gameplay stream remains open.

The enrolled session ID also scopes the guest decision receiver. A stale session, old load, skipped serial or repeated phase cannot advance it. Room tests compare every guest's resulting ownership and latency display with the host at each verified roster change. The controls remain unavailable while the edit is pending. To recover from a failed transfer, close the affected room and start a new one with the intended membership. Never shrink the set of required receipts mid-decision.

[RoomEnrollment](../../NativeCoop/RoomEnrollment.cs) now exchanges player names over the admitted TLS streams before any game can request a snapshot. Each PC receives a host-assigned number and the complete ordered controller list, checks its own ports, and echoes the roster. One missing reply keeps the connection unstarted. [RoomConnection](../../NativeCoop/RoomConnection.cs) consumes enrollment once and uses the same automatic startup call as the pair lobby. It switches away from checkpoint frames only after the last guest has received the host's confirmation. The 2, 3 and 6 endpoint checks repeat with a delayed final loader, then invalidate an unused counter during another host reload.

The pair lobby now starts the host through [CampaignRoom](../../NativeCoop/CampaignRoom.cs). [RoomTests](../../NativeCoop.Tests/RoomTests.cs) uses one, two or five guest TLS streams and one extra controller. The host shares one capture per load, then suppresses all completion headers until the slowest guest has confirmed. Startup and reload must install identical files everywhere. Unplugging a required controller or losing membership freezes a pending decision. Recreate the session after a disconnect. A stalled acknowledgment leaves the decision pending.

The additional room protocol uses a different build discriminator, optional passphrase after pinned TLS admission, and one sender identity per authenticated connection. [RoomChannel](../../NativeCoop/RoomChannel.cs) sends each proposed, applied and verified decision separately. Tests reorder the acknowledgments and send guest judgments to the host, then check the relayed outcome on every stream. The guest game adapters are simulated. At this stage the public lobby and real controller mapping allowed one guest PC and three controllers in total.

Check safety under delayed and reordered arrivals across peers, and progress when all required peers reply. Record each client's control owner and latency. Keep the two-PC compatibility policy explicit.

## Relevant files

- [Formal/LobbyDemo.lean](../../Formal/LobbyDemo.lean)
- [Formal/Coop/Room.lean](../../Formal/Coop/Room.lean)
- [Formal/Coop/Resolution.lean](../../Formal/Coop/Resolution.lean)
- [NativeCoop/Transport.cs](../../NativeCoop/Transport.cs)
- [NativeCoop/Lobby.cs](../../NativeCoop/Lobby.cs)
- [NativeCoop.Tests/PairedLobby.cs](../../NativeCoop.Tests/PairedLobby.cs)
