# T004 · Resolve defense on the assigned controller

[Project plan](../project-management.md#task-list) · [Requirement R04](../project-management.md#requirements) · [Invariants I02, I03, I04, I05](../project-management.md#invariants)

Make the assigned controller's local defense decisive for each supported enemy beat. Keep designated Party defense as the default and allow individual defense.

## Acceptance checks

- [ ] Bind the attack, declared targets, beat, roster revision and required responders before opening input. Verify both host-owned and guest-owned roles.
- [ ] Cover parry, dodge, jump, failed input and expiry. Deliver a valid success after the host's local window closes. Preserve that success and leave absent evidence pending.
- [ ] On a multi-character jump, prevent a follow-up attack from shortening another player's window. Resolve Party once per beat and individual defense once per required role.

## Verification

[DefenseBeat](../../NativeCoop/DefenseBeat.cs) freezes the encounter, action, declared targets, affected roles, owners, beat and local timing before input. [RoomTests](../../NativeCoop.Tests/RoomTests.cs) repeats decisions over two, three and six local TLS peers. Party uses one winner per beat. A valid reply at 449 ms of a 200–450 ms window survives delivery after another controller has closed. Tests include parry, gradient, dodge, jump, an early failed press and explicit expiry. A pending second jump blocks the counter. Contradictory reports stop the room.

On Steam 23765773, the character sets its jump flag and attacker at 58027 and 58038. The success sound at 58057 takes the jumping character as its context. The automatic counter at 58327 can run before the window-opening function returns. Both this path and the manager's manual trigger at 13541 enter the same flag check at 58430. It precedes animation, notification and damage. Expiry returns through 7217, clears the attacker and restores time dilation.

[TestJump.py](../../Formal/TestJump.py) checks the two entry points and the manual call, follows the execution stack through both automatic settings and both flag values, and tests six graph mutations. The extracted traces are checked against [JumpWindow](../../Formal/Coop/JumpWindow.lean) by `Formal/Verify.ps1 -Kismet`. The model permits a single release after the matching beat, all responders and presentation. Native expiry wins over a late request.

[JumpWindow.lua](../../NativeCoop.Tests/JumpWindow.lua) and [JumpWindowTests](../../NativeCoop.Tests/JumpWindowTests.cs) exercise the early callback in a private fixture. Nested automatic and repeated manual jump attempts stay held until the room commits both defenders' results and every viewer finishes. A different skill, actor, load, expired attacker or failed invocation cannot reuse the flag. All 1,113 checks passed over `aa5bbef`. The game package does not load the fixture.

The production game still needs a safe interception before the native jump counter and damage callbacks. The proof assumes an early callback can hold the flag before the nested trigger. A post-hook on the parent would be too late. These exercises send replies over TLS with synthetic local times. They do not measure a real enemy defense.

### Native enemy contacts

The [private defense trial](../../NativeCoop.Tests/Testing.md) downloads the host checkpoint into an empty guest slot and waits for both games to agree before skipping a party turn. On build 23765773 the first enemy acted on turn 13. In the first CloseSide run the two games reported the same 617 damage to Monoco but switched to Sciel before either could confirm the hit. Luster's Blueprint starts independent 1.42-second delays at 3784, 8267 and 12693. A slow sequence player alone does not hold those timers.

The bridge now holds the world during an enemy opening and when a hit has finished resolving. The watchdog runs in real time. [HostImpact.Barrier](../../Formal/Coop/HostImpact.lean) proves the deadline invariant under the assumption that an owned world pause stops both gameplay clocks. [CheckTransitions](../../Formal/CheckTransitions.lean) checks the skipped turns, assigned seat, final target at admission, successive native reactions, proposals, echo and both releases.

On two private game instances with 40/80 ms simulated delay and 15 ms jitter, the guest initially targeted Sciel. It followed the host to Verso before release. With P1 assigned, both games confirmed Luster's two hits on Verso and Ramasseur's next two hits on Sciel. With P2 assigned, the games confirmed Luster's two hits on Sciel. Lean checked the corresponding proposals and releases for all six hits. These attacks were deliberately left undefended. The earlier P2 first-hit test on CloseSide verified one impact on Monoco. Its three-target sequence still needs a complete recording.

Compare local decisions with the prompt model under asymmetric delay and jitter. Demonstrate that a conflicting or missing report cannot release damage or a counter. Check actual input timing in a private fight.

## Relevant files

- [Formal/Coop/Prompts.lean](../../Formal/Coop/Prompts.lean)
- [Formal/Coop/Resolution.lean](../../Formal/Coop/Resolution.lean)
- [NativeCoop/Combat.cs](../../NativeCoop/Combat.cs)
- [NativeCoop/Bridge/battle.lua](../../NativeCoop/Bridge/battle.lua)
- [NativeCoop.Tests/BattleTests.cs](../../NativeCoop.Tests/BattleTests.cs)
