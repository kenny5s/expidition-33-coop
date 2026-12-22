# Checking combat control flow against Unreal Blueprints

## Results for Steam build 23765773

| Entry point | Checked behavior | Limit |
| --- | --- | --- |
| `ConfirmTarget` and `RequestActionExecution` | A rejected validation cannot request an action, write the selected targets in the request function, call `ExecuteAction` or broadcast confirmation. A permitted run can reach all four in order. | The actual Lua hook must be installed, writable and scoped to this selection. The native target must still be valid on release. |
| `Try Activate Skill Combo` and `TryActivate` | With input disabled, the parent cannot attempt the combo or send a result. A completed, reported attempt sets Perfect only on the Perfect path, interrupts only on failure and reports once. | Requires the same selected timeline, fresh and uninterrupted, and a working override of the Perfect predicate. Expiry represents suppressed input. It does not infer a grade from a network timeout. |
| `OnSkillEffectReached` | For an open window there is a path through `AssertMessage` to `ActivateActionEffect`. With a closed window the script can go directly to the effect. | Assumes the diagnostic returns normally and the character remains valid. This shows why a pending grade needs a hold before the effect becomes due. It says nothing about how often that race occurs. |
| `OnPlayerCharacterTurnStart` and `TryProcessForcedSkill` | A normal turn can reach the choice menu. A forced auto-attack can sample a living hero or enemy and call `ExecuteAttackAction` directly. A queued forced skill can reuse earlier targets and call `ExecuteSkillScript`, either suppressing the menu or allowing a choice afterward. | These automatic paths bypass target confirmation. The branch witnesses assume their input flags are attainable, a valid forced skill or eligible team and normal subcall returns. |
| Deferred player turn | The temporary neutral team and empty queue with choice suppressed cannot consume the skill, draw a target, call the attack or open the menu. In the guarded model these effects require a fresh verification of the same decision. | Assumes the stats hooks run in this parent and the queue is restored immediately. Calling the previous-target and allow-choice getters must be side-effect free. |
| `TickBattleSequenceTimeline` | Holding the reported time below the deadline returns before action dispatch, key removal and scheduling the next key. A due action can reach all three in order. | The sequence is valid and the non-camera key is present. The time output must be writable and the dependent key correctly identified. Custom timer callbacks and other dispatch sites are outside this proof. |

The original effect and forced-turn examples remain counterexamples to relying on the choice menu or the open-window diagnostic alone. The [campaign bridge](../NativeCoop/TRANSITIONS.md) now uses the earlier guards. A real run should check the callback order, the team and queue outputs, the writable local candidate array, and the keyframe map exposed by the installed loader. A callback that detects a bypass after dispatch can stop future play but cannot reverse the effect.

## Reproduce offline

Use the project toolchain from [the verification guide](README.md). The two required inputs are `.local/atlas/paths/flows.jsonl` from [TransitionAtlas](../Tools/TransitionAtlas/README.md) and `.local/atlas/engine.jsonl` from [CombatAtlas](../Tools/CombatAtlas/README.md). When those caches already exist, the command below reads neither Steam nor the save tree.

```powershell
.\Formal\Verify.ps1 -Kismet -ProofsOnly
```

The generated file `Formal/.lake/KismetProof.lean` stays private. The reviewed projection covers 419 statements across eight functions, with 17 scenarios and 268 abstract states counted across the scenarios. The ordinary proof build checks the reusable theorems. The `-Kismet` option also checks the extracted programs and negative tests. Players do not need the exported scripts to run the mod.

## What Lean checks

[Kismet.py](Kismet.py) recognizes the reviewed exports and pins their operands. For the six full exports it decodes jump and push destinations separately and restricts them to reviewed block boundaries. For the two compact engine exports it checks the complete records before translating their control instructions. Four more helpers have version checks only. Unknown instructions, changed operands and unexpected targets require review. Straight-line operations outside the monitored effects are collapsed. Unrelated branch conditions can take either path on every visit, including loop back-edges.

[The Lean machine](Coop/Kismet.lean) keeps the program counter, pending execution-flow stack, one suspended caller and a trace of monitored effects. A call uses a fresh stack. A return restores the caller's stack. This matters in `ConfirmTarget`, where the validation at offset 2015 can pop back to the request at 1743. Comparing offsets as a timeline would reverse the order.

Python proposes a finite set of states and a concrete successful path for each scenario. Lean checks that the set includes the entry point, that every state has valid semantics, that every successor stays inside the set and that each trace is a permitted prefix. An induction extends this to any number of execution steps. A separate witness must reach a completed return with the required effects, preventing an implementation that blocks all attacks from passing. The proof establishes safety and the existence of a completed path. It does not establish termination on every schedule.

The generated theorems use kernel reduction. `extractedSelection` and `extractedTurn` compose the target and turn graphs with [the campaign release rule](Coop/CombatChoice.lean). `extractedBlocked` and `extractedGrade` specialize the input and result properties. `extractedClock` checks the held key and `extractedGradeDeadline` requires a verified, applied grade before advancing a dependent effect key. `windowCounterexample` and the four forced-turn witnesses preserve the original bypasses. [TestKismet.py](TestKismet.py) mutates only in-memory copies. Additional kernel checks reject a redirected refusal, an input bypass, early queue consumption, early key removal, an incomplete invariant and a truncated witness.

The ordinary verification run also compares the Lua selector and timeline clock to Lean for 192 draw and pool-size pairs and 98 clock boundaries. The clock model uses integer milliseconds. The bridge works in seconds and checks that the value read back is strictly below the deadline.

On Steam 23765773, Perfect Recovery can leave the last sequence deadline visible while the separate, undilated QTE timer advances. `TickBattleSequenceTimeline` calls `TickCustomTimers` before it reads sequence time. The bridge holds that second clock below a due unclassified key while the custom timer can still enter validity or expiry. The verified result must still come from the actual owner. `timer_independent` and `timer_cannot_spend_key` cover the two-clock abstraction. They assume the engine advances the first clock as observed. They make no claim that every timer finishes or that another callback cannot dispatch a key.

## Trust boundary

The decoder, projection, interpretation of game flags, identity of the bound actor, pause behavior and the Lua hook contract remain assumptions. Native C++, concurrent callbacks, side effects inside opaque calls, changes of the selected timeline, time dilation and scheduling between game ticks are outside this model. The results do not certify the entire Unreal runtime, every attack path, identical RNG state or two-PC convergence.
