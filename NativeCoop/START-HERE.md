# NativeCoop for Steam

Use this guide for the **NativeCoop overlay ZIP**. Both PCs need this build. Older packages use a different bridge.

| What you want | Open |
| --- | --- |
| Farm on your usual Steam save with a backup before play | [Singleplayer.cmd](#singleplayer-with-a-backup) |
| Check one two-PC tower trial and compare results on exit | [Trial.cmd](#check-a-complete-two-pc-trial) |
| The host owns progress and the guest loads automatically | [Campaign.cmd](#host-owned-campaign) or [Campaign-NoMount.cmd](#campaign-without-a-system-mount) |
| Choose Singleplayer or Multiplayer in the game, with independent saves | [NativeCoop.exe](#in-game-menu) |

Use the same ZIP on every PC. The standard [player setup](#players-and-controls) supports two PCs and two or three controllers. The experimental [campaign room](#campaign-rooms-for-two-to-six-pcs) connects two to six PCs with a fixed roster.

## Players and controls

1. The host chooses a controller layout. The guest uses **Join → Paste Invite** and then connects the guest controllers. Finish the LB checks. On each PC open **Players** before selecting **Open Lobby** or **Connect**.
2. Press **Y** on a local pad to name it, or choose **Player Names → First Local Pad** or **Second Local Pad**. The numbers refer to pads on this PC. For example, in Host 1 Guest 2, the guest's first local pad is P2. A player who skips naming keeps the pad number.
3. Choose **Controller Keypad** and select a letter range, a group and a letter. Finish with **Edit or Done → Done → Save Name**. Alternatively, copy a name and choose **Paste Name → Save Name**. Use 1–12 ASCII letters, digits, internal spaces, hyphens or underscores. Names can be seen by the other PC. Keep invitations private.
4. The host can set **Player Names → Lobby Name** and **Players → Party Slots**. Select a row to cycle its controller. With two players the default order is P1, P2, P1. With three it is P1, P2, P3.
   - In **Players → Character Roles**, use **Next Character** and **Change Controller** to keep a character on the same pad when the party changes order. **Follow slot** uses the position above. One controller can own multiple characters. A reserve assignment starts when that hero enters the party.
   - **Character Roles → Role Options** includes **Check Pads**. Private campaign hosts can also choose **Toggle Available Only**. By default all six names can be reserved. With **Available only**, the session starts with party slots and ignores advance character assignments. After loading, use the [Team overview](#host-owned-campaign) to assign the heroes shown on both screens, including reserves. The Party setting remains available.
   - The host directs shared campaign choices. The assigned player handles the character’s reactions. Private campaigns support edits during play. With independent saves, start a new lobby to change roles.
5. Back out to **Group Defense** on the host to pick a party defender or individual defense. This setting is separate from the three party slots. Open the lobby and copy the invite. On the guest, select **Connect** once setup is complete.

Check the room name, players, party order and round-trip time on the title screen before loading. For example, **Slots 1 / 3 / 2** gives the second character to P3. During play, a compatible HUD shows latency and the active player's name and pad during supported turns, attacks and defenses. **Controller assignment unavailable** means the bridge could not match a character to the party. A name is only a label. A guest cannot claim a host pad by using the same name.

### Share reactions on two local controllers

This experimental **Campaign** option uses three physical controllers across two computers. Ordinary Host layouts stay separate. Both players on the selected PC can respond for every character assigned to **P2**, including Party when P2 is the group defender. The other assignments remain exclusive. P1 still handles choices and navigation.

1. Start with just P1 connected to the host and no controller connected to the guest. On the host select **Multiplayer → Controllers → Share Reactions**. Choose **Host P1 and P2** or **Guest P2 and P3**.
2. For host sharing, attach the second host controller when prompted. For guest sharing, wait for the guest to paste the invitation, then connect the P3 controller first and the P2 controller second. The dual PC uses its fourth Windows controller slot as physical input for a virtual P2. A third player on the other PC uses the regular setup. Keep extra controllers disconnected.
3. Confirm each physical controller with LB when prompted. Name the controllers separately. Assign characters to **P2** in the lobby or on the Team screen. Choose **Group Defense → One Defender → Player 2** to share Party.
4. Release the face buttons, bumpers and triggers between openings. A fresh reaction from either local controller reaches P2. Both players share the same timing window. The helper also keeps their own assignments. In **Individual** defense, one helper press can therefore affect both assigned heroes.

The game still sees physical inputs directly. Shared P2 forwards face buttons, bumpers and triggers only during supported reactions. It cannot navigate with the extra pad. The connection and controller routing have been tested with simulated devices. Windows slot order, Steam Input and behavior with real controllers still need a playtest.

The bridge applies the lobby order in memory during combat and restores the prior settings when combat ends. Avoid changing the original mod's assignments while connected. **Waiting for attack QTE**, **Waiting for defense** or **Waiting for matching combat controls** means remote input is paused during a disagreement. Local play can continue. If it persists, follow the checkpoint recovery steps below.

### During a private campaign battle

P1 chooses the action and target. Let the two games confirm the selection before pressing again. Only the player assigned to the attacking hero should press the timed buttons. On supported attacks, **Synchronizing attack QTE** means the game is waiting for the two copies to agree on that player's result. A short pause is expected. Repeated presses on the other computer can interrupt the test. Two games on one PC agreed on a guest-owned Perfect. A second physical PC and real controllers are still needed to verify timing. Use the same updated ZIP on both PCs and keep the test in private profiles.

## Singleplayer with a backup

1. Finish syncing in Steam, close the game and double-click **Singleplayer.cmd** in the extracted overlay package. Select the main `EXPEDITION_N.sav` you plan to play under your normal Steam profile. The launcher verifies a copy of that slot and `SavesContainer.sav` in a new dated folder under `SingleplayerBackups` beside `Play`. Keep these copies private.
2. Approve the overlay prompt if needed. The game opens its original menu without a lobby. **Load the slot you selected.** Choosing a file for backup does not change which slot Continue opens. If Steam could not report the active account, check the profile and progress carefully before playing.
3. Farm normally. The game writes autosaves directly to its usual profile, so you can continue in Steam after unmounting. The launcher never copies a campaign over your normal progress. It keeps the recording settings of the selected `Play` folder. No invite, Tailscale or virtual controller is needed.
4. Quit normally and keep the launcher open until cleanup finishes. If the overlay was already mounted before launch, it stays mounted. Run `.\Overlay.ps1 Unmount` from that folder after the game closes.

The command line is `.\NativeCoop.exe singleplayer "path\to\EXPEDITION_0.sav"` with an optional prepared `Play` folder as the last argument. To switch from a private campaign, exit the game first. Progress from the private run stays in its own folder. A fresh package needs the same Steam game and local co-op mod as the in-game menu.

## Campaign without a system mount

If your Steam installation already has the original co-op mod and no other files under `Sandfall\Content\Paks\~mods` except its optional rebind add-on, you can use **Campaign-NoMount.cmd**. It offers the same four choices as **Campaign.cmd**, including automatic guest downloads. Each PC can choose its own launcher. Use matching builds, sign in to Steam, finish updates, close the game and unmount any old overlay first.

1. Extract the trusted package to a new local NTFS folder outside Steam and cloud storage. Allow about 1 GiB extra for the private runtime, plus room for campaign saves. Double-click **Campaign-NoMount.cmd** as a normal user. The launcher verifies the installed files and starts the game. No administrator approval is needed to attach or detach this private view.
2. Follow the [host and guest steps](#host-owned-campaign) using this launcher. The command line is `NativeCoop.exe campaign-local join`, `campaign-local host [save path]` or `campaign-local solo`. The two launchers share the same private `Campaigns` history when run from the same package.
3. Quit normally. Leave the launcher open until it reports **Detached private Content junction**. Never upload `LocalPlay` or `Campaigns`. Share only the original ZIP.

The launcher copies runtime files into `LocalPlay` and links its Content folder to the installed assets for the session. **Do not edit or delete files under that link.** Changes there would affect Steam. The launcher writes saves into the private profile. It never needs to change the Steam installation view. If the launcher closes early, quit the game and run `.\Overlay.ps1 Unmount -LocalRuntime -View .\LocalPlay` from the package. The next private launch also recognizes its own leftover link. If the runtime changed after a Steam update, keep the old campaign folder, extract a fresh ZIP and use option **2** to select your previous private slot. Use the regular overlay if you have separate mod files or an incompatible layout.

## Host-owned campaign

**To continue a hosted campaign alone**, close the game and choose **4** in `Campaign.cmd` or run `.\NativeCoop.exe campaign solo`. The launcher loads a private copy of your last confirmed host slot. No guest or network is required. On the next launch, **1** hosts that progress again and **4** continues it alone. Use **Singleplayer.cmd** for normal Steam progress.

On first import and each switch between private solo and hosting, the launcher backs up the source slot and index under `Campaigns\Backups`, verifies both and starts in a fresh directory. A failed load keeps the previous continuation. Keep the package, campaign folders and backups private. No private progress is copied back to Steam.

This mode is experimental. Only play with someone you trust. Both PCs need [the prerequisites](#before-you-start). Finish Steam updates, close the game, unmount older views and extract the same build into a fresh folder outside Steam and cloud-synced folders. Keep all the files together. Start Steam and Tailscale.

The launcher waits for the game to write its input settings in exactly one Steam profile in the new private folder. The profile must match the active Steam account when known and the selected save on the host. A missing, changed or ambiguous profile blocks sharing. If you switch accounts, close the game and relaunch **Campaign.cmd**. If **Continue** cannot identify a single campaign, choose **2** and select the intended slot explicitly.

1. On each PC open **Campaign.cmd** or the [no-mount launcher](#campaign-without-a-system-mount). Choose your role before the game starts so Steam can open a private profile. The regular overlay asks for administrator approval. If Steam displays launch arguments, check that `-UserDir` points to the new folder under `Campaigns` beside the launcher. Keep the launcher running.
   - **Host, first session** — Choose **2** and select the active Steam account's main `EXPEDITION_N.sav` file. This creates a private copy of the selected slot and its `SavesContainer.sav` index. Start with a disposable checkpoint.
   - **Host, next session** — Choose **1** from the same launcher folder. This starts from the last confirmed host campaign's local progress. Choose **2** to import a different checkpoint.
   - **Guest** — Choose **3** every time. Each launch creates an empty guest folder. Leave the guest controllers disconnected until **Paste Invite** reserves the host slots.
2. At the title choose **Multiplayer**. The host selects **Host**, picks the [controller layout](#controller-layouts), confirms any LB prompts, then chooses **Open Lobby → Copy Invite**. **Anyone who joins with the invitation automatically receives the selected save and its index.** The index can contain metadata about other slots. Send the invite privately to a trusted player. The host needs TCP 3334 allowed for this copy of NativeCoop on Tailscale.
3. The guest selects **Join → Paste Invite**, connects the local controllers in order, confirms any LB prompts and selects **Connect**. A missing private profile confirmation blocks the connection. Close the game and check the Steam launch arguments before retrying.
4. Both games confirm their private profiles and the same players during connection. The guest then downloads the host's current private checkpoint and its matching save index. Both games load automatically. Wait for **Live**. Neither player needs to pick a save in the game, press F8 or choose Continue. Other save files, backups, input settings and Steam profile files stay local. Both PCs need the updated campaign build.
5. **F7** is available to the host only while both games are in synchronized exploration. It reloads the latest primary checkpoint on both PCs and discards unsaved progress. The bridge also watches the host's native load request for that primary slot. Ordinary autosaves and map travel do not trigger a transfer. Avoid switching slots, restoring backups or loading from the guest PC mid-session. To change campaigns, quit and start again.
6. Quit normally on both PCs and wait for launcher cleanup. Leave the host's `Campaigns` folder intact. Each run has a separate directory under `Campaigns\host-…` or `Campaigns\join-…`. Only the host copy is used for continuation. Guest autosaves remain in the guest run directory and never go back to the host. Keep those local folders private.

### Campaign rooms for two to six PCs

Use either private campaign launcher on every PC. Follow [step 1 above](#host-owned-campaign) to launch with private profiles. Every player needs the same room build, local game files and network access to the host. Use a disposable checkpoint. Two copies of the actual game have been tested on one machine. Larger rooms have been tested with simulated games only.

**Every admitted guest receives a copy of the selected host save and its matching index.** The index may include metadata about other slots. Share the invite privately and only with people you trust.

1. The host connects the local pads and selects **Multiplayer → Controllers and Rooms → Host Room**. Set the exact number of PCs, including the host. Choose a layout with one pad per PC, two on the host, or two on **each** guest. Choose **Next** and complete the controller checks.
2. Under **Names and Roles → Player Names**, enter the host players' names and room title. Return to **Names and Roles**. Use **Next Role** and **Change Owner** for Party and the six heroes. **PC1** is the host. **PC2** is the first admitted guest. **P1** and **P2** here mean the first and second physical controllers *on that PC*. Ask guests to connect in the intended order, waiting for the count to advance after each one.
3. Party handles group attacks by default. The host's first pad controls exploration, menus and move selection. The assigned controller times attacks and single defenses. You can reserve a hero who is outside the current party. These room assignments last until disconnect. Use the standard two-PC lobby for live Team edits, individual group defense or shared P2.
4. For an optional passphrase, copy it first and choose **Passphrase**. Selecting it again clears it. Share it separately from the invitation. Select **Open Room → Copy Invite**. Only the host needs inbound TCP 3334 on the private Tailscale connection.
5. Guests leave controllers unplugged, select **Multiplayer → Join → Paste Invite**, then connect their controllers and finish any LB checks. Select **Player Names** to name each pad. For a locked room, copy the passphrase and choose **Passphrase**. Select **Connect**. The host waits up to ten minutes for all PCs.
6. The games check the roster and private profiles. Each guest automatically downloads the same slot and index into a fresh private folder. No guest selects a save or presses F8. Wait for **Live** on every PC. The HUD shows the controller owner and each guest's round-trip time to the host. F7 on the host repeats the transfer during shared exploration.
7. A slow reply holds the affected decision. If someone disconnects or the games disagree, exit normally on every PC. Choose **1** on the host to continue the private campaign and **3** on each guest. Create a new room with the intended members and share a fresh invite.

### Check a campaign download

On normal disconnect each companion writes `trial.txt` in its private run folder and prints the path. A line starting with **LOAD 1** confirms startup. The long value identifies the exact slot, save and index bytes. Compare it with your partner’s value. Later **LOAD** lines correspond to confirmed reloads. A failed download cannot create a confirmation.

For an offline check, copy only the two reports beside NativeCoop.exe as `host-trial.txt` and `guest-trial.txt`. In PowerShell run

```powershell
.\NativeCoop.exe check-loads .\host-trial.txt .\guest-trial.txt
```

The command compares the build, controller layout and ordered load checksums. It cannot authenticate reports or verify a whole fight. Keep the reports private. They include latency, gameplay milestones, observed conflicts and checkpoint fingerprints. They omit the save contents, player names, IP addresses and invite. Nothing uploads automatically. Send only the distribution ZIP.

If **Check private profiles, players and campaign builds** appears, verify you extracted the same build and Steam is signed into the expected account on each PC. If you switched accounts, quit and start again. If the connection drops after loading, restart both launchers and use **1** on the host and **3** on the guest. If the game cannot confirm a load, the relay stays paused. A campaign load can take up to two minutes before the companion disconnects.

### Check a complete two-PC trial

**For a guided run**, use **Trial.cmd** on both PCs. It uses the [no-mount launcher](#campaign-without-a-system-mount), a private two-PC campaign room and a local check after exit. It compares the installed files and the normal SaveGames tree by name, size and modification time. This check never reads normal save contents. Importing a host slot separately copies that save and its index as usual. No reports or metadata are uploaded.

1. Use a disposable Clea’s Tower checkpoint. The host chooses **2** to import or **1** to continue. Guests choose **3** and leave the controller unplugged until pasting the invitation. Sign in to Steam and Tailscale first.
2. Under **Multiplayer**, the host chooses **Host**. In this mode it opens a two-PC room. The host controls Party and the guest controls Verso by default. Verify names and roles and follow the [room steps](#campaign-rooms-for-two-to-six-pcs) to invite and join. An ordinary pair invitation is refused. Wait for **Live**. The guest downloads the host checkpoint automatically.
3. The host enters one tower trial. Both players should release their buttons before the fight. Make a normal attack choice, land a timed attack for the guest's hero, and let the enemy reach at least one defense. Each PC must see fresh local controller input during combat. Finish with a victory and return to exploration.
4. Once both screens are **Live**, the host presses **F7** once. Wait for shared control after the reload. Quit normally on both PCs and leave the launchers open for cleanup.
5. Check that the consoles show opposite roles and the **same comparison code**. The code covers the session, room assignments, build, controller layout, downloads and ordered gameplay records. RTTs are checked locally and can differ. A missing or different code means the trial is unconfirmed. The consoles stay open so you can compare them without exchanging files.

The code cannot prove that hardware is physical, authenticate another player's claim, detect file changes that preserve metadata or compare unobserved game state. Confirm that each player used a separate PC and controller. The standard overlay can also record the gameplay steps above. Use the offline check below for those reports.

For an offline comparison, copy the reports as described [above](#check-a-campaign-download) and run

```powershell
.\NativeCoop.exe check-trial .\host-trial.txt .\guest-trial.txt
```

A **DEFENSE** line records a reaction both games saw, even during a pause for damage agreement. It does not by itself confirm the resulting HP. A reload can include **EVENT travel** from the previous world. Wait for **EVENT map** and **CONTROL 2** before quitting.

The check compares lobby tags, controller layout, both transfers, ordered decisions, guest QTE and defense evidence, observed life history, damage, HP and AP at choices, victory, exit and fresh control. It prints both latency summaries. Missing observations leave the trial unconfirmed. Older reports still work with `check-loads`. Neither check authenticates the files, identifies physical PCs, compares the contents of loot, or verifies restoration of the normal installation. Confirm the physical controllers, normal saves and overlay cleanup on both machines separately.

### Who controls a private campaign

**P1 on the host** leads exploration, opens the game menu, picks encounters and selects actions and targets for the party. Use a controller. Wait for **Live** or **Host navigating shared screen** before making the next selection. Avoid START handoffs, independent keyboard input and mouse clicks on the guest.

**Other players** handle the attack timing prompts and defenses for their assigned characters. The group defense setting still applies. When a guest character acts, P1 selects the skill and the named guest performs its timing prompts.

- **Change roles during a campaign** — P1 opens the game menu and stays on the Team overview. Press the left stick (L3) or `[` to select the next character or Party. Press the right stick (R3) or `]` to cycle controllers. Release the button between presses. Wait for the new **Roles** number and pad label before leaving the overview. The guest sees the last confirmed change. **Follow slot** clears a character override. **Individual** clears the Party override. Assignments last for this connection, including checkpoint reloads. If a pad drops, reconnect it in the same position and wait for both games to resume.
- **Game menu** — Open it on the host. The guest follows. In **Items**, the initial list sorts by game identifier so the two copies show the same order. Wait for the shared highlight before pressing A or Enter to edit, or B or Escape to go back. Avoid sorting, filtering and shortcut keys during a shared choice. Check both highlights manually in other submenus, including equipment screens. Pause and system settings stay local.
- **Clea's Tower** — Approach the same painting and pick a trial on the host only. Leave the guest untouched. It waits for the host to enter combat, checks the number of unlocked trials and selects the matching row. For ordinary enemies the guest needs the same nearby enemy and encounter data.
- **Waiting for host transition** — Stop pressing buttons. Check the map, dialogue, cutscene, menu page or battle result on both screens. The mod cannot force a missing map load, scripted encounter or cutscene. Some scenes can start locally before the bridge sees them.
- **Synchronizing scripted transition** — Leave both controls alone while the two copies confirm a step. The host goes first. If **Scripted transitions differ** appears, quit normally and restart from a known matching host checkpoint. A restart cannot reverse an autosave. Keep a separate backup.
- **Waiting for host turn agreement** — Wait for the same turn and actor on both PCs. If progress stops or combat results differ, quit both games normally. Restart the host with **1** and the guest with **3**. Avoid a mid-battle reload. A previous reload during a mismatched encounter crashed both test games.

These controls are experimental. Use the same new build on both PCs. The earlier private campaign protocol is incompatible. The independent-save and manual F8 modes retain their existing controller rules.

## Combat on two PCs

Both players should extract the same new ZIP into separate fresh folders. Keep the previous host folder for its private campaign. The combat update activates automatically. The host game supplies attack targets, living characters' HP, AP, initiative and hit and parry flags. The guest still runs its own animations and ability logic. This is an experimental build. Start with a disposable checkpoint.

**Shared critical rolls are experimental.** Use the same new build on both PCs. An in-game lobby shares one seed automatically. No extra button or code is needed. Supported critical hits use matching rolls when both games identify the same attack and target. Different stats, passive effects and other random decisions can still change the outcome. Singleplayer and the manual F8 connection keep the game's original rolls.

### Attack synchronization

In a menu lobby or private campaign, a supported attack can briefly slow on both PCs while **Synchronizing attack** appears. Wait for the normal cue. For a player attack, the selected player handles the quick-time events. For a defense, follow the player name on the HUD. When the two games confirm the opening, the controller owner can get a short head start.

**Syncing hit** means both games are checking a single-target enemy hit. Wait for the attack to resume before timing the next defense. This can change the rhythm of a combo. The game still processes local damage, deaths and revivals. If the check takes longer than 1.5 seconds, playback resumes and co-op stops. Follow the **Different combat results** instructions below.

In a private campaign, Luster's melee attacks and three-camera Unleash Fury use the assigned player's native parry or dodge result. When you see **Waiting for … to defend**, leave your controls alone. Your game can pause before contact, then play the other player's reaction. **Confirming defense with peer** means both copies must see that reaction before continuing. One Defender assigns all three Fury windows to the Party controller. Individual uses the current target's controller. In **One Defender**, Cruler’s group jump also uses the Party controller. The other game waits for the complete jump results before replaying the jump. Both games must confirm each hero’s window before the counter. Mixed outcomes can stop the session. Other enemy moves and individual group jumps can still use mirrored controller input. Tests used two game instances on one PC. Timing on separate PCs is still experimental.

- **Missed attack sync** means the opening could not be confirmed in time or an effect already started. The animation resumes locally. Remote controls and stat corrections stay suspended for that opening. Compare the outcome before continuing.
- **Waiting for damage results** means one game has seen more hits than the other. Give the other game time to catch up.
- **Different combat results** means the games disagreed on the encounter, an attack, damage history or outcome, or the bridge could not confirm a roll or damage observation. Stop entering commands. Record the first conflict shown on each screen, such as **Critical hit 1**. A peer may see only **Peer stopped**. A new turn or a return to exploration cannot clear this warning. In a private campaign, quit normally and restart both games from the last good host checkpoint. F7 is unavailable during a conflict. With independent saves, reload matching checkpoints on both PCs.

This is an experimental timing aid. Some skills have no controllable sequence at the first observation. Physical controllers and native effects can still run locally. Check both screens when testing parries, counters, knockouts and revivals.

### Group Defense

**P1 defends the party by default in new menu lobbies.** In **Multiplayer → Host**, pick the controller layout. Before **Open Lobby**, select **Group Defense → One Defender** and choose P1, P2 or P3 from the available controllers. Choose **Group Defense → Individual** to keep normal character assignments for all attacks. The new selection appears in the lobby text and travels in the private invitation. The guest uses **Multiplayer → Join → Paste Invite**. In a private campaign the host can change Party from the Team overview. With independent saves, start a new lobby to change the setting.

When **GROUP ATTACK / P2 defends all** appears, only P2 should dodge, parry, jump or trigger a jump counter. Wait for your normal cue to counter. After opening synchronization, the other PC can briefly slow the enemy sequence to allow P2's controller report to arrive. Controllers on the same PC share one animation clock. Single-target attacks still use your regular assignments.

**Confirming Party jump counter** applies to private campaigns with One Defender. When both games identify the same two or three targets, the counter waits for a hit or evade from each and for the host to confirm which heroes can counter. Press jump and counter normally. A missing result or an expired window cannot earn a counter. This path is experimental. Individual defense and attacks with changing target lists can still have the original timing issue.

The warning uses the in-game latency display and needs a compatible HUD. It appears when the game declares an area counter or identifies multiple living hero targets. Attacks that reveal targets one at a time can be missed. If the display reports individual defense, follow the normal assignments. Avoid opening the original mod's assignment settings during a group attack.

- **Syncing host combat** means the guest has a different target. Wait for the two screens to agree before pressing another button.
- **Waiting for group defense** means the two games have different observations. Remote input and corrections wait for agreement. The animations can continue locally. If you see different outcomes, follow the recovery steps below.
- **Paused / KO or revival effects** means the games have different life states or event histories, or a death is pending. Wait for both games to finish the animation and any triggered abilities. The mod leaves those events to the game. Physical controllers can still affect each local game while remote input is paused.
- If the mismatch persists, stop entering commands. In a private campaign, quit normally and restart both games. In independent-save mode both players need to reload matching disposable checkpoints. Avoid forcing a revive to clear the message.

The equivalent command lines are `.\NativeCoop.exe campaign host "path\to\EXPEDITION_0.sav"` for an import, `.\NativeCoop.exe campaign host` to continue and `.\NativeCoop.exe campaign join` for a fresh guest.

## In-game menu

These steps use separate saves. For automatic loading, follow [Host-owned campaign](#host-owned-campaign) instead.

1. Check [the prerequisites](#before-you-start). Finish any Steam updates, close the game and unmount any previous view. Extract the trusted ZIP into a new private folder outside Steam. Keep the files together.
2. With Steam running, double-click **NativeCoop.exe** as an ordinary user. It looks for Expedition 33 in your Steam libraries, prepares a private `Play` folder on first use, mounts it and launches through Steam. Approve the Windows prompt for the mount. Keep the launcher open. If the original co-op files are stored separately, run the [Prepare step](#host-a-game) with `-ModSource` before launching. One prepared folder works for either menu role.
3. After **Press Any Button**, choose **Singleplayer** for the original Continue and New Game options or **Multiplayer** for Host, Join and Controllers. Settings and Quit remain on the first screen. Singleplayer leaves the local mods loaded and opens no co-op connection.
4. Connect both PCs to Tailscale. Choose **Multiplayer**. Use the mouse for setup if needed. **Controllers** shows occupied slots and opens either setup flow.
   - **Host** connects only the local pads, selects **Host** and chooses the [controller layout](#controller-layouts). For three players, each local player presses and releases **LB** when prompted. Choose **Open Lobby → Copy Invite**. Send the clipboard contents privately to your guest. Allow inbound TCP 3334 for this executable on Tailscale. A firewall rule tied to an older install path will not follow the new copy.
   - **Guest** unplugs their pads, copies the entire private invite and selects **Join → Paste Invite**. Wait for the virtual host slots, then plug in the guest pads one at a time. For three players, press and release **LB** on each local pad. Choose **Players** to set names, then **Connect**. Only explicit paste actions read the clipboard. On a retry with the same layout, keep the guest controllers in their original slots.
5. Once paired, the menu shows round-trip latency in milliseconds. Choose **Continue** on each PC and manually select matching **disposable** checkpoints. Both games can autosave. This mode uses your usual Steam saves and keeps menus local. Leave normal slots alone. Input and corrections start automatically when both games are focused and the contexts match. No F8 is required in menu mode.
6. Pausing or reloading suspends input. If the host reloads, load the same checkpoint on the guest too. A differing load count, party, combat phase or large position gap keeps the link paused. If the counts stay different, return to the title and start a fresh lobby. The in-game latency label needs a compatible HUD and may be absent.
7. Quit the game normally. Allow the launcher to unmount a view it mounted. If the view was already mounted or the launcher was closed early, follow [Finish every session](#finish-every-session). Keep Steam updates and verification off while mounted.

## Controller layouts

The [original co-op mod](https://www.nexusmods.com/clairobscurexpedition33/mods/318) supports three players in total. The host chooses one of these layouts. Both PCs use the same player numbers.

| Host menu choice | Host plugs in | Guest plugs in after Paste Invite | Invite starts with |
| --- | --- | --- | --- |
| Host 1 Guest 1 | P1 | P2 | `e33-v4/1+1/` |
| Host 2 Guest 1 | P1 and P2 | P3 | `e33-v4/2+1/` |
| Host 1 Guest 2 | P1 | P2 and P3 | `e33-v4/1+2/` |

Use the in-game menu for v4 invitations. Manual CLI hosting still uses v2 or v3 and individual defense. Both PCs need matching builds.

**Players → Check Pads** shows active player numbers for six seconds. Move one stick at a time. If the order is wrong, go back and reconnect in the intended order. Leave unused controllers and extra virtual devices disconnected. In independent-save mode, press **START** one player at a time to pass exploration control. In a private campaign keep P1 in charge.

**If a controller drops**, pause both games. The companion releases remote inputs and keeps the slot assignments. Reconnect the missing controller. In a three-player session everyone on both PCs must press and release **LB** again before the relay resumes. A missing virtual device requires restarting setup. The game still receives local physical input directly.

**Manual three-player sessions** use the same layout flag at the end of both live commands. For two people at the host and one at the guest, the host runs `.\NativeCoop.exe host .\Play $HostIP --pads 2+1` and the guest runs `.\NativeCoop.exe join .\Play --pads 2+1`. Use `1+2` instead for two guest pads. Follow the console prompts for pad order and LB before copying or pasting the invitation. Compare mode and live sessions without a flag use the two-player format.

The remaining host and guest commands describe the **manual CLI** path. It has fixed roles and uses F8. Use one launch method per session.

## Before you start

- Both PCs need Windows 11, Steam, matching copies of Expedition 33 and the [original co-op mod](https://www.nexusmods.com/clairobscurexpedition33/mods/318?tab=files). Match the optional rebind add-on too.
- Each player needs one controller, the [ViGEmBus driver](https://github.com/nefarius/ViGEmBus/releases) and a private connection such as Tailscale. The driver project is retired. The ZIP does not install it.
- Get the same prebuilt `NativeCoop-overlay-win-x64-*.zip` from a trusted source. **Small** needs the [.NET 10 Runtime for Windows x64](https://dotnet.microsoft.com/en-us/download/dotnet/10.0). **Full** includes it. Both bundle [UE4SS](https://github.com/KintaroModding/ue4ss/releases/tag/v4.0.0) and its MIT license. Leave `ue.zip` zipped and skip `Setup.ps1`. GitHub's source ZIP lacks the compiled companion.
- Close the game. Extract into a **new folder outside Steam** that only you can edit. Open the folder containing `NativeCoop.exe` and `Overlay.ps1`, then right-click and choose **Open in Terminal**. Use normal PowerShell. The regular overlay uses Windows [Bind Links](https://learn.microsoft.com/en-us/windows/win32/bindlink/bindlink-overview) and asks for administrator approval when mounting and unmounting. The [no-mount campaign](#campaign-without-a-system-mount) skips these steps.
- In Steam, use **Manage → Browse local files**. Copy the path containing `Expedition33_Steam.exe` and use it for `$Game` below. You can keep your existing loader. If the co-op mod is separate, append `-ModSource 'D:\Games\CoopFiles'` to your Prepare line, using the folder where you extracted the mod.

## Host a game

**Once per host folder** — Complete [the setup above](#before-you-start). If you used to join, unmount the guest overlay first and extract the ZIP into a separate folder such as `D:\Games\NativeCoop-Host`. Run these commands there with your own Steam path.

```powershell
$Game = 'D:\SteamLibrary\steamapps\common\Expedition 33'
.\Overlay.ps1 Prepare -Game $Game -Role host
```

**Every session**

1. Start Steam and Tailscale. Finish Steam updates, leave the game closed and connect P1 only for the default layout. For three players see [controller layouts](#controller-layouts).
2. Open PowerShell in the host folder. Run each line separately. Approve the Windows prompt. **Stop if any step fails.**

```powershell
.\Overlay.ps1 Mount
.\NativeCoop.exe check .\Play host
```

3. Get your Tailscale address and start the server. For a private LAN, set `$HostIP` to your LAN IPv4 address instead. Omitting the address limits the server to this PC.

```powershell
$HostIP = tailscale ip -4
if ($HostIP) { .\NativeCoop.exe host .\Play $HostIP } else { Write-Warning 'Check that Tailscale is connected.' }
```

4. Wait for the virtual pad confirmation. Send the entire new invitation **privately** to your guest. Leave PowerShell open. Each restart invalidates old invitations.
5. Once the guest connects, [play together](#play-together). If the connection times out, confirm both PCs can reach each other over Tailscale and that the host allows inbound TCP **3334** for this copy of `NativeCoop.exe` on the private interface.

## Join a game

**Once per guest folder** — Complete [the setup above](#before-you-start). Use a separate folder such as `D:\Games\NativeCoop-Guest` and substitute your own Steam path.

```powershell
$Game = 'D:\SteamLibrary\steamapps\common\Expedition 33'
.\Overlay.ps1 Prepare -Game $Game -Role join
```

**Every session**

1. Start Steam and Tailscale. Finish Steam updates, leave the game closed and unplug all controllers.
2. Open PowerShell in the guest folder. Run each line separately. Approve the Windows prompt. **Stop if any step fails.**

```powershell
.\Overlay.ps1 Mount
.\NativeCoop.exe check .\Play join
.\NativeCoop.exe join .\Play
```

3. For the default layout, wait for **P1 virtual pad ready**, then connect your physical controller as P2. For three players, follow [controller layouts](#controller-layouts) and confirm each local controller with **LB**. Paste the host's invitation at the prompt and press Enter. Keep PowerShell open. If the build IDs differ, compare the game, overlay and mod versions.

**If the guest offers a retry**, leave your controller connected. Press Enter for the same host session, paste a fresh invitation after a host restart, or enter `Q` to quit. Wait for `Joined` before you launch the game. Earlier builds may exit on failure.

| Where the connection stopped | What to check |
| --- | --- |
| Connecting over TCP | Check the host's Tailscale IP, TCP port and firewall rule. If you switched hosts on separate tailnets, the [new host must share their PC](https://tailscale.com/docs/features/sharing) with the guest. |
| Waiting for TLS setup | Have the host press Esc to clear any text selection in the server window and check whether it responds. If needed, restart just the host companion and send a new invitation. |
| Checking the invitation and build | Confirm you're using the latest private invitation, the same mode and matching build IDs. |

## Play together

1. Launch on both PCs with **Steam → Play**. To check the private bridge during launch, you can instead run `.\Overlay.ps1 Launch` in another PowerShell in the same folder.
2. Load matching **disposable checkpoints** with the same party order, gear and controller assignments. Both games can autosave to your normal profiles. Combat and progress can diverge.
3. Press **F8 once** in each focused game. Check for `Live`. Press **START** to hand off exploration. See [pause diagnostics](README.md#diagnosing-a-pause) if needed.

## Optional latency test

For a two-PC playtest, the host starts normally. On the guest PC, open PowerShell in the extracted folder and run **one** of these commands. Use a disposable checkpoint.

```powershell
# Private guest campaign
.\NativeCoop.exe campaign join --latency 120 --jitter 15 --seed 42

# In-game menu with independent saves
.\NativeCoop.exe play --latency 40/80 --jitter 15 --seed 42
```

Choose **Multiplayer → Join** as usual. The first command adds 60 ms each way. The second adds 40 ms from host to guest and 80 ms back. Both vary the delays by up to 15 ms each way. The displayed RTT includes your existing connection and game polling. Only this guest connection is affected. Close the session and start normally to restore the direct connection.

High latency can suspend input or time out a transfer. For ordinary play, leave these options off.

## Finish every session

For menu sessions, quit normally and wait for the launcher to finish. For manual CLI sessions, both players press **F8** again, quit normally, then press **Ctrl+C** in the companion. If the view is still mounted, run the following in your package folder and approve the Windows prompt.

```powershell
.\Overlay.ps1 Unmount
```

Windows redirects three paths system-wide while mounted. The private `ue4ss` folder receives logs and bridge files. The private `dwmapi.dll` and `Sandfall\Content\Paks\~mods` are read-only through Steam. The original loader and other mods in `~mods` are temporarily hidden. Saves, settings and Steam Cloud remain shared.

**Unmount before updating or verifying Steam files, changing mods, switching manual CLI folders, moving the folder or returning to normal play.** Closing the console alone leaves the links active. If unmount fails, close the game and retry. Restart Windows to clear any remaining links.

## If Mount fails

To check the helper without starting it, run `.\Overlay.ps1 Mount -CheckOnly` in a prepared folder. Earlier ZIPs lack this option. The launcher checks the helper's SHA-256 before elevation. On a PC with only a temporary permissive PowerShell setting, the helper uses `RemoteSigned` for its own process. Configured user, machine and Group Policy settings take precedence.

The messages about an existing loader and private mods are normal. Wait for `Mount succeeded` or `No change needed for Mount` before continuing. If you see `Mount failed (exit 1)`, the helper exited without reporting a specific cause. Leave the game closed. Run these checks in the extracted folder.

```powershell
$PSVersionTable.PSVersion.ToString()
Get-ExecutionPolicy -List | Format-Table -AutoSize
Test-Path "$env:WINDIR\System32\bindfltapi.dll"
Get-Content .\BindAssets.ps1 -Stream Zone.Identifier -ErrorAction SilentlyContinue | Select-String '^ZoneId='
```

The DLL check only confirms the file exists. The administrator prompt starts a separate PowerShell process. Its [execution policy](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.core/about/about_execution_policies) can differ from the one shown for your current session.

If you see `ZoneId=3`, Windows marked the helper as downloaded. Review the source and compare `(Get-FileHash .\BindAssets.ps1).Hash` with a trusted checksum for your exact build. **Only after verifying and trusting that file**, you can [unblock that one script](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.utility/unblock-file) with `Unblock-File -LiteralPath .\BindAssets.ps1` and retry Mount. Leave system policy unchanged. If it still fails, share the diagnostic output and error privately, removing invitations and personal paths.

### If the original overlay ZIP still reports exit 1

If the helper already printed **Helper exit 0** for Mount, it reported success. In **normal PowerShell** run `.\Overlay.ps1 Mount` once to verify. Expect `No change needed for Mount`. Continue with the `check` command for your role.

For an older ZIP that still fails to mount or unmount, this fallback runs only the verified helper. Close the game and companion. Open **Windows PowerShell as administrator** in the extracted folder. Confirm that `Get-Location` shows the folder containing `BindAssets.ps1` and `Play`. Only use these steps for the trusted original build with the exact hash below.

Choose **one** action. Set `$Action` to `'Mount'` before playing or `'Unmount'` after playing. The command uses [RemoteSigned for this process only](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.core/about/about_execution_policies). Respect any organizational policy on this PC.

```powershell
$Action = 'Mount'
$expected = '358E1C3FD1CDE3EDF55AACFDCF403653BBC7EF8F0F60B4754579F17CD000B287'
if ((Get-FileHash -LiteralPath .\BindAssets.ps1 -Algorithm SHA256).Hash -eq $expected) {
    powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File .\BindAssets.ps1 $Action "$PWD\Play"
    "Helper exit $LASTEXITCODE"
} else {
    throw 'Helper mismatch. Stop and check your package.'
}
```

Close the administrator window. For exit 0, repeat `.\Overlay.ps1 Mount` or `.\Overlay.ps1 Unmount` in **normal PowerShell** to verify the same action. Expect `No change needed`. For any other exit code, stop and save the first error. If links remain after a failed unmount, restart Windows before updating or playing.
