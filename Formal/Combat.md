# Combat mechanics in Lean

The model answers two different questions. Which events could depend on an earlier hit? Given a specific host-ordered sequence of events, what would the modeled rules do? It runs offline. It has no access to multiplayer sessions, saves, game memory or the live controller bridge.

## Run the checks

From the repository root use PowerShell 7 and the [verification toolchain](README.md#reproduce-the-checks).

```powershell
.\Formal\Verify.ps1 -ProofsOnly
```

For installed-game evidence, run the [combat scanner](../Tools/CombatAtlas/README.md) once with the Steam game directory in `$Game`. Keep both the scanner summaries in `.local/atlas` and the corresponding database in `dist/combat-atlas`.

```powershell
.\Tools\CombatAtlas\Mine.ps1 -Game $Game
.\Formal\Verify.ps1 -Atlas
Import-Csv .\dist\combat-lean\coverage.csv | Group-Object kind,model | Select-Object Count,Name
```

[Encode.py](Encode.py) reads the SQLite database in read-only mode. It converts statement offsets to checked local indices and writes data to `Formal/.lake/Combat.json` and `Formal/.lake/Flow.json`. The coverage CSV and JSON contain local game information and spoilers. Keep them out of Git and release packages. The Lean reader parses them as data. No asset text becomes Lean source. Indices apply only to that export.

## One hit from defense to the next beat

[HitSync](Coop/Combat/HitSync.lean) models one connected enemy skill hit per defense window. The sequence can have several potential victims. One player can defend the party, or the intended character's controller can respond. A protector can take the hit without taking ownership of the prompt.

| Stage | What Lean checks |
|---|---|
| Window | `defenseProgram` uses the same controller grants, session, checkpoint, revision, serial, beat, target list and input rules as ordinary defense. `synchronized_before_commit` requires the host, readiness from every client, a closed window and no pending prompt callbacks. |
| Critical and damage | The shared word must match the seed, stable event identity and per-key count. The routed recipient supplies the target identity. The projected critical chance is evaluated before the result can affect damage. The recorded flag, amount and shield cost must agree with the projection. |
| Impact and effects | The engine projection records the HP and shield transition before child effects. The resolver must produce exactly one such impact and the reported final HP, shields, AP and life states for every actor. `execution` gives the unique ordered event derivation. |
| Revival and continuation | `revival_after_children` places each reported completion after the previous root events and all their descendants. The serial and actor must match the head of the queue at that instant. Pending revivals or delayed effects prevent publication. A new beat requires an explicit proceed decision, ongoing combat and a living caster. |
| Delivery | `delivered_prefix` and `same_revision` cover arbitrary delivery schedules from one starting state and a single trusted log. At equal serials, the complete modeled states agree, including hidden callback state, roll histories and loadouts. Failed deliveries preserve the current state. `retry_succeeds` requires redelivery of a valid entry with sufficient resolver steps. |

The trusted inputs include a shared starting arena, rule book, stable actor mapping, action identity, loadouts and callback order. The host supplies the native defense verdict, base values for the selected damage branch, stacking policy where needed, observations required by the resolver, queue completions and continuation decision. The model recomputes supported modifiers with `projectValues`. It does not derive the game's base damage or native critical multiplier.

This first path requires the shared draw hook, an integral projected percentage, nonnegative net chance adjustments, positive damage, no Break contribution, and both raw and committed callbacks. Stateful raw modifiers unsupported by `projectValues`, additional impacts such as a Death Bomb, pending active-caster death, and unresolved continuations hold the transaction. Parallel victims, successful evasions and forced criticals need other paths. The model assumes one host entry per serial, complete reports and correct actor bindings. It cannot detect a hidden engine change omitted from all observations.

Run `Verify.ps1 -ProofsOnly` for the proofs and synthetic two-hit scenario. The ordinary verification run also generates a [Lua trace fixture](../NativeCoop.Tests/TraceTests.cs) with the shipping draw and trace code, then checks it against a synthetic host receipt using `observedStep`. The [trace checker](Tracing.md#verify-shared-critical-rolls) provides the observed subset. HP, shields, actor bindings, native inputs and the host branch in this fixture are test data. The verification run never writes the replayed state into the game.

The [live hit check](../NativeCoop/README.md#confirming-an-enemy-hit) implements a narrower agreement rule. It pairs observations taken at the getter, damage return and two consecutive bridge samples. A sampled stable roster and an empty observed revival queue give no proof that Unreal has drained every child effect. A host release authorizes the relay to continue after matching observations. It carries neither the complete starting arena nor a derivation of the native damage branch. In particular, `same_revision` applies to replay in Lean and cannot establish equality of hidden engine state from a matching live report.

## Coverage on Steam build 23765773

| Source | Evidence in Lean | Executable scope |
| --- | --- | --- |
| 165 abilities and 9 consumables | Actor, cost type, target category, balance references, script evidence, candidate sequences and QTE indicators | 165 ability and 9 item projections. Six Tints require explicit confirmation of an ally target. |
| 657 passives | Event folders, handlers, effects and settings | 593 projections include 275 event callbacks (23 with observed draws), 22 life event rules, 18 skill listeners, 34 ordered hit and turn rules, 13 status interceptors, 163 modifier-only rules, 24 Perfection rules, 35 Foretell rules, 7 stance rules and 2 wheel rules. A separate interpreter checks 44 additional callbacks against host observations. The other 20 rows have no distinct local mutation in the inspected paths. All 64 still block standalone Arena prediction. |
| 342 Pictos | 288 explicit links, 54 unresolved | 259 link to Arena rules, 15 to observed callbacks and 14 to records without a distinct local mutation. A missing link blocks the loadout. |
| 117 weapons | 351 effect slots | 324 link to Arena rules and 27 to observed callbacks. All slots on 94 weapons use Arena rules. The other 23 weapons need extra observations for at least one slot. |
| 434 enemy definitions including 181 boss rows | 3,126 possible action handlers, inherited moves, sequence associations and 1,914 balance settings across all families | Supply the selected move, per-hit targets and final damage. The Grosse Tête interruption condition has a dedicated model. |
| 1,075 sequences | 13,094 markers including 12,494 active, 5,346 speed keys, 3,075 decision points | 1,777 hit groups with 3,271 dependencies. See [timing assumptions](README.md#forecast). |
| 1,000 animations and 158 montages | 1,727 notifies and 3,346 section links, of which 748 lack a matching extracted clip | Track metadata only. No skeleton playback or gameplay notify dispatch. |
| 7,538 functions and 1,015 shared event graphs | 178,052 statements, 12,668 conditional jumps, 5,239 graph entries and 2,831 latent continuations | Stack, jumps, address-matched guard answers, dispatch and delayed work. Most expression operands and native calls require runtime evidence. |

Every row has exactly one classification. Of the 64 outside Arena, 45 have an explicit weapon or Picto link. The other 19 include editor and legacy records. To list these contracts locally, run the following from the checkout.

```powershell
Import-Csv .\dist\combat-lean\coverage.csv |
  Where-Object { $_.kind -eq 'passive' -and $_.model -in 'observed callback','conditional critical preset','no local mutation' } |
  Select-Object id,model,'evidence or blocker'
```

Counts describe this scan, which includes variants and test content. A linked asset supplies evidence of a potential relationship. Even a projected callback may have unobserved native listeners. A scripted operation can have different outcomes on different branches. A successful projection proves no claim of parity with the game.

One of the 44 callback contracts now has a **conditional critical preset** classification. [Critical Havoc](Coop/Combat/Havoc.lean) derives the damage object's flag at the setter from the instance's kill history, its owner, the source, the incoming flag and the edit state. A non-owner leaves the charge armed. The next matching element request consumes it, even when a locked setter refuses the write. A matching preset at the later comparison skips a shared draw. The engine can still consume a local random number. If another listener changes the flag between those points, the model withholds the prediction. This case needs host observations of actual callback order and object state. It remains outside standalone Arena damage prediction.

### Passive order review

Use [live combat tracing](Tracing.md) to compare the observed order of a real attack with the reviewed script paths. The offline suite also runs the Lua recorder in a simulated fight and checks the resulting trace in Lean.

This review covers 148 IDs. Of these, 84 participate in Arena replay and 44 have a separate replay with observed callbacks. The categories below are disjoint.

| IDs | What Lean checks | What still needs the host |
|---:|---|---|
| 34 | [HitPassives](Coop/Combat/HitPassives.lean) and [Effects](Coop/Combat/Effects.lean) replay combat changes. Each activating example is compared with the ordered effect calls on its corresponding script path. | Guard results, engine frames, native outcomes and final damage |
| 13 | [BuffOrder](Coop/Combat/BuffOrder.lean) replays status interception, including nested replacements. All 31 paths through these handlers are compared with the extracted scripts. | Component verdicts, ordered listeners, duration switches and reference outcomes |
| 19 | [LifePaths](Coop/Combat/LifePaths.lean) checks selected script paths for healing, death, revival, dodge and damage reactions. Replay checks cover the resulting state changes. | Native eligibility, listener order, random draws, delayed resumption and opaque switches |
| 18 | [SkillPaths](Coop/Combat/SkillPaths.lean) checks Burn, Stains, elements, Foretell, Mark and Gradient callbacks. | Branch inputs, removal amounts, mask component sizes, queue positions and timer completion |
| 44 | [Listeners](Coop/Combat/Listeners.lean) replays per-instance memory and ordered requests. One example for each ID is checked against a path through its script or its consumer. | Actual invocations, engine query results, matching timer resumes and outcomes of child calls |
| 20 | Eight rows lack a class. Five classes have no own handler, four forward to a parent, two dispatch directly to a return and one tests an element without changing it. | Whether other consumers or native code give these entries additional behavior |

Run the atlas check above, then inspect the private report locally. Keep the CSV out of Git and release packages.

```powershell
$orders = Import-Csv .\dist\combat-lean\passive-order.csv
$orders | Where-Object passive -eq 'ConsumingAttack' | Format-List
$orders | Where-Object link -eq 'no linked handler' | Select-Object passive
```

[PassivePaths.py](PassivePaths.py) follows byte offsets, jump targets and the continuation stack. It records 128 direct and six inherited implementations. From 445 entry points it constructs 755 terminating paths covering reachable control-flow edges, including back edges. The CSV repeats a shared route for each linked passive. `guards` records the supplied branch answers in visit order. `requests` preserves effect order. `milestones` lists the selected byte offsets for the reviewed paths. Lean checks 136 orders, including 89 from [ListenerEvidence.py](ListenerEvidence.py). The combined Twilight path visits both recipient loops and is checked separately from the edge coverage samples in the CSV. These offsets can decrease when a branch jumps backwards.

Lean walks the separately linked statement indices and checks the visited addresses and 1,045 tagged requests, including seven delayed resumptions. The traversal treats guards as inputs. Some combinations may be impossible in live gameplay. Each invocation is checked separately. Calling a native function establishes neither its success nor the order of nested broadcasts. Missing observations block the replay. The checks exercise build 23765773 and do not establish equivalence to every game path.

#### Replaying observed callbacks

Use `Listeners.mount` with a confirmed passive index and actor. Each slot has independent state. Supply ordered invocations to `Listeners.replay` and compare its trace with the host using `Listeners.accepts`. The theorems `accepted_unique`, `append_order` and `missing_stops_suffix` establish a unique accepted trace for given inputs, preservation of order when joining two successful replays, and rejection after a failed dispatch. These are properties of the offline model. The live bridge does not collect this full set of observations.

* Damage Share requests the incoming factor before distributing the remaining scale in the supplied ally order. Its child hits use reason 6. Trigger Lightning on Crit ignores those hits and waits until the next tick on an eligible hit.
* First Hit Applies Mark waits at least 100 ms before checking its once-per-turn state. Double Hit uses the class delay of 250 ms. Ambiguous overlapping latent requests hold. Lune's separate next-tick queue preserves the order of all pending damage records.
* SOS Healing Tint checks for a decrease to strictly below half HP while still alive. The inventory result precedes consumption, dispatch and any matching skill effects. Native healing success remains a host observation.
* Pro Retreat has no passive-specific handler. The Flee graph checks the class and chooses immediate success when present. Big Energy Tint points at the Gradient Tint class. Its observed callback adds 0.05 Gradient. The description alone cannot establish party-wide targeting.

The scanner records the reviewed literal arrays, switch arms, defaults, delegates and supporting consumers. The exporter checks the build, 20 tuning constants and fingerprints of the normalized inputs. The checks compare selected calls and writes in order, using a single visit per recipient loop. Tests also exercise multiple recipients, exact rational coefficients, denied targets and stale timers. Native floating-point rounding, delegate order across components, undocumented consumers and gameplay reachability still need live evidence. Never treat an empty script as permission for the guest to advance.

#### What happens during a hit

The checked segment of `ReceiveDamageFromObject` visits `ProcessDealtRawDamages`, `ProcessReceivedRawDamages`, `ApplyActiveModifiers`, `InitFinalDamages` and `ProcessFinalDamages` in that order. Inside `InitFinalDamages`, the game calls `ApplyActiveModifiers` again. The [live checker](Tracing.md) requires both modifier returns before the initialization return.

The theorem `dealt_before_received` covers arbitrary ordered loadouts. Each listener sees the previous listener's changes. The host supplies listener order within each side and whether the hit entered the raw callbacks, even when it later misses. The model records factors and bonuses and debits the final host amount once.

* Mark Break Shields can expose a target before Defensive Mode checks its shields. Defensive Mode requires a confirmed AP change. Consuming Attack adds its modifier before removing up to 100 Burn stacks.
* Can Steal Shield samples the defender at its own callback. If the defender also has Shield Affinity, the order of the damage listeners matters. Starting with three shields and losing one on impact, the attacker can steal one or three. The replay requires the host's ordering and broadcast result.
* Frenzy and Damage Bonus Per Hit apply `1.1 ^ (count - 1)` after incrementing the frame counter. The [Kismet function reference](https://uepp.dev/5.6/Kismet/KismetMathLibrary/) identifies `MultiplyMultiply_FloatFloat` as exponentiation. The third distinct frame yields a nominal 1.21×. Frenzy Attack reads the count before incrementing it. Additional targets on the same frame can therefore see different base-attack factors.

### Status application and replacement

[BuffPaths](Coop/Combat/BuffPaths.lean) checks the ordinary, non-puppeted path of `AC_jRPG_CharacterBattleStats.ActivateBuff`. [Encode.py](Encode.py) verifies that the same `Action_AddBuff` object goes onto the target's stack, reaches the listeners, leaves the stack and is then checked for prevention. The loop reads the battle listener array again on each iteration. The checked paths include a failed roll, both parent cases and zero through three listener visits. The replay accepts longer lists within its event budget.

1. A failed roll stops before the listener loop. Otherwise a nested attempt records the current top action for that target as its parent.
2. Prevention sets a flag on the current action. Later listeners can still run and change AP or start another activation. With zero AP, Auto Dispel Energy followed by Dispel on AP Consume leaves 1 AP. Reversing them leaves 2 AP.
3. A replacement completes its own listeners before the next parent listener runs. For example, Mark Is Burn prevents Mark and creates three Burn stacks with a default duration of three turns. Burn Duration Increase extends the child to five turns. A later Double Mark listener still sees the original Mark.
4. After the loop, the target removes the action and reads its prevention flag. A veto skips the component. Otherwise the component's result controls admission. The outer function can return success even when the component rejects the status.

[BuffDispatch](Coop/Combat/BuffDispatch.lean) requires a `Report` for each attempt involving a modeled interceptor and each nested replacement. The report identifies the serial, target-local parent, source, recipient, incoming condition, outcome and participating listener order. The order must contain every applicable listener exactly once and preserve each wearer's supplied order. The host reports the dynamic cast, selected duration or Break reference result where relevant. Class matches use the exact script classes. A Greater variant retains its identity while satisfying queries for its base status family.

Double Mark tracks two charges. Its damage listener tests the **input** damage, reasons 2 and 6 and the ignore-removal flag before decrementing. The host reports those observations through `Hit.markCheck`. A shield or zero final HP loss alone cannot establish whether Mark was consumed. Longer Break tracks the target's reported blocker reference. A conflicting later Break stops replay until a fresh authoritative state establishes the blocker's release.

These checks assume stable participation for the duration of each reported broadcast. Changes to listener registration during a call, puppeted actors, unknown classes and interaction with additional native listeners require separate evidence. The model tracks one active condition per family and replays the supplied application or stack operation. It does not infer independent expiry times for individual Burn stacks or recompute a Greater variant's contribution to final host damage.

### Healing, death and revival

[Recovery](Coop/Combat/Recovery.lean) and [Effects](Coop/Combat/Effects.lean) replay 19 additional passives and the three previously modeled revival variants. [LifePaths](Coop/Combat/LifePaths.lean) checks 57 paths, including rejection cases, inherited handlers and the two parts of the latent revival action. The exporter checks delegate bindings, default properties, numeric enum values, recipients, class references and balance keys against the local scan.

* Healing runs the recipient's heal processing before rounding and clamping. A positive, unprevented heal writes HP before the success broadcast. Healing Share and Shared Care use 15% and 50% of the adjusted amount before clamping. For example, a heal of 20 on an ally at 99/100 still requests 3 and 10 HP respectively. Supply the reason, listener order and each recovery verdict in `Arena.healReports`. Reason 2 prevents another generation of shared heals. Lean proves that exclusion and checks each actor's supplied listener order.
* Gradient Cure and Empowered Healer need the observed healing tag in `Cast.healingTag`. The former arms a one-shot 50-point grant on the wearer's next heal processing callback. The latter adds a one-turn damage modifier. Consuming Foretell requests 2% of maximum HP per credited stack. The consumption handler and its referenced row disagree with the description of 5% on application.
* Gradient Counter Charge adds 5 gauge points for damage reasons 5, 8, 9, 10 and 11. The descriptive 10% conflicts with the actual balance row. The three attack lifesteal grades check reason 4 and a strict input-damage threshold before requesting a percentage of maximum HP. `Hit.inputDamage` uses hundredths of HP. A final HP delta cannot supply this input.
* Freeze on Low HP 2 requires a crossing from above 30% to at most 30%. Its incoming raw listener requests a zero factor while Frozen. The host still supplies final damage and whether the public damage broadcast reached the thaw listener. Supply `Hit.publicOrder` when thaw or weapon healing competes with another public listener. Use the actor and passive index, with `book.size` for Frozen itself.
* The dodge variants consume a host roll in ten-thousandths, with a strict cutoff of 2500. A passing roll still needs an activation report. The inherited graph selects Defenseless on the enemy for Power Breaker Dodge and Initiative15 on the dodger for Speedster Dodge. The enum suffix alone gives the wrong arm for the latter.
* Clea's Death grants a permanent stacking damage buff to living heroes in host roster order. Each recipient's own death removes it. The three Last Stand variants check the sole living hero at battle start and during the player-killed callback, before deferred resurrection completes.
* Revive With Regen, Power, Shell and Rush queue a continuation. Supply `resumeStatus serial actor elapsedMs` when the host resumes it. Lean rejects completion before 400 ms, for another actor or twice. The Regen arm writes three turns explicitly despite a separate two-turn setting. The other variants inherit three turns from their classes.
* In Medias Res grants three shields before capping HP at half of `Fighter.baseHP`, rounded to the nearest integer. The One requires a living target and observed maximum and current HP of one in `Arena.oneChecks` because the native switch expressions are opaque. Both projections hold when an HP threshold listener could distinguish a manual HP broadcast from the one associated with the write.

These checks apply to the selected paths on this build. They assume the supplied listener order, observed guard choices, hundredth-HP arithmetic and the declared active loadout. They do not establish the timing of other native listeners or capture observations from a running session.

### Skill listeners, Burn and Stains

[SkillPaths](Coop/Combat/SkillPaths.lean) checks 73 control-flow paths for 18 passives. [SkillEvidence.py](SkillEvidence.py) checks the referenced settings, operands, damage modifier types and delegate bindings in the local scan. [HitPassives](Coop/Combat/HitPassives.lean) computes the ordered requests. [Effects](Coop/Combat/Effects.lean) replays them before the next listener runs.

| Mechanic | Observed ordering and replay inputs |
|---|---|
| Thunder and Almighty Burn consumption | The first qualifying hit requests up to 100 stacks. Report the amount actually removed in `Hit.thunderRemoved` or `Hit.maskRemoved` if stacks were present. Each listener remembers its own result, including zero, until turn end. Later hits reuse the 2% bonus per stack even on another target. Thunder reads the final element. Almighty checks whether a skill component's mask list has length one. |
| Almighty Double Burn | A reported Almighty mask event increments the cumulative count and doubles Burn on living enemies. Each activation adds a 50% damage bonus. |
| Burn propagation and self Burn | The original enemy is excluded from the draw. Report the recipient and the outer activation result in `Arena.spreadReports`. Failure leaves another attempt available. Self Burn requests a 5% multiplier for three turns. Its outgoing bonus uses 10% per active stack and excludes reasons 2 and 6. |
| Physical and Light alternation | The last eligible input element selects the opposite boost for the next turn. Physical Fighter requests a Physical conversion when the input differs. Competing destinations require a host decision. |
| Elemental Cycling | Turn start computes 20% per element in the accumulated list when an update is pending. Repeating an element on the first skill hit clears the list and bonus. Later hits test membership separately. |
| Four Dark Stains | The snapshot variant records the count before execution and requests a clear before the 4× factor. The alternate variant reads the live count, requests 3×, then clears. Listener order can change which factors fire. |
| Generation and conversion | The skill's nonempty stain gain contributes one extra Fire per batch. `Arena.stainRolls` records actor, passive, roll and selected stain for consumption callbacks. The Dark-only variant suppresses its bonus at four Dark Stains and resets its generation flag on the turn broadcast. Base-attack conversion reads the queue again after each replacement. Report each removed and inserted index in `Arena.darkSlots`. |
| Foretell shots | Shots add one Foretell and the first shot also adds Sun. The first base hit stores the pre-consumption count, consumes it and adds Moon. Subsequent base hits reuse the stored count for the multiplier. |
| Mark and Gradient | Mark checks native skill type 1 and cost at most 3 before visiting living enemies. Gradient Overcharge pays three available charges, then waits for the host's `resumeGradient serial actor elapsedMs`. Lean rejects a resume before 1,000 ms. Settlement, attack start and counters wait for this dependency. |

Supply the native skill type and cost or mask component lengths through `Cast.skillStart` when required. `Hit.inputElement` and `Hit.finalElement` are separate observations. For example, an input Lightning hit converted to Light can affect the element history without consuming Burn. If a qualifying hit consumes 73 of 132 stacks, the next target receives the same 146% bonus and keeps its own stacks. The model still uses host-supplied final damage.

The projections assume the active listener list, living roster order, a compact stain queue, and one skill-origin notification per supplied batch. They model passive-origin clearing separately. Burn is aggregated for stack operations. Per-instance tick damage, native switch results, queue positions and callback timing still require host observations.

### Character coverage

Each row includes shared skills. For example, 12 skill rows count toward both Gustave and Verso. The Maelle and Alicia tags refer to the same 27 rows. These labels come from the catalog and include legacy content. The counts cannot be summed across characters.

| Character tag | Projected | Catalog rows |
|---|---:|---:|
| Verso | 27 | 27 |
| Gustave | 22 | 22 |
| Julie | 8 | 8 |
| Lune | 25 | 25 |
| Maelle and Alicia | 27 | 27 |
| Sciel | 26 | 26 |
| Monoco | 49 | 49 |

## Operand evidence

[Slices.py](Slices.py) reads the scanner's operand records. It follows straight-line assignments and balancing-table reads within one basic block. It stops at jump targets, separate graph entries and unknown side effects. To inspect the source of a particular value, open the local `dist/combat-lean/operands.csv` and filter by owner, function and statement address. Argument positions start at zero. The expression column is in postfix order.

| Site | Constant expression | Needs host input | Unsupported operation |
|---|---:|---:|---:|
| 12,668 branch conditions | 360 | 5,671 | 6,637 |
| 10,978 arguments at selected combat calls | 5,293 | 4,364 | 1,321 |

[Operands](Coop/Combat/Operands.lean) evaluates Boolean and integer expressions. It rejects missing or mistyped operands, signed 32-bit overflow, unsupported operations and fractional truncation. Each replay takes fresh observations for that branch occurrence. A constant argument says nothing about whether the call is reached. For example, Energy Death reads 4.0 from the Luminas table and truncates it to four AP. The affected allies and callback order still come from the host. The guard for Heavy Bounce is checked against the extracted instructions and replayed with a living hero count and two turn numbers.

## Conditional effects and action order

[Modifiers](Coop/Combat/Modifiers.lean) evaluates equipped rules on the snapshot before a hit. The caller supplies the action type and any required facts such as the element, positive hit ordinal, target weakness, critical result, party size and skill tags. The ordinal counts hits of the skill across time. Hitting three enemies together does not advance it three times. Missing evidence for an active condition stops that calculation.

* `projectValues` takes unmodified values. It evaluates outgoing and incoming damage, Break power, critical chance and shields removed independently. For a base attack of 100 against a burning target, bonuses of 50% and 25% give 175 under addition or 187 under compounding with one final rounding down. With no policy selected, the projection holds. Neither policy establishes the game's actual stacking order.
* Replay consumes host-confirmed final hit values exactly once. It applies modeled AP discounts at payment and adjusts positive AP gains, healing received and Burn stacks during event resolution. The model treats the eleven Anti effects as immunity to their corresponding status. A blocked Burn cannot award the source AP for applying it.
* The importer checks numeric settings for 90 of the 163 modifier-only rules and the Dodge Specialist window. Other rules use reviewed assumptions, including conditions and constants without corresponding table entries. The coverage report labels these programs `modifier` separately from callbacks. A modeled slot means a rule exists for that slot. It does not establish that a weapon's entire behavior is covered.

### Host draws and delayed reactions

**Model boundary.** The replay evaluates random reports it is given. It previously had no check that two live games produced the same roll before a passive ran. A host HP correction after the hit cannot retract effects triggered by a guest critical. Event order and equal inputs are separate tests. The [paired trace](Tracing.md#compare-two-recordings) first exposed this gap at the initial damage modifier.

[Rolls](Coop/Rolls.lean) covers the producer for ordinary critical rolls in a seeded lobby. Equal thresholds still matter. The current implementation leaves other chance sources native. These are the first checked paths on build 23765773.

| Script | Draw and consumption | Live coverage |
|---|---|---|
| `BP_BattleDamages.RollCriticalHit` | Draw at 406, property write at 452, threshold getter at 570, comparison at 593 | The getter return gives the bridge a chance to replace an editable property. The later roll return is checked against the expected result. Live validation pending. |
| `BP_BattleDamages.TryRollEnemyDodgeFromStats` | Draw at 241, comparison at 269 | Local variable consumed directly. The critical property hook cannot reach it. |
| `AC_jRPG_CharacterBattleStats.ActivateBuff` | Draw at 310, local roll at 356, threshold at 383, comparison at 1110 | Both values are local. An equivalent intervention would require access before the comparison. |

Other unresolved choices include skill and target selection, random passive activations and wheel steps. Any intervention must preserve the native eligibility conditions, comparison direction, forced results and effect order. The occurrence index only isolates distinct event identities. An extra activation with the same identity can still shift its next draw.

[Chance](Coop/Combat/Chance.lean) binds one report to a serial number, source, target and passive. Send failed attempts too. A missing report, wrong actor, reused serial, mismatched result kind or invalid roll stops replay. A supplied ratio represents the normalized engine draw. Status shots accept 1/4, dodge effects require less than 1/4, and Lucky Aim requires less than 3/10. Free Aim activation overwrites class defaults with table values. The exporter checks that data flow, including Precision reading Speed's settings. Where the script supplies a weighted Boolean or the probability is unresolved, replay consumes the observed Boolean.

A successful delayed Mark queues its serial. Only a host continuation can confirm application or cancellation. The sequence outcome stays pending until that continuation arrives. The model doesn't attempt to turn a nominal 0.2 second delay into a particular hit number. Linked Shell, Powerful and Rush inherit the source duration. Each link can activate once in its own nested chain and is available again for a separate action.

Wheel draws use the actual landing slot, preserving orientation. Parry can advance the wheel. A damage reset requires the original starting slot, even when two slots display the same mask. Replay uses explicit base attack, Free Aim, weak point and item notifications. These tests use synthetic observations with the local catalog.

### Between hits

`BattleHistory` belongs to each combatant. A mid-battle snapshot needs that history along with the current HP, meter and statuses. The model counts revivals separately from the first death and caps the dodge streak at ten. HP loss clears parry and promotion bonuses. A shield that completely absorbs a hit preserves them. Power Dodge Combo also needs the native damage reason to decide whether to clear the dodge streak. The clean-turn recovery requires a prior turn and no intervening HP loss. These are projections of the ordinary damage path. Damage redirected by another effect or observed only by a raw-damage listener needs separate evidence.

The HP broadcast samples one old and new value for every listener in the supplied order. SOS and Solidifying check for positive HP below half, even on healing, and are one-use. Freeze on Low HP tests the new value at or below 30%. Shortcut tests a crossing from at least 30% to strictly below it. Neither script tests for positive HP at that comparison. At zero the model allows the Freeze attempt but cannot grant an immediate turn to a dead actor. The host still needs to confirm native buff acceptance and actual turn scheduling.

`validateDefense` checks the affected fighter's equipment for each successful parry or dodge, including when one player supplies the input for the party. A window modifier requires the unmodified span and the elapsed input time on the owner's clock. The assumed interval includes the opening tick and excludes the closing tick. Conflicting adjustments need a stacking policy. Arrival time never extends the window. This is a Lean replay check. The live bridge still needs to capture the local samples and validate their correspondence to the attack.

`attackTraits`, `converted` and `affinity` expose pre-hit queries for extra base strikes, Break eligibility, shield bypass and elemental rules. They preserve ambiguity for competing conversions and for a coat that conflicts with a native affinity. The caller supplies the actual attack mode, final element and damage. Use these queries before committing a hit. Replay will not amplify the host's final damage a second time.

The order of the reported hits matters. Firing Shadow spends one available Foretell before each hit on that enemy. Dark Wave consumes Foretell after each target's final hit. Tremor strips shields before its damage pass. For Chapelier Axe Slash, Bruler Anchor Smash, Storm Blood and Rocher Hammering, the importer checks the action-number comparison and its conjunction with the contact result. The host supplies the engine action number separately from the hit ordinal. Only a qualifying hit can trigger the associated Mark or a confirmed Break.

Cruler Shield awards one shield plus the perfect count. Potier grants AP to all living allies using both ordinary and perfect successes. The host also supplies observed stain consumption and generation, mask and stance transitions and queued Sun and Moon increments where required. An observed empty resource change differs from an absent report. The importer checks selected call sites and operand chains. It cannot establish which path Unreal actually took.

## Monoco and the Bestial Wheel

[Wheel](Coop/Combat/Wheel.lean) models the nine positions separately. In order, the default masks are Balanced, Balanced, Heavy, Heavy, Almighty, Caster, Caster, Agile and Agile. A step from slot 0 stays Balanced. A step from slot 1 lands on Heavy. The host supplies the initial slot and orientation. Lean proves that a full rotation preserves the position, an opposite step reverses a move, and a forced mask selects the first matching slot in either order.

The importer checks the default layout, enum, wheel calls and all 46 AP skill components. It reads the required mask, advancement and any ordinary damage multiplier for each skill. Almighty upgrades every wheel skill. Three Gradient attacks have separate scripts. The replay requires an observed final mask on wheel casts and Mighty Strike. A mismatched upgrade or mask holds the replay. The random step passive needs a signed draw between −3 and +3. Equipping it alongside the extra step passive blocks the cast because both handlers can override the increment.

[Monoco](Coop/Combat/Monoco.lean) covers hit order, target checks, Break and status applications. The following decisions affect synchronization.

* Blood Sword uses action zero for the HP cost. Damage begins on action one. The model rounds the remaining tenth of current HP to the nearest integer and preserves at least one HP. Report the number of completed actions for Chalier's Relentless Sword. A hit after that stop is invalid.
* Thunder Throws chooses from a shuffled list. A connected critical adds one strike at the same action number against the same enemy. The bonus cannot start another chain. Creation From the Void draws separately for damage and for writing its target history. Supply one map credit per strike in `MaskReport.credited`. The two draws may differ.
* Trumpet counts ordinary successes for additional recipients. Orphelin counts ordinary and perfect successes. Supply each Trumpet buff draw in recipient order. Fresh Air needs the list of allies eligible for upgraded healing. Ramasseur's upgraded Break bonus needs the current and maximum bar values. The host supplies whether Break actually succeeded.
* Lampmaster needs the previous cast count. The damage and Break factors are separate queries. For example, the Chevaliere critical setting is 2.5 on this build despite the description saying double. Report final damage once. The model never reapplies these factors to the recorded value.
* The Almighty revival callback asks for a native resurrection verdict at its position in the ordered death callbacks. A denial preserves the once-per-battle use. A successful revival spends it. A missing verdict blocks the replay.

## Tints

The scanner reads the three item parents and nine strengths. Energy restores 3, 5 or 7 AP. Healing and Revive use 30%, 65% or 100% of maximum HP. The Healing and Revive skill rows still advertise a living enemy selector. Their parent scripts consume an already selected character. The model preserves this discrepancy in `Skill.conflict` and requires a separate `Cast.itemRecipient` matching the sole target. Healing requires a living ally and a positive native recovery check. Revive requires a fallen ally. An enemy, empty stock or a stale recipient blocks resolution.

The seven modeled item passives run on the confirmed recipient after the base effect, in the supplied callback order. They cover cleansing, AP, Powerful, Shell, Rush and shields. Other item effects, including party-wide targeting changes, still require native evidence.

## Maelle and Alicia

All 27 shared rows have replay programs. [Stances](Coop/Combat/Stances.lean) defines the stance transitions, per-turn counters, resource caps and interception rules. [Maelle](Coop/Combat/Maelle.lean) handles skill prices, damage factors, hit order and cast effects. [Encode.py](Encode.py) checks all 27 stance requests against this build, including the two branches of Fleuret Fury. It also checks selected contact guards, AP calculations, passive calls and balance settings.

### Replaying a cast

* Set `style.sinceTurn` to the known parry and damaging-hit counts. An observed zero is valid. An absent history blocks the cast. The projection counts parry signals and actual HP losses, excludes fully absorbed hits and resets both counters at the owner's turn end. Payback reduces its nine AP cost by the parry count down to zero. Revenge adds 150% per counted hit.
* Supply the host's final stance in `Cast.stanceAfter`. A normal switch permits the requested stance or a return to no stance when toggling the current one. Forced switches require the requested result. An unchanged stance needs `refreshNotifies` to decide whether callbacks fire. Mezzo Forte uses that flag directly. Fire Rise needs both Burn on the initial target and a connected hit to request Virtuose.
* Report each enemy hit with its action number and contact result. Breaking Rules first removes up to nine shields, then resolves actions 1 and 2, refunds one AP per shield removed by the first action and grants another turn against either form of Defenceless. Fleuret Fury only accepts a Break on its final action, and only on contact. Guard Up counts ordinary QTE successes separately from perfects.
* `maellePercent` exposes skill factors before other modifiers. For Gustave's Homage, a Mark gives 150% on the first seven hits and 300% on the eighth. The skill preserves the Mark. Ordinary marked contacts need an explicit removal verdict unless a preservation rule applies. Invigorating Fire reserves up to ten Burn stacks for both strikes and removes that count once. Gommage requires explicit boss and execution eligibility reports. Deathtouch on a boss or a nonlethal connected execution blocks replay.
* `projectValues` includes the stance's damage dealt and received. The stanceless attack power bonus is a separate `attackPower` adjustment. Supply final damage for replay, including any stance, skill, critical and elemental modifiers. The host supplies each switch-triggered damage batch in `Arena.switchHits`, tagged by owner and effect. Replay checks its recipients and order.

### Interception during a combo

The prompt stays with its original target. While a living ally has Égide, each connected enemy strike against a protected character needs a `Hit.recipient`. The host may report the original character or the protector. The replay resolves that hit and its callbacks before looking for a protector again. If the first hit kills the protector, a second redirect to the fallen character fails. A new Shell extends active protection by a turn. Shell alone cannot start it.

Seven stance rules cover shield piercing, Mark preservation, Burn on contact, converting Burn damage to healing, sharing AP, gaining Gradient and parry shields. For Burn conversion the host supplies the damage reason and final healing. Defensive parry AP is already included in the host's parry verdict. The model assumes that switch callbacks run at the end of a cast, duration decreases at the owner's turn start for Égide, and the host resolves target selection and interactions with immunity. `Stance_ShellOnHighHP` remains blocked because the model cannot distinguish the passive's permanent Shell instance from another source's Shell.

## Lune and stains

All 25 Lune rows have replay programs. [Stains](Coop/Combat/Stains.lean) handles queue bounds, element selection, consecutive skill counts and the lifetime of persistent effects. [Lune](Coop/Combat/Lune.lean) validates each cast against the host's ordered damage reports. Every hit still uses native final damage. Elemental coefficients and the Terraquake Break adjustment are separate queries.

### Replaying a cast

* Report the actual stains consumed and generated. The replay treats ordinary overcharge costs as a pre-cast debit and gross generation as a post-cast gain. Direct effects such as Electrify's extra Light are separate. Overcharged casts need evidence of payment. The host determines which recipe and substitutions Unreal accepted.
* An incoming fifth stain needs a report identifying the actor, incoming stain and zero-based slot to flush. The replacement grants no consumption benefits. The once-per-turn generation chain can visit Fire, Lightning, Earth and Ice in one action. The model uses the shared parent handler and the listed per-item mapping and limits for these four callbacks.
* Elemental Genesis requires four stains. Each Light can cover one missing basic element. Report one of the four basic elements for each of eight waves, consistently across that wave's targets. Elemental Trick needs the four distinct elements in observed order. A connected critical hit generates the corresponding stain.
* Mayhem consumes the newest stain before its hit. The replay supports one to four reported ordinary or Light stains and holds on Dark queues. Only the last connected hit of a four-stain cast is eligible for Break. Sky Break accepts a host choice among tied maxima and uses the Fire fallback when empty.
* Electrify and Lightning Dance require three and six primary strikes respectively. Thunderfall starts at two and adds two for each of the first two combo successes. A connected critical requires exactly one follow-up on the same target with the same action number. A bonus critical never starts a third strike. Thunderfall excludes the preceding target when more than two enemies are alive.
* The Hell and Wildfire scripts route combo counts zero and one to self-damage and two to enemy damage. The model accepts one reported self-hit on the failure path and holds for counts above two. Successful contacts apply five Burn per hit for Hell and three for Wildfire. Immolation uses the pre-hit Mark check. Thermal Transfer pays four AP once when any strike connects against a burning target and grants a replay on overcharge.

### Persistent effects and timing

A host callback supplies the effect ID, next serial, moment and ordered strikes. Reuse of a serial, a missing target, overlapping instances of the same effect on one holder or an expired effect blocks that projection. The host determines when the callback occurs. The model counts subsequent ticks separately from the initial cast and assumes the effect ends on caster or holder death.

| Effect | Replay behavior |
|---|---|
| Typhoon | Initial damage and 20% healing for living allies, then three turn-start callbacks or five with overcharge. |
| Terraquake | Initial damage and three or five turn-start callbacks. The optional Break calculation returns 150% against enemies while active. |
| Storm Caller | Three enemy turn ends with one strike each or two on overcharge. A qualifying damage notification queues one delayed strike. The host must supply the result of the native damage-reason check. The pending response blocks the next skill and turn-end tick. Resolving it leaves the duration unchanged. |
| Fire Rage | The host reports forced repeats without paying the initial cost again. Damage reason 1 interrupts the effect and applies a one-turn Stun. A missing reason holds resolution. Native damage includes the escalation across repeats. |

The importer checks the 17 newly added action scripts and selected operands from 21 related handlers. Two misleading passive IDs deserve attention. `Stains_IncreaseCritChancePerFireStain` counts Ice (type 3). `Stains_IceAppliesSlow` responds to Light (type 7). Random draws, target choices and the order of native notifications still need host evidence. The replay groups Fire spent together into one Burn application, uses one recipient per Light or Lightning spent and restricts random basic stains to Fire, Ice, Lightning and Earth. The passive that reacts to overflow, Dark conversions, extra Fire generation, random Light or Dark generation and elemental cycling remain unresolved.

The proofs cover queue capacity, the Light substitution budget, dominant elements, bounds on Thunderfall and overcharge streaks, and the serial and expiry rules for persistent effects. [CombatCheck](CombatCheck.lean) exercises the cast and callback combinations, including stale reports and missing random choices.

## Sciel, Foretell and Twilight

All 26 Sciel skill rows have replay programs. [Foretell](Coop/Combat/Foretell.lean) models the phase, effective stack cap, card, cumulative credits and hit counter. [Effects](Coop/Combat/Effects.lean) runs the ordered callbacks. [Actions](Coop/Combat/Actions.lean) checks cast observations and expands them into events. These programs still need final damage and host observations.

| Mechanic | Replay contract |
|---|---|
| Charges and Twilight | Supply both affinity flags. Both false denotes a neutral skill. Report Sun and Moon gains before equipment adjustments. A separate phase event supplies entry duration or a tick and the new stack limit from 1 to 20. Entry needs both charges, clears them and adds 25 percentage points per charge. The last tick removes the bonus. |
| Applying Foretell | Limit the gain to the available space on the enemy. Track the amount added by skills for every-third-stack Burn. Focused Foretell applies five to an empty target or two to a target with existing stacks. |
| Spending Foretell | Separate the amount available, the amount removed and the credit reported by the consume callback. In protected Twilight, keep stacks and require an ordered source, target and credit for each positive spend. Missing, mismatched or excessive credit blocks replay. End Slice uses cumulative credit for its coefficient. |
| Healing, AP and delay | Harvest and Dark Absorption use the pre-debit amount for healing. Dark Absorption can make the spend on a miss, with healing gated on contact. Plentiful Harvest distributes the pre-debit pool evenly, using the host's permutation of living allies for the remainder before AP caps. Postponed removes 100 initiative per credited stack. |
| Multihit skills | Supply the resolved hit count and critical flags on contact. Spectral Sweep accepts 2–6 hits, with one additional stack on a critical. Sealed Fate accepts 5–7 hits and skips the one-stack debit on a critical. Twilight Dance and Postponed check for any contact before spending at the end. |
| Targets and time | For Shadow Bringer report ten damage targets and an independent Foretell target for each contact. Searing Bond checks the secondary targets against living burning enemies. Fourth Hit Foretell advances once per distinct connected host frame, even across enemies, and resets at turn end. |
| Cards and buffs | Supply the card draw or random charge result. Equipment can restrict the draw. Dark Cleansing requires the observed AP price and the list of shared buffs. The replay accepts only Powerful, Rush, Shell and Regen already present on the selected ally. |

The projection assumes each lowered charge channel fires one decrease notification, and that a queued fourth-hit effect settles after that frame's hits. It uses confirmed contacts for raw damage callbacks. The host still determines native listener order, effective caps, phase transitions, frame timing and eligibility for buff propagation. The Dark conversion and Mark retention queries expose policies for callers. They do not control the engine. Some Sciel passives remain unresolved, including propagation and damage on Twilight entry.

The proofs cover stack bounds and conservation, protected consumption with missing or bounded credit, the initial and expired Twilight bonus, duplicate frames and the distribution of AP before caps. [CombatCheck](CombatCheck.lean) also exercises every Foretell rule and tests missing observations, reordered hits, draws and payouts against this catalog.

## Gustave's charge and legacy skills

Unleash Charge uses the charge count before the hit. The script checks contact, reads the current count again, subtracts it and then attempts Break. A confirmed miss preserves charges. The optional `unleashRatio` calculation multiplies 1.5 by the QTE factor, the per-charge factor and the observed full-charge factor. The final switch expression is opaque, so the calculation holds if the selected branch is missing.

The legacy Old Light Holder projection covers a sequence with observed action numbers 0 through 5 in order. Other sequences require investigation. The script sets a separate damage field in pairs of actions. The damage builder instead reads a coefficient equal to 0.3 plus half the caster's current HP fraction. The independent `oldLightRatio` calculation uses that expression. Each overcharged action grants two AP up to the character cap. Both skills still require final hit reports for HP changes.

## Verso and Perfection

All 27 skill rows whose character field includes Verso have a projection, including 12 shared rows. The model still needs the host's quantities, targets, native selections and final damage. For example, Speed Burst accepts the result after the speed differential has been applied. The importer checks selected rank codes, skill operands and balance settings on build 23765773.

[Perfection](Coop/Combat/Perfection.lean) uses four strictly increasing positive point thresholds and a cap supplied by the host. The five-point spacing in [CombatCheck](CombatCheck.lean) is a synthetic fixture. The scan establishes rank multipliers but leaves the point thresholds unresolved.

| Rank | Native code | Ordinary damage multiplier | Damage received with Perfect Defense | Burn applied by the rank-based base attack passive |
|---|---:|---:|---:|---:|
| D | 1 | 1× | 100% | 2 |
| C | 2 | 1.25× | 80% | 4 |
| B | 3 | 1.5× | 60% | 6 |
| A | 4 | 2× | 40% | 8 |
| S | 5 | 3× | 20% | 10 |

Perfect Defense replaces the ordinary rank bonus. The optional value projection handles Burn damage through the separate Burn multiplier. Final host damage is never multiplied again.

* An ordinary gain is a host-supplied event. A connected ranked attack carries its gain, including an explicit zero. Each ranked parry or dodge needs a separate base gain even under shared defense. The model adds explicit skill bonuses independently. Combo and Strike Storm require confirmed critical hits for the extra points. Verso's Powerful uses ordinary successes for the extra recipients and perfect successes for the points.
* A direct rank change lands at the start of the destination band. Each change emits at most one rank transition. A decrease in points also emits a loss event even within a band. These are assumptions for the replay. Competing gain overrides with unresolved precedence block the projection. The rank C floor applies to damage loss.
* For damage that crosses a survival threshold, `Hit.lossBeforeGuard` records whether the game sampled the new rank. If the answer can change a lethal outcome and the report is absent, replay holds. Overlap with one-shot Survivor or deferred active-caster death also requires separate evidence.
* Steeled Strike pays once during preparation. A turn-start event arms the release, HP damage cancels it, and the host confirms either cancellation or the forced release and its target. Only a release accepts the 13 hits. Defiant Strike rounds 70% of current HP to the nearest whole HP with a minimum of one.
* Burden transfers the modeled negative statuses of living teammates in host order. The report supplies the recreated stacks and must preserve durations. Duplicate target statuses require native merging. End Bringer extends a timed Stun once on an overcharged contact. Blitz requires the host's archetype eligibility below 10% HP and a consistent final hit for an execution.

### Revival order

Angel's Eyes and the rank S to D passive can grant Aureole. The extracted resurrection call uses maximum HP and is gated by `CheckCanResurrect`. The host supplies an entry in `Arena.aureoleChecks` for each death with Aureole. Each entry records the actor, how many equipped callbacks precede the check, and the eligibility result at that point.

During the player death broadcast, a successful request consumes its passive but leaves the character dead until the queue resumes. If Aureole requests resurrection before Second Chance runs, the host must supply the latter's eligibility in `Arena.competing`. A denied request preserves the unused passive. Two accepted requests for one actor update one queue entry. They do not produce two revivals or two Aegis Revival notifications. If Aureole remains unresolved on a dead actor, the model holds for a later eligibility event.

## What is deterministic

[Order.lean](Coop/Combat/Order.lean) defines a fuel-independent relation called `Ordered`. A step expands the head event and puts its children before the remaining siblings. The initial arena includes all supplied observations, pending work and ordered equipment.

* `Ordered.unique` proves that any two complete derivations from the same book, arena and ordered events agree on the **entire chronological trace and final arena**.
* `Ordered.append` proves that a completed batch and a subsequent batch compose in order, including all children. The second starts with the state the first produced.
* `resolve_ordered` connects a successful executable replay to that relation. `deterministic_resolution` and `extra_budget_preserves_result` cover different execution budgets. Extra steps cannot change a completed result. A missing host observation or insufficient budget can still prevent completion.
* `queued_revival_is_silent` proves that an accepted request during the broadcast changes no fighter and emits no resurrection event. `revival_order_preserved` proves that updating a pending request preserves the actor order. `only_queue_head` proves that an accepted completion must match the first queued actor and serial. Pending requests block counters and battle settlement.

### Evidence from Steam build 23765773

The local verification walks the extracted Blueprint instructions with their continuation stack. The numbers below are instruction addresses, not elapsed time. The importer separately checks the names and selected operands of these calls.

| Path | Order observed in the extracted program |
| --- | --- |
| Committed damage tail in `ReceiveDamageFromObject`, starting at 15804 | Shield check and optional absorption → damage-object listeners at 17502 → target clamp → reduce HP → Break bar → reaction on positive damage → public notification at 17447 → multicast at 17386 → death check at 17362 → source then target buff removal at 17253 and 17311 |
| `OnPlayerCharacterKilled` | Set processing flag → broadcast at 35 → mark dead and update turns → secondary listeners → reconcile pending resurrection → clear flag at 748 → check battle end |
| `Resurrect` | Store the parameters, then read the processing flag. While set, register a unique pending actor. Otherwise unregister any pending entry and revive directly. |
| Pending resurrection | Read and remove queue index zero before the latent wait. A separate continuation calls `ResurrectInternal`. Report that continuation as `completeRevive serial actor`. The model rejects another actor, an obsolete serial or a second completion. |

`checked_damage_order` proves the milestone list for every assignment to the four local guards whenever the extracted script passes the checker. The catalog test exercises all 16 combinations, four player-death paths with zero or one secondary listener, both resurrection branches and the split dequeue. It also corrupts a continuation and checks that verification fails.

These checks establish call order on the selected paths. They do not establish a universal ordering inside Unreal multicast delegates, native code or asynchronous work. The host supplies actual listener, victim and continuation order. `healing_order_matters` proves a concrete difference. An ally at 10/100 HP who heals for 100 and then takes 80 damage ends at 20. Reversing those events leaves the ally dead at zero. A shield granted by an earlier death can likewise protect an ally while the dying character still awaits revival. No fixed timer establishes whether that revival precedes the next hit. Nested player-death broadcasts without enough ordering information stop replay.

## How a fight proceeds

1. [Catalog](Coop/Combat/Catalog.lean) checks references and combines equipped Pictos, Luminas and active weapon slots. Duplicate references to the same passive require a single entry in the host order. The caller supplies valid equipment, actor identity and unlocked skills.
2. [Actions](Coop/Combat/Actions.lean) accepts attack QTEs through the same host commit check as defense. Missing controllers, stale keys and early answers cannot award an outcome. The caller provides the authored prompt list, overcharge state and exact damage per target. AP, item stock and Gradient costs are separate. The party gauge tracks hundredths of a charge against a supplied cap. Each whole charge spent can trigger a callback. Gustave's personal charge meter uses its own cap. His multi-hit skills require confirmed per-hit critical results, and Perfect Break requires a successful break report for its charge bonus. Both versions of Powerful require the split between ordinary and perfect successes. Mezzo Forte needs the host to specify whether reapplying the stance emitted a switch notification. For example, two successes on Healing Light project 40% healing before the HP cap.
3. [Enemy](Coop/Combat/Enemy.lean) retains the heroes alive at turn start. The default shared role can answer for the party, or each hero can answer individually. A host verdict must agree with the recorded input. Special attacks can still connect. A missing branch blocks progression and an interruption stops later hits. Defense, continuation, [receipt replay](Coop/Combat/HitSync.lean) and counters share the same readiness check. The battle must be ongoing with an active, living enemy caster and no unresolved revival, queued death, delayed status or other pending outcome. The all-parried counter policy also needs native eligibility. A queued caster death holds further beats until an evidenced branch is supplied. This is a replay safety rule. Cancellation behavior can differ per move.
4. [Kernel](Coop/Combat/Kernel.lean) consumes final damage after difficulty, buffs, criticals and elemental modifiers. A shieldable hit can consume a shield. A lethal hit on the modeled active-caster path queues death until skill completion. An ordinary lethal hit on an inactive target can consume Survivor or cause notification. Special immunity and Last Stand paths require separate evidence.
5. [Effects](Coop/Combat/Effects.lean) processes children before the next sibling. If Healing Death resolves before an ally takes damage, it can save them. If that ally is already dead, healing leaves them dead. Second Chance can revive once and trigger Aegis Revival. Death Bomb needs an ordered list of final hits. Pending revives block victory. A missing value, unknown passive or exhausted event budget yields no partially settled arena.
6. [Flow](Coop/Combat/Flow.lean) walks local statement summaries. A conditional needs a Boolean answer tagged with its statement address. A latent graph entry stays separate from the synchronous call trace. [Contracts](Coop/Combat/Contracts.lean) classifies potential target, resource, damage, status and other operations. A missing call name cannot rule out a native side effect.
7. [Timeline](Coop/Combat/Timeline.lean) joins a candidate enemy, move, sequence and exact tick. The query defaults to review. A fit requires explicit assumptions about callback completeness, the active branch and a playback bound, plus valid state, supported equipment and a strict timing margin on every listed edge. This forecast cannot grant a parry or commit a hit.

For Heavy Bounce, hit two occurs at tick 96,400. The next interruption check is at tick 104,000. At 24,000 ticks per second the gap is 316⅔ ms. The model takes the interruption branch when no heroes remain alive or the supplied interruption turn matches the current turn. The attacker's HP does not appear in that test. [CombatCheck.lean](CombatCheck.lean) walks both sides of the extracted graph and tests all 11 markers. The baseline budget fits that gap. Increasing round-trip time to 217 ms with 80 ms processing and 20 ms skew requires a hold, even though the next hit is later.

## Proofs, examples and remaining assumptions

[Audit.lean](Audit.lean) checks the transitive axiom dependencies of the library. Theorems cover resource conservation, discount bounds, rank thresholds, damage-loss floors, immunity, confirmed misses, revival and trigger limits, damage bounds, branch and interruption behavior, and the timing implication for each declared consumer. [CombatDemo.lean](CombatDemo.lean) runs synthetic fights. [CombatCheck.lean](CombatCheck.lean) checks this build's references and exercises every listed projection. These executable tests do not prove that the scanner found every game path.

The projection assumes an ordered host callback stream, one application per passive ID, integral HP, nearest-integer positive healing and upward rounding for positive resurrection amounts, target-relative status expiry and a modeled cleanse set. Stain generation at capacity requires a host decision. Sun and Moon counters reflect supplied deltas before any automatic phase change. The host supplies meter thresholds, ordinary Perfection events, attack-specific conditions, other immunities, random choices, exact final damage, variable targets and target order. Duration and damage for ongoing effects such as Burn still need native events.

To add a rule, check the handler, settings, conditions and target policy on the pinned build. Replace its trace request with the projection in [Encode.py](Encode.py) and implement any new operation in Lean. Add a positive and a blocking scenario, update the expected coverage counts and rerun verification. Reassess the build pin and evidence after game updates.
