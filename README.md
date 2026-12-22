# Expedition 33: Clair Obscur - Coop

For those who come after, with your friends!

![](./docs/header_s.jpg)

## Choose your setup

| How you play | Who runs the game | Instructions |
| --- | --- | --- |
| Original local co-op | Everyone shares one PC and one save | [Install the original mod](#installation) |
| Browser Remote Play | One host runs the game. Up to two guests open a browser link. | [Host or join Remote Play](#playing-with-friends-remotely) |
| **NativeCoop** (experimental) | Two or three players share two Windows PCs. Each runs the game and the original mod. Choose a private host campaign or independent saves. | [Host-owned campaign](NativeCoop/START-HERE.md#host-owned-campaign) · [Independent saves](NativeCoop/START-HERE.md#in-game-menu) · [Controller layouts](NativeCoop/START-HERE.md#controller-layouts) · [Manual setup](NativeCoop/README.md) |

**Received an `e33-v2/…` or `e33-v3/…` invitation?** Use the same overlay build as the host. Open `NativeCoop.exe` and follow [Multiplayer → Join](NativeCoop/START-HERE.md#in-game-menu). For a manual installation, use the [manual guest guide](NativeCoop/JOIN.md). The browser download below is for Remote Play.

Developers can [review the NativeCoop requirements and tasks](tasks/project-management.md), [check the Lean model](Formal/README.md) and compare its decisions with the C# companion and Lua bridge.

## Original local co-op

### How it works

- In battle, each player chooses actions and parries for their assigned character.
- During exploration, player 1 leads by default. Any player can press **START** to take over, including to level up or change equipment.

### Installation

Install the [original local co-op mod](https://github.com/Kouzukii/expedition33-coop/releases) on each PC that runs the game. Extract the mod archive into `Expedition 33\Sandfall\Content\Paks\~mods`. Create the `~mods` folder if needed. Test local co-op in the game. For play on one PC, setup is complete.

## Playing with friends remotely

**Browser Remote Play** lets one Windows host run the game and keep the save. Up to two friends watch the same game window in their browsers and control players 2 and 3 with separate gamepads. **Joining with a browser link?** Skip to [Join as a guest](#join-as-a-guest).

### Host setup

1. Use Windows x64 and a current Chrome or Edge browser. The [Remote Play server](RemotePlay/Program.cs) uses [ViGEmBus](https://github.com/nefarius/ViGEmBus/releases) to create virtual Xbox controllers. The driver project is retired. If you choose to install it, use the official signed release.
2. [**Download Remote Play for Windows x64 (ZIP)**](https://github.com/Koipioy/koipioy-expidition-33-coop/releases/download/remoteplay-v0.1.0-preview.1/Expedition33-RemotePlay-win-x64.zip). Only the host needs this download. It includes the .NET runtime. See the [preview release notes and checksum](https://github.com/Koipioy/koipioy-expidition-33-coop/releases/tag/remoteplay-v0.1.0-preview.1) for testing status.
3. Extract the ZIP into a separate folder outside the game's `~mods` folder. Open that folder in PowerShell and follow [Start the server](#start-the-server).

<details>
<summary>Optional — build the server from source</summary>

To build the executable yourself, install the [.NET 10 SDK](https://dotnet.microsoft.com/download/dotnet/10.0), download **Code → Download ZIP** from this repository's `main` branch and extract it. Open PowerShell in the folder containing `Expedition33Coop.slnx` and run the following command. This builds only the companion, so you can skip the Unreal Engine steps below.

```powershell
dotnet publish RemotePlay/RemotePlay.csproj -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true
```

Find `RemotePlay.exe` in `RemotePlay\bin\Release\net10.0\win-x64\publish\`.

</details>

### Start the server

Remote guests need a reachable HTTPS address. This example uses [Tailscale Serve](https://tailscale.com/kb/1312/serve). If you already have a trusted certificate or HTTPS proxy, see [other connection options](RemotePlay/README.md#connection-options).

1. Install [Tailscale](https://tailscale.com/download) on the host and each guest device. Sign in and grant each guest access to the host through your private Tailscale network.
2. On the host, open PowerShell and run the following command. Follow any prompts to enable HTTPS. Leave this window open.

```powershell
tailscale serve http://127.0.0.1:3333
```

3. Connect the host's controller first, leaving Xbox controller slots 2 and 3 free. For keyboard play, the server reserves slot 1. Open a **second PowerShell window** in the folder containing `RemotePlay.exe`. Replace the example URL below with the HTTPS address printed by Tailscale Serve.

```powershell
.\RemotePlay.exe --public-url https://game-pc.example.ts.net
```

4. Wait for **XInput players 2 and 3 ready**. Keep the server running and launch the modded game in windowed or borderless mode.
5. Open the **private host link** printed by the server on the host PC. Select **Share game window**, choose only the game, and enable audio in the browser picker if available.
6. Click **Copy invite** next to Player 2 or Player 3. Send each player their own complete link privately. **Never share the host link.** Only invite trusted friends because the virtual controllers can affect other applications. Keep the host tab open and return focus to the game.

### Join as a guest

1. Connect a standard gamepad and make sure you can reach the host's private network. You do not need the game, mod, server or .NET.
2. Open the invitation from the host in desktop Chrome or Edge. Click **Join session** and press a controller button. Keep the tab focused while playing.
3. When the status reads **Live**, click **Unmute** for audio or **Full screen** to play. Press **START** to take over exploration. If you disconnect or refresh, reopen the original invitation.

### End a session or troubleshoot

- **Finish playing** — The host clicks **Stop sharing**, then presses **Ctrl+C** in each PowerShell window. Stopping the server revokes all invites.
- **Guests cannot open the page** — Check Tailscale access and both PowerShell windows. An invite starting with `http://127.0.0.1` only works on the host PC. Restart with the HTTPS address and copy fresh invites.
- **Stuck on Linking video** — WebRTC needs a media connection in addition to HTTPS. See [STUN and TURN setup](RemotePlay/README.md#webrtc-connectivity-and-tuning). If the video stutters, try the 720p 30 fps preset.
- **Controller missing** — Press a button with the guest tab focused. On the host, run `joy.cpl` to check each virtual pad. Close conflicting controller remappers and restart the companion before launching the game.

For local testing without a driver, see [simulation mode](RemotePlay/README.md#build-and-test). [RemotePlayWhatever](https://github.com/m4dEngi/RemotePlayWhatever) is also available for Steam Remote Play Together.

## Issues

The mod is still in the very early stages, if you experience any issues, please file an issue with an exact description and your save game attached.

### Known Issues

- Press & hold actions in menus (Learn Skill, Upgrade Attributes, Level Weapon) can currently only be controlled by player 1
  - Can also be slightly mitigated by moving the mouse after the held action failed

## For Developers

The steps below build the original local mod. The [NativeCoop companion](NativeCoop/README.md#build-and-test-from-the-repository-root) and [Remote Play server](RemotePlay/README.md#build-and-test) each have their own build instructions.

### Building

- Clone this repository `git clone https://github.com/Kouzukii/expedition33-coop.git --recurse-submodules`
- Download [retoc](https://github.com/trumank/retoc) into the project root folder.
- Extract the game's assets into the `./Export` folder 
  ```
  .\retoc.exe to-legacy "GAMEPATH\Expedition 33\Sandfall\Content\Paks" ".\Export"
  ```
- Start Unreal Engine 5.4 and open `./Sandfall/Sandfall.uproject`
- Package the project with the Shipping configuration under the `./Sandfall` directory (Such that `./Sandfall/Windows/Sandfall/Sandfall.exe` is created)
- Build the mod using `dotnet run --project Expedition33Coop.csproj` (.NET SDK 10 is required)
