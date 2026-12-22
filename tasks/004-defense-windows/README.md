# T004 · Resolve defense on the assigned controller

[Project plan](../project-management.md#task-list) · [Requirement R04](../project-management.md#requirements) · [Invariants I02, I03, I04, I05](../project-management.md#invariants)

Make the assigned controller's local defense decisive for each supported enemy beat. Keep designated Party defense as the default and allow individual defense.

## Acceptance checks

- [ ] Bind the attack, declared targets, beat, roster revision and required responders before opening input. Verify both host-owned and guest-owned roles.
- [ ] Cover parry, dodge, jump, failed input and expiry. Deliver a valid success after the host's local window closes. Preserve that success and leave absent evidence pending.
- [ ] On a multi-character jump, prevent a follow-up attack from shortening another player's window. Resolve Party once per beat and individual defense once per required role.

## Verification

Compare local decisions with the prompt model under asymmetric delay and jitter. Demonstrate that a conflicting or missing report cannot release damage or a counter. Check actual input timing in a private fight.

## Relevant files

- [Formal/Coop/Prompts.lean](../../Formal/Coop/Prompts.lean)
- [Formal/Coop/Resolution.lean](../../Formal/Coop/Resolution.lean)
- [NativeCoop/Combat.cs](../../NativeCoop/Combat.cs)
- [NativeCoop/Bridge/battle.lua](../../NativeCoop/Bridge/battle.lua)
- [NativeCoop.Tests/BattleTests.cs](../../NativeCoop.Tests/BattleTests.cs)
