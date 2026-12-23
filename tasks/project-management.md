# NativeCoop project management

This is the work index for the **host-owned private campaign**. The original local co-op mod, browser Remote Play and independent-save sessions have separate behavior. [Player guide](../NativeCoop/START-HERE.md) · [Transition design](../NativeCoop/TRANSITIONS.md) · [Formal model](../Formal/README.md) · [Test guide](../NativeCoop.Tests/Testing.md)

**Next on two PCs** — [T014](014-two-pc-trial/README.md) checks a full campaign trial with actual controllers. [Trial.cmd](../NativeCoop/START-HERE.md#check-a-complete-two-pc-trial) automates local verification after exit. The [room implementation](012-multiple-clients/README.md) has passed a complete trial through victory and reload with two game instances on one PC. Larger rooms passed simulated sessions.

## Design declarations

- **D01 · Local rendering.** Each PC runs its own installed game, assets and local co-op mod. The companion exchanges observations, inputs, decisions and the selected private checkpoint. A temporary Windows overlay or a private runtime supplies the bridge.
- **D02 · Authority.** The host owns progression and orders gameplay decisions. The assigned controller owns timing-sensitive responses. The target design gives the host the final combat state and lets each PC present it locally.
- **D03 · Current boundary.** The standard two-PC lobby supports two or three named pads. Campaign rooms enroll two to six PCs with one or two pads per computer in supported layouts. Real Unreal coverage includes two copies on one machine. Larger rooms use simulated game adapters. The bridge gates selected paths and compares observations that can omit hidden state.
- **D04 · Evidence.** Lean proves properties of the modeled paths under stated assumptions. Simulated actors test the implementation. One-machine Unreal sessions test hooks. Two physical PCs test the player experience. Record which kind of evidence supports every completion claim.

## Invariants

These are properties the design must preserve. An uncovered path remains an open risk even if another path satisfies the same invariant.

| ID | What must stay true |
| --- | --- |
| I01 | The host owns campaign progress. Every admitted campaign session starts by transferring the selected host checkpoint and matching index into a fresh private guest profile. Both peers must confirm the load before gameplay. Guest writes stay outside normal saves. The overlay restores the original installation view. |
| I02 | Only a current grant can authorize input. A guest cannot independently start a shared transition. Network data cannot select an arbitrary local object or function. Movement correction grants no authority. |
| I03 | A committed event matches the session, load, serial and decision context. A continuation runs at most once. Stale messages, duplicates and messages from an earlier load cannot release a later event. |
| I04 | The assigned player judges a reaction against the agreed local window. A delayed report does not turn a success into a miss. Silence is unresolved. One player's follow-up cannot close another player's valid window early. |
| I05 | A dependent effect waits for its prerequisites. Resolve damage, shields, death effects, revival, retargeting and interruption in the evidenced order before the next dependent hit, counter or reward. |
| I06 | Combat speculation stays in the shadow simulation. Players never see a committed death, revival, skill or reward undone to correct speculation. Late feedback preserves the action order. |
| I07 | Missing evidence suspends affected controls. A contradiction stops progression until explicit recovery. Do not replay irreversible effects to repair disagreement. |

## Requirements

The current baseline is the pushed build `bfb7476`. The task list distinguishes extending coverage from verifying behavior already implemented.

| ID | Player outcome | Baseline and remaining gap | Tasks |
| --- | --- | --- | --- |
| R01 | Sync the current host save and load it automatically on joining. | Verified automatic download, isolated installation, recovery after disconnect and changed host reloads. The local reports compare the build, controller layout and each completed transfer. | [T010](010-campaign-saves/README.md) · [T017](017-session-start/README.md) |
| R02 | Explore as one party and share menus, encounters, travel and results. | P1 leads. Some paths can wait for agreement. Others are observed after they start. Cursor and travel coverage is incomplete. | [T007](007-scripted-transitions/README.md) · [T008](008-shared-menus/README.md) · [T016](016-exploration/README.md) |
| R03 | Start the same attack, resolve the assigned QTE and agree on the outcome. | Target checks, forced turns, grade exchange and selected shared rolls exist. Native hook behavior and full host resolution remain open. | [T001](001-offline-combat-guards/README.md) · [T002](002-live-combat-guards/README.md) · [T003](003-host-combat-events/README.md) · [T006](006-combat-randomness/README.md) |
| R04 | Defend assigned characters or the whole party and resolve effects in game order. | P1 is the default group defender. Compared local results can still disagree. Some mechanics require host observations or further evidence. | [T004](004-defense-windows/README.md) · [T005](005-effect-order/README.md) · [T015](015-mechanics-evidence/README.md) |
| R05 | Keep defense rhythm under jitter and show late reactions before the counter. | Two local games reproduced assigned Luster parries and dodges and the Party jump and counter on Cruler. Other moves and broader presentation timing need coverage. | [T009](009-delayed-reactions/README.md) |
| R06 | Name players, assign characters and Party, and see current control and latency. | In the standard two-PC lobby the host can edit character and Party assignments on the Team overview. The host can limit edits to available heroes. Shared P2 passed the connection tests with simulated pads. Physical controller validation remains in T014. | [T011](011-controller-grants/README.md) |
| R07 | Play across up to six PCs, with multiple local controllers. | The [room menu](../NativeCoop/START-HERE.md#campaign-rooms-for-two-to-six-pcs) binds named players, Party and hero ownership for the session. Two, three and six TLS endpoints passed simulated load, reload, attack, defense and disconnect checks. Two local Unreal games completed a trial and loaded a changed host checkpoint. | [T012](012-multiple-clients/README.md) |
| R08 | Recover from stalls and complete a private session without losing the host checkpoint. | Two real games on one PC completed a 23-turn trial, verified a changed checkpoint and regained control. Two physical PCs with real controllers remain to be tested. | [T013](013-conflict-recovery/README.md) · [T014](014-two-pc-trial/README.md) |

## Task list

Tasks are sorted by permanent ID. **Next** marks the recommended starting point. **Ready** can start offline. **Live check** needs game evidence. **Waiting** identifies work that builds on the listed tasks. **Done** applies only to the acceptance checks in that folder. Use **Active** when work starts.

| Task | Status | Requirement | Invariants | Builds on |
| --- | --- | --- | --- | --- |
| [T001 · Check forced actions and QTE deadlines offline](001-offline-combat-guards/README.md) | Done | R03 | I02, I03, I04, I05 | — |
| [T002 · Verify the combat hooks in Unreal](002-live-combat-guards/README.md) | Done | R03 | I02, I03, I04, I05 | [T001](001-offline-combat-guards/README.md) |
| [T003 · Commit one host-ordered combat event](003-host-combat-events/README.md) | Done | R03 | I01, I02, I03, I05 | — |
| [T004 · Resolve defense on the assigned controller](004-defense-windows/README.md) | Done | R04 | I02, I03, I04, I05 | [T003](003-host-combat-events/README.md) |
| [T005 · Resolve dependent effects before the next use](005-effect-order/README.md) | Done | R04 | I03, I04, I05, I06 | [T003](003-host-combat-events/README.md) |
| [T006 · Bind remaining random choices to combat events](006-combat-randomness/README.md) | Done | R03 | I02, I03, I05 | [T003](003-host-combat-events/README.md) |
| [T007 · Find and gate the next scripted transition](007-scripted-transitions/README.md) | Done | R02 | I02, I03, I07 | — |
| [T008 · Synchronize shared menu selection and confirmation](008-shared-menus/README.md) | Done | R02 | I02, I03, I07 | — |
| [T009 · Present late reactions without visible rollback](009-delayed-reactions/README.md) | Done | R05 | I04, I05, I06 | [T004](004-defense-windows/README.md), [T005](005-effect-order/README.md) |
| [T010 · Verify save isolation and mode changes](010-campaign-saves/README.md) | Done | R01 | I01, I07 | — |
| [T011 · Assign named controllers to characters and Party](011-controller-grants/README.md) | Done | R06 | I02, I04, I07 | — |
| [T012 · Extend the session to six connected PCs](012-multiple-clients/README.md) | Done | R07 | I01, I02, I03, I04, I07 | [T003](003-host-combat-events/README.md), [T011](011-controller-grants/README.md) |
| [T013 · Recover safely after a mismatch or disconnect](013-conflict-recovery/README.md) | Done | R08 | I01, I03, I05, I07 | [T003](003-host-combat-events/README.md) |
| [T014 · Validate a complete private trial on two PCs](014-two-pc-trial/README.md) | Live check | R08 | I01, I02, I03, I04, I05, I06, I07 | [T002](002-live-combat-guards/README.md) |
| [T015 · Close one combat-model coverage gap](015-mechanics-evidence/README.md) | Done | R04 | I05, I06 | — |
| [T016 · Keep exploration smooth across a transition](016-exploration/README.md) | Done | R02 | I02, I03, I07 | — |
| [T017 · Download the host checkpoint at session start](017-session-start/README.md) | Done | R01 | I01, I03, I07 | [T010](010-campaign-saves/README.md) |

## Maintaining the plan

1. To add a task, take the next unused number and copy [the template folder](_template/README.md) to `tasks/NNN-short-name/`. Keep the number when renaming or finishing work. Put related notes and reproducible fixtures beside the task README.
2. Link the folder from the relevant requirement and add a row to the task list. Reference the affected invariants and any dependencies. Edit the declarations or requirements here if the intended behavior changes.
3. Keep status in the task list and detailed progress in the task folder. When a task closes, record the tested revision, checks, result and remaining limits. Leave completed tasks discoverable. Move the next-work pointers when priorities change.
4. Keep private invitations, saves, account data, raw traces and game exports outside Git. Link to the test procedure and summarize the result instead.
