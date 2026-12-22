# T001 · Check forced actions and QTE deadlines offline

[Project plan](../project-management.md#task-list) · [Requirement R03](../project-management.md#requirements) · [Invariants I02, I03, I04, I05](../project-management.md#invariants)

Establish the offline behavior of the three paths that bypassed ordinary target confirmation. The actual engine hook contract is tracked in T002.

## Acceptance checks

- [x] Preserve the original counterexamples. A forced turn can bypass the menu, and a diagnostic about an open window can return into effect activation.
- [x] Show that the guarded path cannot consume a queued skill, draw an auto-target or expose a dependent key before verification. Include a successful release path.
- [x] Compare Lua and C# behavior with Lean and exercise the ordered protocol over simulated links.

## Recorded evidence

At `bfb7476`, the cached Steam 23765773 projection checked 419 statements in eight functions across 17 scenarios. The checker rejected 26 altered paths and operands. The suite passed 808 regression checks and matched 22,472 Lean cases across the project. The full and small packages passed disposable installation checks. These are offline results.

## Relevant files

- [Formal/Kismet.md](../../Formal/Kismet.md)
- [Formal/Coop/Kismet.lean](../../Formal/Coop/Kismet.lean)
- [NativeCoop.Tests/TransitionTests.cs](../../NativeCoop.Tests/TransitionTests.cs)
- [Formal/Verify.ps1](../../Formal/Verify.ps1)
