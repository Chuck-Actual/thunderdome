# Testing on your own PC

This gets the campaign running in your normal DCS game first. Once it works, the same files go to the dedicated
server (see the end of this page).

Players spawn with **dynamic slots** at blue airfields and FARPs, so there are no slotted aircraft to set up.

## Where everything lives

| Folder | What is in it |
| --- | --- |
| `C:\Thunderdome\` | Your copy of this project. Any folder works; the steps below assume this one. |
| `%USERPROFILE%\Saved Games\DCS\Missions\Thunderdome\` | `thunderdome.lua` and `Moose_.lua` (copied by the install script). Save your `.miz` here too. |
| `%USERPROFILE%\Saved Games\DCS\Scripts\Hooks\ctd_hooks.lua` | The server hook (chat commands, restart timer). Copied by the install script. |
| `%USERPROFILE%\Saved Games\DCS\thunderdome\` | Campaign saves (`campaign.lua`, `world.lua`, `ctld.csv`, `csar.csv`) and `livemap.json`. **Delete it to start a fresh war.** |
| `%USERPROFILE%\Saved Games\DCS\Missions\td_syria_a.miz` and `td_syria_b.miz` | The war written back into a mission: units, statics, and every FARP as a real pad with its warehouse. Host the newest one. Open it in the Mission Editor to change the war. |
| `%USERPROFILE%\Saved Games\DCS\Logs\dcs.log` | The log. Every campaign line starts with `[CTD]`. |
| `<DCS install>\Scripts\MissionScripting.lua` | Must be edited so the campaign can save (the install script does it). |

If your Saved Games folder is `DCS.openbeta`, the script finds that instead.

## Step 1: Get the files onto your PC

1. Create a repository for this project from the agent view, then on your PC open PowerShell and run:
   ```powershell
   git clone <your repo URL> C:\Thunderdome
   ```
   No Git? Install [Git for Windows](https://git-scm.com/download/win), or use **Code → Download ZIP** on the
   repository page and extract it so that `C:\Thunderdome\README.md` exists.

## Step 2: Run the install script

1. Start menu → type `PowerShell` → right-click **Windows PowerShell** → **Run as administrator**
   (needed to edit `MissionScripting.lua` under Program Files).
2. Run:
   ```powershell
   cd C:\Thunderdome
   powershell -ExecutionPolicy Bypass -File tools\windows\install.ps1 -Desanitize
   ```
3. It prints every file it copied. All lines should be green. Yellow lines say what to fix: usually
   "re-run as Administrator" or "pass -DcsInstallDir" if DCS is installed somewhere unusual, for example
   `-DcsInstallDir "D:\DCS World"`.

Re-run step 2 (with `-Desanitize`) after every DCS update, because updates restore `MissionScripting.lua`.

## Step 3: Build a small test mission

Start small: one airfield, one FARP zone, one red factory, one outpost, one area. Open DCS → **Mission Editor** →
**New**, pick **Syria**, and do the following. [MISSION_EDITOR.md](MISSION_EDITOR.md) has the full naming
reference for later.

### 3a. Blue airfield with dynamic spawn

1. Click **Bassel Al-Assad** airfield (on the coast near Latakia). Set its coalition to **Blue**.
2. In the airfield's panel open the **Warehouse** / dynamic spawn settings: tick **Dynamic Spawn**
   (and **Allow hot start** if you like). Tick **Unlimited aircraft**, **Unlimited munitions** and
   **Unlimited fuel** for now.
3. Place a circular **trigger zone** on the main apron named `CTD_FARP_Bassel`, radius ~250 m.
   Because it is within 1 NM of an airfield it becomes a **Logistics Center** (unlimited crates).
4. Place a second trigger zone near the apron named `MASH Bassel`, radius ~100 m. This is your starting MASH
   for CSAR tests.
5. Place a big trigger zone named `CTD_BLUEZONE_West`, radius ~15 km, centred on the airfield (MASHes may only
   be built inside a blue zone).

Do the same Dynamic Spawn ticking on any other airfield or FARP you want to spawn at. Blue airfields or FARPs
captured later keep the setting.

### 3b. A small red front about 20–30 km east

1. **Factory**: two red static buildings (Structures → e.g. *Workshop A*) next to each other, country Russia.
   Put a trigger zone `CTD_FACTORY_Test` (~300 m) over them.
2. **Outpost**: three red *Container red* statics together, ~10 km closer to the airfield than the factory.
   Trigger zone `CTD_OUTPOST_Test` (~100 m) over them.
3. **Area of operations**: trigger zone `CTD_AO_Test`, radius 3 km, near the outpost.
4. **Red FARP** (the repair Mi-26 starts here): trigger zone `CTD_REDFARP-East` behind the factory. `CTD_REDFARP_East` also works. A red airfield closer to the factory launches the Mi-26 instead.

### 3c. Template groups (all with **Late Activation** ticked)

Place these anywhere out of the way. The names must match exactly.

| Group name | Coalition / country | Contents |
| --- | --- | --- |
| `CTD_TPL_RED_ARMOR` | Red / Russia | 2× T-72B |
| `CTD_TPL_RED_INF` | Red / Russia | 6× infantry AK |
| `CTD_TPL_RED_MI28` | Red / Russia | 1× Mi-28N (helicopter group) |
| `CTD_TPL_RED_MI26` | Red / Russia | 1× Mi-26 (helicopter group) |
| `CTD_TPL_BLUE_INF_STD_6` | Blue / USA | 6× infantry M4 |
| `CTD_TPL_DOWNED_PILOT` | Blue / USA | 1× infantry M4 |
| `CTD_TPL_BLUE_HMMWV_TOW` | Blue / USA | 1× HMMWV TOW |
| `CTD_TPL_BLUE_FARP_KIT` | Blue / USA | 1× HMMWV (placeholder, replaced by the FARP) |

Anything the scripts need but you have not placed is skipped with a line in `dcs.log`, so the rest can come later.

### 3d. The two triggers that load everything

1. **Triggers** panel → **New** → type **MISSION START**, name `Load MOOSE`. Action **DO SCRIPT**, text:
   ```lua
   dofile(lfs.writedir() .. [[Missions\Thunderdome\Moose_.lua]])
   ```
2. **New** → type **ONCE**, name `Load Chuck's Thunderdome`. Condition **TIME MORE** `2`. Action **DO SCRIPT**, text:
   ```lua
   CTD_CONFIG_OVERRIDES = {
     factory = { reinforceInterval = 120, repairFlightInterval = 300 },
     redAir = { areaCooldown = 120, fighterCooldown = 120 },
     lives = { restoreAfter = 600 },
   }
   dofile(lfs.writedir() .. [[Missions\Thunderdome\thunderdome.lua]])
   ```
   The overrides shorten the factory and air timers so you can see them during a test. The outpost
   clock is `config.outpost.holdSeconds`. Delete that block later for the full campaign timings.

Loading with `dofile` means the mission always uses the latest script on disk: after an update you only
re-run the install script and restart the mission. No need to re-open the Mission Editor.

Save as `Saved Games\DCS\Missions\td_syria_start.miz`.

## Step 4: Launch it as a local multiplayer server

Host from your game rather than single player. Dynamic slots, chat commands and the restart timer behave
like the real server that way.

1. Main menu → **Multiplayer** → **New Server**.
2. Add `td_syria_start.miz`, set a password so it stays private, untick **Public**, and **Start**.
3. In the slot list pick a dynamic slot at Bassel Al-Assad, e.g. a **UH-1H**.

## Step 5: Check it works

Do these in order. Stop at the first one that fails and send me what happened (see step 6).

| # | Do this | You should see |
| --- | --- | --- |
| 1 | Wait ~5 s after the mission starts | On-screen: *"Chuck's Thunderdome is live. Type -lives…"*. If you also see a *WARNING… not desanitized* message, re-run step 2 as Administrator. |
| 2 | Look in `Saved Games\DCS\thunderdome\` | `campaign.lua`, `world.lua`, and `livemap.json` exist. `world.lua` is rewritten every 30 seconds. |
| 3 | Chat `-help`, `-time`, `-lives`, `-farps` | Replies in chat. `-farps` lists the Bassel zone marked **(LC)** with unlimited crates. |
| 4 | F10 map → Other → **CTLD** → Manage Troops | Load **Standard (6)** while on the apron, take off, land, unload. Blue infantry appears. |
| 5 | In a Chinook (6 internal crates): CTLD → Manage Crates → **Humvee TOW** → **1**. That loads four small CDS crates. Fly at least 300 m off the apron, drop them, then Manage Crates → Build while the four are within 50 m | A TOW HMMWV is built where the crates were. |
| 6 | Place an F10 map marker with the text `-smoke,green` near you (within 15 km) | Green smoke appears at the marker. |
| 7 | Drive a blue ground unit within 10 miles of the factory with line of sight | A dotted black ring, 5 miles across, appears on the blue map with `Factory Located` and the grid. |
| 8 | Destroy the road outpost (any attack helo) | A neutral circle 1.5 NM in radius appears and a Havoc launches. Red outnumbering blue turns it red, blue outnumbering red turns it blue. |
| 9 | Clear that circle and keep more blue than red inside it until the clock ends | The circle is blue and the outpost is captured. Even or red means red rebuilds it. |
| 10 | Spawn an **AH-64D** or **Ka-50**, crash or eject | `-lives` shows 2. A downed pilot appears (F10 → Other → CSAR). |
| 11 | Rescue that pilot in a UH-1H and land at the MASH / airfield | Message that the life was restored; `-lives` shows 3 again. |
| 12 | Type `-save`, end the mission, start it again | Captured outpost stays captured, built units are back where you left them, lives are kept. |

## Saves and the Mission Editor

Every 30 seconds, and again when the mission stops, the server hook writes the war into a mission file beside
the one you host: `td_syria_a.miz` or `td_syria_b.miz`. The file being hosted is locked, so it always
writes the other one. Player-built FARPs are written in as real pads with their own warehouse (dynamic spawn,
saved jet fuel, 999 of each helicopter), so DCS treats them like a pad placed in the editor.

- Host the newest campaign file. The automatic restart does this by itself. If you host the older one, the hook
  loads the newer one before the campaign starts.
- Host `td_syria_start.miz` only to start a fresh war, after deleting `Saved Games\DCS\thunderdome`.
- To change the war: stop the server, open the newest campaign file in the Mission Editor, add, move, or delete
  units, FARP pads, or warehouse settings, save it under the same name, and host it. What the file holds is what
  loads: a deleted vehicle stays deleted, and a deleted FARP pad retires that FARP and frees its name.
- A FARP marked during a flight comes up on the next restart, already in the file.
- Do not use Esc, Save Mission over the open mission. It leaves a stuck `.writing` file.

The result of the last write is `Saved Games\DCS\Missions\Thunderdome\last_export.txt`. The hook also
writes `hook_status.txt` there each time DCS loads it and each time a mission starts. If that file is older than
the last DCS start, the hook is not loaded. Re-run
`tools\windows\install.ps1` after an update so the hook and `ctd_miz.lua` are current. DCS has to be restarted
before a new hook loads.

## Step 6: When something is wrong

Send me:

- what you did and what happened (screenshot of any Lua error box is great);
- the lines from `Saved Games\DCS\Logs\dcs.log` that contain `[CTD]`, `SCRIPTING` or `error`. This PowerShell
  line collects them:
  ```powershell
  Select-String -Path "$env:USERPROFILE\Saved Games\DCS\Logs\dcs.log" -Pattern '\[CTD|SCRIPTING|ERROR' | Select-Object -Last 80
  ```

I fix it here and push. Then on your PC:

```powershell
cd C:\Thunderdome
git pull
powershell -ExecutionPolicy Bypass -File tools\windows\install.ps1
```

and restart the mission.

## Later: moving to the dedicated server

The PC where you host LAN tests is your personal computer. The live war now runs on the dedicated server in `Chucks_Win_VM`. Its profile is `C:\Users\chuck\Saved Games\DCS.dcs_serverrelease`. The hook finds every path from the Saved Games folder it runs in. The steps below are how that copy was put in place.

1. On the server PC, install the DCS dedicated server and the map, clone this project, and run the install script
   as Administrator with `-Server -Desanitize`. That targets `Saved Games\DCS.dcs_serverrelease\`. Run
   `-Desanitize` again after every DCS update.
2. Stop the mission on this PC. Copy both `td_syria_a.miz` and `td_syria_b.miz` from
   `Saved Games\DCS\Missions\` into `Saved Games\DCS.dcs_serverrelease\Missions\` on the server.
3. Copy the `Saved Games\DCS\thunderdome\` folder to `Saved Games\DCS.dcs_serverrelease\thunderdome\`. That is
   the rest of the war: FARP records, fuel and missiles, lives, and crate counts.
4. Put either campaign file in the server's mission list (web GUI or `serverSettings.lua`, see
   `server/serverSettings.example.lua`). The hook switches to the newer one on the first frame, and every
   restart after that hosts the file it just wrote.
5. To edit the war later, stop the server, copy the newest campaign file to a PC with the Mission Editor, edit
   and save it under the same name, and copy it back. The newest file is hosted.
