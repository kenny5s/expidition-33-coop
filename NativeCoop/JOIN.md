# NativeCoop guest

## Join a shared save

Use the [private campaign guide](START-HERE.md#host-owned-campaign) with the same overlay ZIP as your host. Unplug your controllers and open **Campaign.cmd → 3**. Choose **Multiplayer → Join → Paste Invite**. Connect your controllers when prompted, finish the player setup and choose **Connect**. Your game downloads the host’s checkpoint and index into a new private folder, then loads automatically. Wait for **Live**. Leave your normal Steam saves alone. You do not need F8.

For a [campaign room](START-HERE.md#campaign-rooms-for-two-to-six-pcs), paste the `e33-v6` invite inside the game's Join menu. Connect when the host calls your PC number. Set local names, then copy the passphrase separately and choose **Passphrase** if the room is locked. Choose **Connect**. The automatic download starts once everyone has joined.

## Manual installation with separate saves

The remaining steps install the loader in Steam. For separate saves with the overlay ZIP, use the [in-game menu guide](START-HERE.md#in-game-menu).

Use this guide for a manual installation with an `e33-v2/…` or `e33-v3/…` invitation. Paste it into the companion's PowerShell prompt. You run your own copy of the game with the original local co-op mod. **Use a disposable save.** Your game can autosave independently.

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

For **three players**, unplug all guest controllers first. Match the [controller layout](START-HERE.md#controller-layouts) in the invitation. For `e33-v3/2+1/…` run `.\NativeCoop.exe join $Game --pads 2+1` and connect P3 when prompted. For `e33-v3/1+2/…` run `.\NativeCoop.exe join $Game --pads 1+2` and connect P2, then P3. Press and release **LB** on each local controller. Paste the invitation at the prompt, then continue at step 4.

For the **default two-player layout**, follow these steps.

1. Both PCs need [ViGEmBus](README.md#pick-a-test) for live play. Get a fresh live invitation from the host. **Unplug all controllers on your PC** so the companion can reserve P1 for your friend.
2. Run the client before launching the game.

```powershell
.\NativeCoop.exe join $Game
```

3. Wait for **P1 virtual pad ready**. Plug in your own controller as P2, then paste the live invitation at the prompt.
4. Once connected, launch the game through Steam. Load matching checkpoints and press **F8** in both games. Look for `Live` and follow the [first live session checklist](README.md#first-live-session).

Press **F8** again to disarm and **Ctrl+C** to stop the client. If the guest offers a retry, leave your controllers connected. Press Enter to retry the same session, paste a new invitation with the same layout after a host restart, or enter `Q` to quit. If the client exited or the layout changed, close the game and repeat the controller order. See [diagnostics](README.md#diagnosing-a-pause) if the link pauses.
