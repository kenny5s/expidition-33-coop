# T011 · Assign named controllers to characters and Party

[Project plan](../project-management.md#task-list) · [Requirement R06](../project-management.md#requirements) · [Invariants I02, I04, I07](../project-management.md#invariants)

Extend named controller slots to persistent character and Party assignments. Keep the active player and latency visible during supported turns and reactions.

## Acceptance checks

- [x] Allow each controller to join, enter its own name and take zero or more assignments. Test a duplicate display name without changing who owns the input.
- [ ] Allow shared control of a character or Party only among controllers on one PC. Support a host policy for locked characters and keep unavailable assignments dormant.
- [x] Exercise an in-game edit, party reorder and controller loss. Refresh the HUD and roster revision together. Reject stale input using the previous assignment.

## Verification

On the campaign-6 changes over `79f8f19`, two isolated Steam instances at Clea’s Tower with 40/80 ms simulated delay and ±15 ms jitter verified the initial host download, then the host triggered the overview's two keyboard actions through the test driver. Both native labels showed Verso changing from Follow slot to P1 (revision 1), P2 (revision 2), then Party to P2 (revision 3). After selecting the same second entry of 88 items and returning, both retained Verso and Party on P2. Lean verified all nine ordered events and the widget readbacks with `CheckTransitions.lean --roles`. Both processes exited normally and the private link was removed. An earlier attempt crashed during map load. Another exposed a transient read conflict on the campaign mailbox, now covered by [T017](../017-session-start/README.md).

[CampaignRoles](../../NativeCoop/CampaignRoles.cs) checks the previous snapshot on both games. [SharedControl](../../Formal/Coop/SharedControl.lean) proves the modeled edit requires host navigation, the same overview and both verifications. Neither a repeated request nor an earlier assignment can grant input after a revision change. An automated TLS pair test removed P2, observed both controls go neutral, then waited for a fresh device revision before resuming. The controller loss and party reorder used simulated devices. No physical thumbstick was pressed in the Steam run.

The multi-PC protocol now sends an ordered party, exact port assignments, locked reserves, defense mode and a latency sample in one [roster snapshot](../../NativeCoop/RoomRoster.cs). In the two, three and six endpoint tests, guests checked the session, load and next decision number, withheld readiness during the edit and switched HUD labels at verification. After a reorder both guest ports owned Verso. After one disconnected only the other retained control. The test used simulated game adapters.

On `d6ffaca`, the two live Unreal instances agreed on `R111.000020`. All positions defaulted to P1 and only Verso was assigned to guest P2. The guest earned Perfect on Perfect Recovery and the host applied that grade. Both advanced to turn two with 40/80 ms simulated delay and ±15 ms jitter. This test used the lobby assignment before the fight.

The current lobby exposes **Players → Character Roles**. The host cycles one controller or Follow slot for each of six character names, separately from Party defense. A selected character takes priority over the position whenever present. Tests cover a guest binding to Verso, a reorder in the Lua game fixture, malformed roles, and a duplicate display name. The fallback remains positional.

[CharacterGrants](../../NativeCoop/CharacterGrants.cs) also checks a host-only reserved character policy, sharing by two ports of the same computer, hot loss of a port, stale revision rejection, and a named latency display in [RosterTests](../../NativeCoop.Tests/RosterTests.cs). The simulation moved Verso from PC1/P1 to both PC2 ports called Alex, then dropped PC2/P2. The other port kept control under a new revision. The shipping pair still uses one controller per role. Simultaneous local control and a host restriction to unlocked heroes remain to be connected to Unreal.

Compare all current layouts with the lobby model. Record a before-and-after roster, accepted controller IDs and HUD state. Include unavailable and unassigned roles.

## Relevant files

- [Formal/Coop/Room.lean](../../Formal/Coop/Room.lean)
- [Formal/Coop/SharedControl.lean](../../Formal/Coop/SharedControl.lean)
- [NativeCoop/Lobby.cs](../../NativeCoop/Lobby.cs)
- [NativeCoop/Roster.cs](../../NativeCoop/Roster.cs)
- [NativeCoop/Bridge/menu.lua](../../NativeCoop/Bridge/menu.lua)
- [NativeCoop.Tests/RosterTests.cs](../../NativeCoop.Tests/RosterTests.cs)
