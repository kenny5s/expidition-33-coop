# Check combat order in a live fight

Use the Steam overlay from this checkout on build **23765773**. F6 works in singleplayer or co-op and does not arm sync. Both players need the same bridge for multiplayer. Trace files and sampled random values stay local. The multiplayer relay separately exchanges damage reasons and critical flags.

Use a disposable private checkpoint for experiments. For farming on your usual Steam profile, close the game and use [Singleplayer.cmd](../NativeCoop/START-HERE.md#singleplayer-with-a-backup) with the same prepared `Play` folder. The launcher backs up the slot and index first. Load that slot from the original menu. Autosaves go to your normal game profile. A previous Auto configuration stays active across launches. To enable Auto for a new view, run the command below once. The watcher is optional.

## Record a series of battles

Prepare a [private overlay](../NativeCoop/START-HERE.md) with this bridge. In PowerShell 7 at the repository root, point `$View` to its Play folder. Run the command before launching or while exploring. Leave the window open for Lean to check each finalized recording.

```powershell
$View = 'C:\path\to\Play'
.\Formal\TraceSession.ps1 -View $View -Mode Auto -Detail Effects -Probe stats.SetHP,manager.RegisterPendingResurrect -Watch
```

Play normally. Keep the game open between battles. The battle manager opens a file and its `StopBattleSystems` return closes it. Each actor's `OnTurnStart` and `OnTurnEnded` returns, manager turn callbacks, attack sequences and action effects share the same timeline. This keeps queued events and extra turns by the same actor visible. A world poll or a late hook can also open a recording.

Use `-RequireBattle` to require manager start and stop markers around at least one turn. The strict check pairs each actor turn start with a manager return, checks manager identity and requires the same actor to end that turn before the next one starts. The final turn may go straight into battle cleanup. A different order makes the battle check inconclusive. The default check still examines complete damage paths in partial battles. Neither check can detect two entirely unobserved callbacks.

In another PowerShell 7 window, set the same `$View` and choose a new set of probes. Each command replaces the previous selection.

```powershell
.\Formal\TraceSession.ps1 -View $View -Mode Auto -Detail Passives -Probe stats.TryParryHitFromCharacter,stats.TryDodgeHitFromCharacter
.\Formal\TraceSession.ps1 -View $View -Mode Status
```

The bridge polls the local control file about once per second. Between battles a change takes effect when read. Mid-battle it waits for the next turn or battle. Compare the requested revision with the last bridge report. The trace records each hook selection in a `scope` block. The UE4SS log names missing functions. A new scope replaces the active hook set without resetting damage IDs. Callbacks no longer selected go dormant. Only local observer names are accepted. A new observer cannot execute Lua or change a return value.

| Setting | What it records |
|---|---|
| Core | Damage phases, cancellations and battle, turn and sequence markers |
| Effects | Core plus health, AP, buffs, shields, death, revival and defense signals |
| Passives | Effects plus loaded raw passive callbacks from the local atlas. Run the atlas scan first. |
| Probe | Up to 16 additional function names per selection, 64 distinct extra registrations per launch. Use `stats`, `actor`, `manager`, `damage` or `buffs` followed by a dot and a simple Blueprint method name. |

Extra probes record return order and a recording-local subject ID. They do not read arbitrary arguments or infer which passive caused a change. Adding new parameter decoding or a different class family still requires updating the bridge. The Lean checker can change and replay finished files while the game runs.

Ctrl+C stops the watcher. The in-game setting persists in the private view. Use `-Mode Manual` to return to F6 between fights or `-Mode Off` to stop immediately and mark an open file incomplete. Run `-CheckAll` to recheck finished files once. Close the game normally before unmounting.

## Capture manually

1. Prepare a fresh [overlay](../NativeCoop/START-HERE.md). Keep the view outside the Steam installation. Use the same view in both commands below.
2. For individual passive returns, run [the atlas scan](../Tools/CombatAtlas/README.md) and generate the optional hook list from the repository root. Without the list you can still check the phases of each hit.

   ```powershell
   $View = 'C:\path\to\Play'
   python -I -X utf8 .\Formal\TraceHooks.py $View
   ```

3. Launch the private view. Enter battle and wait for a turn where no attack is running. Press **F6 once** with the game focused. Look for `[NativeCoop] trace recording` in the private `Sandfall\Binaries\Win64\ue4ss\UE4SS.log`. The tracer waits for all 12 required hooks. If the log says it is waiting, check again after the first attack. Once those hooks are available, it checks for optional passives once per recording. This step may briefly pause the game. Start a fresh recording after a loadout change to pick up newly loaded passives.
4. Play a full attack. A multi-hit sequence, a shield break or a passive-triggered secondary hit is particularly useful. Wait for the next quiet turn, including delayed effects, and press **F6 again** before leaving the battle or changing maps.
5. From the repository root with Lean installed, check the latest recording. Add `-ShowEvents` to print each record and `-Recording <path>` to select an older file.

   ```powershell
   pwsh -NoProfile -File .\Formal\VerifyTrace.ps1 -View $View
   ```

For a targeted revival test, equip an automatic revival passive. Start recording before an enemy combo, let the equipped character fall early enough for a later strike to target the same character, then wait until they get back up. Finish the capture at a quiet turn. Run the stricter check from the repository root.

```powershell
pwsh -NoProfile -File .\Formal\VerifyTrace.ps1 -View $View -RequireQueuedRevival
```

This option requires one actor to have a `Resurrect` return, a public death return, at least one completed `Cancel(0)` exit and then a `ResurrectInternal` return in that order. The checker tracks actors separately and excludes overlapping requests from the match. It returns exit 2 if the recording lacks this pattern, including earlier builds without the hooks. Immediate revival or a combo that ends on the lethal strike can be valid gameplay and still produce an inconclusive result for this test.

The private recordings are under `Play\Sandfall\Binaries\Win64\ue4ss\Mods\NativeCoop\combat-*.e33trace`. Keep them out of releases. A fresh view defaults to manual recording with no hooks requested until F6. Switch to Effects to disable passive probes.

## Read the result

* **Exit 0** means at least one observed damage path matched. Check the counts. Zero passive returns gives no evidence about individual passive callbacks. Hits outside both modeled blocks are counted separately and supply no positive evidence.
* **Exit 1** means a record or an ordering constraint was rejected. Inspect the first reported sequence number and damage ID. Capture again starting before the action. A partial recording or a missed hook can look like a script mismatch.
* **Exit 2** means the recording is inconclusive, for example a truncated file, missing required hooks, no complete modeled hit or a still-open hit. A map change closes an active recording as inconclusive. The tracer stops on unreadable arguments, write failure, 50,000 events or a 2,048-line buffer overflow.

The header pins the model version. The PowerShell wrapper also checks the current Steam manifest and installed tracer. A copied file alone cannot attest which build produced it. Each event starts with nine space-separated fields.

```text
sequence tick event damage source target reason critical passiveInstance
```

Sequence is the order of callback **returns**. Tick is a coarse polling counter, usually about 50 ms per tick. It cannot resolve timing windows. IDs are local to one recording. Zero in an ID field means unavailable or inapplicable. The reason field contains the miss reason on `cancel`, the damage reason on other damage events and zero on actor observations. A miss reason of zero is meaningful. The recorder writes no addresses, save contents, player names, invite codes or network details.

## Compare two recordings

Use the same probes on both games. The [local two-instance harness](../NativeCoop.Tests/Testing.md#optional-local-campaign) selects them automatically. For separate PCs, include `damage.GetCriticalRollToBeat,damage.RollCriticalHit` in each Auto probe selection. Run from the repository root with a matching pair of complete fights.

```powershell
Set-Location Formal
lake build
lake env lean --run CheckTrace.lean --compare 'C:\path\to\host.e33trace' 'C:\path\to\guest.e33trace'
```

Both recordings must independently pass the whole-battle check and use matching recording scopes and hooks. Exit 0 means the ordered event names, reasons, critical flags and observed comparison outcomes matched. Exit 1 reports a rejected trace or the first differing event. Exit 2 means the comparison was inconclusive. The report ignores process-local IDs and ticks. Equal observations cannot establish equal participants, damage amounts, passive effects or rewards.

In build 23765773, `ReceiveDamageFromObject` calls `ProcessDealtDamageCriticalHitChance` at offset 6962 and `RollCriticalHit` at 7029. The latter samples 0–100 at 406 and can override that value. Its ordinary comparison reads the threshold at 570, tests less than or equal at 593 and calls `SetIsCriticalHit` at 631. These precede the damage modifier block.

When readable, the threshold probe appends the effective draw and threshold in millionths of a percentage point and the result of comparing the original values. The roll probe appends the resulting critical flag. A nine-field probe marker alone means the value is unavailable. The comparator reports different inputs separately because two draws can still give the same outcome. No probe calls the getter, rerolls damage or edits a value.

The first paired Clea’s Tower capture had 713 host events and 564 guest events. The first 94 callback names, reasons and critical flags agreed. At event 95, `ApplyActiveModifiers` saw a critical on the host and an ordinary hit on the guest. The first damage notification still disagreed at host event 122 and guest event 120. The fights ended after 21 and 17 manager turns with 18 and 13 completed damage paths. Neither recording included the new roll probes or passive callbacks. The origin of the split remains unconfirmed.

## Verify shared critical rolls

Use the same seeded in-game lobby and both critical probes described above. The probe selection is read-only. The multiplayer bridge independently replaces eligible draws while the damage object is editable. In the dual harness the probes are selected automatically. From `Formal`, run

```powershell
lake env lean --run CheckTrace.lean --compare 'C:\path\to\host.e33trace' 'C:\path\to\guest.e33trace' --require-shared-rolls
```

The threshold and result records for a replacement append `shared` and the exact unsigned 32-bit output. The checker reconstructs the percentage from the output, checks the recorded comparison and pairs the game result with the same local damage object. It compares the exact output and displayed threshold across games. Two different draws can round to the same displayed percentage. The shared word still has to agree.

[TraceHit](Coop/Combat/TraceHit.lean) joins the getter and lock markers to the damage callbacks using the same recording's damage object ID. A changed critical flag after the lock or inconsistent reason at notification and completion fails the check. The strict option requires at least one shared roll linked to a complete raw and committed hit in each recording. A canceled or orphaned draw alone is inconclusive. A forced or preset result, unresolved actor or absent turn can bypass the hook.

A passing comparison covers the observed callback data. Actor IDs are process-local and the trace lacks the HP, shield and native damage inputs needed for a full [host receipt](Combat.md#one-hit-from-defense-to-the-next-beat). For script verification run `python -I -X utf8 CheckRollSites.py ../.local/atlas` against the pinned local exports.

## What Lean checks

[Live.lean](Coop/Combat/Live.lean) projects [the raw script sites](Coop/Combat/PassiveOrder.lean) and [committed damage routes](Coop/Combat/Order.lean) onto the observable hooks. Nested hits can interleave because each damage object has its own pending record.

* The raw phase returns in the order `dealt → received → active → active → init → final`. The first `active` is a direct call in `ReceiveDamageFromObject`. The second comes from inside `InitFinalDamages`. The checker requires exactly two in this position. Modifier calls outside the raw phase do not count toward that pair.
* The committed path observes optional shield absorption, listener notification, target clamp, public damage and the death check. A returned damage object closes its own path.
* At the positive HP guard in `ReceiveDamageFromObject`, an actor with zero or negative HP takes a short path through `Cancel(0)` and a hit animation request. It reports zero damage and false hit, dodge and parry flags. [DamageOrder](Coop/Combat/Order.lean) checks the entire branch against the script. The live checker reports matching cancellation codes separately. The hook alone cannot establish the actual HP at the guard.
* The successful player parry and dodge branches cancel with codes 2 and 1 respectively. The script can skip the public defense callback depending on the team. When it runs, Lean checks that it precedes cancellation. An enemy's dodge roll also uses code 1. Treat the code alone as insufficient evidence of a player's dodge.
* `Resurrect` can enqueue a revival or call `ResurrectInternal` immediately. In the immediate case the internal call returns first. In the queued case completion can arrive later. An internal revival can call the actor's `OnResurrected` directly without going through `OnResurrectedPublic`. Counts are shown only for hooks present in the file. Earlier captures have no internal revival or cancellation probes.
* `D.` and `R.` identify outgoing and incoming passive returns. The optional manifest covers 244 raw methods in 238 classes. Only loaded functions can bind. The checker enforces phase boundaries and uses [Listeners.step](Coop/Combat/Listeners.lean) to check necessary preceding modifier calls for Feint, Soul Eater and the no-AP attack damage weapon effect. A preceding modifier alone cannot establish its author or numeric amount.
* HP, AP, buffs, shields, death, resurrection and defense callbacks without an unambiguous parent damage ID are chronological context. Their adjacency does not prove causality. The tracer does not infer the order of two callbacks within a phase, a native result, or full gameplay equivalence.

[UE4SS RegisterHook](https://docs.ue4ss.com/dev/lua-api/global-functions/registerhook.html) exposes post callbacks for these Blueprint paths. An unobserved function might be unloaded, bypassed or missing from the hook surface. Treat a mismatch as a reason to investigate before changing the combat rules.

## First live check on build 23765773

The first capture contained 348 events. All nine hits completed both the raw and committed paths. Each hit returned the same 17 outgoing passive callbacks in the same order, for 153 returns in total. The capture exposed the nested modifier call, which the script confirms at offset 5 of `InitFinalDamages`. The corrected model accepted the unchanged recording. This sample did not exercise shield absorption, incoming passive callbacks, death or resurrection. It does not establish a universal order across loadouts.

## Multi-target attack on the same build

A second session captured three successive groups of three targets. Its first recording contained 293 events, 11 completed damage paths and three shield absorptions. One target's public death callback returned during the second group, before the next two targets finished. In the third group that target had a short return without raw or committed phases. The player reported an automatic passive revival. The same actor later dealt damage without an observed public revival callback. These observations motivated the optional cancellation and internal revival probes. They cannot establish which effect restored the actor or caused a shield or heal on another target.

The next recording contained 2,498 events. All 78 completed paths matched, including 18 shield absorptions. Of 18 other returns, 15 followed a successful parry or dodge on the same target in the same polling interval. Those 15 remain outside the verified damage count because the defense callbacks lack a parent damage ID.

The third recording added 1,190 events, 48 completed paths, seven shield absorptions and seven other returns. Across the three recordings Lean matched 137 completed paths. The 26 other returns remain unverified. The public death hook fired nine times and the public revival hook never fired. A missing public revival callback is insufficient evidence that an actor stayed dead.

## Targeted automatic revival test

The updated tracer captured 328 events in one fight. All 11 completed damage paths matched. All 14 other returns carried cancellation codes. Three parry callbacks were each followed by `Cancel(2)` and the return for that damage object. The other 11 exits occurred in a single queued revival pattern on one actor.

| Event numbers | Observed callback returns |
|---|---|
| 262–265 | Revival request, public death, death check and the lethal damage return |
| 266–287 | Eleven pairs of `Cancel(0)` and damage return for successive damage objects targeting that actor |
| 288 | Internal revival returned. No public revival return was recorded. |
| 290–328 | Two more damage objects completed against the revived actor. The second included another public death. |

The player confirmed the automatic passive activation. The recording establishes callback order for this encounter. It cannot identify the initiating passive or prove that all enemy sequences defer revival to the same point. For synchronization, preserve the pending request and wait for the host's completion event before treating the character as alive.

## Two battles in one launch

On build 23765773, automatic capture opened two files on `StartBattleNEW` and closed both on `StopBattleSystems`. The first contained 772 events and five turns. The second contained 1,932 events and 22 turns. All 27 actor starts paired with manager returns. In both battles the final turn reached cleanup without a separate actor end. Both captures included callbacks after the start of the battle ending flow, so closing at that earlier signal would have cut off the lethal hit.

The first file recorded 16 `stats.SetHP` calls. Between battles the session switched to defense, shield and pending-revival probes. All four fired in the second battle, with no further `stats.SetHP` events. The bridge enabled `stats.AddBreakBarDamage` after event 523 at a turn boundary and recorded 29 returns. Lean matched 53 completed damage paths. Another 22 returns carried cancellation codes 0, 2 or 3. These counts do not validate numerical effect amounts, RNG, or a universal order for all encounters.
