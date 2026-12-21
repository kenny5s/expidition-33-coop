# Testing the two-PC lobby

## Repeatable two-process test

From the checkout root with the .NET 10 SDK, run

```powershell
dotnet run --project NativeCoop.Tests -c Release -- --paired-lobby
```

The host starts a separate guest process. Each uses the production lobby, TLS protocol, session, mailbox format and Lua bridge with simulated game objects and controllers. The invitation passes through a private pipe. The guest accepts only loopback. Neither process opens Steam or uses saves, XInput, ViGEm or the system clipboard.

The test requires the same host room, three named pads, a custom party order, the expected HUD owner and matching controller output during action selection, attack, single defense and group defense. It also checks live round-trip reporting. Run the suite without arguments for mismatched frames, late reactions, rejected assignments, disconnects and campaign reloads.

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
