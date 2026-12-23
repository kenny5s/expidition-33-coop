# T009 · Present late reactions without visible rollback

[Project plan](../project-management.md#task-list) · [Requirement R05](../project-management.md#requirements) · [Invariants I04, I05, I06](../project-management.md#invariants)

Keep parry and dodge timing predictable for the responding player. Allow spectators to see and hear late outcomes without rewinding an attack or replaying gameplay effects.

## Acceptance checks

- [x] Measure recent latency and jitter before a sequence. Pick an on-time or delayed presentation for each remote track. Test a sudden spike after a prompt opens.
- [x] Replay late parries, dodges, jumps and impacts in beat order. Align reactions to the same hit across characters. Compare original speed with fitting to a configurable playback duration.
- [x] Test recovery slowdown only outside active input windows. Release a synchronized counter after outcomes settle and required presentation completes. Verify a death or revive appears once.

## Verification

**Scope of the checks** — In the presentation simulator, the first late remote cue defers its entire remote beat and the following remote beats. An on-time teammate's hit and a late parry now stay together. A local jumper still acts at 100 ms. With the last receipt at 640 ms, remote cues appeared at 740 and 840 ms at original speed, or 690 and 740 ms when fitted to 200 ms. The recovery rate was 2/3 only from 400 through 474 ms and returned to full speed if input reopened. [Lean](../../Formal/Coop/Presentation.lean) checks local timing, shared remote offsets and the recovery interval. All 1,385 checks passed, including once-only death and revival, sound and picture completion and host-authorized counter release over TLS.

The rate and fit settings are simulator parameters. Actual gameplay uses native timing for the reviewed Luster reactions and Cruler jump and does not expose a global playback-speed setting or guarantee every animation or sound has finished.

Over `4694d94`, [RoomCounter](../../NativeCoop/RoomCounter.cs) tested a real TLS exchange between two, three and six endpoints on one PC. [RoomTests](../../NativeCoop.Tests/RoomTests.cs) used simulated game adapters. Two jump cues share one time on each screen. With 780 ms sampled RTT, a 500 ms window and 125 ms base recovery, the spectator plan waits 120 ms before playback and extends recovery to 250 ms. At normal speed both delayed jumps appear at 1,120 ms. With playback fitted to 250 ms they appear at 995 ms. On the defending computer both appear at 250 ms. The final simulated sound completed 100 ms beyond the scheduled counter time. Every peer waited. Only a host-earned counter released, exactly once.

[PlaybackCursor](../../NativeCoop/CounterGate.cs) dispatches each cue once. The game adapter must confirm the visual and sound independently. A silent cue may confirm sound immediately. The host checks that every track covers the same serials, actors, owners, event kinds and original beat times. The Lean model checks each cue was issued and both callbacks completed by that viewer's report. A missing sound still blocks at 9,000 ms in [LobbyDemo](../../Formal/LobbyDemo.lean). The 1,220 checks include a missing jump, old clocks, duplicate callbacks and a skipped native counter. The larger room protocol is separate from the shipping pair. Connecting non-gameplay feedback to actual native animation and sound callbacks remains open.

[PresentationTests](../../NativeCoop.Tests/PresentationTests.cs) checks 32 RTT samples, frozen p90, a mid-window spike and three viewing directions. A spectator with p90 of 780 ms gets a 120 ms lead and 300 ms of recovery after a 600 ms sequence. Six characters share four presentation times at 1020, 1170, 1320 and 1470 ms, or 1020, 1095, 1170 and 1245 ms fitted to 300 ms. Each cue is consumed once, including death and revival. The counter gate requires an earned result and every viewer’s completion after its own plan.

The general schedule is pollable output. [The Luster adapter](../004-defense-windows/README.md#assigned-native-reactions) now drives native parry and dodge actions on the observing game. At 40/80 ms simulated delay with ±15 ms jitter, the host reported the guest parry 477 ms after the guest. The guest reported the host dodge 449 ms after the host. These are intervals between logged reactions including the deliberate spectator wait and game polling. They do not measure network RTT. Both copies confirmed the following hit. These trials establish callback order. They do not measure perceived rhythm, sound or counter presentation.

Two local games now reproduce Cruler’s group jump from one player input. With 40/80 ms delay and ±15 ms jitter, the observer reported all three contacts 854 ms after guest input resolved and 718 ms after host input resolved in the reverse run. These are intervals between bridge samples. Each game reported one jump sound, counter sound, window and counter release per hero. The [recording checker](../../Formal/CheckTransitions.lean) also compared the three native counter damage paths and shared critical rolls. The hooks see sound requests, not the end of audible playback. Presentation timing for other moves still requires native integration.

Record beat timestamps, visible waits, audio and time to counter. Compare host viewing guest, guest viewing host and simulated guest-to-guest cases. Confirm that visual delay never delays a required gameplay effect.

## Relevant files

- [Formal/Coop/Presentation.lean](../../Formal/Coop/Presentation.lean)
- [Formal/Coop/Deadline.lean](../../Formal/Coop/Deadline.lean)
- [Formal/Coop/Shadow.lean](../../Formal/Coop/Shadow.lean)
- [NativeCoop/Shadow.cs](../../NativeCoop/Shadow.cs)
- [NativeCoop/Bridge/battle.lua](../../NativeCoop/Bridge/battle.lua)
