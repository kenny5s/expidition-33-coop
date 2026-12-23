# NativeCoop host

## Host a shared save

Use the [private campaign guide](START-HERE.md#host-owned-campaign) with the same overlay ZIP on both PCs. Open **Campaign.cmd**, then choose **2** to import a slot or **1** to resume from this folder. Select **Multiplayer → Host**, choose your controllers and players, then **Open Lobby → Copy Invite**. Send it privately to a trusted guest. Connecting automatically shares your selected private checkpoint and matching index. The index can include metadata about other slots. Wait for **Live** before moving.

For [two to six PCs](START-HERE.md#campaign-rooms-for-two-to-six-pcs), use **Multiplayer → Controllers and Rooms → Host Room** in a private campaign. Choose the exact PC count and layout. Assign roles by connection order, then select **Open Room → Copy Invite**. Everyone admitted receives the selected save and index. Wait for every guest to connect and complete the download.

## Manual installation with separate saves

The remaining steps install the loader in Steam. For separate saves with the overlay ZIP, use the [in-game menu guide](START-HERE.md#in-game-menu).

You run the server and supply the reference state for one guest. Each PC runs the game and the original local co-op mod. **Use matching disposable saves.** Both games can autosave.

## Install and check

1. Complete the [shared prerequisites](README.md#before-you-start). If your friend sent the small ZIP, install the [.NET 10 Runtime for Windows x64](https://dotnet.microsoft.com/en-us/download/dotnet/10.0) if needed. You can run the prebuilt files directly.
2. Close the game. Open PowerShell in the extracted folder containing `NativeCoop.exe`. Set these values again in each new window. Replace the examples with your own Steam game directory and this PC's private LAN or Tailscale IPv4 address.

```powershell
$Game = 'D:\SteamLibrary\steamapps\common\Expedition 33'
$HostIP = '192.168.1.20'
```

3. **First install only.** Place the [unextracted UE4SS ZIP](https://github.com/KintaroModding/ue4ss/releases/download/v4.0.0/expedition33_ue4ss_v3.0.1-1181-g83330635.zip) beside the executable and run this once. To upgrade or switch roles, [disable the old bridge](README.md#disable-and-restore) first.

```powershell
.\Setup.ps1 -Game $Game -Role host -LoaderZip .\expedition33_ue4ss_v3.0.1-1181-g83330635.zip
```

4. Check your installation. Compare the printed build ID with the guest's. Resolve any mismatch before connecting.

```powershell
.\NativeCoop.exe check $Game host
```

## Compare first

```powershell
.\NativeCoop.exe compare host $Game $HostIP
```

Keep PowerShell open. Send the entire `e33-v2/…` invitation privately to your guest. Ask them to run [compare join](JOIN.md#compare-first). Both of you launch the game, load matching checkpoints and press **F8** once. Look for `Compared` and check distance or battle stats. Each player controls their own game during this test.

Press **F8** again, stop both companions with **Ctrl+C** and close both games before switching to live play.

## Host live play

For **three players**, agree on a [controller layout](START-HERE.md#controller-layouts) before starting. Append `--pads 2+1` to both live commands for two host controllers or `--pads 1+2` for two guest controllers. Connect only your host controllers in player order. Press and release **LB** on each when prompted. Send the new `e33-v3/…` invitation privately once the server is ready.

For the **default two-player layout**, follow these steps.

1. Both PCs need [ViGEmBus](README.md#pick-a-test) for live play. Connect only your physical P1 controller. Leave P2 free.
2. Start the server. Omitting the IP limits the server to this PC. To change the default TCP port of `3334`, add a port number after `$HostIP`.

```powershell
.\NativeCoop.exe host $Game $HostIP
```

3. Wait for **P2 virtual pad ready**. Send the **new** invitation privately to the guest. Keep the server open.
4. Once the guest connects, launch the game through Steam. Load matching checkpoints and press **F8** in both games. Look for `Live` and follow the [first live session checklist](README.md#first-live-session).

Press **F8** again to disarm and **Ctrl+C** to stop the server. Restarting the server invalidates old invitations. See [diagnostics](README.md#diagnosing-a-pause) if the link pauses.
