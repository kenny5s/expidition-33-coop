# Testing the two-PC lobby

## Repeatable two-process test

From the checkout root with the .NET 10 SDK, run

```powershell
dotnet run --project NativeCoop.Tests -c Release -- --paired-lobby
```

The host starts a separate guest process. Each uses the production lobby, TLS protocol, session, mailbox format and Lua bridge with simulated game objects and controllers. The invitation passes through a private pipe. The guest accepts only loopback. Neither process opens Steam or uses saves, XInput, ViGEm or the system clipboard.

The test requires the same host room, three named pads, a custom party order, the expected HUD owner and matching controller output during action selection, attack, single defense and group defense. It also checks live round-trip reporting. Run the suite without arguments for mismatched frames, late reactions, rejected assignments, disconnects and campaign reloads.

## Simulate a remote connection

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

## Optional Windows title-screen experiment

This experiment needs a mounted Steam overlay prepared from this checkout, Steam running, the game closed and PowerShell 7. Use a disposable overlay and remove any custom save-directory launch options. Both instances can share the UE4SS diagnostic log. No personal save is imported. Do not load a save, connect controllers or start multiplayer during this test.

```powershell
$view = 'C:\path\to\Play'
.\NativeCoop.Tests\Test-DualSteam.ps1 -View $view -Action Check
.\NativeCoop.Tests\Test-DualSteam.ps1 -View $view -Action Run
```

The harness saves the original bridge files, installs a temporary menu probe and gives each window a fresh `-UserDir`. Bridge routing starts only when Unreal reports the matching private marker. A pass requires distinct game processes with simultaneous fresh private menu and state reports. Starting a second process alone is inconclusive.

On the development PC the Steam launcher opened one menu. The optional `-SecondLaunch Game` experiment started the installed game executable directly for the guest, which showed a fatal error before its menu. The cause is unconfirmed. Use separate PCs for live combat validation.

The harness requests normal window closure only for matching test processes. It restores and checks the original scripts after both games exit. If interrupted, close the games normally and run the following command if `DualBackup` still exists beside `Play`.

```powershell
.\NativeCoop.Tests\Test-DualSteam.ps1 -View $view -Action Restore
```

After restoration, unmount the view using its packaged `Overlay.ps1 Unmount` before normal play or Steam updates. The test directories and backup files stay private.
