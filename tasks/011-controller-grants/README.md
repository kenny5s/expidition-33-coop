# T011 · Assign named controllers to characters and Party

[Project plan](../project-management.md#task-list) · [Requirement R06](../project-management.md#requirements) · [Invariants I02, I04, I07](../project-management.md#invariants)

Extend named controller slots to persistent character and Party assignments. Keep the active player and latency visible during supported turns and reactions.

## Acceptance checks

- [x] Allow each controller to join, enter its own name and take zero or more assignments. Test a duplicate display name without changing who owns the input.
- [x] Allow shared control of a character or Party only among controllers on one PC. Support a host policy for locked characters and keep unavailable assignments dormant.
- [x] Exercise an in-game edit, party reorder and controller loss. Refresh the HUD and roster revision together. Reject stale input using the previous assignment.

## Verification

The optional [Share Reactions layout](../../NativeCoop/START-HERE.md#share-reactions-on-two-local-controllers) over `6088856` assigns two same-PC ports to P2. P2 can take several character roles and Party. A dedicated P1 or P3 retains individual roles. [ControllerSet](../../NativeCoop/WindowsGame.cs) reserves a local virtual P2 in XInput order. The physical pad in slot four supplies P2's name and input. [Session](../../NativeCoop/Session.cs) sends both the local virtual controller and the wire filter the same combined reaction sample. The existing QTE and Luster result protocols continue to withhold mirrored input from the observer. The new v5 invitation negotiates shared layout separately from the v4 independent layouts.

The [device tests](../../NativeCoop.Tests/MultiPadTests.cs) check slot assignment, either contributor, both together, axis and menu exclusion, loss of slot four, duplicate names and previous grants. [Campaign tests](../../NativeCoop.Tests/CampaignTests.cs) connect both host and guest variants over TLS at 40/80 ms and ±15 ms jitter, check the automatic save transfer and controller loss, and verify a P2 group response reaches the other copy. [JointPad](../../Formal/Coop/SharedControl.lean) proves the modeled same-PC authorization and symmetry. These are simulated devices and games. The two real Steam processes tested the assignment editor separately. Physical XInput and Steam Input are still part of [T014](../014-two-pc-trial/README.md).

All 1,311 checks passed. The joint controller is opt-in and applies to every P2 reaction. The standard layouts are unchanged.

Campaign 7 adds **Character Roles → Role Options → Toggle Available Only**. A restricted session ignores advance assignments and starts with the ordered party slots. [The Team adapter](../../NativeCoop/Bridge/inventory.lua) reads the actual group of character cards from `CharacterStatusGrid`. Each game checks the selected hardcoded name before proposing, applying and releasing the edit. An absent, incomplete or ambiguous grid cannot authorize a character. Party remains independent. The Lean proof `restricted_hero_seen` checks all three observations on both sides.

On changes over `940c618`, two private games on Steam 23765773 used 40/80 ms delay and ±15 ms jitter. After the automatic save download, both showed Gustave as unavailable. The host tried changing him and remained at revision zero. Verso changed to P1 and P2, then Party changed to P2. Both games retained those edits across Items. The private checker `--roles-available` accepted nine events, both labels and the blocked edit. The 1,243 automated checks include losing a card during agreement, an empty grid, invalid lobby assignments and a guest attempting to change host policy.

On the campaign-6 changes over `79f8f19`, two isolated Steam instances at Clea’s Tower with 40/80 ms simulated delay and ±15 ms jitter verified the initial host download, then the host triggered the overview's two keyboard actions through the test driver. Both native labels showed Verso changing from Follow slot to P1 (revision 1), P2 (revision 2), then Party to P2 (revision 3). After selecting the same second entry of 88 items and returning, both retained Verso and Party on P2. Lean verified all nine ordered events and the widget readbacks with `CheckTransitions.lean --roles`. Both processes exited normally and the private link was removed. An earlier attempt crashed during map load. Another exposed a transient read conflict on the campaign mailbox, now covered by [T017](../017-session-start/README.md).

[CampaignRoles](../../NativeCoop/CampaignRoles.cs) checks the previous snapshot on both games. [SharedControl](../../Formal/Coop/SharedControl.lean) proves the modeled edit requires host navigation, the same overview and both verifications. Neither a repeated request nor an earlier assignment can grant input after a revision change. An automated TLS pair test removed P2, observed both controls go neutral, then waited for a fresh device revision before resuming. The controller loss and party reorder used simulated devices. No physical thumbstick was pressed in the Steam run.

The multi-PC protocol now sends an ordered party, exact port assignments, locked reserves, defense mode and a latency sample in one [roster snapshot](../../NativeCoop/RoomRoster.cs). In the two, three and six endpoint tests, guests checked the session, load and next decision number, withheld readiness during the edit and switched HUD labels at verification. After a reorder both guest ports owned Verso. After one disconnected only the other retained control. The test used simulated game adapters.

On `d6ffaca`, the two live Unreal instances agreed on `R111.000020`. All positions defaulted to P1 and only Verso was assigned to guest P2. The guest earned Perfect on Perfect Recovery and the host applied that grade. Both advanced to turn two with 40/80 ms simulated delay and ±15 ms jitter. This test used the lobby assignment before the fight.

The current lobby exposes **Players → Character Roles**. The host cycles one controller or Follow slot for each of six character names, separately from Party defense. A selected character takes priority over the position whenever present. Tests cover a guest binding to Verso, a reorder in the Lua game fixture, malformed roles, and a duplicate display name. The fallback remains positional.

[CharacterGrants](../../NativeCoop/CharacterGrants.cs) also checks a host-only reserved character policy, sharing by two ports of the same computer, hot loss of a port, stale revision rejection, and a named latency display in [RosterTests](../../NativeCoop.Tests/RosterTests.cs). The simulation moved Verso from PC1/P1 to both PC2 ports called Alex, then dropped PC2/P2. The other port kept control under a new revision. The original pair layouts use one controller per role. The newer optional layouts expose shared P2 control. The host restriction has since been verified on two game instances.

Compare all current layouts with the lobby model. Record a before-and-after roster, accepted controller IDs and HUD state. Include unavailable and unassigned roles.

## Relevant files

- [Formal/Coop/Room.lean](../../Formal/Coop/Room.lean)
- [Formal/Coop/SharedControl.lean](../../Formal/Coop/SharedControl.lean)
- [NativeCoop/Lobby.cs](../../NativeCoop/Lobby.cs)
- [NativeCoop/Roster.cs](../../NativeCoop/Roster.cs)
- [NativeCoop/Bridge/menu.lua](../../NativeCoop/Bridge/menu.lua)
- [NativeCoop.Tests/RosterTests.cs](../../NativeCoop.Tests/RosterTests.cs)
