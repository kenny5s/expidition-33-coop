# T012 · Extend the session to six connected PCs

[Project plan](../project-management.md#task-list) · [Requirement R07](../project-management.md#requirements) · [Invariants I01, I02, I03, I04, I07](../project-management.md#invariants)

Scale the host from one guest connection to multiple authenticated clients. The initial target is six PCs including the host, with controller counts tracked separately.

## Acceptance checks

- [x] Define capacity, optional password behavior, admission and departure. Bind grants, checkpoints and readiness to the current membership revision.
- [ ] Replace two-party acknowledgments with per-peer evidence for each event. A duplicate from one peer cannot satisfy another peer's obligation. Define recovery for a stalled or departing peer.
- [x] Simulate two, three and six PCs with more controllers than PCs. Include direct host responses, guest-owned reactions seen by another guest, and a roster change while a cue is pending.

## Verification

[RoomScript](../../NativeCoop/RoomScript.cs) now drives the production Lua queue for events that need only an identical local key. Each game must present the next local serial. The host must report its actual commit before requesting guest application. Each guest supplies its own advancing readback for application, verification and retirement. Only then can any controller resume. The host cannot start another decision or a reload during retirement. A mismatch or a timeout closes the room. Reconnect everyone to a new session from the host checkpoint.

[RoomQueue](../../Formal/Coop/RoomQueue.lean) proves the prerequisites for a completed retirement in a history of successful queue readbacks. Each guest application follows the host commit, each receipt occurs at most once and a missing guest prevents release. The identities and readback honesty are assumptions of this model.

[RoomScriptTests](../../NativeCoop.Tests/RoomScriptTests.cs) runs a separate Lua interpreter and clock per endpoint over authenticated loopback TLS. It holds the host commit and final guest retirement during a map arrival and queued zone. Local actions and completion callbacks each execute once. The additional protocol is now `room-5`. The public lobby still connects one guest. Multi-PC plans and evidence for target selection, inventory, QTEs, jumps and victory require their own adapters. The generic queue refuses those events.

[RoomDecisionExchange](../../NativeCoop/RoomDecisionExchange.cs) requires the game adapter on every peer to confirm each phase. Local verification leaves the old controller map intact. The host publishes a separate release with the complete decision identity after all receipts. During every roster edit, opening and result in the 2, 3 and 6 endpoint checks, the final guest paused before its verification reply. All other controllers stayed blocked. The release of an opening enables the corresponding defense only. An unrelated event cannot replace the pending response. These earlier checks used `room-4` with the two-PC launcher unchanged. [The playback barrier](../../NativeCoop/RoomCounter.cs) also carries a separate completion from every TLS stream for the same resolved defense. An unfinished sound on the final guest holds all participants past recovery. Duplicate releases, different track contents and unearned counters cannot produce a second action. The two-, three- and six-endpoint checks used simulated game adapters. Applying this to the rest of the actual gameplay stream remains open.

The enrolled session ID also scopes the guest decision receiver. A stale session, old load, skipped serial or repeated phase cannot advance it. Room tests compare every guest's resulting ownership and latency display with the host at each verified roster change. The controls remain unavailable while the edit is pending. To recover from a failed transfer, close the affected room and start a new one with the intended membership. Never shrink the set of required receipts mid-decision.

[RoomEnrollment](../../NativeCoop/RoomEnrollment.cs) now exchanges player names over the admitted TLS streams before any game can request a snapshot. Each PC receives a host-assigned number and the complete ordered controller list, checks its own ports, and echoes the roster. One missing reply keeps the connection unstarted. [RoomConnection](../../NativeCoop/RoomConnection.cs) consumes enrollment once and uses the same automatic startup call as the pair lobby. It switches away from checkpoint frames only after the last guest has received the host's confirmation. The 2, 3 and 6 endpoint checks repeat with a delayed final loader, then invalidate an unused counter during another host reload.

The pair lobby now starts the host through [CampaignRoom](../../NativeCoop/CampaignRoom.cs). [RoomTests](../../NativeCoop.Tests/RoomTests.cs) uses one, two or five guest TLS streams and one extra controller. The host shares one capture per load, then suppresses all completion headers until the slowest guest has confirmed. Startup and reload must install identical files everywhere. Unplugging a required controller or losing membership freezes a pending decision. Recreate the session after a disconnect. A stalled acknowledgment leaves the decision pending.

The additional room protocol uses a different build discriminator, optional passphrase after pinned TLS admission, and one sender identity per authenticated connection. [RoomChannel](../../NativeCoop/RoomChannel.cs) sends each proposed, applied and verified decision separately. Tests reorder the acknowledgments and send guest judgments to the host, then check the relayed outcome on every stream. The guest game adapters are simulated. The public lobby and real controller mapping still have one guest PC and three controllers in total.

Check safety under delayed and reordered arrivals across peers, and progress when all required peers reply. Record each client's control owner and latency. Keep the two-PC compatibility policy explicit.

## Relevant files

- [Formal/LobbyDemo.lean](../../Formal/LobbyDemo.lean)
- [Formal/Coop/Room.lean](../../Formal/Coop/Room.lean)
- [Formal/Coop/Resolution.lean](../../Formal/Coop/Resolution.lean)
- [NativeCoop/Transport.cs](../../NativeCoop/Transport.cs)
- [NativeCoop/Lobby.cs](../../NativeCoop/Lobby.cs)
- [NativeCoop.Tests/PairedLobby.cs](../../NativeCoop.Tests/PairedLobby.cs)
