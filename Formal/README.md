# NativeCoop verification

**What must be true before either PC can relay input?** Both games must have confirmed the same host checkpoint, the receiving side must have heard its peer finish, controller ownership must be current, and both observations must agree on the gameplay context. An input can still produce different results if the games independently select an enemy target.

This project contains a Lean 4 model of those decisions, an executable comparison with the companion and bridge, the current partial combat snapshot protocol and a proposed full host decision log. Lean is a development dependency. Players do not need it.

## Can an attack start before agreement?

The [cached Blueprint checks](Kismet.md) connect the combat release rule to the control flow of eight functions in Steam build 23765773. For an ordinary target confirmation, the extracted code reaches the attack request only on the accepted branch. This guarantee assumes the bridge can intercept the predicate and supply the intended output.

The original player-turn function can select a random target or consume a queued skill before the choice menu appears. The original effect function can also continue after diagnosing an open QTE. Separate checks now cover the deferred player turn and the earlier sequence clock comparison. The live hook behavior still needs confirmation.

Run `.\Formal\Verify.ps1 -Kismet -ProofsOnly` with the two local atlas caches. The check runs offline and does not launch either game.

## One hit from defense to the next beat

[HitSync](Coop/Combat/HitSync.lean) checks a connected enemy hit from the authenticated defense window through damage, ordered callbacks, revival completions and the next host branch. `same_revision` proves that replicas starting together and replaying one immutable host log agree on the entire modeled state at the same serial. Delivery can be delayed, repeated, reordered or lost. Progress requires the missing entry to arrive with enough replay capacity.

See [scope and assumptions](Combat.md#one-hit-from-defense-to-the-next-beat) and the [executable scenarios](CombatDemo.lean). The offline proof assumes trusted host observations. The [live protocol](../NativeCoop/README.md#confirming-an-enemy-hit) compares a subset of the evidence after local callbacks. The proof leaves the native engine, observation hooks and actual transport outside its scope.

## Private campaign transitions

[Transitions.lean](Coop/Transitions.lean) models one queue head for the [campaign protocol](../NativeCoop/TRANSITIONS.md). It checks agreement on the event key and serial, host commit before guest execution, verification before retirement, local deadlines and at most one invocation per serial across arbitrary command lists. The oracle compares all 50 role and phase combinations with the companion and 160 timing cases with the actual Lua guard. The proof assumes honest observations, ordered delivery, a correctly bound continuation and a fresh session. It cannot establish that Unreal will call a hook, that its output parameter is writable, or that side effects inside a Blueprint are reversible.

The interaction model distinguishes registering a prompt from dispatching its action. It requires one nearby candidate for a fresh guest proposal and an authorized command for execution. The oracle compares 360 guest preparation decisions with Lua. [Victory.lean](Coop/Victory.lean) proves that both held victories must agree on encounter, world, turn, ordered damage flags and outcome before the host commits. A guest needs the host's commit. A changed local manager, pending resurrection, missing hold or early reward prevents modeled release. Another 192 cases compare these checks with the companion and bridge. Native damage amounts, the contents of loot rolls and pause behavior are outside those proofs.

Run `lake env lean --run CheckTransitions.lean <private-log>` in this directory on a completed two-instance driver log. The checker reads the host and guest observations, rejects skipped, regressed or unauthorized phases, and requires consecutive serials and both verifications. An incomplete log cannot establish agreement. Keep these logs out of the repository.

For a fresh `-FirstTrial` run with 25 unlocked rows, append `--tower-victory`. This stricter check rejects conflicts and requires the seven events from arrival through tower exit, followed by matching world, leader, final turn and hit count. Between battle entry and verdict it accepts verified `pick`, `forced` and `grade` events with ordered turn numbers. The default mode can accept a verified prefix that ends before the return. The closing-line proof in [Victory.lean](Coop/Victory.lean) assumes the local dialogue observations are accurate and requires zero choices, the same widget, host exploration, a matching outcome and a fresh host commit.

[CombatChoice.lean](Coop/CombatChoice.lean) models matching attack windows, the non-owner receiving one grade, exact callback prefixes and the delayed release at verification. The host needs the guest's applied receipt. The guest needs a verified host. Arbitrary duplicate or reordered commands can produce at most one release per head. The oracle checks 360 grade histories against the C# implementation. Separate Lua fixtures exercise ordered target confirmation, pause ownership, the assigned controller, the Perfect predicate, failed inputs and silent expiry. These checks assume correct local observations and working Unreal hooks. They cannot prove that every game action visits these hooks or that a paused game preserves real-time deadlines.

[SharedControl.lean](Coop/SharedControl.lean) also checks the release condition for the first held P1 choice on a turn. It composes the existing relay agreement with a fresh local sample, an empty transition queue and a bound on the hold. The model assumes the game respects the pause. It cannot prevent physical input before the bridge observes a new choice.

## Proposed lobby and synchronized controls

Run `lake build` and then `lake env lean --run LobbyDemo.lean` in this folder. The [walkthrough](LobbyDemo.lean) uses synthetic saves, six PCs and seven named controllers. Two players on one guest PC share a character and Party. Try changing the second controller's PC to see the cross-PC grant rejected.

The [live lobby](../NativeCoop/START-HERE.md#players-and-controls) has two PCs, up to three named controllers, a named room, host-assigned party positions and an optional designated group defender. The relay proofs check the unique sender and port of a selected seat. The oracle tests every supported layout against the roster decoder and pad filter. The larger specification also models six PCs, shared grants, mode transitions, synchronized QTE windows and deferred presentation. These remain broader than the live implementation. The walkthrough does not access Steam, the network or any real save.

| Stage | Rule checked in Lean |
| --- | --- |
| [Open a save](Coop/Profiles.lean) | Before changing modes, preserve the exact prior slot, index, mode and generation. Reject a missing or stale receipt. Keep earlier backups. A same-mode reopen adds no backup. |
| [Create a lobby](Coop/Room.lean) | The host chooses a nonblank title, capacity, optional verifier and availability policy. A protected room needs approval bound to the client, verifier and fresh session. |
| Join | Press Y to reserve a controller. Each reservation occupies a slot while the player types a name with the controller keypad or physical keyboard. Names are labels. Identity comes from the authenticated PC and controller port. |
| Assign | A named controller may have zero or many roles. Multiple controllers may share a hero or Party only on one PC. The first host controller gets Party by default. An assignment to a locked hero stays dormant until unlock. |
| [Start a cue](Coop/Prompts.lean) | All connected PCs acknowledge the same save, roster revision, sequence, beat and input window. Missing controllers block the cue. Attack QTEs use the actor's role. Shared defense uses Party across the whole declared multi-target sequence, even when just one hero is hit on a particular beat. Individual mode asks for each distinct affected hero. |
| Respond | A named, authorized controller reports a valid action in the local half-open interval from opening through just before closing. The first valid success wins for that role. A miss needs an explicit closed-window report from every eligible controller. Silence leaves the result pending. |
| [Settle](Coop/Resolution.lean) | The host orders reports. All required roles must resolve, the input window must close and the callback queue must drain. A roster edit invalidates the old cue. A repeated receipt cannot advance the same peer twice. |
| [Display](Coop/Presentation.lean) | The HUD lists the active role holders and a latency entry for every connected PC, including pending samples. Owner PCs have zero artificial delay. Spectator offsets use half the supplied p90 RTT, capped at 120 ms. A late cue defers the rest of that track. Playback preserves order at original speed or fits a time budget. Shared release requires matching results and completion from every PC. |
| [Death effects](Coop/Survival.lean) | Given the specified callback order, Healing Death can save an ally from an otherwise lethal hit below their maximum health. Shielding Death can absorb a shieldable hit. A queued notification alone cannot rescue an ally who has already died. |

The player limit includes the host's named controllers and pending reservations. Each PC has four modeled ports. The host and the controller's own PC can edit that controller's grants. New connections and Y reservations happen in the lobby. In-game settings can reserve unavailable characters regardless of the lobby restriction. An unassigned role requires a new grant before its next cue.

The model assumes trusted save verification, password checks outside Lean, authenticated sender IDs, fresh session IDs, accurate local clocks, a correctly declared target set and a complete host event stream. An unresponsive peer can block progress. The model proves safety properties under these assumptions. It supplies no evidence that an Unreal callback arrived or that a given animation, counter or passive would run in a specific fight.

## What the game scan covers

The [combat model](Combat.md) imports the private catalog, traces branches and delayed callbacks, and projects a subset of skills and passive effects. Run `-Atlas` to generate the per-entry coverage report in `dist/combat-lean/coverage.csv`. Run the default check for synthetic fights that need no game installation.

The deadline totals cover the subset of sequences with identified hit groups. Only the extracted dependency kind, time gap and tick rate go into the generated Lean timing proofs. A repeated timing pattern can occur in many attacks. A safe timing calculation assumes the underlying dependency list is complete.

On Steam build 23765773, 530 of 1,075 sequences contributed 1,777 hit groups and 3,271 dependency edges. At the baseline assumptions, 870 groups fit, 26 need a hold and 881 need review. Review includes unknown consumers and sequence boundaries. The other 545 sequences are outside those checks. No conclusion about their safety follows. Skills, equipment, enemy action handlers and animation tracks in the catalog are not full executable combat models.

## Reproduce the checks

Use [Lean 4.24.0](https://github.com/leanprover/lean4/releases/tag/v4.24.0) with Lake and the .NET 10 SDK. The Lean library has no third-party packages. From the repository root in PowerShell, run

```powershell
.\Formal\Verify.ps1
```

Use `-ProofsOnly` to skip .NET and the decision comparison, or `-NoRestore` if the test project has already been restored. For portable toolchains, `-LeanBin` takes the directory containing Lean and Lake. `-DotNetRoot` takes the SDK directory and uses the checkout's local NuGet cache. The script also recognizes the unpacked Windows toolchain under `.local/lean-toolchain/lean-4.24.0-windows`.

The individual commands from the `Formal` folder are

```sh
lake build
lake env lean -DwarningAsError=true Audit.lean
lake env lean -DwarningAsError=true --run LobbyDemo.lean
lake env lean -DwarningAsError=true --run CombatDemo.lean
lake env lean -DwarningAsError=true --run Oracle.lean .lake/decisions.txt
dotnet run --project ../NativeCoop.Tests -c Release -- --lean-decisions .lake/decisions.txt
dotnet run --project ../NativeCoop.Tests -c Release
```

[Audit.lean](Audit.lean) inspects the transitive axiom dependencies of theorems under `Coop`. Its allowlist contains `propext`, `Classical.choice` and `Quot.sound`. In particular, a proof depending on `sorryAx` fails the audit. [Oracle.lean](Oracle.lean) generates fresh decision cases. [LeanDecisions.cs](../NativeCoop.Tests/LeanDecisions.cs) runs those cases through production code with mock devices and actors. No Steam session, real save, controller or second PC is required.

## Bounded speculation and rollback

Run the small offline demo from the repository root.

```powershell
dotnet run --project NativeCoop.Tests -c Release -- --shadow-demo
```

[Shadow.cs](../NativeCoop/Shadow.cs) simulates one enemy attack. It has no connection to the live session, Unreal, controller output or saves. The caller supplies a unique load, encounter and attack identity, an immutable initial party, fixed targets, damage, and all relevant deadlines for each beat. Calls are serialized. Only the authenticated controller owner may report for a slot. Slot numbers start at zero.

1. `Open` records a beat. The default limits are three outstanding beats, 81 simultaneous alternatives and 250 ms from the oldest beat. The configurable maxima are eight beats, 243 alternatives and two seconds. Each beat accepts up to 16 reads. Inputs use a monotonic millisecond clock. A fresh head may wait for real reports even when prediction is impossible.
2. `Preview` rebuilds disposable futures from the confirmed world. Each missing defense contributes miss, dodge and parry alternatives. Every known answer contributes only itself. Multiplication is checked before expanding the next batch. The simulator never samples a subset to fit the limit.
3. An additional beat requires agreement on all declared reads in every previous beat. Hit and target reads check eligibility for a fixed roster. Life reads also compare staged deaths and revivals. Counter reads compare defense histories. Status reads compare the complete board and effects. An interruption in any future prevents extension. A split can be inspected offline but cannot advance.
4. An unknown or missing read, an exceeded bound, or a missed deadline stops speculation. The deadline test uses time since the beat plus the input lead for hits and counters, with a configurable peak rate. The defaults are 100 ms and 1×. An elapsed limit never converts a missing reply into a miss.
5. `Report` accepts a slot's first matching defense. The next preview rebuilds the entire uncommitted suffix. `Rollback` suspends projections until the head is settled and retains input evidence. Old preview objects are diagnostic snapshots with no operation to install them.
6. `Confirm` accepts only the current head from the host, with every report present and no outstanding host reactions. It computes the real result again from the checkpoint and publishes one simulation receipt. The revision advances once. A confirmed interruption clears the remaining journal. Otherwise later beats keep their original timestamps.

The demo gives a guest one revival and an on-death attack. A speculative miss would reduce enemy HP, consume the revival and grant ally AP. A parry arrives after the 66.7 ms retarget deadline. The expired preview is discarded and none of the hypothetical effects appear in the receipt.

### What is verified

[Shadow.lean](Coop/Shadow.lean) is parameterized by a pure deterministic reducer and the observation required by each read. Its theorems are checked by the default build and axiom audit.

| Theorems | Guarantee in the model |
| --- | --- |
| `exhaustive`, `choice_count`, `only_owner`, `cannot_overwrite`, `narrows` | Enumerate exactly the compatible assignments. A valid late defense can only narrow them. |
| `bounded`, `attempt_ok`, `safe_read`, `replay_complete` | A successful preview respects the limits, includes every compatible path, and permits a read only on unanimous, defined observations. |
| `rollback_preserves`, `rollback_same_commit`, `from_checkpoint` | Discarding projections preserves the checkpoint and reports. Only the head with all real defenses can yield a receipt. |
| `never_republish`, `rebase`, `late_reply` | Later revisions reject an old ticket. Replaying the remaining inputs after a late answer preserves the serial result and staged effect order. |

The concrete reducer uses synthetic rules. All targets take damage together, each equipped Death Bomb deals 10 damage to one enemy, Second Chance restores full health once, and each Energising Revive grants three AP to living allies up to nine. These parameters and the order are fixtures. The observer assumes fixed damage and targets. Random targeting, timing of native callbacks, conditional skills and other dependencies require explicit modeling or a hold.

[Oracle.lean](Oracle.lean) generates 6,912 comparisons of C# forecasts, branch contents and receipts for the three layouts. [ShadowTests.cs](../NativeCoop.Tests/ShadowTests.cs) also reorders three consecutive inputs in 162 runs. With `-Atlas`, the suite replays each local hit group under all three profiles with a synthetic guest KO risk and then confirms a late parry. It compares the timing outcome to the kernel-checked plan. The atlas run uses a 500 ms horizon to isolate timing from the default 250 ms cap.

The proofs cover the Lean model. The executable comparisons are finite tests of C#. Authentication, complete identification of dependent reads, trustworthy host settlement, unique attack IDs and sequencing of calls remain assumptions. A partition can leave the simulation waiting. No proof here authorizes rolling back native game state.

## Combat deadlines

[Deadline.lean](Coop/Deadline.lean) describes a proposed rule for allowing the next combat decision to proceed without pausing. The generic proofs and synthetic examples run in the default build. To check a real game build as well, generate the [combat atlas](../Tools/CombatAtlas/README.md) and run these commands from the repository root.

```powershell
.\Tools\CombatAtlas\Mine.ps1 -Game $Game
.\Formal\Verify.ps1 -Atlas -ProofsOnly
```

Use a full scan when upgrading from an earlier scanner. Omit `-ProofsOnly` to include the existing companion regression tests. No generated game data is needed in Git.

### Forecast

The relevant deadline may be a target selection, counter, status effect, life check or the next hit. An uninterrupted plan must meet every listed deadline. A tie leaves the order of operations unresolved. For each edge, the strict test is

```text
(RTT + processing + skew + reserved input lead) × ticks per second × peak rate percent
    < gap in ticks × 1000 × 100
```

The input lead applies to hits and defense or counter cues. Processing includes the two game loops, host decisions and callback completion. Skew covers residual clock alignment error. The profiles are examples with a hypothetical single round trip. Supply a valid upper bound on playback speed for any actual guarantee.

| Scenario | RTT | Processing | Skew | Input lead | Peak rate |
| --- | ---: | ---: | ---: | ---: | ---: |
| Fast | 30 ms | 25 ms | 10 ms | 80 ms | 1× |
| Baseline | 100 ms | 80 ms | 20 ms | 100 ms | 1× |
| Stress | 150 ms | 110 ms | 40 ms | 100 ms | 1.25× |

For example, the Mask of Sadness sequence has a candidate retarget 1,600 ticks after a hit. The next hit is 13,600 ticks later measured from the same origin. At 24,000 ticks per second, 200 ms of settlement time misses the retarget even though 300 ms including the input lead fits before the next hit.

`every_use_in_time` proves the strict inequality for each entry when actual elapsed time and peak rate stay within bounds. `any_blocker` rejects a plan with even one missed deadline. Empty lists, zero slack, unresolved actions and missing boundaries never qualify. The atlas distinguishes a known miss (`hold`) from insufficient evidence (`review`). Both prevent an uninterrupted pass.

[Mined.py](Mined.py) reads the local SQLite database in read-only mode, verifies one plan per hit tick, checks the displayed forecasts using rational arithmetic and writes private Lean examples to `.lake/Mined.lean`. Only integer durations, rates, enumerated uses and expected Booleans enter those examples. Identical lists share one proof. Lean checks all three forecasts and the baseline next-hit-only comparison with `decide +kernel`.

### Runtime obligations

The host freezes the affected controller slots for one beat. `whole_party` requires receipt from each correct owner for that beat. Repeated answers from a single player cannot stand in for another. `committed` and `once` require a matching host result and a fresh revision. `lifecycle_barrier` imports the existing replica checks for history and life agreement. `cannot_skip_followup` blocks advancement while a completed callback has children or siblings outstanding. An interrupt cancels progression. `no_bypass` requires both a real settlement and sufficient time for every modeled use.

This model assumes authenticated reports, correct host selection of the affected roster, complete reaction tracking and accurate timing bounds. The model does not determine which passive fires first or when native code resolves an effect. It cannot prove that static analysis found every relevant dependency. The current companion has no deadline scheduler. Integration, profiling and live two-PC testing remain separate work.

## Campaign protocol

A ticket identifies a session, a monotonically increasing load number and one snapshot of a selected slot and its index. The host can request the same bytes repeatedly. The load number still changes. The guest may retain old files during a reload, so the model tracks verification, installation and world confirmation separately.

```mermaid
flowchart LR
    A[Host requests a private checkpoint] --> B[New ticket disables input]
    B --> C[Host enters world]
    B --> D[Guest verifies snapshot]
    D --> E[Guest save manager is idle]
    E --> F[Install and read back private files]
    F --> G[Guest enters world]
    C --> H[Host completion reaches guest]
    G --> I[Guest completion reaches host]
    C --> J[Host may relay]
    I --> J
    G --> K[Guest may relay]
    H --> K
    J --> L[Check each gameplay frame]
    K --> L
```

| Proof | What the model guarantees |
| --- | --- |
| [Campaign](Coop/Campaign.lean) · `run_sound`, `ready_agreement`, `host_provenance` | For any finite event trace from initialization, readiness implies two world confirmations and the verified host snapshot in guest storage. A changed ticket comes from an isolated host request. |
| [Room startup](Coop/CampaignRoom.lean) · `admission_requires_every_profile`, `every_guest_installed`, `slow_guest_blocks` | The host and one to five guest connections must confirm their profiles and roster before capture. One ticket identifies the files. Before the host can release any channel, every guest must have verified and installed that slot and index and confirmed its load under the same membership revision. |
| `epoch_monotone`, `slot_fixed`, `no_second_install`, `stopped` | Loads never go backward, the selected slot stays fixed, a duplicate install has no effect, and a disconnected session cannot resume. |
| `progress` | A specific sequence of successful delivery, idle storage, confirmations and acknowledgments reaches readiness. Indefinite stalls and permanent packet loss remain possible. |
| [Admission](Coop/Admission.lean) · `preserves_old`, `exactly_new_cases`, `never_skips` | The receiver retains every previously valid admission on well-formed counters. It can use a new header's completion report for the previous load. It cannot skip a load or waive local completion. |

### A reproducible failure

The [combined acknowledgment test](../NativeCoop.Tests/CampaignTests.cs) drives two real `CampaignLink` instances with synthetic saves. The host and guest both finish load 1. The host learns that the guest finished. Before sending a standalone completion report, the host starts load 2.

| Guest observation | Old decision | Current decision |
| --- | --- | --- |
| Current 1, local completion 1, last host report 0, next header (2, 1) | Disconnect | Accept load 2 with input disabled |
| Local completion still 0, next header (2, 1) | Reject | Reject |
| Current 1, next header (3, 1) | Reject | Reject |

`combined_witness` constructs that first state from initialization. [CampaignLink.CanAdvance](../NativeCoop/CampaignLink.cs) implements the revised predicate. The host still requires local readiness and a guest confirmation before starting another load. Only the host can send checkpoint payloads.

## Gameplay and combat

[Relay.lean](Coop/Relay.lean) models the three pad layouts, exploration leader, integer positions, map and load, battle turn, ordered actor IDs, turn flags, knockout flags, skill owner and effect. It checks the 250 ms packet and 500 ms echo limits, controller revisions and focus. Guest movement corrections also require at most 100 ms excess delay. The model allows stat differences among living actors so that reconciliation can occur.

- `relay_after_load` connects the campaign invariant to the per-frame gate. `fight_agreement` excludes a waiting turn and differences in the observed battle key.
- `bounded_step` caps a single movement correction at 30 cm. `settles` bounds the ideal residual to 12 cm for a stationary target initially within 25 m. It assumes every correction is applied without collisions, prediction changes or new movement. The integer bound rounds the residual upward at each step.
- `buffered_hit` covers a single newly pressed eligible button with the same skill, same turn and exactly one effect of lead. The edge expires after 120 ms. `no_repeat` consumes that queued edge once and `pulse_expires` bounds the 24 ms virtual press. Physical holds and simultaneous raw inputs are separate.

### Combat results in this build

[Replica.lean](Coop/Replica.lean) models [State.CanInstall](../NativeCoop/State.cs) and the guest's [battle bridge](../NativeCoop/Bridge/battle.lua). For a fixed, validated action, the two sides may disagree on an attack target. The guest can accept a newer host target from the same encounter when the groups have compatible sizes, teams and life states. A fallen target keeps its identity. Input remains suspended until observations agree. Only positive-to-positive HP corrections are permitted.

- `authority` and `event_barrier` prove the sender, scene, encounter, target group and lifecycle preconditions. `instant_revive` rejects a death and revival seen on only one PC, even when current HP agrees.
- `no_life_transition` and `nonliving_unchanged` exclude a zero crossing and any HP change to a dead, queued or dummy row. `preserve_history` keeps observations of native events intact.
- `accept_targets` and `no_replay` cover the target update and high-water mark. The ordering assumes the game thread issues monotonically increasing ticks within a session. The session checks freshness separately.

Scene and target shape are equality classes after parsing. History is a bounded sequence of observed notifications. The model assumes that actor references resolve correctly and observations are complete. It cannot prove that every Unreal ability called a particular hook, that a target correction beat the damage calculation or that all secondary effects agreed.

### Why combat can still diverge

[Authority.lean](Coop/Authority.lean) contains an executable counterexample. Two characters have 10 HP each. A 10-damage enemy attack targets different characters on the two PCs. The resulting knockout flags differ, so the existing relay refuses the correction. `hidden_choice` proves that a predictor given only the same pre-hit observation cannot always give the correct post-hit HP in this example.

The rest of that module proposes a host decision log. A player sends a skill ID for an assigned character. The host looks up cost and damage, checks the turn and AP, and adjudicates enemy targets, parries and hits. A committed command increments a revision. A client accepts full results from the host for its current load in increasing revision order.

`converges` proves that an older replica reaches the latest full modeled snapshot if that snapshot arrives, even with arbitrarily reordered older results and subsequent duplicates. It assumes a single authoritative history and an authenticated host. A conflicting result at an already accepted revision, a permanently missing latest result, or a divergent state outside the snapshot falls outside the theorem. This theorem covers the proposed full log. The runtime sends partial results and still relies on Unreal to resolve controller actions and trigger passives independently on each PC.

## Evidence and limits

The cross-check has 23,086 generated cases. The 254 profile checks cover both host isolation states and every combination of guest confirmations for zero through six guest streams, including the two unsupported room sizes. The model assumes one truthful report per authenticated channel. The launcher checks the game’s local private directory and roster. A remote report alone cannot prove the other machine’s filesystem state.

[LeanDecisions.cs](../NativeCoop.Tests/LeanDecisions.cs) prints the case counts by category. A disagreement fails the command with its input row. [BattleTests.cs](../NativeCoop.Tests/BattleTests.cs) also exercises separate Lua VMs and simulated target arrays, attacks, queued deaths, passives and revivals.

[Chance](Coop/Combat/Chance.lean) evaluates supplied random reports. It assumes a shared draw and cannot establish its origin. [Rolls](Coop/Rolls.lean) models the new producer for eligible critical hits. It proves that unrelated keys do not advance the occurrence, that draws lie strictly inside the percentage range, and that equal seeds, event keys, occurrences and thresholds imply equal decisions. A counterexample shows why sharing the draw alone is insufficient. These theorems assume correctly identified events, exact integer arithmetic and a nonnegative rational threshold. They make no claim of collision freedom, statistical independence or complete hook coverage.

The Lua and Lean implementations are checked against [Random123's Philox test vectors](https://github.com/DEShawResearch/random123/blob/main/tests/kat_vectors). Run [CheckRollSites.py](CheckRollSites.py) against the local script exports or use `Verify.ps1 -Atlas` to check the getter, comparison, forced endpoints and lock. The trace checker can then [require evidence of shared results](Tracing.md#verify-shared-critical-rolls).

`DamageLog` compares append-only lists of damage reasons and critical flags for a shared encounter. Lean proves that a prefix can wait, that appending to two contradictory histories cannot make them equal and that agreement on return to exploration requires equal histories and observed final turns. The proof assumes faithful observations. It does not establish identical random draws, actors, damage amounts or passive effects.

The [windup proofs](Coop/Relay.lean) assume the two action descriptors have already matched. Release requires both opening revisions to be echoed. A missed opening cannot authorize play, and changing a revision invalidates the old pair. The proof covers the relay decision. Actual callback coverage, sequence timing and whether an effect has already run are empirical questions.

For a [two-process lobby test](../NativeCoop.Tests/Testing.md), run the companion tests with `--paired-lobby`. This exercises the actual lobby and Lua bridge with simulated controllers and actors. The separate Steam test requires two simultaneous native menu reports.

The proofs concern mathematical state transitions. Their connection to C# and Lua is tested on finite inputs. They assume reliable identity for a verified file pair, successful private-path checks, trustworthy engine notifications and serialized decisions. The abstract ticket bundles facts that the implementation obtains across the connection and local mailboxes. Invalid events stutter in the safety model. The implementation can instead terminate a session. The model omits interleavings between threads, partial writes, native game code, floating-point rounding, physical controller passthrough and hidden engine state. The live two-PC test remains necessary.
