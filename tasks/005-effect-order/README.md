# T005 · Resolve dependent effects before the next use

[Project plan](../project-management.md#task-list) · [Requirement R04](../project-management.md#requirements) · [Invariants I03, I04, I05, I06](../project-management.md#invariants)

Settle each hit's gameplay consequences before anything that reads them. Keep the timing of visual feedback separate from the order of damage and passive effects.

## Acceptance checks

- [x] Reconstruct a multi-hit trace with Healing Death, Shielding Death or automatic revival. Distinguish the death notification, queued request, actual revival and any early return.
- [x] Compare the next target, shields, HP, AP and life state against the supported Lean rules. Check both a dependent next hit and a hit independent of the preceding effect.
- [x] Test an attacker dying mid-sequence. Record evidence for continuing or interrupting that specific move. If its rule is unknown, keep the dependent action pending.

## Verification

In a private Gault fight both games recorded the knockout and `Resurrect` request, then timed out during the hit hold. The game can register the request while processing a death and run `ResurrectInternal` later. [TestQueuedRevival](../../Formal/TestQueuedRevival.py) checks the request fields, both paths and the manager's queue consumption in eight game functions. The impact adapter now recognizes a single pending manager entry for the dead target. Both games must agree on target, source, requested amount and all other receipt fields. An absent manager entry, extra request or missing parameters cannot use this path. The game remains responsible for removing the entry and reviving the target.

[HostImpact.QueuedRevival](../../Formal/Coop/HostImpact.lean) proves the agreed state still has zero HP and retains the same pending request. The two simulated Lua adapters committed the matching knockout, rejected changes to the queue, then observed the native revival once. This model assumes honest readbacks and does not prescribe when the native manager drains the queue.

On the changes over `aed1c69`, Lean 4.24 built `Coop.Combat.HitSync` and passed `CombatDemo.lean`. On build 23765773 the private 328-event trace passed `CheckTrace.lean FILE --require-queued-revival`. The Resurrect request returned at event 262, OnDeath returned at 263, then 11 Cancel(0) returns preceded ResurrectInternal at 288. The player confirmed passive revival. This is callback order, with 14 returns outside modeled paths. The capture does not identify the passive or show every actor's vitals.

The synthetic two-hit fixture checks A at 0 HP, then 100 HP on confirmed revival. B starts at 10 HP and holds three shields, then two after absorption. Both keep 5 AP. Without the shield grant the same four-damage hit leaves B at 6 HP whether A revived or stayed untouched. Reversing completion and request fails. A lethal Death Bomb against the active caster queues death. Lean now requires a live active caster before advancing. The fixture closes on an explicit interrupt. The extracted Heavy Bounce check reads the interruption turn and surviving heroes. Whether an arbitrary move cancels on caster death is unknown, so continuation stays pending. See [combat evidence](../../Formal/Combat.md).

Add an ordered trace fixture and a mutated version that reverses a dependency. Record which paths are evidenced by game code, which by observed callbacks and which remain assumptions.

## Relevant files

- [Formal/Combat.md](../../Formal/Combat.md)
- [Formal/Coop/Combat/Order.lean](../../Formal/Coop/Combat/Order.lean)
- [Formal/Coop/Combat/LifePaths.lean](../../Formal/Coop/Combat/LifePaths.lean)
- [Formal/Coop/Survival.lean](../../Formal/Coop/Survival.lean)
- [Formal/CheckTrace.lean](../../Formal/CheckTrace.lean)
