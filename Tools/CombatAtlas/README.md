# Combat atlas

Find combat scenarios for NativeCoop from a local Steam installation. The scanner reads the Steam build ID and the game's top-level Unreal containers. It does not start the game, use UE4SS, mount the co-op overlay, access player saves or modify the installation. It skips the `~mods` directory.

The output contains game text and spoilers. Keep the generated data in the ignored folders on your own PC. Distribute only the scanner source. Multiplayer and the game launcher do not depend on the scanner.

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
2. Open **Team attacks** to compare other sequences by their marker count and shortest gap. The first rows prioritize multi-hit candidates.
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

The scan read 4,615 selected packages with no reported package failures. It found 165 character skills plus nine item actions, 342 Picto entries with 288 explicit passive links, 657 passive definitions, 351 weapon-effect links and 434 enemy definitions. Of those enemies, 427 have related sequences. The 1,075 sequence assets contain 13,094 event keys. Only 386 in-range keys across 133 sequences met the hit-path criterion. Of 219 team-targeting candidates, nine have multiple distinct hit-path times. There are 37 candidate death, kill or revival effects.

For Glaise, `MultiAoe` references the regular and alpha sequences. On the regular track, `Attack_AOEBigCombo` can call `PerformStandardHitOnCharacter` at markers near 1,583, 2,950 and 5,233 ms. A 0.7 speed key precedes each marker.

A useful simulation starts with one lethal miss and another player's successful defense on the same beat. Vary message order, allow immediate or queued resurrection, and include the case where a death effect kills the attacker. Check that every peer agrees on the next eligible targets and that each effect occurs only once. Preserve the authored rhythm while the next hit remains independent of the unresolved effects. Use a focused trace to establish the actual order before treating a branch as a rule.

`verify.py` runs after generation. It checks SQLite integrity, row and field agreement across all three outputs, references, timeline conversions and build-specific regression cases. To run it separately, use `python -I -X utf8 .\Tools\CombatAtlas\verify.py .\dist\combat-atlas`.
