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

## Coverage on Steam build 23765773

| Source | Evidence in Lean | Executable scope |
| --- | --- | --- |
| 165 abilities and 9 consumables | Actor, cost type, target category, balance references, script evidence, candidate sequences and QTE indicators | 45 ability projections and 3 Energy Tints. The remaining 126 programs require native resolution. |
| 657 passives | Event folders, handlers, effects and settings | 170 event callbacks and 113 modifier rules. The remaining 374 block standalone resolution when equipped. |
| 342 Pictos | 288 explicit links, 54 unresolved | 128 point to a projected rule. A missing link blocks the loadout. |
| 117 weapons | 351 effect slots | 174 point to projected rules. Supply active slots and the host callback order. |
| 434 enemy definitions including 181 boss rows | 3,126 possible action handlers, inherited moves, sequence associations and 1,914 balance settings across all families | Supply the selected move, per-hit targets and final damage. The Grosse Tête interruption condition has a dedicated model. |
| 1,075 sequences | 13,094 markers including 12,494 active, 5,346 speed keys, 3,075 decision points | 1,777 hit groups with 3,271 dependencies. See [timing assumptions](README.md#forecast). |
| 1,000 animations and 158 montages | 1,727 notifies and 3,346 section links, of which 748 lack a matching extracted clip | Track metadata only. No skeleton playback or gameplay notify dispatch. |
| 7,529 functions and 1,015 shared event graphs | 177,948 statements, 12,666 conditional jumps, 5,239 graph entries and 2,831 latent continuations | Stack, jumps, address-matched guard answers, dispatch and delayed work. Most expression operands and native calls require runtime evidence. |

Counts describe this scan, which includes variants and test content. A linked asset supplies evidence of a potential relationship. Even a projected callback may have unobserved native listeners. A scripted operation can have different outcomes on different branches. A successful projection proves no claim of parity with the game.

## Operand evidence

[Slices.py](Slices.py) reads the scanner's operand records. It follows straight-line assignments and balancing-table reads within one basic block. It stops at jump targets, separate graph entries and unknown side effects. To inspect the source of a particular value, open the local `dist/combat-lean/operands.csv` and filter by owner, function and statement address. Argument positions start at zero. The expression column is in postfix order.

| Site | Constant expression | Needs host input | Unsupported operation |
|---|---:|---:|---:|
| 12,666 branch conditions | 360 | 5,671 | 6,635 |
| 10,978 arguments at selected combat calls | 5,293 | 4,364 | 1,321 |

[Operands](Coop/Combat/Operands.lean) evaluates Boolean and integer expressions. It rejects missing or mistyped operands, signed 32-bit overflow, unsupported operations and fractional truncation. Each replay takes fresh observations for that branch occurrence. A constant argument says nothing about whether the call is reached. For example, Energy Death reads 4.0 from the Luminas table and truncates it to four AP. The affected allies and callback order still come from the host. The guard for Heavy Bounce is checked against the extracted instructions and replayed with a living hero count and two turn numbers.

## Conditional effects and action order

[Modifiers](Coop/Combat/Modifiers.lean) evaluates equipped rules on the snapshot before a hit. The caller supplies the action type and any required facts such as the element, positive hit ordinal, target weakness, critical result, party size and skill tags. The ordinal counts hits of the skill across time. Hitting three enemies together does not advance it three times. Missing evidence for an active condition stops that calculation.

* `projectValues` takes unmodified values. It evaluates outgoing and incoming damage, Break power, critical chance and shields removed independently. For a base attack of 100 against a burning target, bonuses of 50% and 25% give 175 under addition or 187 under compounding with one final rounding down. With no policy selected, the projection holds. Neither policy establishes the game's actual stacking order.
* Replay consumes host-confirmed final hit values exactly once. It applies modeled AP discounts at payment and adjusts positive AP gains, healing received and Burn stacks during event resolution. The model treats the eleven Anti effects as immunity to their corresponding status. A blocked Burn cannot award the source AP for applying it.
* The importer checks numeric settings for 59 of the 113 modifier rules. Other rules use reviewed assumptions, including conditions and constants without corresponding table entries. The coverage report labels these programs `modifier` separately from callbacks. A modeled slot means a rule exists for that slot. It does not establish that a weapon's entire behavior is covered.

The order of the reported hits matters. Firing Shadow spends one available Foretell before each hit on that enemy. Dark Wave consumes Foretell after each target's final hit. Tremor strips shields before its damage pass. For Chapelier Axe Slash, Bruler Anchor Smash, Storm Blood and Rocher Hammering, the importer checks the action-number comparison and its conjunction with the contact result. The host supplies the engine action number separately from the hit ordinal. Only a qualifying hit can trigger the associated Mark or a confirmed Break.

Cruler Shield awards one shield plus the perfect count. Potier grants AP to all living allies using both ordinary and perfect successes. The host also supplies observed stain consumption and generation, mask and stance transitions and queued Sun and Moon increments where required. An observed empty resource change differs from an absent report. The importer checks selected call sites and operand chains. It cannot establish which path Unreal actually took.

## How a fight proceeds

1. [Catalog](Coop/Combat/Catalog.lean) checks references and combines equipped Pictos, Luminas and active weapon slots. Duplicate references to the same passive require a single entry in the host order. The caller supplies valid equipment, actor identity and unlocked skills.
2. [Actions](Coop/Combat/Actions.lean) accepts attack QTEs through the same host commit check as defense. Missing controllers, stale keys and early answers cannot award an outcome. The caller provides the authored prompt list, overcharge state and exact damage per target. AP, item stock and Gradient costs are separate. The party gauge tracks hundredths of a charge against a supplied cap. Each whole charge spent can trigger a callback. Gustave's personal charge meter uses its own cap. His multi-hit skills require confirmed per-hit critical results, and Perfect Break requires a successful break report for its charge bonus. Powerful requires the split between ordinary and perfect successes. Mezzo Forte needs the host to specify whether reapplying the stance emitted a switch notification. For example, two successes on Healing Light project 40% healing before the HP cap.
3. [Enemy](Coop/Combat/Enemy.lean) retains the heroes alive at turn start. The default shared role can answer for the party, or each hero can answer individually. A host verdict must agree with the recorded input. Special attacks can still connect. A missing branch blocks progression and an interruption stops later hits. The all-parried counter policy also needs native eligibility.
4. [Kernel](Coop/Combat/Kernel.lean) consumes final damage after difficulty, buffs, criticals and elemental modifiers. A shieldable hit can consume a shield. A lethal hit on the modeled active-caster path queues death until skill completion. An ordinary lethal hit on an inactive target can consume Survivor or cause notification. Special immunity and Last Stand paths require separate evidence.
5. [Effects](Coop/Combat/Effects.lean) processes children before the next sibling. If Healing Death resolves before an ally takes damage, it can save them. If that ally is already dead, healing leaves them dead. Second Chance can revive once and trigger Aegis Revival. Death Bomb needs an ordered list of final hits. Pending revives block victory. A missing value, unknown passive or exhausted event budget yields no partially settled arena.
6. [Flow](Coop/Combat/Flow.lean) walks local statement summaries. A conditional needs a Boolean answer tagged with its statement address. A latent graph entry stays separate from the synchronous call trace. [Contracts](Coop/Combat/Contracts.lean) classifies potential target, resource, damage, status and other operations. A missing call name cannot rule out a native side effect.
7. [Timeline](Coop/Combat/Timeline.lean) joins a candidate enemy, move, sequence and exact tick. The query defaults to review. A fit requires explicit assumptions about callback completeness, the active branch and a playback bound, plus valid state, supported equipment and a strict timing margin on every listed edge. This forecast cannot grant a parry or commit a hit.

For Heavy Bounce, hit two occurs at tick 96,400. The next interruption check is at tick 104,000. At 24,000 ticks per second the gap is 316⅔ ms. The model takes the interruption branch when no heroes remain alive or the supplied interruption turn matches the current turn. The attacker's HP does not appear in that test. [CombatCheck.lean](CombatCheck.lean) walks both sides of the extracted graph and tests all 11 markers. The baseline budget fits that gap. Increasing round-trip time to 217 ms with 80 ms processing and 20 ms skew requires a hold, even though the next hit is later.

## Proofs, examples and remaining assumptions

[Audit.lean](Audit.lean) checks the transitive axiom dependencies of the library. Theorems cover resource conservation, discount bounds, immunity, confirmed misses, revival and trigger limits, damage bounds, branch and interruption behavior, and the timing implication for each declared consumer. [CombatDemo.lean](CombatDemo.lean) runs synthetic fights. [CombatCheck.lean](CombatCheck.lean) checks this build's references and exercises every listed projection. These executable tests do not prove that the scanner found every game path.

The projection assumes an ordered host callback stream, one application per passive ID, integral HP with percentage rounding down, minimum one HP on revival, target-relative status expiry and a modeled cleanse set. Stain generation at capacity requires a host decision. Sun and Moon counters reflect supplied deltas before any automatic phase change. The host supplies rank changes, attack-specific conditions, other immunities, random choices, exact final damage, variable targets and target order. Duration and damage for ongoing effects such as Burn still need native events. Unverified target selectors on six Health and Revive Tints, the two-versus-three-turn duration on Revive With Regen and the five-versus-ten-percent gain on Gradient Counter Charge remain explicit blockers.

To add a rule, check the handler, settings, conditions and target policy on the pinned build. Record the projection in [Encode.py](Encode.py) and implement any new operation in Lean. Add a positive and a blocking scenario, update the expected coverage counts and rerun verification. Reassess the build pin and evidence after game updates.
