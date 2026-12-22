# T006 · Bind remaining random choices to combat events

[Project plan](../project-management.md#task-list) · [Requirement R03](../project-management.md#requirements) · [Invariants I02, I03, I05](../project-management.md#invariants)

Extend the current event-specific critical rolls and forced targeting to one enemy choice and one random passive. Keep a list of unresolved sources of divergence.

## Acceptance checks

- [x] Find the decision point and document the actual candidates, weights, draw count and effects that follow. Distinguish a shared deterministic draw from a recorded host choice.
- [x] Bind the decision to the action and occurrence. Reorder unrelated local draws and vary the native random stream on the guest without changing the selected outcome.
- [x] Reject mismatched eligible sets or unknown draw semantics. Preserve guaranteed outcomes and scripted overrides. Confirm that repeated events do not reroll.

## Verification

Steam 23765773, paired Lua fixtures on the T006 branch after `9c7cc18`. Opposite callback orders with divergent ambient draws and shared seed 92731 picked hero 2 and enemy 6. Changed roster order, charge, duplicate IDs and missing targets were rejected. All 894 regression checks passed. `lake build Coop.Combat.RosterDraw` checked the decision rules and vectors. The scope here is replay.

### Review of Steam 23765773

Rebuild the private [transition atlas](../../Tools/TransitionAtlas/README.md) with `--focus`, then run `python Tools/TransitionAtlas/focus.py .local/atlas`. The checker pins the three decoded bodies including their operands. A build change requires review.

| Local callback | Candidate order and decision | First dependent consumer |
| --- | --- | --- |
| Sirène's Heart, `AcquireTargetNotCharmed` | `GetNotCharmedHero` filters the alive hero array by absence of the Charmed buff. Its switch at 767 restores the original array when the filtered list is empty. One `Array_Random` at 23. | A singleton array at 82 feeds `Acquire Targets` at 102. Return the actual acquired targets. |
| Foretell propagation on kill, `BP_LU_Foretell_PropagationOnKill` | Require a nonempty enemy query and positive Foretell count at 454. Copy the manager's enemies at 515, remove the victim at 618 and reread stacks at 825. One `Array_Random` at 888. | Request Foretell on the selected actor's stats at 947 with the reread count and reason 15. The passive notification follows at 1027. |

Neither call supplies a weight table. The replay uses one equally weighted slot per unique actor. An empty required draw or duplicate actor is unsupported. If a scripted override is supplied, both copies must identify the same eligible target. An override consumes no draw. The native integer generator and its sequence of draws are outside this model.

[The Lua replay](../../NativeCoop/Bridge/rolls.lua) compares full receipts before accepting a decision. The action, site, occurrence, ordered query, exclusions and outcome all matter. Each VM derives its proposal from the shared seed, with bounded rejection of incomplete buckets. This is a shared draw. It does not assert that the host observed a native draw. [The Lean model](../../Formal/Coop/Combat/RosterDraw.lean) links the Foretell request to the existing listener.

**Live boundary.** The two replay adapters do not intercept the native wildcard array function. A post-hook on either parent is too late to prevent acquisition or application. Other AI, random stains, extra attacks, stance changes and visual samples remain independent. The live deployment still needs per-site input hooks or earlier host gates before extending the replay guarantee to Unreal.

Include paired traces or fixtures showing identical decisions despite unrelated draws, plus a negative case with different candidates. State which kinds of randomness still run independently.

## Relevant files

- [NativeCoop/Bridge/rolls.lua](../../NativeCoop/Bridge/rolls.lua)
- [Formal/Coop/Rolls.lean](../../Formal/Coop/Rolls.lean)
- [Formal/Coop/Combat/Chance.lean](../../Formal/Coop/Combat/Chance.lean)
- [Formal/CheckRollSites.py](../../Formal/CheckRollSites.py)
- [NativeCoop.Tests/BattleTests.cs](../../NativeCoop.Tests/BattleTests.cs)
