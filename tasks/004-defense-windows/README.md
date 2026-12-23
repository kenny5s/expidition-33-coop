# T004 · Resolve defense on the assigned controller

[Project plan](../project-management.md#task-list) · [Requirement R04](../project-management.md#requirements) · [Invariants I02, I03, I04, I05](../project-management.md#invariants)

Make the assigned controller's local defense decisive for each supported enemy beat. Keep designated Party defense as the default and allow individual defense.

## Acceptance checks

- [x] Bind the attack, declared targets, beat, roster revision and required responders before opening input. Verify both host-owned and guest-owned roles.
- [x] Cover parry, dodge, jump, failed input and expiry. Deliver a valid success after the host's local window closes. Preserve that success and leave absent evidence pending.
- [x] On a multi-character jump, prevent a follow-up attack from shortening another player's window. Resolve Party once per beat and individual defense once per required role.

## Verification

**Checked scope** — The Party controller alone defended Cruler's three-target jump with P2 assigned and then with P1 assigned. The automatic P1 run on turn 21 used a 3,169 ms input and a 3,174 ms replay on the guest’s local clock. In both directions the [Lean checker](../../Formal/CheckTransitions.lean) found three completed counter damage objects from distinct local sources against one opponent per game. It compared shared draws, critical thresholds, outcomes and callback phases. It did not compare final HP amounts. Each run began by downloading the two host files. The observer stayed silent when tested without an owner report.

Luster and Cruler are the native examples. The separate-response test covers individual defense with simulated actors and real TLS connections, including a last-millisecond jump. Individual group jumps in the player launcher still mirror input. Mixed results on the reviewed Party move stop safely. These checks do not establish universal move coverage or physical input timing.

[DefenseBeat](../../NativeCoop/DefenseBeat.cs) freezes the encounter, action, declared targets, affected roles, owners, beat and local timing before input. [RoomTests](../../NativeCoop.Tests/RoomTests.cs) repeats decisions over two, three and six local TLS peers. Party uses one winner per beat. A valid reply at 449 ms of a 200–450 ms window survives delivery after another controller has closed. Tests include parry, gradient, dodge, jump, an early failed press and explicit expiry. A pending second jump blocks the counter. Contradictory reports stop the room.

On Steam 23765773, the character sets its jump flag and attacker at 58027 and 58038. The success sound at 58057 takes the jumping character as its context. The automatic counter at 58327 can run before the window-opening function returns. Both this path and the manager's manual trigger at 13541 enter the same flag check at 58430. It precedes animation, notification and damage. Expiry returns through 7217, clears the attacker and restores time dilation.

[TestJump.py](../../Formal/TestJump.py) checks the two entry points and the manual call, follows the execution stack through both automatic settings and both flag values, and tests six graph mutations. The extracted traces are checked against [JumpWindow](../../Formal/Coop/JumpWindow.lean) by `Formal/Verify.ps1 -Kismet`. The model permits a single release after the matching beat, all responders and presentation. Native expiry wins over a late request.

[Jump adapter](../../NativeCoop/Bridge/jump.lua) and [JumpWindowTests](../../NativeCoop.Tests/JumpWindowTests.cs) exercise the early callback in a private fixture. Nested automatic and repeated manual jump attempts stay held until the room commits both defenders' results and every viewer finishes. A different skill, actor, load, expired attacker or failed invocation cannot reuse the flag. All 1,113 checks passed over `aa5bbef`. The game package does not load the fixture.

### Native jump callback

On the changes over `10e7876`, the [first-turn probe](../../NativeCoop.Tests/JumpTrial.lua) opened Verso’s jump window at the shared first choice on two isolated Steam games. The guest invoked the real counter function from inside the success sound callback. Both games then attempted a manual counter. Every attempt remained blocked and the game cleared the attacker on expiry without damage. The log checker requires both files and the automatic host save download. The negative control used the guest’s private automatic jump setting. That run took only the manual branch and failed the nested check as intended. The test no longer relies on the setting.

This demonstrates a veto before the parent returns. The nested attempt was explicitly requested by the test. A natural jump during an enemy group attack, timed release and native counter damage need their own evidence.

### Party counter agreement

The private campaign now binds the [jump callback](../../NativeCoop/Bridge/jump.lua) for an admitted One Defender group with matching declared and acquired lists of two or three living heroes. `PerformStandardHitOnCharacter` writes the jumpable flag at 19 and enters damage at 161. The callback checks that flag inside the same invocation. The stats script tests jumpability at 12926, opens the window at 13181, cancels damage with reason 3 and reports DodgeSuccess. [TestJump](../../Formal/TestJump.py) checks these paths and eight negative controls.

An assigned counter request waits for one contact per target. A successful evade still requires that hero's real jump flag. [CombatChoice](../../NativeCoop/CombatChoice.cs) checks both opening revisions and the exact sorted subset of countering heroes. Both games hold at the host decision and spend their own flags at verification. [The Lean party proof](../../Formal/Coop/JumpWindow.lean) shows that a missing contact blocks the entire group. Any modeled counter damage requires a requested, verified, presented and earned evade for that hero.

[JumpGroupTests](../../NativeCoop.Tests/JumpGroupTests.cs) use the actual Lua hooks with simulated actors. The flag exists only inside the callback. A second contact for the first hero cannot substitute for the other hero. Tests cover P1 and P2, replayed approvals, lost pauses, native expiry and travel. The private first-turn probe tests the native veto independently of the two-game release. Individual controllers, changing targets, mixed partial reactions and a naturally occurring jump still need live checks.

On the changes over `3aeff91`, all 1,181 checks, the proof audit, 23,086 differential cases and three network runs passed. Both distribution ZIPs included the tested jump module and passed installation checks. The two-game first-turn probe with 40/80 ms delay and ±15 ms jitter again verified the guest-only nested attempt, expiry on both copies and a byte-identical host save transfer. No player save was used for these tests.

### Native enemy contacts

The [private defense trial](../../NativeCoop.Tests/Testing.md) downloads the host checkpoint into an empty guest slot and waits for both games to agree before skipping a party turn. On build 23765773 the first enemy acted on turn 13. In the first CloseSide run the two games reported the same 617 damage to Monoco but switched to Sciel before either could confirm the hit. Luster's Blueprint starts independent 1.42-second delays at 3784, 8267 and 12693. A slow sequence player alone does not hold those timers.

The bridge now holds the world during an enemy opening and when a hit has finished resolving. The watchdog runs in real time. [HostImpact.Barrier](../../Formal/Coop/HostImpact.lean) proves the deadline invariant under the assumption that an owned world pause stops both gameplay clocks. [CheckTransitions](../../Formal/CheckTransitions.lean) checks the skipped turns, assigned seat, final target at admission, successive native reactions, proposals, echo and both releases.

On two private game instances with 40/80 ms simulated delay and 15 ms jitter, the guest initially targeted Sciel. It followed the host to Verso before release. With P1 assigned, both games confirmed Luster's two hits on Verso and Ramasseur's next two hits on Sciel. With P2 assigned, the games confirmed Luster's two hits on Sciel. Lean checked the corresponding proposals and releases for all six hits. These attacks were deliberately left undefended. The earlier P2 first-hit test on CloseSide verified one impact on Monoco. Its three-target sequence still needs a complete recording.

### Assigned native reactions

The two copies originally chose different Luster skills on the same turn. [TestLuster](../../Formal/TestLuster.py) checks the AI caller, its random branch, both skill handles and all three latent delays. During that synchronous dispatch only, the local bridge directs either branch to the move selected by the host's shared seed. Both the GUID and the debug name are necessary for the local lookup. The bridge restores both fields on return. [Rolls](../../Formal/Coop/Rolls.lean) proves this selection and restoration in the model.

[DefensePlayback](../../NativeCoop/DefensePlayback.cs) binds the assigned seat, both opening revisions, target, action and preceding reactions. For the reviewed Luster sequences the observer holds before contact and replays one approved native parry or dodge. Each game must observe the matching result before continuing. A hit needs a fresh damage proposal and both ordinary receipts. A lost pause, missed opening, expired reaction or abandoned replay stops synchronization. The [Lean model](../../Formal/Coop/Resolution.lean) covers assigned reports, expiration and one press per ticket.

On Steam 23765773 over `ac8da44`, two private games used 40/80 ms simulated delay, ±15 ms jitter, seed 42. Each run installed the private host checkpoint on an empty guest and matched twelve skipped turns. The only scripted parry came from P2 on Monoco in the first Fury camera. Both games reported the parry and the second camera took Sciel from 6,121 to 5,279 HP on both sides. In another run only P1 issued a dodge on Verso during Simple melee. Both reported the dodge and the next hit took Verso from 8,102 to 6,863 HP. Lean accepted both logs and rejected the parry log in dodge mode. The fixture also checks all three Party assignments and individual mode. These runs used native methods on one PC without physical controller input. The third Fury camera, jump counter and cases where the defense itself triggers additional damage still need live coverage.

### Synchronous effects and repeated jump windows

On changes over `5707074`, the two private Steam games entered trial 7 at 40/80 ms delay, ±15 ms jitter. The first run stopped on Hexga's first hit. [The script projection](../../Formal/TestEffectReturn.py) checks the owner branch, dispatch to the actions manager at 1404 and increment after the damage callback at 1509, plus six negative controls. [HostImpact.EffectReturn](../../Formal/Coop/HostImpact.lean) proves that a changed effect requires one qualified return in the model. The live bridge checks the actor, turn, skill, damage index and increment. A later poll alone cannot authorize that change.

After the fix the guest first selected slot 7, then adopted slot 6 before admission. Both games observed effects 0, 1, 2, 3. Hits on 1 and 3 reduced Sciel from 6,121 to 4,463 and then to 2,805 HP on both copies. Lean checked the private host download, twelve skips, the agreed target, the intervening non-damage effect, both proposal pairs, guest echoes, reciprocal releases and return from Hexga's action with `--hexga`. The test driver expired while checking the end of the animation. It now tracks admission separately for each enemy turn. A subsequent attempt exited during map load after the download. Neither result is evidence for Cruler's counter.

Each group jump now includes a one-based beat in the proposal and ticket. The bridge requires one distinct contact per declared target for every preceding beat and the current one. The two-game fixture covers a repeat jump in one opening, an earlier evade followed by a hit, replay of an older ticket with a fresh serial and either player owning the group. The 1,237 regression checks passed.

### Choices after a released enemy hit

Trial seven exposed an approval timeout after two hits. The turn held on both PCs for 600 updates. The earlier comparison reversed hit tickets even when checking two samples from the same game. [BattleResult](../../NativeCoop/BattleResult.cs) now keeps ticket order within one game and reverses it only across games. The distinction also applies to buffered button presses and held openings.

[ChoiceWindow](../../NativeCoop/Encounter.cs) accepts only observed guest revisions during the same uninterrupted combat choice, up to 500 ms from their first observation, without rewinding a newer echo. Local mailbox commands still expire after six game updates. [SharedControl](../../Formal/Coop/SharedControl.lean) proves the time, observation, host and turn conditions given an accurate observation log. The fixed two-game run passed turn 14 and agreed on three releases through turn 21. Turn 23 exposed different Cruler moves, shield on the guest and jump on the host.

### Shared enemy skill selection

Cruler's tutorial always chooses the jump. Otherwise the first draw selects a shield only with permission and a living unshielded ally. If that fails, a second draw selects either hammer or jump. [TestCruler](../../Formal/TestCruler.py) checks the selectors, roster loop and delegated shield lookup. [Rolls](../../Formal/Coop/Rolls.lean) verifies the shield prerequisite and fixed replay draws. The two games selected hammer on turn 21 with replay seed 6. The driver uses 34862 to exercise the jump on turns 19 through 25. These are deterministic test inputs. Normal lobby seeds remain random.

Another run stopped at Gault. [TestSelectors](../../Formal/TestSelectors.py) compares all 12 reviewed direct two-way decisions, including GaultT2's backward jump, against the script cache. It checks both field names and synchronous returns and rejects 48 mutated operations. Both games still evaluate the native graph. The [bridge](../../NativeCoop/Bridge/battle.lua) temporarily puts the selected local handle on the possible branches and restores every original immediately on return. No pointer, handle or script name is supplied by the other computer. The fixture tests both choices on each class using different local identifiers. Unknown graphs retain native behavior.

A complete trial attempt showed Ramasseur choosing Combo on one game and Smash on the other after a successful three-camera Luster sequence. Ramasseur rolls once on initialization and then flips a bit before each attack. The base class now derives that first bit from the shared battle seed and actor identity. Later turns must preserve the engine's alternation. The post-call readback checks that the bit actually inverted. [Lean](../../Formal/Coop/Rolls.lean) checks the selected branch and next turn under these assumptions. The script test checks seven more altered operands, including the initialization and both switch writes. This rule excludes variants with their own graphs.

The [trace checker](../../Formal/CheckTransitions.lean) with `--approach` checked the hammer run through Gault, including 18 approved skips, two Hexga contacts, a third contact by Gault and three paired receipts. It makes no claim about a later jump.

After routing Gault on build 23765773, both games chose attack two on turn 20 and Cruler's group jump on turn 23. The private test started jumps at 3,200 and 3,163 ms. Both games reported `d7,d5,d6` on effect two. Lean verified the shared prefix and matching group evades with `--evade`. The polling test did not see all three jump-counter windows together. It supplied jump input separately on both copies, so this trial does not demonstrate replay from a single controller.

A further run on turn 21 used the native window callback to capture each counter request. With 40/80 ms simulated delays and 15 ms jitter, the two games started jumps at 3,206 and 3,187 ms. Each reported three successful jumps. Only P1 requested the counters. Both bridges verified the same beat and released each hero once. Lean checked the four transitions, three success sounds, three windows and three counter sounds and releases per game with `--cruler`. This run still supplied separate local jumps.

### One input for the Cruler jump

[DefensePlayback](../../NativeCoop/DefensePlayback.cs) accepts one full report in the agreed target order for the same opening and unchanged damage history. Each `j` requires both the native jump window and the successful contact. A normal dodge cannot substitute. The viewer waits at 3,000 ms of its own camera clock and starts the native jump at or after 3,160 ms, strictly before 3,400 ms. The owner waits for native results on the other game before requesting the counter. Expiration stops the attempt. The 1,500 ms watchdog is a failure bound.

[JumpWindow.Party](../../Formal/Coop/JumpWindow.lean) proves observer-only grant, contact coverage in declared order and silence on duplicate consumption. The comparison with C# covers 576 report combinations. [JumpGroupTests](../../NativeCoop.Tests/JumpGroupTests.cs) tests reordered targets, a stale counter approval and receipt of the current counter in place of a coalesced acknowledgment.

On Steam 23765773 with 40/80 ms and ±15 ms jitter, P2 alone jumped at 3,175 ms on turn 21. The host replayed at 3,166 ms on its delayed local clock. Both games recorded `j7,j5,j6` and released one native counter per hero. The Lean checker required a single owner input, a viewer replay, matching sounds, callback and release counts, four agreed transitions and both host save files. The automated test uses local engine calls and no physical pads.

## Relevant files

- [Formal/Coop/Prompts.lean](../../Formal/Coop/Prompts.lean)
- [Formal/Coop/Resolution.lean](../../Formal/Coop/Resolution.lean)
- [NativeCoop/Combat.cs](../../NativeCoop/Combat.cs)
- [NativeCoop/Bridge/battle.lua](../../NativeCoop/Bridge/battle.lua)
- [NativeCoop.Tests/BattleTests.cs](../../NativeCoop.Tests/BattleTests.cs)
