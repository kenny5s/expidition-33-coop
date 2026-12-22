# Host authority in private campaigns

The host decides travel, encounters, shared menus and story progression. A guest owns assigned attack timing and defensive responses only while both games agree on the combat context. Position interpolation never authorizes an interaction. Both computers run their own game code. Use separate private saves and the same campaign build.

## One ordered queue

1. The [bridge](Bridge/transitions.lua) records a local event. A key includes the operation, origin map and load number, and local details. For example, a tower choice includes the encounter number, zero-based row and unlocked count. The serial increases throughout a campaign, including travel. Only local adapters can queue executable callbacks.
2. The [companion](Transitions.cs) compares the queue heads over the existing authenticated channel. A report travels with its game sample. A pending event suspends controller relay, turn grants, combat repairs and checkpoint hotkeys. Menu and encounter offers can prepare an action only when the host's head matches the operation, map, load and actual selection.
3. Both sides report prepared (`p`). The host commits (`c`) first. The guest can then apply (`d`). Each bridge consumes its own continuation before calling the game, so nested calls and repeated messages cannot run it twice. A command carries only a local serial, tick and operation. A remote key cannot select a callable, property or object path.
4. After seeing the guest apply, the host acknowledges (`v`). The guest echoes that acknowledgment. For `pick`, `forced` and `grade`, the bridges keep the original evidence visible through `c` and `d`. Each consumes its deferred callback as it enters `v`. The host retires the event and the guest follows on idle or the next proposal. The next screen, turn or world still needs its own agreement before controls resume.
5. A local command must refer to a published sample from the last six ticks. Duplicate remote samples cannot renew the 250 ms freshness window. A loading marker cannot retire a head. If a running game drops an unverified head, even when both games do so together, the companion stops controls. Conflicting reports, an invalidated continuation, an exception, queue overflow or an unresolved head after 600 bridge ticks also stop progress. Quit normally and use a known matching host checkpoint. There is no automatic retry of side effects.

## Where the game can wait

| Path | Enforcement point | Remaining exposure |
| --- | --- | --- |
| Tower painting | Guest submits its own checked widget only after the host commits the exact trial. | Host has already selected the row. Earlier host-side healing and refill can already have run. |
| Tower exit | Only the original dialogue may continue after the battle. A guest waiting on the last line needs the host back in exploration, the same result and a commit for that exact trial. | A new choice list, replacement dialogue or unexpected widget stops automatic advance. |
| Ordinary enemy | Guest eligibility guard and a single nearby local enemy with matching identity, encounter row and opening flags. | Scripted starts can bypass ordinary contact. |
| First P1 choice on each turn | Hold game time while waiting for the first fresh matching choice grant. The queue must be clear. The hold ends once per turn. | The bridge samples the choice after the game exposes it. A physical press before that sample or while an already admitted menu is open can still differ. |
| Target confirmation | Hold a positive native target check. Compare the action, skill ID and ordered target slots. Recheck the local selection before confirming. | Both games must reach the same targeting screen. Free aim, skip, flee and paths outside `ConfirmTarget` need separate adapters. |
| Forced player turn | Hold the auto-attack or queued skill before the manager selects targets. Require two matching local proposals and host verification. | The temporary team output, queue pointer and native candidate array must be writable. A failed hook inside a synchronous call can be detected too late to stop that call. |
| Skill effect during an attack QTE | Hold the timeline time output below the next deadline while a result is pending. | Direct effect calls outside that tick can bypass the guard. An unexpected effect callback stops the campaign and cannot undo the effect. |
| Attack QTE | The assigned controller grades a single window locally. Both games pause for agreement. Only the other game repeats the native combo action with that grade. | Early or overlapping windows and calls outside a confirmed opening can stop the session. Game time can pause while real-time UI timers continue. |
| Inventory | Guest menu toggle waits for the host. Page agreement gates subsequent P1 controls. | Cursor positions, local system menus and raw desktop input can differ. |
| Trigger zone overlap | The reviewed eligibility predicate returns before its parent dispatches the wrapper. Hold a true output and re-evaluate the local parent on commit. | Requires the hook and writable output on that game build. |
| Trigger zone interaction | Defer a positive predicate until the parent identifies itself. Register the prompt locally on the next exploration poll. Require matching actor class and name before running the inner action. | The outer button event can play audio and remove the prompt before agreement. Arbitrary NPCs and other interaction classes have separate code. |
| Travel | Observe named and asset travel helpers and compare arrival on the new map and load. | Level exits, streaming and direct engine travel can already have started. |
| Cinematics and game actions | Observe cinematic IDs and selected transition-bearing action classes. The guest can hold a recognized sequence at its first sample. | Earlier script effects, latent calls and short sequences may precede observation. |
| Combat and results | Compare arrival, roster, turn, damage history and confirmed result. Check the result again after the screen disappears. | Defeat, escape, native effects and save writes can precede a receipt. |
| Victory camera | Try to pause game time after the game accepts victory and before the camera delays. Compare the verdict and recheck the local manager and pending revivals before resuming. | Synchronous victory can bypass the hold. A roll before approval stops co-op but can still award loot. |

## Targeted actions and attack timing

These campaign adapters are experimental. Automated tests use simulated game objects. They still need verification in Unreal. Use private profiles on both PCs.

P1 navigates. On `ValidateTargetCandidates`, the bridge temporarily returns false to the parent. This can show a blocked-action tooltip. A host proposal lets the guest check its own highlighted selection even if it missed the final press. The guest cannot propose an independent attack. Both instances must report the same world, encounter, turn, acting character, selected action, secondary name, ordered targets and combat context. The peer supplies no callable or actor reference. Each bridge calls its own `ConfirmTarget` once on verification and allows one successful native validation. A different selection stops the attempt. The adapter does not move a mismatched cursor.

Once the opening revisions match, the campaign relay suppresses raw QTE button forwarding. Only the assigned seat's computer grades the actual press. On the other computer the bridge disables timeline input during anticipation and holds game time when the window opens. The owner holds on its actual result or a confirmed end with no press. The companion checks the seat, both opening revisions, action context and exact history prefix. The local bridge checks the window ordinal and track. The host commits even when a guest owns the grade.

The follower re-enters the native skill combo path for a press. For a success it supplies the authorized value to the scoped Perfect predicate. For a failed press it closes the local window before the attempt. Expiry generates no press or callback. An absent network message never implies expiry. Both games retain their native feedback and history paths. The additional wait can interrupt the rhythm of a multi-prompt skill. A pause cannot cancel Blueprint work already executing on the same stack.

The additional clock check runs on the exact timeline that opened the prompt. It only changes the reported time when the next key is already due. With a pending grade it leaves the key in the native timeline. While waiting for the local press it allows camera-only, start and end keys, so the real end can report expiry. An effect before the owner has a result, an unreadable key or an unsupported order stops the session. The bridge never treats network delay as a press or miss.

## Forced actions on a player turn

The two computers must run matching builds. No new button is required. On a forced turn both bridges independently propose `forced` with the local map, load, encounter, turn and actor. Only the host can commit. Neither side sends an object pointer or instructions for modifying the queue.

* **Auto-attack.** The bridge reads the game's team selection, then temporarily returns the neutral branch on the first pass. The host seed selects one slot in the ordered living team. Both sides must agree on team and slot. During the verified pass, the bridge checks the native pool and fills the caller's temporary array with the approved actor, so any native draw selects that character. Auto-attack keeps priority over a pending skill.
* **Queued skill.** The bridge temporarily detaches the queued skill for the empty-queue check, restores it before leaving the synchronous turn-start call and suppresses the menu. The proposal includes the skill class, the allow-choice flag and the ordered previous target slots. On verification the game's own turn-start function consumes the skill and decides whether to show the menu.

The hold ends on successful execution or teardown. A changed actor, roster, team, queue, target list or seed stops the session. The [offline proof](../Formal/Kismet.md) assumes the script hooks work as modeled. For a private live test, check both logs for matching `forced` keys, one native attack or skill, and the expected menu behavior. Test an expired QTE and a successful QTE on each side before testing multi-window skills.

## Local actions and victory

On a host press the companion can ask the guest to check its own prompts. The ticket contains the load, serial and local sample. The guest must find exactly one registered overlapping zone. A second press on the guest cannot independently authorize an action. The guest with no local press uses the original interaction event once on commit. A computer that already played the interaction audio resumes only the inner action. Both recheck overlap and native eligibility. Moving away after preparation stops the attempt.

The victory adapter is experimental. The reviewed battle manager calls `PreStopBattleSystems` in four places, including retreat and restart. Only a confirmed victory on the bound battle manager with no pending resurrection can install the pause. The bridge reports `verdict.1` while it owns that pause and keeps the accepted verdict visible during the camera move. The host requires two held samples with the same world, encounter, final turn, ordered damage reasons and critical flags. The guest may see the host's real result panel by the time it receives the commit. It still requires the same outcome. The mod never calls the reward function or synthesizes death or revival.

The separate `rewards` event reports that the game rolled rewards. It does not compare rolled quantities, XP or items. Encounters with `DisableCameraEndMovement` can skip both latent waits. If a victory stalls, close the private session and return to a known checkpoint. Disconnecting releases a pause owned by the bridge and may allow that private game to continue. Keep the normal Steam save separate.

An observation without a callback is a barrier for later inputs. It provides no veto over work Unreal has already done. Missing hooks, native code, dynamic delegates, unloaded classes and different local timing can still cause divergence. Never manufacture a result, replay an entire Blueprint or call an arbitrary remote function to recover.

## Live evidence

Two private Steam instances on one PC reached Clea's Tower from the same checkpoint. The original actor search missed the guest's painting. The first run stopped on timeout. A world-scoped lookup by exact generated class worked once it used Unreal's own result without filtering it by the streamed actor's outer world address. The guest resolved the same dialogue class, confirmed 25 trials plus Leave and selected the first trial after the host commit. The [Lean trace checker](../Formal/CheckTransitions.lean) verified the map, tower and battle events in sequence. At the first decision both instances showed Verso with the same party, opponents, HP and AP.

In a subsequent eight-turn fight the games agreed on all 14 completed damage reports and 17 shared critical rolls. Lean confirmed the ordered verdict, reward callback and result screen. The guest recorded an extra `GainAP` callback. A matching damage history does not establish equal AP. On return the guest rejected the tower's own closing dialogue, which led to the separate tower exit check.

A second run exposed a different issue. The same physical input produced Perfect on the host and Success on the guest for Verso's Perfect Recovery. The relay stopped on turn 1, but both windows could still read local inputs. The later discrepancy of nine versus ten damage events happened after shared rolls had already stopped. Both games held victory. The bridge now requests a local pause and blocks game input on a terminal campaign conflict. A temporary mismatch or a stalled network does not set this flag. Restart the private session after a confirmed conflict.

A third run exposed a turn gap even with a low loopback RTT. The host reached Monoco's fourth turn while the guest was on his third. Both bridges reported a terminal conflict within 100 ms of detection. Their last reports showed eight versus seven damage events. The first-choice pause was added after this run. The pause and the corrected tower exit pass offline tests. No live run has yet confirmed the entire path back to shared exploration. The camera timing adjustment also needs live confirmation.

These runs used one PC with separate private profiles, loopback and a controller visible to both games. The test driver does not relay controller presses. Tests of unrelated menu and encounter offers and the trigger zone adapter use simulated actors. Enemy hit agreement and a second physical PC require separate live checks.

For the 25-row first-trial fixture, run `lake env lean --run CheckTransitions.lean <private-log> --tower-victory` in `Formal`. This requires the seven route events, verified intervening combat decisions, a matching final exploration sample on each game and no conflict in the log. Older captures without decision events remain readable. The ordinary trace checker can verify a shorter prefix. Neither mode certifies identical inventory or unseen game state.

## Extending coverage

Run the [static inventory](../Tools/TransitionAtlas/README.md) on the local build. Inspect the caller, including effects before the named call and the branch taken when it returns false. Choose a predicate or explicit local action that can safely wait. Add a scoped adapter with a stable local identity, a recheck at release and an arrival observation. Keep callbacks off the network and network waits off the game thread. Exercise it in the Lua fixture, the jittered campaign test and two disposable game profiles. Record which effects were already possible before the hold.

[Lean](../Formal/Coop/Transitions.lean) proves safety properties for this protocol under the modeled assumptions. The production relay and Lua freshness guard are compared with its executable decisions by [Verify.ps1](../Formal/Verify.ps1). Static calls are review candidates. A matching log confirms only the observed run.
