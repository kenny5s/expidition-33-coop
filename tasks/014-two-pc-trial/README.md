# T014 · Validate a complete private trial on two PCs

[Project plan](../project-management.md#task-list) · [Requirement R08](../project-management.md#requirements) · [Invariants I01, I02, I03, I04, I05, I06, I07](../project-management.md#invariants)

Validate the current supported campaign on two physical PCs. Use the same build, an isolated host checkpoint and an empty guest profile. Keep this acceptance run distinct from the one-PC dual-instance harness.

## Acceptance checks

- [ ] Record the build IDs, controller layout and latency. Create the room, join, check the players and verify automatic loading without F8.
- [ ] Enter a trial from the host only. Record a normal choice, a guest-owned attack QTE, a defense and the end-of-battle result. Compare damage, life history, AP and return to exploration.
- [ ] Reload from the host in synchronized exploration. Confirm fresh control grants, then exit and verify that both normal installations and saves are intact.

## Verification

For a three-controller run, try [Share Reactions](../../NativeCoop/START-HERE.md#share-reactions-on-two-local-controllers) with P2 assigned to one hero and Party. Note which pad Windows places in slot four. Check that both players can respond for P2, each response appears once on both screens and an unrelated hero stays exclusive. Disconnect the slot-four pad during a window and check that the shared pad goes neutral. Record the actual Steam Input setup and any extra local input. This supplements the ordinary two-player run.

Record the supported route, first disagreement or complete return, any visible stalls and the recovery result. Use the strict tower checker only with its matching fixture and log format. A synthetic success cannot close this task.

## Relevant files

- [NativeCoop/START-HERE.md](../../NativeCoop/START-HERE.md)
- [NativeCoop/TRANSITIONS.md](../../NativeCoop/TRANSITIONS.md)
- [NativeCoop.Tests/Testing.md](../../NativeCoop.Tests/Testing.md)
- [Formal/CheckTransitions.lean](../../Formal/CheckTransitions.lean)
- [Formal/Tracing.md](../../Formal/Tracing.md)
