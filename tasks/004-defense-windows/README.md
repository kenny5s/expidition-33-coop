# T004 · Resolve defense on the assigned controller

[Project plan](../project-management.md#task-list) · [Requirement R04](../project-management.md#requirements) · [Invariants I02, I03, I04, I05](../project-management.md#invariants)

Make the assigned controller's local defense decisive for each supported enemy beat. Keep designated Party defense as the default and allow individual defense.

## Acceptance checks

- [ ] Bind the attack, declared targets, beat, roster revision and required responders before opening input. Verify both host-owned and guest-owned roles.
- [ ] Cover parry, dodge, jump, failed input and expiry. Deliver a valid success after the host's local window closes. Preserve that success and leave absent evidence pending.
- [ ] On a multi-character jump, prevent a follow-up attack from shortening another player's window. Resolve Party once per beat and individual defense once per required role.

## Verification

[DefenseBeat](../../NativeCoop/DefenseBeat.cs) freezes the encounter, action, declared targets, affected roles, owners, beat and local timing before input. [RoomTests](../../NativeCoop.Tests/RoomTests.cs) repeats decisions over two, three and six local TLS peers. Party uses one winner per beat. A valid reply at 449 ms of a 200–450 ms window survives delivery after another controller has closed. Tests include parry, gradient, dodge, jump, an early failed press and explicit expiry. A pending second jump blocks the counter. Contradictory reports stop the room.

The production game still needs a safe interception before the native jump counter and damage callbacks. These exercises send replies over TLS with synthetic local times. They do not measure a real enemy defense.

Compare local decisions with the prompt model under asymmetric delay and jitter. Demonstrate that a conflicting or missing report cannot release damage or a counter. Check actual input timing in a private fight.

## Relevant files

- [Formal/Coop/Prompts.lean](../../Formal/Coop/Prompts.lean)
- [Formal/Coop/Resolution.lean](../../Formal/Coop/Resolution.lean)
- [NativeCoop/Combat.cs](../../NativeCoop/Combat.cs)
- [NativeCoop/Bridge/battle.lua](../../NativeCoop/Bridge/battle.lua)
- [NativeCoop.Tests/BattleTests.cs](../../NativeCoop.Tests/BattleTests.cs)
