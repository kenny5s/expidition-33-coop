# T002 · Verify the combat hooks in Unreal

[Project plan](../project-management.md#task-list) · [Requirement R03](../project-management.md#requirements) · [Invariants I02, I03, I04, I05](../project-management.md#invariants)

Check whether the reviewed output parameters and candidate arrays are writable at the expected point in the actual Unreal call stack. Use isolated private profiles for both copies.

## Acceptance checks

- [x] Capture a forced auto-attack with multiple eligible targets and a queued skill. Check that the queue survives the wait, priority is preserved, both copies select the same target and only one action executes.
- [ ] Exercise a player-owned skill with the owner on each side. Record Perfect, ordinary success, failed press and real expiry. Delay one grade across a due effect key.
- [ ] Check matching serials and ordered outcomes on both sides. Confirm no early key removal or double effect, and no leaked pause after recovery. Record any unreachable scenario as untested.

## Verification

Steam build 23765773 with the original co-op mod v0.9.6 and the private bridge based on `bfb7476`. The [unattended launcher](../../NativeCoop.Tests/Testing.md#automated-windows-test-without-a-mount) verified 39 runtime files, two separate title screens and separate profile handshakes. The first trial exposed a missing output argument on the real `HasForcedAutoAttack` hook. The bridge now re-reads the pure predicate under a reentry guard. The retry reached Verso on turn 1 on both sides. Lean checked map arrival, trial selection and battle entry in order. Both test processes closed, the bridge was restored and the junction detached.

Follow-up on the same build with the two-clock gate after `12b7c64`. The private launcher first required an empty guest profile and byte-equal host slot and index. Attack reached two damage observations and the same turn-two choice after joint confirmation of target 3. Perfect Recovery on Verso, target 7, reached turn two with both peers live in these cases.

| Owner | Input | Host to guest / guest to host | Observed result |
| --- | --- | --- | --- |
| P1 host | No press | Loopback | Both verified `m0` after the actual end event. |
| P1 host | Early press | 55 / 30 ms, ±10 ms jitter, seed 23 | Both verified `f0`. |
| P2 guest | Ordinary interval | Loopback | Both verified `s0`. Each then ran the queued skill once. |
| P2 guest | Final quarter | 40 / 80 ms, ±15 ms jitter, seed 42 | The guest reported `p0`. The host still had an empty reaction at proposal, then observed `p0` after approval. Both verified the same result 529 ms after the first proposal. |

Lean checked the consecutive traces (four events for Attack and five for each Recovery). The timer check keeps map dispatch, deletion and rescheduling behind the pending result even while the separate QTE clock advances. The private trial does not directly observe native map deletion. The offline hooks and Lean projection cover that boundary conditionally. The occasional map-load crash occurred before combat and both windows were closed. The harness now warms up both menus and staggers map loads. All 894 regression checks passed.

The test driver after `5f4481b` queues the current Perfect Recovery using the native stats method on disposable copies. The first attempt stopped at serial six. UE4SS returned a Lua table from `GetForcedSkillPreviousTargets` rather than a reflected array. The adapter now validates both representations and rejects missing or noncontiguous indices. The retry verified the skill at serial six and counted one `ExecuteSkillScript` per game. With forced auto-attack added, the real pool had multiple eligible heroes. Both games verified target 6, each called `ExecuteAttackAction` once with the same pending skill still present, and both reached Monoco on turn three. An earlier seed selected target 7 on both copies. Lean accepted the six serials of each successful follow-up recording.

**Still untested in the live game.** Holding a known due effect in the middle of a delayed grade and observing that exact map key remain until release. The verified real-time expiry and a stale clock do not establish that a live key was present. The simulated test holds action 4 until verification. These runs cover player actions, not an incoming enemy hit.

## Relevant files

- [NativeCoop/Bridge/transitions.lua](../../NativeCoop/Bridge/transitions.lua)
- [NativeCoop.Tests/Testing.md](../../NativeCoop.Tests/Testing.md)
- [Formal/Tracing.md](../../Formal/Tracing.md)
- [Formal/CheckTransitions.lean](../../Formal/CheckTransitions.lean)
