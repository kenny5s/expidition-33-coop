# Inventory of scripted transitions

This development tool scans a local Steam installation of Expedition 33. Run it with the game and overlay closed. The game files, mappings and reports stay on your machine. Use the repository's .NET 10 toolchain, Python 3 and the pinned decoder already prepared by [CombatAtlas](../CombatAtlas/README.md).

From the repository root, set `$Game` to the Steam installation directory. These commands regenerate the local scan and the private call list.

```powershell
dotnet restore Tools/TransitionAtlas --locked-mode
dotnet run --project Tools/TransitionAtlas -c Release --no-restore -- "$Game\Sandfall\Content\Paks" Mappings.usmap .local/atlas
python -I -X utf8 Tools/TransitionAtlas/review.py .local/atlas dist/transition-audit-23765773
```

For the focused travel, inventory and skill routing scan use the same game path. It writes to a separate private `paths-focus` directory. The checker pins the reviewed operands and walks the teleport graph, including both stack returns, every combination of five branch answers and a mutation that would execute the failure action during a hold. It checks that both skill lookups still use the complete event handle. Rerun the focused scan if the local cache predates the routing check.

```powershell
dotnet run --project Tools/TransitionAtlas -c Release --no-restore -- "$Game\Sandfall\Content\Paks" Mappings.usmap .local/atlas --focus
python -I -X utf8 Tools/TransitionAtlas/focus.py .local/atlas
```

A review of Steam build 23765773 found 19,039 nonlocalized world and Blueprint packages under `/Game`, including 11,953 worlds, with 59,978 function exports. The scanner reads nested function expressions and records the containing statement offset. The review fails if package or function totals, selected call counts, or the expected use of the overlap predicate change. The raw candidates in `.local/atlas/paths/hits.tsv` include unrelated names. The review writes `sites.csv` with the group, call, package, caller, statement, instruction and resolved owner when available.

| Selected direct calls | Count | What to inspect |
| --- | ---: | --- |
| Target selection | 4 | Two callers confirm a target. Only one parent uses the validation predicate and requests execution. The success path pops to an earlier statement. |
| Combo timing | 8 | Includes two calls named `TryActivate`, one of which belongs to an unrelated team menu. Check the real timeline, input eligibility, Perfect branch, failure path and history writes. |
| Battle entry | 66 | Dialogue, manager and world enemy paths. The tower graph heals and refills before it requests the battle. |
| Battle exit | 8 | Check pending revivals before accepting a result. Include the manager event graph. |
| Victory and rewards | 7 | Four calls to `PreStopBattleSystems` include fleeing and restart. Check the accepted enum, the direct branch and the two camera delays. |
| Interaction | 30 | Two calls to the general eligibility check and 28 requests across several classes. Only the reviewed trigger zone parents have a deferral adapter. |
| Cinematics | 26 | Latent completion and nested sequences, including enemy attacks. |
| Travel | 28 | Named destinations, spawn tags and direct level loads. |
| Action dispatch | 159 | The internal executor can create save data before executing an action. |
| Trigger zones | 7 | The overlap predicate feeds a single execution branch. The interact predicate is also used to register a prompt. |
| Camp, arena and area changes | 6 | Sleep, level start, combat arena swaps and area naming before travel. |
| Other wrapper and debug paths | 7 | Check context before treating debug or prototype calls as production actions. |

The 356 sites are a review inventory. One transition can involve several sites, and one site can invoke many data-driven actions. The scan cannot enumerate native C++, indirect delegates or all dynamically loaded content. Direct `OpenMainMenu` calls were absent from this scan even though the function is callable at runtime. See [the enforcement matrix](../../NativeCoop/TRANSITIONS.md) for the distinction between executable gates and observation after a change.

The private `paths/flows.jsonl` file contains local script exports for the battle and targeting managers, battle character, sequence timeline, interaction system, trigger zone and tower dialogue. Keep it out of source control and distribution packages. The review checks the predicate callers and false branches, combo history, the outer interaction cleanup, the pending resurrection check, the victory camera branch and latent targets, the order of the reward calls and the tower victory dialogue. Rerun the scanner when upgrading from an older cache. Review any changed statements before relying on these hooks in a new build.
