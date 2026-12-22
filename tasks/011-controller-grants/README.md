# T011 · Assign named controllers to characters and Party

[Project plan](../project-management.md#task-list) · [Requirement R06](../project-management.md#requirements) · [Invariants I02, I04, I07](../project-management.md#invariants)

Extend named controller slots to persistent character and Party assignments. Keep the active player and latency visible during supported turns and reactions.

## Acceptance checks

- [ ] Allow each controller to join, enter its own name and take zero or more assignments. Test a duplicate display name without changing who owns the input.
- [ ] Allow shared control of a character or Party only among controllers on one PC. Support a host policy for locked characters and keep unavailable assignments dormant.
- [ ] Exercise an in-game edit, party reorder and controller loss. Refresh the HUD and roster revision together. Reject stale input using the previous assignment.

## Verification

The multi-PC protocol now sends an ordered party, exact port assignments, locked reserves, defense mode and a latency sample in one [roster snapshot](../../NativeCoop/RoomRoster.cs). In the two, three and six endpoint tests, guests checked the session, load and next decision number, withheld readiness during the edit and switched HUD labels at verification. After a reorder both guest ports owned Verso. After one disconnected only the other retained control. The test used simulated game adapters.

On `d6ffaca`, the two live Unreal instances agreed on `R111.000020`. All positions defaulted to P1 and only Verso was assigned to guest P2. The guest earned Perfect on Perfect Recovery and the host applied that grade. Both advanced to turn two with 40/80 ms simulated delay and ±15 ms jitter. This test used the lobby assignment before the fight.

The current lobby exposes **Players → Character Roles**. The host cycles one controller or Follow slot for each of six character names, separately from Party defense. A selected character takes priority over the position whenever present. Tests cover a guest binding to Verso, a reorder in the Lua game fixture, malformed roles, and a duplicate display name. The fallback remains positional.

[CharacterGrants](../../NativeCoop/CharacterGrants.cs) also checks a host-only reserved character policy, sharing by two ports of the same computer, hot loss of a port, stale revision rejection, and a named latency display in [RosterTests](../../NativeCoop.Tests/RosterTests.cs). The simulation moved Verso from PC1/P1 to both PC2 ports called Alex, then dropped PC2/P2. The other port kept control under a new revision. Live mid-session editing, simultaneous control and the lock policy are still awaiting the game adapter.

Compare all current layouts with the lobby model. Record a before-and-after roster, accepted controller IDs and HUD state. Include unavailable and unassigned roles.

## Relevant files

- [Formal/Coop/Room.lean](../../Formal/Coop/Room.lean)
- [Formal/Coop/SharedControl.lean](../../Formal/Coop/SharedControl.lean)
- [NativeCoop/Lobby.cs](../../NativeCoop/Lobby.cs)
- [NativeCoop/Roster.cs](../../NativeCoop/Roster.cs)
- [NativeCoop/Bridge/menu.lua](../../NativeCoop/Bridge/menu.lua)
- [NativeCoop.Tests/RosterTests.cs](../../NativeCoop.Tests/RosterTests.cs)
