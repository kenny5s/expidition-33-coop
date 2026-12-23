# NativeCoop for two Windows PCs

To farm while recording battles on your usual Steam profile, use [Singleplayer.cmd](START-HERE.md#singleplayer-with-a-backup) from the overlay ZIP. It backs up the selected slot and index before launching. Your game can autosave to the normal profile.

**Does your ZIP contain `Overlay.ps1`?** Follow the [in-game menu guide](START-HERE.md#in-game-menu) to launch Steam with **Singleplayer** and **Multiplayer**. Use the same build on both PCs. Menu sessions arm automatically. The manual CLI instructions below use F8 and the manual installation changes the Steam game folder.

**Experimental. Use disposable checkpoints.** Each PC runs its own copy of Expedition 33. Both games can autosave and their progress can diverge. In [host-owned campaign mode](START-HERE.md#host-owned-campaign), open **Campaign.cmd** on both PCs. The guest automatically receives one checkpoint and its save index in a fresh private profile after joining. Share invitations only with trusted guests. Manual setup and ordinary menu sessions still use independent saves.

For a fixed roster of two to six PCs, use the [campaign room menu](START-HERE.md#campaign-rooms-for-two-to-six-pcs) on the same overlay build. The host shares the private checkpoint and index with every admitted guest. Larger sessions have been tested with simulated games. The default **Host** button still opens a two-PC lobby.

| Your role | What you do | Manual installation |
| --- | --- | --- |
| Host | Choose the controller layout, start the server, send a private invitation and supply the reference game state. | [HOST.md](HOST.md) |
| Guest | Start the client and paste the host's `e33-v2/…` or `e33-v3/…` invitation. | [JOIN.md](JOIN.md) |

Choose a [controller layout](START-HERE.md#controller-layouts) for two or three players. The host owns the first slots. In the menu, the guest gets the layout from the invitation. In manual live play add the same flag to both commands, either `--pads 2+1` for two at the host or `--pads 1+2` for two at the guest. Omitting the flag selects one controller per PC.

The original local co-op mod handles character assignments, parries and **START** to hand off exploration. NativeCoop connects the two copies over a private network. Each PC renders the game locally. The menu now defaults to P1 defending multi-target attacks. See [Group Defense](START-HERE.md#group-defense) to change the player or switch to individual defense. Leave the separate browser Remote Play server closed.

## Private campaign authority

Use [Campaign.cmd and the private campaign guide](START-HERE.md#who-controls-a-private-campaign) on both PCs. Campaign protocol 5 requires a matching update. The host's first controller navigates for everyone. Both sides filter remote input. A guest can send attack QTEs and defenses for assigned seats. Individual group defense uses the living party's assignment mask. The original local controller assignments return on exit.

The [transition protocol](TRANSITIONS.md) is the common authority path for private campaigns. All new scripted actions must identify the point where the game can still wait, bind a local continuation there, and verify the resulting state. When that point is unknown, record the observation and suspend further synchronized actions until both games agree.

For movement, supported menus, cutscenes, victory screens and turn selection, the host sends the revision of a matching guest observation and the guest echoes it. The guest checks the observation against its current screen and the host requires the echo for shared controls. A grant expires after six bridge ticks. Different load numbers, pages, scene IDs, turn owners or observed battle results suspend the relay. Interpolation never grants a transition. Exploration uses bounded position and camera corrections. There is no replay of past game logic.

The [campaign bridge](Bridge/encounter.lua) requests a local menu toggle or a nearby encounter through fixed game functions. Clea's Tower uses the host's confirmed zero-based trial row and unlocked count. Standard world enemies use class, local actor name, encounter table, row and opening flags. A guest hook rejects ordinary contact and first strikes while the bridge checks the host's request. Matching never loads an asset by a remote path.

The bridge can hold recognized guest cinematic sequences at their initial observation. It does not intercept all native travel, script triggers, cutscene starts, rewards or automatic battle exits. Checks cover the observed screen identity and result, with no guarantee of identical cursor positions or complete inventories. Physical keyboard, mouse and controller input can bypass the relay. The [Lean model](../Formal/Coop/SharedControl.lean) checks the agreement and routing rules under matching observations. The native hooks and the two-PC experience require a live test.

## Before you start

Complete these steps once on each PC. Upgrade both companions and bridges together. If you already have this build, go straight to your role guide and run the build check.

1. **Install the same game and local mod.** Use the same Steam build and [original co-op mod](https://www.nexusmods.com/clairobscurexpedition33/mods/318?tab=files) on both PCs. Extract the mod into `Expedition 33\Sandfall\Content\Paks\~mods`. Install the same optional rebind add-on on both or omit it on both. Test local co-op first.
2. **Extract a prebuilt NativeCoop ZIP** outside the game folder. Keep all files together. Both players should use the same revision. The two package sizes below work together.

   | Package | What the player needs |
   | --- | --- |
   | `NativeCoop-win-x64-small.zip` | Install Microsoft's [.NET Runtime 10 for Windows x64](https://dotnet.microsoft.com/en-us/download/dotnet/10.0) if needed. The runtime is sufficient. |
   | `NativeCoop-win-x64.zip` | The runtime is included. |

   Ask the other player for the prebuilt ZIP if you only have a GitHub source archive. One person can also [build both packages](#build-and-test-from-the-repository-root).
3. **Download the [pinned Expedition 33 UE4SS ZIP](https://github.com/KintaroModding/ue4ss/releases/download/v4.0.0/expedition33_ue4ss_v3.0.1-1181-g83330635.zip)** into the folder containing `NativeCoop.exe`. Leave the loader ZIP intact. `Setup.ps1` verifies its SHA-256 and refuses to overwrite an existing loader. For an earlier NativeCoop install, [disable it first](#disable-and-restore). Manage any other loader through its original installer.
4. **Match the checkpoint and game settings.** Use the same difficulty, party order, character assignments, leader, gear and other mods. Agree on a safe landmark away from encounters. The build ID checks the game executable, local mod, rebind files, UE4SS binary and bridge scripts. It cannot check saves or settings.
5. **Choose a private network.** Use a trusted LAN or a private network such as Tailscale. The guest must be able to reach the host on TCP port `3334` by default. NativeCoop uses the host's private IPv4 address directly. Keep the invitation private and redact it from screenshots.

Close the game. Continue with [host installation](HOST.md#install-and-check) or [guest installation](JOIN.md#install-and-check). Run only the commands for your role.

## Pick a test

| Mode | What happens | Controller driver |
| --- | --- | --- |
| `observe` | Read your own bridge locally. No network connection. | Optional |
| `compare` | Compare both games while each person plays independently. No controller relay or corrections. | Optional |
| Live play | Mirror controllers and correct selected guest state from the host. | Required on both PCs |

Start with **compare**. Both players must choose the same mode. With matching test checkpoints loaded, press **F8 once** in each game. Comparison shares game state even in the background. Look for `Compared`, distance between positions, or a turn and the number of differing stat rows. `Paused` explains a mismatch. Stop both companions before switching modes and generate a fresh invitation.

For **live play**, each player needs an XInput controller and both PCs need the [ViGEmBus driver](https://github.com/nefarius/ViGEmBus/releases). The driver project is retired. The companion does not install it. Use the signed vendor release if you choose to install it. Follow the connection order in your role guide.

## Check one PC before connecting

Open PowerShell in the companion folder and set `$Game` to your game folder as shown in your role guide.

```powershell
.\NativeCoop.exe observe $Game 120
```

Start the game, load a test save, then press **F8 once** with the game focused. Standby is expected at the main menu. Check the exploration leader and coordinates or the turn, character, skill and hit when available. Observation ends after 120 seconds. Omit the number to run until **Ctrl+C**. Press **F8** again to disarm. Close the game before starting live play.

## First live session

1. Load equivalent **test checkpoints** independently. Stand beside the same landmark with the same leader, gear, party order and character assignments. Avoid starting near an encounter or scripted event.
2. Press **F8** once in each focused game. The companion should report `Live`. Switching out of the game suspends input. Watch the console on another display or check the preceding log lines.
3. Walk a short loop on P1, then have P2 and, if present, P3 press **START** one at a time to switch the shared exploration leader. Compare the camera and position on both displays. The existing local mod handles control assignments.
4. Enter the same low-risk battle. Confirm both screens show the same enemies, active actor, turn and HP/AP before choosing an action. Test each assigned player. Watch for different targets, enemy choices, missed parries, repeated actions or divergent UI. Stop the test if the combat timelines split.
5. Press **F8** again on both PCs and stop the companions with **Ctrl+C**. Both games can write their own progress. Manual sessions keep each player's saves local.

## Diagnosing a pause

- **Local standby** means the local game needs focus, F8, all assigned controller slots and a fresh world or battle sample. A menu is always idle. Check `Sandfall\Binaries\Win64\ue4ss\UE4SS.log` for `[NativeCoop]`. With sync off, **F9** prints a compatibility report for the six game classes used during development.
- **Bridge paused** in observation or comparison means F8 is on but no usable frame is available. If the reason names a battle character and property, record that line and the turn you were on. The companion will resume automatically once it receives a valid frame.
- **Peer in standby** means the other PC needs the same checks. If a physical controller drops, pause both games and reconnect it in its original slot. For three players, press and release **LB** again on each physical controller on both PCs. If a virtual pad is missing or the order changed, restart setup.
- **Paused** gives the specific difference between the two games. A brief pause at a hit, turn or map transition can clear automatically. If the mismatch persists, disarm both games and return to matching test checkpoints. Never force the session through a map transition.
- **Link stalled** means remote samples are late. The companion releases the virtual pad after 250 ms without a fresh packet or a round trip over 500 ms. An eight-second silence ends the connection.
- **Unable to open the server** means the host should check that the private IP belongs to this PC and that the guest can reach that IP on the selected port. The host invitation is a credential. Redact it from screenshots and logs.

## Disable and restore

Close the game and companion. In the companion folder, set `$Game` to the game directory containing `Sandfall` and run the following command.

```powershell
.\Setup.ps1 -Game $Game -Remove
```

This moves the managed loader and proxy into an inactive, uniquely named directory beside the game executable. It leaves the original local co-op files alone. Keep this backup if you need the logs. To change roles, disable the old installation before running setup again.

## Architecture and limits

The [lobby guide](START-HERE.md#players-and-controls) covers naming controllers, assigning party positions and choosing a group defender. After the TLS and build checks, each PC sends names for its authenticated pad range. Only the host supplies the lobby title and party positions. Both sides validate the bounded roster before starting checkpoint or input traffic. Names last for the lobby and never grant control.

The original mod's party order selects the active controller. A supported hero turn, attack or single-target defense carries that pad number. The remote pad filter uses it only when both bridges agree. For single-target defense, the guest can adopt a different host target before the first effect and before any observed hit, then resolves control locally again. During a multi-target sequence the negotiated group defender can temporarily take all three assignments.

The timing adjustment covers supported player attacks, single-target defenses and designated group defenses. At the opening of a controllable sequence, both game threads slow playback to 1% and exchange the first local sample number of that opening. Each side echoes the other number for the same action, controller, targets and life history. The relay allows input only after both report the active pair. A pre-acknowledgment target repair can change targets alone and requires a new guest opening. The observer can then yield a short lead to the player making the decision.

The opening resumes as soon as both receipts agree. A 2.4 second watchdog and a 48-poll fallback limit the wait. At the requested playback rate the sequence advances 6 ms over that interval. A missed opening, early effect or lost sequence restores the rate the bridge changed and blocks the affected opening. Skills with no accessible sequence can still follow the previous timing path. The bridge polls every 50 ms, so a short or early window can escape observation. Live two-PC timing still needs validation.

In private campaigns, P1 confirms targeted actions and the assigned controller grades supported attack QTEs. The bridges can pause while they agree. See [target and QTE limits](TRANSITIONS.md#targeted-actions-and-attack-timing) before testing. Both copies still record successful, perfect and failed callbacks in order. A shorter matching history can catch up. Conflicting completed observations on the same active pair suspend remote input and corrections. Restart the private session from the host checkpoint after a terminal conflict. The manual paired mode retains its input relay and observer. Neither mode can reverse arbitrary effects the game already ran.

If an enemy has no current skill, the bridge tries the asset name of its actively playing combo sequence. An absent or stopped sequence supplies no fallback. This path has been exercised with simulated actors and still needs a live enemy test.

Each side records the damage reason and critical flag for up to 512 notifications on roster targets. Remote inputs, attack releases and guest corrections wait while one history is a prefix of the other. A conflicting entry stops the relay until a new load. The last encounter number, highest observed turn and damage history also travel with exploration frames. Matching positions alone cannot restore play after contradictory results. Use disposable campaigns while testing.

### Shared critical rolls

The R2 roster carries one host-chosen 32-bit gameplay seed during the authenticated lobby exchange. Both PCs use the map and load number, encounter, turn, action (including its effect index), source, target, damage reason, purpose and occurrence within that exact event to compute a local roll. The [generator](Bridge/rolls.lua) uses Philox2x32-10. Extra calls for another target or purpose cannot shift the next roll for this event. A repeated call with the same identity advances its own count. The game still makes its native draw. Only the pending critical comparison uses the replacement. Computing the roll requires no additional network exchange.

On the reviewed build the bridge writes the editable `CriticalRoll` property after the threshold getter returns and checks the actual critical flag when `RollCriticalHit` returns. It leaves forced endpoints, preset criticals, locked reads, unknown actors and missing turn identities to Unreal. A missing required hook, failed write, unconfirmed result or more than 4,096 replacements in one encounter suspends the relay. The system requires the same lobby build on both PCs. Singleplayer and the legacy F8 commands never receive a seed.

The [offline checks](../Formal/Tracing.md#verify-shared-critical-rolls) cover the exported script sequence and simulated callbacks. Actor resolution, event counts, critical thresholds, enemy choices, random buffs and passive actions can still diverge.

### Confirming an enemy hit

In a seeded lobby the [bridge](Bridge/battle.lua) tracks an ordinary shared critical roll from the current enemy against a party member during a confirmed single-target opening. Canceled hits, group attacks, player QTEs and forced rolls stay on their existing paths.

1. On damage notification the bridge slows that sequence to 1%. Native callbacks keep running. The bridge checks the ordered damage callbacks, waits for observed pending revivals and requires two stable roster samples. It never runs a second copy of a passive.
2. The [companion](HitReceipt.cs) compares the action and target, critical word and threshold, ordered damage and life histories, defense observations, HP, AP and shields. HP, AP and thresholds use six decimal places. For an [ordinary nonlethal hit](HostImpact.cs), the assigned controller reports contact and the host supplies the damage amount. Both must report the same living target with a positive loss and unchanged shields. Only that target's remaining positive HP can differ. Other supported contacts still require equal observations.
3. The guest echoes the proposed target, controller and host HP while holding its provisional value. The host verifies that echo and commits. On receipt the guest rechecks its local ticket, original target and unchanged snapshot before settling that one HP value. It never deals damage again. Both release markers carry both sample numbers and the same decision.
4. Remote inputs and ordinary guest corrections wait for matching releases. A mismatch, an overlapping notification, an unexpected callback order or a 1.5 second watchdog stops co-op until a shared reload. The bridge restores only a playback rate it still owns.

This check adds a network wait between supported hits. Raw damage, active modifiers, final damage and shield absorption precede the notification hold. Clamping, public damage callbacks, death checks and passive effects can still run in the same native call stack before the bridge samples the result. A numerical correction cannot undo those effects or certify unobserved state. See the [one-hit proof](../Formal/Coop/HostImpact.lean) and [engine assumptions](../Formal/Combat.md#one-hit-from-defense-to-the-next-beat).

For local diagnostics, **F6** starts and stops a [combat trace](../Formal/Tracing.md) independently of F8. Developers can also [record consecutive battles](../Formal/Tracing.md#record-a-series-of-battles) and change probes while the game stays open.

- The server accepts one peer over TCP with TLS, an invitation-pinned certificate and a random session secret. Only private IPv4 or loopback addresses are accepted. Both sides send bounded input and state frames with monotonic timestamps. There is no video stream or remote script execution.
- A local UE4SS Lua bridge samples gameplay on the game thread about every 50 ms. The companion polls XInput on an 8 ms timer and mirrors each physical controller into its own virtual slot on the other PC. A separate watchdog releases held controls on stale data. Local physical controllers also feed their own game directly.
- In exploration the guest estimates movement from two host samples using the recent low round-trip time, capped at 75 ms of lead. It skips position samples over 100 ms behind the recent fastest delivery. The bridge leaves drift up to 12 cm alone, closes a quarter of larger gaps and limits each correction to 30 cm and each rotation axis to 12 degrees. For up to 400 ms after a stop, when the guest has coasted past the leader, the companion presents at most 80 cm of reverse distance to the bridge. This targets a 20 cm correction if the pawn stays still between samples. Catch-up from behind keeps the original limits. Stalls, pauses, screens and encounter changes clear prediction. The game does not rewind or replay inputs.
- In battle the guest sends its assigned controller reports and observations. The host game resolves inputs through the original co-op mod. Only the guest accepts combat results. Both companions check the sender, encounter number, map/load, roster, turn owner, phase, skill, effect number, life state and ordered death/revival history. A game-thread revision can travel with several pad reports. A conflicting copy ends the connection. Duplicate reports cannot refresh its 250 ms deadline or apply a result twice.
- For an active attack, the host sends the stats component's targets, the actor's acquired heroes and single target as indices into the sorted roster. The guest resolves those indices locally and can redirect existing targets within a team. Target group sizes must match. Fallen characters cannot be retargeted. Remote pads stay neutral while targets disagree. The guest also follows living actors' HP, AP and initiative and the current skill's hit and parry flags. Selection cursors and guest stat values never drive writes on the host.
- The bridge observes death and resurrection notifications and tracks polled life changes. Missing hooks, queued deaths, unresolved actor identities or different event histories suspend combat updates. The history is bounded to 128 events per encounter and the complete frame must fit in 4,096 bytes. The guest never synthesizes death, resurrection or HP-change callbacks. A mismatch that survives the animation may need a checkpoint reload. See [combat recovery](START-HERE.md#combat-on-two-pcs).
- If a peer is exactly one hit ahead in the same identified skill, the receiver can retain a new face or shoulder tap for up to 120 ms. The tap plays only if the receiving game catches up. A 24 ms minimum press helps the game see a tap even if its press and release arrive together. This cannot reverse a hit already resolved.
- Both PCs still simulate enemies, skill selection, RNG, status effects and passive abilities. A target update can arrive after damage has resolved. Matching event histories cannot establish that every passive proc, HUD, reward or script also matched. The games can diverge and the companion cannot roll back an executed action. A private campaign shares checkpoints separately from combat.
- **Group Defense** uses the original v0.9.6 mod's in-memory character assignments while the enemy skill is active. It restores the previous values on exit and never calls a settings save. Menu invitations bind the layout and defender during the handshake. Only the selected virtual controller is forwarded for that attack. The observer can briefly slow the start of a running sequence before the first action effect. Its target delay is half the recent 90th-percentile RTT, capped at 120 ms. This estimate assumes roughly symmetric travel time. Polling and frame timing introduce error.
- The game-side observer compares up to 128 ordered, per-target results from standard `ReceiveDamage` calls during a group skill. It distinguishes parry, dodge, hit and other results. An observation never invokes a second damage event. A jump can bypass this damage path. Matching results do not prove identical shield, status or passive effects. True pre-hit waiting and authoritative replay of late successful defenses still require engine integration and live testing.

## Build and test from the repository root

For the [overlay packages](START-HERE.md), obtain the pinned Expedition 33 loader ZIP linked above and build into a fresh directory with `./NativeCoop/Pack-Overlay.ps1 -LoaderZip $LoaderZip -Output ./dist/overlay`. This includes the verified loader archive and its license. Use the commands below for the original manual setup.

Only the person preparing packages needs the .NET 10 SDK. From a checkout that contains `NativeCoop`, open PowerShell at the repository root. The companion builds independently of the Unreal mod project. Use fresh output folders for each build.

```powershell
dotnet run --project NativeCoop.Tests -c Release
New-Item -ItemType Directory -Path .\dist -Force | Out-Null

# Small ZIP for players with .NET Runtime 10
dotnet publish NativeCoop -c Release -r win-x64 --self-contained false -p:DebugType=None -o .local\small
Compress-Archive -Path .local\small\* -DestinationPath .\dist\NativeCoop-win-x64-small.zip

# Full ZIP with the runtime
dotnet publish NativeCoop -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -p:DebugType=None -o .local\full
Compress-Archive -Path .local\full\* -DestinationPath .\dist\NativeCoop-win-x64.zip
```

Tests use loopback TLS, simulated devices and Lua fixtures. They do not attach virtual devices or touch game saves.

On Steam build 23765773 with co-op v0.9.6, a single-PC test captured exploration coordinates, the transition into battle, multiple turn owners, HP, AP, initiative and KOs. A dummy character used slot `-1`. The bridge matches it by identity and leaves zero-HP rows untouched. Two local companion processes also compared recorded exploration and battle frames over loopback TLS.

Title-screen reflection confirmed the target arrays, death and revival functions and current-skill flags. Lua simulations and loopback tests cover the new protocol. Actual game-thread target writes, event ordering, skill timing and two-PC battles still need live validation. The game sometimes left the action selection flag on through damage events. The bridge prefers a reported skill over that flag.
