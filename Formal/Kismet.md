# Checking combat control flow against Unreal Blueprints

## Results for Steam build 23765773

| Entry point | Checked behavior | Limit |
| --- | --- | --- |
| `ConfirmTarget` and `RequestActionExecution` | A rejected validation cannot request an action, write the selected targets in the request function, call `ExecuteAction` or broadcast confirmation. A permitted run can reach all four in order. | The actual Lua hook must be installed, writable and scoped to this selection. The native target must still be valid on release. |
| `Try Activate Skill Combo` and `TryActivate` | With input disabled, the parent cannot attempt the combo or send a result. A completed, reported attempt sets Perfect only on the Perfect path, interrupts only on failure and reports once. | Requires the same selected timeline, fresh and uninterrupted, and a working override of the Perfect predicate. Expiry represents suppressed input. It does not infer a grade from a network timeout. |
| `OnSkillEffectReached` | For an open window there is a path through `AssertMessage` to `ActivateActionEffect`. With a closed window the script can go directly to the effect. | Assumes the diagnostic returns normally and the character remains valid. This shows why a pending grade needs a hold before the effect becomes due. It says nothing about how often that race occurs. |
| `OnPlayerCharacterTurnStart` and `TryProcessForcedSkill` | A normal turn can reach the choice menu. A forced auto-attack can sample a living hero or enemy and call `ExecuteAttackAction` directly. A queued forced skill can reuse earlier targets and call `ExecuteSkillScript`, either suppressing the menu or allowing a choice afterward. | These automatic paths bypass target confirmation. The branch witnesses assume their input flags are attainable, a valid forced skill or eligible team and normal subcall returns. |

The last two rows are counterexamples to broader synchronization claims. They are not recordings of a live desynchronization. Synchronizing the initial choice alone cannot cover forced actions. The next runtime check should capture the forced-turn flags, the selected target identity, the queued skill and the relative order of effect dispatch and QTE release. Avoid rerunning the random draw or the skill as a repair.

## Reproduce offline

Use the project toolchain from [the verification guide](README.md). The two required inputs are `.local/atlas/paths/flows.jsonl` from [TransitionAtlas](../Tools/TransitionAtlas/README.md) and `.local/atlas/engine.jsonl` from [CombatAtlas](../Tools/CombatAtlas/README.md). When those caches already exist, the command below reads neither Steam nor the save tree.

```powershell
.\Formal\Verify.ps1 -Kismet -ProofsOnly
```

The generated file `Formal/.lake/KismetProof.lean` stays private. The reviewed projection covers 304 statements across seven functions, with 13 scenarios and 213 abstract states counted across the scenarios. The ordinary proof build checks the reusable theorems. The `-Kismet` option also checks the extracted programs and negative tests. No game scripts are required on a player's computer to run the mod.

## What Lean checks

[Kismet.py](Kismet.py) recognizes the reviewed exports and pins their operands. For the five full exports it decodes jump and push destinations separately and restricts them to reviewed block boundaries. For the two compact engine exports it checks the complete records before translating their control instructions. Unknown instructions, changed operands and unexpected targets require review. Straight-line operations outside the monitored effects are collapsed. Unrelated branch conditions can take either path on every visit, including loop back-edges.

[The Lean machine](Coop/Kismet.lean) keeps the program counter, pending execution-flow stack, one suspended caller and a trace of monitored effects. A call uses a fresh stack. A return restores the caller's stack. This matters in `ConfirmTarget`, where the validation at offset 2015 can pop back to the request at 1743. Comparing offsets as a timeline would reverse the order.

Python proposes a finite set of states and a concrete successful path for each scenario. Lean checks that the set includes the entry point, that every state has valid semantics, that every successor stays inside the set and that each trace is a permitted prefix. An induction extends this to any number of execution steps. A separate witness must reach a completed return with the required effects, preventing an implementation that blocks all attacks from passing. The proof establishes safety and the existence of a completed path. It does not establish termination on every schedule.

The generated theorems use kernel reduction. `extractedSelection` composes the concrete target graphs with [the campaign release rule](Coop/CombatChoice.lean). `extractedBlocked` and `extractedGrade` specialize the input and result properties. `windowCounterexample` and the four forced-turn witnesses establish reachable paths outside ordinary target confirmation. [TestKismet.py](TestKismet.py) mutates only in-memory copies. Additional kernel checks reject a redirected refusal, an input bypass, an incomplete invariant and a truncated witness.

## Trust boundary

The decoder, projection, interpretation of game flags, identity of the bound actor, pause behavior and the Lua hook contract remain assumptions. Native C++, concurrent callbacks, side effects inside opaque calls, changes of the selected timeline, time dilation and scheduling between game ticks are outside this model. The results do not certify the entire Unreal runtime, every attack path, identical RNG state or two-PC convergence.
