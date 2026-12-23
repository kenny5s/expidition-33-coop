# T014 · Validate a complete private trial on two PCs

[Project plan](../project-management.md#task-list) · [Requirement R08](../project-management.md#requirements) · [Invariants I01, I02, I03, I04, I05, I06, I07](../project-management.md#invariants)

Validate the current supported campaign on two physical PCs. Use the same build, an isolated host checkpoint and an empty guest profile. Keep this acceptance run distinct from the one-PC dual-instance harness.

## Acceptance checks

- [ ] Record the build IDs, controller layout and latency. Create the room, join, check the players and verify automatic loading without F8.
- [ ] Enter a trial from the host only. Record a normal choice, a guest-owned attack QTE, a defense and the end-of-battle result. Compare damage, life history, AP and return to exploration.
- [ ] Reload from the host in synchronized exploration. Confirm fresh control grants, then exit and verify that both normal installations and saves are intact.

## Verification

### Guided physical run

Use [Trial.cmd on both PCs](../../NativeCoop/START-HERE.md#check-a-complete-two-pc-trial) with the matching ZIP. Hosts can select **Multiplayer → Host** directly. The default two-PC room gives Verso to the first guest pad and Party to the host. Check the named players before play. For the physical record keep the layout, build ID from each local report, both RTT summaries, the control observations and whether opposite roles displayed the same code.

[TrialAudit](../../NativeCoop/TrialAudit.cs) takes an in-memory metadata snapshot of the installed game and ordinary saves. After normal game exit and link removal it compares names, sizes and modification times. It requires a fresh focused local XInput press during battle and one two-PC room. [TrialCheck](../../NativeCoop/TrialCheck.cs) validates the persisted report against this launch's recording, including the two tower map fingerprints. The comparison code covers the room settings, session, build, layout and common gameplay details. Each side checks its own role and latency before calculating the code. No controller button sequence, file inventory or report is sent.

The [offline checks](../../NativeCoop.Tests/TrialReportTests.cs) rejected changed files, remaining Content, stale sessions, a held button across focus loss, missing input, abnormal exit and mismatched maps. Simulated [trial enrollment](../../NativeCoop.Tests/RoomLobbyTests.cs) rejected an ordinary pair or larger room, assigned the guest to Verso, installed two different checkpoints and exercised attack, parry and damage agreement. This evidence cannot identify physical hardware. Matching metadata also cannot exclude changes that preserve file sizes and timestamps.

On the trial changes over `ed07325`, the full player ZIP opened a fresh guest on Steam and passed the local metadata comparison after normal exit and detach. The [menu-only test](../../NativeCoop.Tests/Test-LocalLauncher.ps1) confirmed no comparison code was issued without a room. Both ZIPs accepted the complete local recording below and the full build rejected the interrupted recording. All 1,746 regression checks passed. The three physical checks above remain open.

### Complete automated trial on one PC

The [private fixture](../../NativeCoop.Tests/Testing.md#campaign-room) used two real games on loopback with 40 ms outbound, 80 ms return, ±15 ms jitter and seed 42 for the network simulator. The combat seed still came from the host. An empty guest received both private host files before the first grant. The host entered trial one. The guest earned Perfect on Verso's Follow Up. The driver then skipped matching player turns until an enemy attack and used ordinary attacks afterward. Both copies observed the parry, a lethal Smash, queued revival and return to life. The fight ended in victory on turn 23 with 18 damage notifications.

Both reports recorded 20 matching choices, four matching defense entries, zero differing choices and zero recorded stalls. Recent RTT p90 measured 188 ms on the host and 172 ms on the guest. The host invoked the F7 handler in synchronized exploration. The new transfer fingerprint differed from startup. An independent readback at the second guest load matched the host slot and index. Both reports confirmed fresh control and passed `check-trial`. [Lean](../../Formal/CheckTransitions.lean) accepted 19 consecutive transitions including the outgoing travel notification and the new map arrival. The same check rejected a copy with an unexpected spawn tag. The full report check also rejected a changed guest disk fingerprint even when the two reports matched.

The harness closed both games, verified restoration of the private bridge and detached the junction. One earlier attempt crashed in UE4SS during Luster's third camera. Its cause remains unknown. Another attempt stopped when the games chose different Ramasseur moves. The passing run used the shared first choice and native alternation. The simulation uses test pads and automatic menu inputs. It does not establish behavior on another computer, a real network or physical controllers.

### Automated player launch

The [no-mount campaign](../../NativeCoop/START-HERE.md#campaign-without-a-system-mount) uses the same private runtime checks as the dual fixture. The [packaged guest test](../../NativeCoop.Tests/Test-LocalLauncher.ps1) launched the full ZIP and then the small ZIP from a path containing spaces. Both observed a fresh guest with a campaign probe and game-created input settings, and verified automatic cleanup after normal exit. No lobby was opened. Windows PowerShell 5.1 and PowerShell 7 both refused a junction to an unrelated folder, reused the exact private junction after an interrupted launch and preserved the disposable Steam tree. For the physical run each player may choose the launcher appropriate to their installation. Keep the package and game versions in sync.

### Scope and earlier runs

The [full trial check](../../NativeCoop/START-HERE.md#check-a-complete-two-pc-trial) compares the two private reports offline. [TrialCheck](../../NativeCoop/TrialCheck.cs) requires a single session and an uninterrupted sequence through the two world grants. [Test reports](../../NativeCoop.Tests/TrialReportTests.cs) cover a synthetic complete trial, mismatched fingerprints, reuse of a save in another session and missing phases. The comparison checks observable records only. Two physical machines, actual controller behavior, game file restoration and original saves still need independent confirmation.

A second run with version 2 reports confirmed a single private download and five transitions. The reports had the same lobby tag and every detail line matched. The traces agreed on both damage notifications and the next turn's stats. Both processes closed normally and the local test detached the content junction. The partial run passed `check-loads` and failed `check-trial` as intended because victory, exploration and reload were missing.

The [room path](../012-multiple-clients/README.md) also ran two real games on one PC with the private December checkpoint and a guest-owned Follow Up. The two reports confirmed the host download and five consecutive events. Both choices had equal stats and neither report listed a conflict or stall. Recent RTT p90 was 187 ms on the host and 188 ms on the guest. The run stopped at turn two. It used automated inputs and provides no evidence about two physical controllers or another computer.

The private two-instance harness runs [Test-TrialReports.ps1](../../NativeCoop.Tests/Test-TrialReports.ps1) after closing both processes and detaching the temporary files. A successful local comparison cannot identify two physical PCs.

The launcher now writes a local [report](../../NativeCoop/START-HERE.md#check-a-campaign-download). Use `check-loads` with one host and one guest file. Check **CONTROL** for each load, **EVENT** for the tower, battle, pick and guest grade, **DEFENSE** for matching observed reactions, **RETURN** for the result, and both **CHOICE** lines and **CONFLICT** for disagreements. A choice compares HP, AP, life history and damage observations at that grant. The report records the recent 32-sample RTT p90 and session peak. Check path restoration and ordinary save preservation separately. Reports are bounded to 512 detail lines and intentionally omit the identity of the machine, names, addresses and save data.

On one PC with 40/80 ms ±15 ms simulated delays, a host and guest received control after the same startup checksum. The guest's Follow Up earned Perfect. Both reports verified five script events and two equal choices. Recent RTT p90 was 203 ms on the host and 188 ms on the guest. Lean checked the single noncritical hit and one effect release in each game. This partial run ended on turn two. It cannot check off the physical trial.

For a three-controller run, try [Share Reactions](../../NativeCoop/START-HERE.md#share-reactions-on-two-local-controllers) with P2 assigned to one hero and Party. Note which pad Windows places in slot four. Check that both players can respond for P2, each response appears once on both screens and an unrelated hero stays exclusive. Disconnect the slot-four pad during a window and check that the shared pad goes neutral. Record the actual Steam Input setup and any extra local input. This supplements the ordinary two-player run.

Record the supported route, first disagreement or complete return, any visible stalls and the recovery result. Use the strict tower checker only with its matching fixture and log format. A synthetic success cannot close this task.

## Relevant files

- [NativeCoop/START-HERE.md](../../NativeCoop/START-HERE.md)
- [NativeCoop/TRANSITIONS.md](../../NativeCoop/TRANSITIONS.md)
- [NativeCoop.Tests/Testing.md](../../NativeCoop.Tests/Testing.md)
- [Formal/CheckTransitions.lean](../../Formal/CheckTransitions.lean)
- [Formal/Tracing.md](../../Formal/Tracing.md)
