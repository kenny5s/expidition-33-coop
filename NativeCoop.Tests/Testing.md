# Testing NativeCoop lobbies

## Campaign room

Run `dotnet run --project NativeCoop.Tests -c Release -- --room-lobby` from the checkout. [RoomLobbyTests](RoomLobbyTests.cs) uses the player launcher, fresh synthetic saves, real loopback TLS and a simulated Unreal save manager on each endpoint. It checks two, three and six PCs. It delays the final world confirmation, command receipts and battle arrival, then exercises independent windup clocks, a guest-owned Perfect, remote parry playback and a nonlethal impact. Each simulated game reports its own controller mapping. The host samples once per poll.

For an automated two-instance check, add `-RoomLobby` to the [private game test](Test-LocalInstall.ps1) with `-Action FollowUpSkill -GuestOwner -Press p -Latency 40/80 -Jitter 15 -Seed 42`. Use the existing disposable private campaign fixture described below. This uses the room path with one guest. It checks the actual private download, tower, attack choice, QTE outcome and next turn. The test uses simulated input and cannot establish physical controller or two-machine behavior.

Add `-CompleteTrial` to that command for a longer run. Use the private trial-one fixture only. The games automatically use the first painting, Verso's Follow Up and a guest Perfect attempt. Both games then skip matching turns with host approval until an enemy attacks. The local owner tries a native parry on the first recognized Luster camera. After that opening the driver selects ordinary attacks. No save, grade, damage, enemy move or victory is forced.

Both private games dismiss their results after the result agreement. Only the host closes the painting and calls the F7 handler, after control returns in exploration. Watch for two confirmed transfers, the separate disk readback of the guest slot and index at the second load, agreement on both trial reports, and Lean's `--tower-reload` check of travel, arrival and the new world. The long test omits the extra tracing and timeline probes. Use the shorter tests for callback evidence.

The launcher never requests an elevated mount. It uses the same private runtime and temporary Content junction as the shorter tests. It closes both games normally, verifies the restored bridge and detaches the private junction before the report and Lean checks. Both PCs in a real trial still need their own game, account and controller.

## Offline Steam library in Windows Sandbox

Use a local Windows Steam install with Expedition 33 fully updated, Windows Sandbox enabled, Python 3.9+ and enough memory for a 16 GiB guest. Close any running sandbox, remove temporary game redirects and pause game updates during the check. From the checkout root, set `$game` to the Steam game directory ending in `steamapps\common\Expedition 33`.

```powershell
$output = python -I -B .\NativeCoop.Tests\NewSandboxSteam.py $game
if ($LASTEXITCODE) { throw 'Library staging failed.' }
$stage = $output[-1]
.\NativeCoop.Tests\Test-SandboxSteam.ps1 -Stage $stage
```

The verifier starts the disposable guest, reads its report and requests a normal close. Windows can ask for confirmation before discarding the guest. Close only that test session. To check the saved report against the staged inventory without opening a VM, add `-ReportOnly` to the last command. A fresh live verification uses a new stage.

After the test closes, open `Library.wsb` in `$stage` to recreate the private library at `C:\Steam` in a fresh guest. It opens Explorer after checking the files. Keep the stage and the original game in place. Rebuild after Steam, game or mod updates.

- The private archive contains Steam client files checked against its installed package inventory, a filtered manifest for app 1903340 and loose runtime files. It excludes Steam login state, saves, UE4SS and NativeCoop. Keep the entire ignored `.local\sandbox-library-*` directory private.
- The guest reads the archive and the original `Sandfall\Content` folder through read-only mappings. Existing co-op and rebind asset packs there are visible. Other asset layouts may fail the allowlist. The verification variant also maps one empty report folder writable. Networking and clipboard sharing are disabled.
- On build 23765773 the local archive took about 755 MiB. The guest checked its SHA-256 digest, extracted file lengths, the Steam launcher and game manifest, and the sizes and first and last 4 KiB of 109 mapped files totaling 43.23 GiB.
- Neither mode starts Steam or the game. Steam sign-in, library discovery, play entitlement and co-op still need separate verification. The sandbox reported an elevated account. The private NativeCoop launcher requires a non-elevated session.

## Repeatable two-process test

From the checkout root with the .NET 10 SDK, run

```powershell
dotnet run --project NativeCoop.Tests -c Release -- --paired-lobby
```

The host starts a separate guest process. Each uses the production lobby, TLS protocol, session, mailbox format and Lua bridge with simulated game objects and controllers. The invitation passes through a private pipe. The guest accepts only loopback. Neither process opens Steam or uses saves, XInput, ViGEm or the system clipboard.

The test requires the same host room, three named pads, a custom party order, the expected HUD owner and matching controller output during action selection, attack, single defense and group defense. It also checks live round-trip reporting. Run the suite without arguments for mismatched frames, late reactions, rejected assignments, disconnects and campaign reloads.

## Simulate a remote connection

The default regression command `dotnet run --project NativeCoop.Tests -c Release` also tests campaign admission. It removes the test guest’s private profile marker during a delayed TLS handshake, checks that the host does not start sharing, restores the marker and retries on the same listener. The test checks both files before load and blocks input while one game is still loading. The 2, 3 and 6 endpoint room tests use real loopback TLS with simulated games. Each guest confirms its roster and private profile on its own channel. One mismatched roster or missing profile blocks sharing for the entire room.

Run the following from the repository root. All commands stay on loopback. For a baseline, run the original command above first.

```powershell
dotnet run --project NativeCoop.Tests -c Release -- --paired-lobby --latency 120
dotnet run --project NativeCoop.Tests -c Release -- --paired-lobby --latency 40/80 --jitter 15 --seed 42 --pause 800
dotnet run --project NativeCoop.Tests -c Release -- --paired-lobby --latency 600
```

| Option | Meaning |
| --- | --- |
| `--latency 120` | Add 120 ms round trip, split into 60 ms each way. Omit it or use zero for the direct path. |
| `--latency 40/80` | Add 40 ms host to guest and 80 ms guest to host. Each direction accepts 0–1000 ms. |
| `--jitter 15` | Vary each direction independently by up to 15 ms per chunk. Must fit within both base delays. Defaults to zero. |
| `--seed 42` | Repeat the random delay sequence for the same sequence of chunks. The default seed is 33. Actual timings and read boundaries depend on OS scheduling. |
| `--pause 800` | Paired test only. Hold new traffic in both directions during group defense. Check that remote input and corrections clear, then resume on the same connection. Specify last, from 600–4000 ms. Use nonzero latency with a maximum RTT including jitter of 400 ms or less. |

The guest delays the encrypted stream in both directions after TCP connects. This exercises TLS setup, the lobby and the session. Multiple chunks can travel at once. FIFO queues keep bytes in order, so later data can bunch up behind a slow chunk. This simulates delivery delays and temporary stalls. It does not model individual packet drops, TCP retransmissions, bandwidth limits or GPU timing.

The test reports the minimum, median, 95th percentile and maximum observed RTT on each PC before the optional pause. The measured values include polling, timer granularity and the original link. Compare runs using the same settings. The game releases remote controls after 250 ms without a packet or when the latest acknowledgment is over 500 ms old. When even the configured minimum RTT exceeds 500 ms, the test expects both sides to stall safely and skips the combat routing checks. Settings near the threshold can alternate between live and stalled, or time out.

To use the same simulation on real PCs, follow the [guest playtest instructions](../NativeCoop/START-HERE.md#optional-latency-test). Use two PCs for live gameplay. The simulation runs inside NativeCoop and leaves other applications and Windows networking alone.

## Combat checks

Run `dotnet run --project NativeCoop.Tests -c Release -- --party-jump` for a focused test of the two Lua bridges, controller assignments and the host's group counter decision. The test uses simulated actors and a native flag that is visible only during the jump callback. It covers both ownership directions, missing results, repeated attempts, window expiry, a lost pause and a map change. Use the private trial below for the actual Unreal callback timing.

The paired test exercises the opening handshake with the production mailbox and two simulated game clocks. Both peers must acknowledge the same pair of opening revisions before the relay can go live. The test deliberately reports a parry on one side and a hit on the other. It requires a stop on both sides through the next turn and verifies recovery after a matching simulated load. The excessive-delay case verifies that the watchdog releases the animation without applying controller input.

The single-target scenario delivers two consecutive damage objects. Each must interrupt remote inputs and corrections, exchange matching evidence, reach reciprocal release tickets and restore the sequence rate. The bridge tests also cover fractional HP, a shield charge, queued automatic revival, a canceled defense, unexpected callback order, stale messages, an old watchdog and a missing echo.

After reloading, the paired test also gives one game a critical hit and the other an ordinary hit. The relay must remain suspended after both games return to the same position on different final turns.

The earlier attack test gives the two simulated games native rolls of 1 and 99. Only the guest makes an extra unrelated draw. After the lobby handshake, both Lua VMs must calculate exactly the same replacement from the real mailbox and observe the same outcome. The test pipe compares values after calculation. It supplies no roll or seed to either VM.

For a live test, use two PCs on the same build and a disposable private campaign. Start with no added latency. Check the following on both screens.

1. Let the guest choose a skill with several prompts. Confirm the displayed player, timing of the opening and each QTE result.
2. Try single-target attacks against host and guest characters, then a multi-hit group skill. Check the designated defender and confirm the rhythm stays stable between hits.
3. Compare shields, HP, AP, counters, passive deaths and revivals at the next turn. If results conflict, stop and have the host reload the shared checkpoint. Verify both games resume from the same state.
4. Repeat with added latency. Record the move name, assigned player, both RTT readings, first differing result and any sync warning. Exclude private invites and saves.

## Two to six simulated players over TLS

For the protocol-only check, run the Release test executable without arguments. [RoomTests](RoomTests.cs) connects two, three and six endpoints using pinned TLS over loopback. The host captures one synthetic slot and index per epoch. The last guest delays world confirmation. Every other link, including the early guests, must remain unready until that last confirmation arrives. Repeat on reload with new bytes. The checks also exercise guest decisions over separate TLS streams, duplicated receipts, stale roster revisions, controller loss and a counter that has to wait for all presentation tracks. This harness uses the room protocol discriminator and simulated game adapters. Do not use the result as evidence of six-player Unreal gameplay.

## Test the campaign launcher without a mount

Run [Test-Overlay.ps1](Test-Overlay.ps1) with the unpacked build output and a new scratch path. The Windows fixtures exercise an ordinary private directory junction and verify refusal of a foreign destination, changed runtime, retired library and wrong launcher. The global overlay checks use `-CheckOnly`.

To test an actual package, close Expedition 33, unmount old views and sign in to Steam. Use a trusted build under `dist` with the [installed co-op files](../NativeCoop/START-HERE.md#campaign-without-a-system-mount). For example, from the repository root run

```powershell
.\NativeCoop.Tests\Test-LocalLauncher.ps1 -PackageZip .\dist\authority-25\NativeCoop-overlay-win-x64-full.zip
```

This opens an empty private guest without enrolling in a lobby. It checks the exact process path, isolated profile directory, launcher probe, game-created input settings and absence of an expedition checkpoint. It requests normal exit from only the private process and checks automatic detach. Keep the runtime copy and logs under `.local` private. Add `-Trial` to launch the same guest under the guided [two-PC trial](../NativeCoop/START-HERE.md#check-a-complete-two-pc-trial). This opt-in run reads normal save and installation metadata before launch and after private detach. A menu-only run must explicitly report unchanged metadata and refuse to issue a comparison code. The test requires these two observations and a normal close.

The `--trial-check` fixture compares both roles, controller activity, profile metadata and recorded outcomes offline. The `--room-lobby` fixture includes a two-PC trial using simulated pads. Its test players cannot generate Windows input evidence. Use the room test below for actual save transfer.

## Automated Windows test without a mount

Use [Test-LocalInstall.ps1](Test-LocalInstall.ps1) in a normal PowerShell 7.4+ session with Steam signed in, the game closed, no active overlay, the original co-op mod already installed and the pinned loader ZIP at `.local\ue.zip`. Set `$game` to the registered Steam installation and `$prior` to an existing disposable host campaign under `Campaigns`. Use only the reviewed first-trial spawn described below.

```powershell
dotnet build NativeCoop.Tests -c Release
.\NativeCoop.Tests\Test-LocalInstall.ps1 -Game $game -Action Prepare
.\NativeCoop.Tests\Test-LocalInstall.ps1 -Game $game -Action Check
.\NativeCoop.Tests\Test-LocalInstall.ps1 -Game $game -Action Menu
.\NativeCoop.Tests\Test-LocalInstall.ps1 -Game $game -Action Trial -PrivateCampaign $prior
.\NativeCoop.Tests\Test-LocalInstall.ps1 -Game $game -Action Trial -PrivateCampaign $prior -JumpProbe -NestedJumpProbe -Latency 40/80 -Jitter 15 -Seed 42
.\NativeCoop.Tests\Test-LocalInstall.ps1 -Game $game -Action Attack -PrivateCampaign $prior
.\NativeCoop.Tests\Test-LocalInstall.ps1 -Game $game -Action Defense -PrivateCampaign $prior -GuestOwner -Latency 40/80 -Jitter 15 -Seed 42
.\NativeCoop.Tests\Test-LocalInstall.ps1 -Game $game -Action Defense -PrivateCampaign $prior -GuestOwner -Response Parry -Latency 40/80 -Jitter 15 -Seed 42
.\NativeCoop.Tests\Test-LocalInstall.ps1 -Game $game -Action Recovery -PrivateCampaign $prior
.\NativeCoop.Tests\Test-LocalInstall.ps1 -Game $game -Action Recovery -PrivateCampaign $prior -GuestOwner -Press p -Latency 40/80 -Jitter 15 -Seed 42
.\NativeCoop.Tests\Test-LocalInstall.ps1 -Game $game -Action FollowUpSkill -PrivateCampaign $prior -GuestOwner -Press p -Latency 40/80 -Jitter 15 -Seed 42
.\NativeCoop.Tests\Test-LocalInstall.ps1 -Game $game -Action FollowUpSkill -PrivateCampaign $prior -RoomLobby -GuestOwner -Press p -CompleteTrial -Latency 40/80 -Jitter 15 -Seed 42
.\NativeCoop.Tests\Test-LocalInstall.ps1 -Game $game -Action Inventory -PrivateCampaign $prior
.\NativeCoop.Tests\Test-LocalInstall.ps1 -Game $game -Action Solo -PrivateCampaign $prior
```

Run Prepare once. Subsequent runs verify the private runtime against Steam. The launcher uses a temporary directory junction **inside** `.local\private-engine\Play\Sandfall` to read the installed Content folder. It creates no system-wide redirects, changes no UAC settings and never deploys scripts or assets through that junction. The private tree includes local game binaries. Never publish it. Keep Steam updates and game verification idle.

Menu checks both private titles. Trial creates two new profiles, connects them over loopback, enters the first tower trial and stops at a matched turn-one choice with live control on both sides. Append `-Latency 40/80 -Jitter 15 -Seed 42` to exercise delay. Neither mode requires controller input. The launcher requests a normal close, verifies script restoration and detaches only its own junction. If interrupted, keep the game closed and inspect the private test tree before retrying. Never delete anything inside the linked Content directory.

When the pinned Lean toolchain is installed under `.local\lean-toolchain`, the driver checks the recording automatically after both processes exit and the junction is detached. To repeat the check run `lake env lean --run CheckTransitions.lean <session.log>` from Formal on the new log in `.local\private-engine\DualRuns`. Expect three consecutive events for Trial. The same verified event may appear again while the other observer prepares the next one, provided that side has not yet advanced. Earlier keys, regressions and skipped phases still fail.

Attack and Recovery use the same fixture with Verso acting first. A test-only driver selects the corresponding action in both copies. The host alone confirms the target. Recovery uses Perfect Recovery. Leave `-Press` at `m` to let the game expire the window, or choose `f` for anticipation, `s` for the ordinary interval and `p` for the final quarter. Only the owner calls the native combo input. The driver never supplies a grade. `-GuestOwner` uses the character picker to give only Verso to P2 while all three fallback positions stay on P1. The check requires the requested owner and native outcome on both sides and live control after the skill. Check the ordered events with `lake env lean --run CheckTransitions.lean <session.log>` from Formal. An inconclusive **enemy** receipt on a player-only turn is expected.

FollowUpSkill selects Verso's Follow Up. This fixture requires the skill and 5 AP on the first turn. From Formal run `lake env lean --run CheckTransitions.lean <session.log> --effect` beside the original session folder. Keep each mailbox's `attack.txt`, `state.txt` and single combat trace. The checker requires a pending map entry, one effect callback and dispatch at the same timestamp in each game, a verified grade before damage and a live matched turn two. A queue-only observation is inconclusive. The action's animation clock can pause. A delayed result spanning its nominal deadline does not imply the paused clock advanced.

The checker links each damage notification to a completed contact and its shared roll. On this checkpoint the observed ordinary first hit has reason 1. A critical first hit also produced a second contact with reason 6. Both copies must match the observed branch, roll values and turn-two actor stats. Other loadouts need separate evidence. This test stops early and cannot establish whole-battle agreement.

Trial with `-JumpProbe` opens the game's jump-counter window once for Verso at the first shared choice. The test temporarily clears the local counter flag in the success sound callback. A manual attempt must stay blocked until natural expiry with zero damage. Add `-NestedJumpProbe` for a guest-side attempt inside the same callback, before the window function returns. This tests the timing of a nested call independently of the game's automatic jump setting. No actual jumpable attack is played. The driver checks both event files and the transition log. Use `lake env lean --run CheckTransitions.lean <session.log> --jump` or `--jump-pair` respectively from Formal to repeat the check.

Use `-Action Cruler` in place of `-Action Defense` to test trial 7. This requires a private copy at the checked tower position with 25 available trials. Only the assigned Party owner attempts the native jump and requests the counter. Use `-GuestOwner` to put P2 in charge. The observer waits for the actual jump results and the production bridge replays them during the local sequence. The private host uses replay seed 34862 for gameplay draws, independently of the network seed. This selects Gault's second move on turn 20 and Cruler's jump when it acts on turns 19 through 25 at the checked stage. The driver still waits for the native sequence. Use `--approach` for the shared prefix through turn 20 if Hexga and Gault took those turns. Different skills, expired windows and startup failures provide no evidence of a successful counter. Use `--evade` for paired native evade results after that prefix. It compares the actual target order, contact codes, damage history and jump input time on each game. It cannot establish a counter. The counter test separately checks the success sound, window, counter sound and native release of each selected hero. Check a completed recording with `lake env lean --run CheckTransitions.lean <session.log> --cruler-replay`. The older `--cruler` check only covers recordings with input injected into both copies. Use `--hexga` on a recording limited to the first two Hexga Skill 2 impacts. The latter checks the initial synchronized combo on turn 13 and assumes the recording ends with both peers live and no later hit receipts.

Defense gives P1 every party position by default. Add `-GuestOwner` to put them on P2. Each bridge must see the assigned hero ready to act before the test host authorizes that exact turn. Each game calls its native Skip Turn once. The driver stops skipping on an approved enemy opening and refuses to skip beyond turn 32. The test leaves the first attack undefended. It needs a real, acknowledged single-target impact and reciprocal releases before the deadline. A group opening or an enemy skill with no qualifying hit is inconclusive. Inspect each mailbox's `defense.txt` alongside the session log. Keep both windows free of manual input.

Add `-FullCombo` to check the whole first Luster attack. This accepts either one melee sequence with repeated hits on the same character or three successive CloseSide cameras aimed at three different heroes. It checks the next Ramasseur combo separately if both of its hits were captured. Use `lake env lean --run CheckTransitions.lean <session.log> --combo` from Formal to rerun the check. Use `--defense` for a single impact. Keep both mailbox folders beside the log. The diagnostic `defense-clock.txt` records the sequence asset, playhead and rate at each sampled tick. A sequence playhead alone cannot establish the deadline of a Blueprint delay.

For a timed input use `-Response Parry` or `-Response Dodge` without `-FullCombo`. The test driver attempts one native input on the assigned side within 115 ms of the first expected contact. Keep both input devices idle. The second contact is left undefended. The checker requires both native reactions, the following damage confirmation and exactly one `defense-input.txt` on the assigned side. Rerun with `--parry` or `--dodge` in place of `--combo`.

To exercise the priority branches add `-FollowUp Queue` or `-FollowUp Auto` to Recovery. Both call the native queue method for the current skill. Auto also enables the forced attack on this disposable actor. Require one matching execution per game on turn two. Auto must retain the same queued object, agree on the target and reach the next matched choice. Queue must consume the same queued object. Keep the private copies disposable even after a successful run.

Inventory uses the same private Clea's Tower fixture. It caps rendering and staggers the two private map loads by 15 seconds for a shared GPU. The download still happens at connection. Only the host test driver opens the menu. It requests Available only, tries an edit on unavailable Gustave, checks both locked labels and requires no revision change. It then simulates the two role hotkeys, assigns Verso to P1 and then P2, changes Party to P2 and reads the visible Unreal text on both sides. It then enters Items, moves to the second entry and requests Back. Each game records the focused native button, list fingerprint and enabled state under its own mailbox. A guest that needs separate navigation fails the test. The test simulates the host's Back edge and does not require a physical controller.

Run `lake env lean --run CheckTransitions.lean <session.log> --roles-available` for the unavailable hero, three revisions and native labels followed by the inventory sequence. Use `--roles` for unrestricted captures and `--inventory` for older captures without edits. Require panel entry, two agreed enabled rows with the same ordered list, Back on the second row and both overview screens. For a negative control, change just one reported row or remove the last guest observation on a disposable copy of the log. Keep the logs and all private test folders out of Git.

Solo creates a disposable last-host reference in the new session directory, waits for both titles and loads the host side alone. It checks the archival pair against the previous private checkpoint before and after load and verifies the new continuation. The guest stays at its title. There is no remote connection.

Each private dual campaign checks that the guest slot is initially empty. The driver opens the lobby, connects and waits for automatic startup. It compares both installed guest files byte for byte with the host checkpoint at the first load command. Look for `PASS Automatic guest download matched both private host files.` and both profiles reaching `live` on the same map. A successful transfer alone cannot prove a successful load.

## Optional Windows title-screen experiment

This experiment needs a mounted Steam overlay prepared from this checkout, Steam running, the game closed and PowerShell 7.4 or later. Use a disposable overlay and remove any custom save-directory launch options. Both instances can share the UE4SS diagnostic log. No personal save is imported. Leave both games at their menus during the title test.

```powershell
$view = 'C:\path\to\Play'
.\NativeCoop.Tests\Test-DualSteam.ps1 -View $view -Action Check
.\NativeCoop.Tests\Test-DualSteam.ps1 -View $view -Action Run -SecondLaunch Game -Multiprocess
```

The harness saves the original bridge files, installs a temporary menu probe and gives each window a fresh `-UserDir`. Bridge routing starts only when Unreal reports the matching private marker. A pass requires distinct game processes with simultaneous fresh private menu and state reports. Starting a second process alone is inconclusive.

On the development PC the Steam launcher opened one menu. The command above reached two simultaneous menus with isolated bridge heartbeats. The first window uses Steam. The second starts the installed game from a fresh working directory with the same game's Steam App ID supplied to that process. The temporary `steam_appid.txt` remains inside the private run directory. Keep Steam signed in. Never include those run directories in a package.

### Side-by-side controls

The host occupies the left half of the primary monitor's work area. The guest occupies the right half. The launcher checks the actual outer rectangles after both titles load. The game can letterbox its own picture inside each window. Only the two verified test processes are repositioned.

Pass `-Compact` to center two adjacent windows up to 1280 × 720 each. This reduces the requested render area when testing on a large monitor. Loading a checkpoint can reapply fullscreen settings. The campaign launcher periodically restores the two original window positions without taking focus. Minimized windows stay minimized.

For an interactive test with two empty profiles, run the following command from the repository root.

```powershell
.\NativeCoop.Tests\Test-DualSteam.ps1 -View $view -Action Run -SecondLaunch Game -Multiprocess -GamepadSide Host -MenuTestSeconds 180
```

1. Keep keyboard focus on the **right guest**. Click inside it once if Windows declined the focus request. The pointer should be free to cross the divider. Clicking another app transfers keyboard focus.
2. Use the controller on the left. Open the menu, highlight **Player Names** and press A. Only the host should acknowledge the choice in its private `choice.txt`.
3. Use Space on the right to pass the title prompt. Press Down to highlight **Check Pads** and Enter to select it. Look for arrows around the active row, dimmer text on the other rows and **OK** on confirmation. The test also writes the latest result to the guest's private `keyboard.txt`. The test page stays open. No lobby action runs.
4. Close either game normally or wait for the timer. The harness requests normal exit for both and checks the restored scripts. A zero timer runs only the automatic title checks.

`-GamepadSide Guest` swaps device roles. `-GamepadSide Both` permits the old shared-pad experiment. These switches also work with a private campaign. The keyboard process requests Unreal's [NoGamepad flag](https://dev.epicgames.com/documentation/en-us/unreal-engine/unreal-engine-commandline-arguments-reference). The controller process requests background pad input with [Slate.RequireFocusForGamepadInput](https://dev.epicgames.com/documentation/en-us/unreal-engine/unreal-engine-console-variables-reference). The launcher leaves Steam Input and Windows devices unchanged.

The keyboard profile requests [No Capture and Do Not Lock](https://dev.epicgames.com/documentation/en-us/unreal-engine/input-settings-in-the-unreal-engine-project-settings) in a fresh private Input.ini. The test bridge requests a visible cursor. The launcher checks for cursor confinement entirely within the foreground keyboard window and releases it if needed. In the interactive menu test, it checks Up, Down and Enter only while that window has focus. It sends the selected row to that game's test bridge. In a private campaign it leaves all bindings to the game. The two independent inputs do not replicate actions between games.

### Optional local campaign

Use only a disposable copy of a previously prepared private host campaign with one Steam profile and `EXPEDITION_0.sav`. Build the test project first. Both games can autosave in their own test directories.

```powershell
dotnet build NativeCoop.Tests -c Release
$prior = 'C:\path\to\Campaigns\host-<private run ID>'
.\NativeCoop.Tests\Test-DualSteam.ps1 -View $view -Action Run -SecondLaunch Game -Multiprocess -PrivateCampaign $prior
```

The test driver waits for independent title and profile confirmations, then uses the campaign protocol on loopback. It assigns the party to P1 and uses the guest bridge for corrections. It never reserves or submits controller reports. Focus and physical controller behavior on a shared desktop can differ from two PCs. Both games must enter the same fight. Inspect the session log and both mailboxes under `DualRuns` for actual observations. Each game records its own combat traces. Close either test window normally to finish both.

For an entry test add `-GamepadSide Host -Compact`. Keep the right keyboard window focused and use only the left controller. Wait for **Live**. Open the game menu on the host, confirm the guest opens the same page and close it on the host. At Clea's Tower, select one trial on the left only. Check the same one-based trial number, unlocked count, opponent roster and `Matched choice` on both sides. On other maps look for identical enemy keys. Stop if either game needs a separate selection. Close normally after collecting both recordings. Avoid F7 during combat.

This driver does not relay controller reports. It can test automatic menu entry and encounter selection but cannot prove shared cursor movement, combat choices or timing on two PCs. For that test use the actual controller relay. Verify host P1 chooses a guest's action and the named guest responds to its QTE. Check one single-target defense and both result screens before repeating under simulated delay. A `Matched choice` line records the same turn owner and compatible battle state at selection time. Check the confirmed move separately.

### Automated tower entry

Only use `-FirstTrial` with a disposable private host campaign at the reviewed tower painting spawn, with 25 unlocked trials. After both profiles load and host control stabilizes, the test driver calls the host's normal interaction, requires the tower dialogue and 26 widgets including Leave, then selects the first trial once. The guest runs the production bridge. Automation stops sending actions at selection. Close the games normally after recording the first turn. This flag is absent from the player ZIP.

In `Formal`, run `lake env lean --run CheckTransitions.lean <session.log>` on the corresponding driver log. Check map arrival, tower choice and battle entry in order. A report of just map arrival does not establish entry. Verify that each bridge recorded the same trial and that gameplay controls resumed for the same turn. The log checker rejects failed or incomplete events. An unrestricted UE4SS object search missed the streamed painting during a live run. Keep the world-scoped class lookup and test with separate outer world addresses.

The driver prints `Verified hit` only after seeing matching proposals, the guest echo, the host release and the reciprocal guest release for one hit. A release marker by itself is insufficient. Missing any stage makes the result inconclusive. Even a verified hit only covers that contact. Compare both recordings for earlier and later differences.

Once this works at baseline, repeat with simulated latency. The following adds 40 ms toward the guest and 80 ms toward the host, with up to 15 ms of jitter each way.

```powershell
.\NativeCoop.Tests\Test-DualSteam.ps1 -View $view -Action Run -SecondLaunch Game -Multiprocess -PrivateCampaign $prior -GamepadSide Host -Latency 40/80 -Jitter 15 -Seed 42
```

A single value such as `-Latency 120` splits the round trip evenly. Each direction allows up to 1000 ms. Jitter must fit within the smaller delay. Only the guest's loopback transport adds delay. The local input devices still reach their respective games directly.

Run the [strict shared roll comparison](../Formal/Tracing.md#verify-shared-critical-rolls) on the corresponding files in `host-mail` and `join-mail`. The test requests read-only observations of the critical roll threshold, resolved critical flag and parry check. The multiplayer bridge independently controls eligible critical rolls. A single successful replay of either recording does not establish agreement between the games.

To exercise the live hit check, let a single-target attack connect after both sides confirm the opening. Inspect the session log for `receipt` and the same serial on both PCs. Expect two proposals (`p`), a guest acknowledgment (`a`) and two releases (`r`) with the local and peer revisions swapped. A log with no eligible hits is inconclusive. Keep logs and private campaigns out of Git.

### Findings from the local Steam test on build 23765773

Both private copies loaded the same checkpoint and resumed after a host F7 reload. During the first fight their first 44 shared critical words and resulting flags matched. The threshold on comparisons 4 through 6 was 47% on the host and 72% on the guest. Those rolls happened to give the same results. Verso's Followup then produced Perfect on track 0 on the host and Success on the guest. Both relays stopped. The threshold difference occurred outside a checked enemy hit. Equal flags alone cannot establish equal modifiers.

The retries exposed independent encounter entry and controller delivery. One guest took three hits before the first host move. On another attempt both copies reached the same first turn, then only the host advanced. No pair of matching enemy hit releases was observed. These partial recordings cannot verify a complete fight. A two-PC test should use independent controller routing, confirm the same first turn, then test one incoming hit, a shielded hit and a queued revival separately.

### Cleanup

The harness requests normal window closure only for matching test processes. It restores and checks the original scripts after both games exit. If interrupted, close the games normally and run the following command if `DualBackup` still exists beside `Play`.

```powershell
.\NativeCoop.Tests\Test-DualSteam.ps1 -View $view -Action Restore
```

After restoration, unmount the view using its packaged `Overlay.ps1 Unmount` before normal play or Steam updates. The test directories and backup files stay private.
