# NativeCoop guest · player 2

**Have `Overlay.ps1`?** Use the [in-game menu](START-HERE.md#in-game-menu) and choose Multiplayer → Join. The manual steps below install the loader in Steam.

Use this guide when your friend sends an `e33-v2/…` invitation. Paste it into the companion's PowerShell prompt. You run your own copy of the game with the original local co-op mod. **Use a disposable save.** Your game can autosave independently.

## Install and check

1. Complete the [shared prerequisites](README.md#before-you-start). If you have the small ZIP, install the [.NET 10 Runtime for Windows x64](https://dotnet.microsoft.com/en-us/download/dotnet/10.0) if needed. Both prebuilt packages are ready to run.
2. Close the game. Open PowerShell in the extracted folder containing `NativeCoop.exe`. Set `$Game` in each new window. Replace the example with your Steam game directory containing `Sandfall`.

```powershell
$Game = 'D:\SteamLibrary\steamapps\common\Expedition 33'
```

3. **First install only.** Place the [unextracted UE4SS ZIP](https://github.com/KintaroModding/ue4ss/releases/download/v4.0.0/expedition33_ue4ss_v3.0.1-1181-g83330635.zip) beside the executable and run this once. To upgrade or switch roles, [disable the old bridge](README.md#disable-and-restore) first.

```powershell
.\Setup.ps1 -Game $Game -Role join -LoaderZip .\expedition33_ue4ss_v3.0.1-1181-g83330635.zip
```

4. Check your installation. Compare the printed build ID with the host's. Resolve any mismatch before connecting.

```powershell
.\NativeCoop.exe check $Game join
```

## Compare first

Ask your friend to start [compare host](HOST.md#compare-first). Run this command and paste the private invitation at the prompt.

```powershell
.\NativeCoop.exe compare join $Game
```

Launch the game, load matching checkpoints and press **F8** once on both PCs. Look for `Compared` and check distance or battle stats. Each player controls their own game during this test.

Press **F8** again, stop both companions with **Ctrl+C** and close both games before switching to live play.

## Join live play

1. Both PCs need [ViGEmBus](README.md#pick-a-test) for live play. Get a fresh live invitation from the host. **Unplug all controllers on your PC** so the companion can reserve P1 for your friend.
2. Run the client before launching the game.

```powershell
.\NativeCoop.exe join $Game
```

3. Wait for **P1 virtual pad ready**. Plug in your own controller as P2, then paste the live invitation at the prompt.
4. Once connected, launch the game through Steam. Load matching checkpoints and press **F8** in both games. Look for `Live` and follow the [first live session checklist](README.md#first-live-session).

Press **F8** again to disarm and **Ctrl+C** to stop the client. If the guest offers a retry, leave P2 connected. Press Enter to retry the same session, paste a new invitation after a host restart, or enter `Q` to quit. If the client exited, close the game and repeat the controller order. See [diagnostics](README.md#diagnosing-a-pause) if the link pauses.
