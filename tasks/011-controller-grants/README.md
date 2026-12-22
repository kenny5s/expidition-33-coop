# T011 · Assign named controllers to characters and Party

[Project plan](../project-management.md#task-list) · [Requirement R06](../project-management.md#requirements) · [Invariants I02, I04, I07](../project-management.md#invariants)

Extend named controller slots to persistent character and Party assignments. Keep the active player and latency visible during supported turns and reactions.

## Acceptance checks

- [ ] Allow each controller to join, enter its own name and take zero or more assignments. Test a duplicate display name without changing who owns the input.
- [ ] Allow shared control of a character or Party only among controllers on one PC. Support a host policy for locked characters and keep unavailable assignments dormant.
- [ ] Exercise an in-game edit, party reorder and controller loss. Refresh the HUD and roster revision together. Reject stale input using the previous assignment.

## Verification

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
