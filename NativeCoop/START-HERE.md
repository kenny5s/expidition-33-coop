# NativeCoop for Steam · temporary overlay

**Start here for either overlay ZIP.** The small ZIP needs the [.NET 10 Runtime for Windows x64](https://dotnet.microsoft.com/en-us/download/dotnet/10.0). The full ZIP includes it. Both include [the Expedition 33 UE4SS build](https://github.com/KintaroModding/ue4ss/releases/tag/v4.0.0) and its MIT license. Leave `ue.zip` alone. Skip the manual `Setup.ps1` instructions in the other guides.

Each PC needs a licensed Steam copy of Expedition 33, matching game and co-op mod versions, Windows 11 with [Bind Links](https://learn.microsoft.com/en-us/windows/win32/bindlink/bindlink-overview), and permission to approve two administrator prompts per session. Live play also requires [ViGEmBus](https://github.com/nefarius/ViGEmBus/releases) on each PC, one controller each and a private network such as Tailscale. The retired controller driver is a separate system install.

## Set up once

1. Close the game. Extract the whole ZIP into a **new folder outside Steam**, such as `D:\Games\NativeCoop`. Use a local folder only you can edit. Keep `NativeCoop.exe`, `Overlay.ps1` and `ue.zip` together. Only run archives and scripts from a source you trust.
2. In Steam, use **Manage → Browse local files** for Expedition 33. Copy the folder path containing `Expedition33_Steam.exe`. In File Explorer, open your extracted NativeCoop folder and choose **Open in Terminal**. Use normal PowerShell. Set `$Game` to your own Steam path.

```powershell
$Game = 'D:\SteamLibrary\steamapps\common\Expedition 33'
```

3. If the original co-op mod is already installed, run **only your role's line**. Existing loaders can stay in place.

```powershell
# Guest
.\Overlay.ps1 Prepare -Game $Game -Role join
# Host
.\Overlay.ps1 Prepare -Game $Game -Role host
```

If you have a clean game, extract the [original co-op mod](https://www.nexusmods.com/clairobscurexpedition33/mods/318?tab=files) into a separate folder first. Include the same optional rebind add-on on both machines. Supply that folder in the prepare command, for example `.\Overlay.ps1 Prepare -Game $Game -Role join -ModSource 'D:\Games\CoopFiles'`. The script imports only the co-op files. The game assets stay in Steam.

Preparation creates `Play` next to the companion. Keep it there. Share only the original ZIP. To change roles or update the mod, unmount, extract the new package in a fresh folder and prepare again.

## Every session

Start Steam, finish any updates and keep the game closed. Open a normal PowerShell in the extracted folder. Run the commands for **your role**. Approve the Windows prompt for the link helper.

**Host** — connect only P1. Replace the example address with your private IPv4. The guest must be able to reach the host on TCP 3334. Limit firewall access to your private network and the companion executable.

```powershell
.\Overlay.ps1 Mount
.\NativeCoop.exe check .\Play host
.\NativeCoop.exe host .\Play 100.64.0.10
```

Wait for virtual P2. Send the entire `e33-v2/…` line privately to your guest. Keep the companion open.

**Guest** — unplug all controllers first.

```powershell
.\Overlay.ps1 Mount
.\NativeCoop.exe check .\Play join
.\NativeCoop.exe join .\Play
```

Wait for **P1 virtual pad ready**. Connect your physical controller as P2. Paste the invitation at the companion prompt and press Enter. Compare build IDs if the connection fails.

**Both players** — stop if any command failed. Launch with Steam's **Play** button, or run `.\Overlay.ps1 Launch` in a second PowerShell in the same folder to check the private bridge. Load matching **disposable** checkpoints. Match party order and controller assignments. Both games can autosave to your normal profiles. Press **F8 once** in each focused game and check for `Live`. Use **START** to hand off exploration. Combat and progress can diverge. See [diagnostics](README.md#diagnosing-a-pause).

## Finish every session

Press **F8** again, quit the game normally, then **Ctrl+C** in the companion. In the extracted folder, run the following and approve the second Windows prompt.

```powershell
.\Overlay.ps1 Unmount
```

**While mounted**, Windows redirects three paths for every process on this PC. The private `ue4ss` folder receives logs and bridge files. The private `dwmapi.dll` and `Sandfall\Content\Paks\~mods` are read-only through Steam. Other mods in the original `~mods` folder are hidden. Closing the game or console alone leaves these links active.

**Unmount before updating or verifying Steam files, editing mods, moving or deleting the folder, or returning to normal play.** If interrupted, close the game and retry Unmount. If that fails, restart Windows to clear the temporary links. Previous mods and loaders will be visible again. The overlay does not isolate saves, settings, Steam Cloud or unrelated game writes.
