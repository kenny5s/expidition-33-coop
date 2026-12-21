# Combat atlas

Find combat scenarios for NativeCoop from a local Steam installation. The scanner reads the Steam build ID and the game's top-level Unreal containers. It does not start the game, use UE4SS, mount the co-op overlay, access player saves or modify the installation. It skips the `~mods` directory.

The output contains game text and spoilers. Keep the generated data in the ignored folders on your own PC. Distribute only the scanner source. Multiplayer and the game launcher do not depend on the scanner.

The scanner records operand metadata for action, actor, engine and passive scripts. It also writes `wheel.jsonl` for Monoco's mask order and advancement rules and `tints.jsonl` for item strengths and parent scripts. Run a full scan after upgrading the scanner. The [Lean combat checks](../../Formal/Combat.md) use these records to trace branch conditions and selected effect arguments. The private expression report is written to `dist/combat-lean/operands.csv` by `Formal/Verify.ps1 -Atlas`.

## Build and open

Run in PowerShell 7 on Windows x64 from the repository root. Use the .NET 10 SDK and Python 3.11 or newer with the standard library. Set `$Game` to the folder containing `Sandfall`.

```powershell
$Game = 'F:\SteamLibrary\steamapps\common\Expedition 33'
.\Tools\CombatAtlas\Mine.ps1 -Game $Game
Invoke-Item .\dist\combat-atlas\index.html
```

The first run restores [CUE4Parse](https://www.nuget.org/packages/CUE4Parse/1.2.2.202612) and its locked dependencies. It downloads a pinned [OodleUE data decoder](https://github.com/WorkingRobot/OodleUE/releases/tag/2026-06-04-1357) and checks the archive and DLL hashes. It uses the repository's `Mappings.usmap` and UE 5.4 layout. No game data is sent to those services.

* Pass `-DotNetRoot` with the directory containing `dotnet.exe` for a portable SDK. Use `-NoRestore` when the dependency restore has already succeeded.
* For changes to the Python code or viewer, run `.\Tools\CombatAtlas\Mine.ps1 -Game $Game -CatalogOnly`. This reuses the local package summaries in `.local\atlas` after checking the Steam build, mappings and scanner source.
* After a game update, run the full command again. Check the build and counts in `manifest.json` and inspect any `scan_issues` rows. Asset paths, table columns, inherited functions and mappings can change.

## Find a combat case

Open `dist\combat-atlas\index.html` in a browser. Everything is embedded in the file. Search accepts several words in any order within the current table. Select a row for details. Use **Clear** to remove filters and cross-links.

1. Choose **Glaise example** and look at the gold hit markers and green speed keys. Open **Events** and filter by **Hit path**. Inspect the handler and its calls.
2. Open **Team attacks** to compare event-track markers. Use **Hit deadlines** for a broader analysis that also includes the game's action tracks. Select **Retarget example** for the Mask of Sadness sequence.
3. Open **Death & revival** and search for `Second Chance`, `Death Bomb`, `Breaking Death` or `Energising Revive`. Follow the handler links to see the possible calls.
4. Search **Blueprint handlers** for `ShouldQueueRevive` and `ProcessNextPendingResurrect`. These show how a knockout could affect the next hit even when a revival is available.
5. Use **Character skills**, **Pictos**, **Weapon effects**, **Enemies** and **Enemy actions** to vary the build, encounter and branch. **Timing settings** finds immunity parameters. Measuring actual input acceptance requires runtime evidence.

### How to read the data

| Data | What it establishes |
| --- | --- |
| Skills, Pictos, effects | Skill graph membership, item-to-passive references, descriptions and available tuning values. Blank values are unknown. Only an explicit Picto link identifies the associated passive. |
| Enemies and actions | Enemy definitions, stats, related sequences and possible calls, including inherited behavior. Several definitions may describe variants of one enemy. Unused and test entries can be present. |
| Sequence events | A **Hit path** connects an event to a handler with a possible damage call. A **Hit candidate** has a suggestive name. Audio cues, disabled sections and keys outside playback are recorded separately. Missing hit markers do not rule out attacks implemented elsewhere. |
| Timing | Milliseconds are measured as `1000 * (tick - start_tick) / ticks_per_second`. Speed curves, interpolation, branching, pausing and difficulty can change experienced timing. Neither key spacing nor immunity duration gives an exact parry window. |
| Team attacks | A handler references a sequence and can call `AcquireTargetAllHeroes`. These references may be on different branches. The handler may also buff or heal. A listed sequence need not hit every hero. |
| Death and revival | A search of passive names, descriptions, event folders and function names. Possible calls include immediate and queued revival. Static references cannot establish the order of triggers, cancellations or target eligibility. |

The scanner follows explicit Blueprint jumps, entry points in shared event graphs and recognized latent continuations. It collects possible references across branches. Dynamic calls, compiled native behavior and run-specific conditions limit coverage. Use the catalog to generate test cases. Only a runtime trace can show the precise path taken.

## Dependencies between impacts

The original `events` and `party_attacks` tables measure event tracks. Some combat effects are authored separately in the game's `BattleKeyframes` byte tracks. The dependency analysis combines both sources for enemy and Gestral sequences. It checks the mapped action enum, section membership, enabled state, playback range and section bounds.

The scanner follows self-bound `BindActionEffectEvent` callbacks referenced by a sequence's setup handler. An integer switch can eliminate a branch only when the comparison reads the handler's saved `ActionEffectIndex` and the subsequent jump tests the matching result. Numbering starts at zero on a single uncut primary track. Multiple possible callbacks, overlapping lanes and missing links are flagged. A handler may reference more than one sequence on different paths.

| View | Interpretation |
| --- | --- |
| **Decision points** | Possible damage, target selection, defense or counter, lifecycle and status calls. Names identify potential consumers of state. A handler can have multiple roles. A reachable timer can insert an unkeyed effect. |
| **Deadlines** | For each possible hit tick, the earliest later use of each kind through the next hit, inclusive. The gap between different callbacks on the same tick is zero. An unknown source adds an immediate review flag. A missing successor has a blank boundary, with no assumed delay. |
| **Hit deadlines** | One row per source tick with forecasts for the three [Lean scenarios](../../Formal/README.md#combat-deadlines). The first gap is a duration. The next hit column is also a duration from the same starting point. The baseline uses all identified uses. Hit only considers just the next impact. |
| **Reactions** | Evidence for possible death, kill and revival effects. Descriptions and function names identify candidates. The host must track the callbacks actually triggered, including any queued revival. There is no fixed duration inferred for a passive. |
| **Coverage** | Every selected sequence has a row. Unbound keys lack an identified callback. Ambiguous keys may have more than one interpretation. Zero hit ticks gives no assurance that a sequence is harmless. |

The estimates use exact authored ticks. The rate bound is an input to each scenario. A live system still needs bounds for game speed, frames, jitter and callback completion. The separate timing calculator's modeled slow-motion durations are excluded from these proofs.

On build 23765773 the scanner found 2,062 active action keys across 825 selected sequences. It resolved 1,684 to a single callback, flagged 121 ambiguous keys and left 257 unbound. The combined channels yielded 1,777 potential source ticks in 530 sequences. This includes variants and conditional code. Each callback's internal order, projectile travel and effects in other sequences remain outside the static timeline.

To find cases where the next hit gives a misleading deadline, run this query against the generated database.

```sql
SELECT sequence, from_ms, first_use, first_gap_ms, next_hit_ms
FROM plans
WHERE baseline = 'hold' AND hit_only = 'fits'
ORDER BY first_gap_ms;
```

Run `python -I Tools/CombatAtlas/test_dependencies.py` from the repository root for synthetic decoder tests without a game. Run `.\Formal\Verify.ps1 -Atlas -ProofsOnly` after mining to validate the local catalog and check all timing plans in Lean. The viewer and CSVs contain spoilers and remain local.

## Reproducible queries

Use `dist\combat-atlas\catalog.sqlite` for joins or the corresponding UTF-8 files in `dist\combat-atlas\csv` for inspection. Use asset paths when joining sequences across tables. IDs and paths belong to a specific game build.

```sql
SELECT sequence, distinct_hit_markers, min_gap_ms, marker_ms, attack_handlers
FROM party_attacks
WHERE distinct_hit_markers >= 2
ORDER BY min_gap_ms;

SELECT time_ms, event, handlers, calls
FROM events
WHERE sequence = 'SEQ_Glaise_MultiAOE'
  AND state = 'keyed' AND category = 'Hit path'
ORDER BY tick;

SELECT picto, cost, triggers, effect_calls
FROM pictos
WHERE link = 'explicit' AND passive_id IN (SELECT id FROM lifecycle)
ORDER BY picto;
```

### Reference run on Steam build 23765773

The scan read 4,635 selected packages with no reported package failures. These include the Action_AddBuff Blueprint, four damage, healing and status enums, and 15 supporting Blueprints for combat, inventory and character mechanics. It found 165 character skills plus nine item actions, 342 Picto entries with 288 explicit passive links, 657 passive definitions, 351 weapon-effect links and 434 enemy definitions. Of those enemies, 427 have related sequences. The 1,075 sequence assets contain 13,094 event keys. Only 386 in-range keys across 133 sequences met the hit-path criterion. Of 219 team-targeting candidates, nine have multiple distinct hit-path times. There are 37 candidate death, kill or revival effects.

For the [Lean passive checks](../../Formal/Combat.md#replaying-observed-callbacks), regenerate the atlas after updating the scanner. The local summaries preserve class defaults, delegate names, switch arms, array elements and the card and Perfection maps. The supporting Blueprints supply additional evidence about shared state such as damage caps. Keep the summaries local.

For Glaise, `MultiAoe` references the regular and alpha sequences. On the regular track, `Attack_AOEBigCombo` can call `PerformStandardHitOnCharacter` at markers near 1,583, 2,950 and 5,233 ms. A 0.7 speed key precedes each marker.

A useful simulation starts with one lethal miss and another player's successful defense on the same beat. Vary message order, allow immediate or queued resurrection, and include the case where a death effect kills the attacker. Check that every peer agrees on the next eligible targets and that each effect occurs only once. Preserve the authored rhythm while the next hit remains independent of the unresolved effects. Use a focused trace to establish the actual order before treating a branch as a rule.

`verify.py` runs after generation. It checks SQLite integrity, row and field agreement across all three outputs, references, timeline conversions and build-specific regression cases. To run it separately, use `python -I -X utf8 .\Tools\CombatAtlas\verify.py .\dist\combat-atlas`.
