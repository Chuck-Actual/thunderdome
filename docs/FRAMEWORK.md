# Rotorheads framework

Agents read this before editing. When you change a mechanic, update that mechanic's section in this file before you finish. The next agent learns from this file, not from your chat.

## How an agent works here

- Open new agents on this same project. `.cursor/rules/dcs-host.mdc` is always applied and points here.
- Stay inside the mechanic you were asked about. FARP warehouse and pad stock are not part of a CTLD task.
- Edit `mission/src/rh/*.lua`. From `mission/`, run `lua5.1 tests/run.lua` and then `lua5.1 tools/build.lua`. Commit `mission/dist/rotorheads.lua` with the source change.
- The owner replaces `C:\Users\Hill\Saved Games\DCS\Missions\Rotorheads\rotorheads.lua`, quits the mission to the main menu, and hosts the newest `RH Campaign A.miz` or `RH Campaign B.miz` (see Campaign files). Replacing the script does not reload a mission that is already running.
- Editor changes go into the newest campaign file, saved under the same name with the server stopped. `RH Manual.miz` is only the start of a fresh war.

## What runs

`rh_loader.lua` loads MOOSE, then `rotorheads.lua`. `tools/build.lua` concatenates the modules in this order, each inside its own `pcall`:

`util`, `config`, `core`, `dcs`, `world`, `logistics`, `outposts`, `factories`, `redair`, `lives`, `markers`, `convoy`, `livemap`, `ctld`, `csar`, `main`

`RH.start` in `main.lua` loads the save, restores the world, then starts logistics, outposts, factories, red air, paratroopers, lives, markers, convoy, CTLD, CSAR, and the live map. `RH.persistence.save` writes `Saved Games\DCS\rotorheads\campaign.lua`. Everything under `RH.state` is that file.

`server/Hooks/rh_hooks.lua` is the server hook. It cannot see mission globals through `net.dostring_in`. Mission calls go through `a_do_script`.

`mission/src/rh/dcs.lua` is the only module that calls the DCS API and MOOSE. Tests replace `RH.dcs` with `mission/tests/fake_dcs.lua`.

## Mission files

| File | Role |
| --- | --- |
| `Missions\Rotorheads\rotorheads.lua` | The campaign script the mission loads. |
| `Missions\Rotorheads\Moose_.lua` | MOOSE. Load it before the campaign script. |
| `Missions\RH Manual.miz` | The start of a fresh war. FARP warehouse flags live in its `warehouses` file. |
| `Missions\RH Campaign A.miz`, `RH Campaign B.miz` | The war written back into a mission by the hook. The newest one is hosted and is the one to open in the editor. |
| `Saved Games\DCS\rotorheads\campaign.lua` | The war: FARPs, lives, factories, pad stock. |
| `Saved Games\DCS\rotorheads\world.lua` | Ground units and statics captured from the running mission. |

`static1-4` and `static1-5` are the editor FARP pads (unit ids 1000011 and 1000023). The mission editor names statics that way. They are heliports, not a script group. Their warehouse entries must keep `dynamicSpawn = true` and `unlimitedFuel`, `unlimitedMunitions`, and `unlimitedAircrafts` false. `mission/tools/patch_farp_warehouses.py` rewrites those two entries. Writing `0` with `setLiquidAmount` or `setItem` does not turn an unlimited warehouse into an empty one.

## Campaign files

`server/Hooks/rh_hooks.lua` writes the war into a mission about every 30 seconds and when the mission stops. It uses `mission/src/rh/miz.lua`, installed beside the hook as `rh_miz.lua`. The hosted file is locked, so it writes the other one of `RH Campaign A.miz` and `RH Campaign B.miz` (from `RH Manual.miz` it writes the older slot). The scheduled restart hosts the file it just wrote. On the first frame, before the campaign script loads, a hosted slot that is older than the other slot is swapped for the newer one. Paths come from `lfs.writedir()`, so the same hook works in `Saved Games\DCS` and in `Saved Games\DCS.dcs_serverrelease` on another PC.

`miz.patch` works from `world.lua`. A group already in the file is moved in place and keeps its ids and warehouse. A name in `baseline` or `seen` that is no longer alive leaves the file, with its warehouse entry. A FARP in `world.farps` with no pad yet, including one marked this session, is written as a `Heliports` static (`FARP`, `FARPS`, dynamic spawn, hot start allowed) plus its `config.farp.services` pieces. Each new pad gets a `warehouses` entry: limited fuel, munitions, and aircraft, 999 of each helicopter, no planes, and `jet_fuel.InitFuel` set from the saved kilograms in tons. A logistics center pad gets the unlimited entry. Pads already in the file only have `InitFuel` updated. `persistence/` is dropped from the copy. The trigger zone `RH_SAVE_COPY` marks the file as a save, with property `savedAt` set to the world save time.

When `RH_SAVE_COPY` is present, `world.restore` keeps the units as they are in the file: nothing is respawned, moved back, or removed, and new editor units are adopted. `logistics.dropDeletedFarps` retires a built FARP whose pad is gone (deleted in the editor), and moves the record of a pad that was moved. A marked FARP with no pad still spawns from script. When `savedAt` is more than 5 minutes older than the world save, the file is treated as stale: the old restore runs and the host is told to use the newer file.

A FARP built during a session is spawned at once only on the next restart, when it is already in the mission file. DCS does not finish setting up a heliport created by a script after mission start.

## Mechanics

### CTLD

`ctld.lua` builds the MOOSE CTLD menu from `config.lua` `troops`, `vehicles`, and `kits`. Every buildable group is a late-activated mission group named `RH_TPL_BLUE_*`. If a kit template is missing, `ctld.ensureKitTemplate` copies `RH_TPL_BLUE_HMMWV_TOW` so the crate still appears. Built vehicles are moved behind the helicopter by `ctld.placeBehind`.

`config.testVehicleCrates` is `1` while ground units are being tested. The real count stays on each vehicle. Set the override to `nil` to use those counts again. Logistics Centers and ships have unlimited crates. General supply is loaded only there. Its template is `RH_TPL_BLUE_SUPPLY`, separate from the FARP kit. Build does not accept general supply, and it does not mark a FARP. Only the FARP Crate kit marks a FARP. After general supply is dropped at a FARP, park within 150 m of that FARP tent and use F10 > CTLD > **Return crates to tent** (also under Manage Crates). The check uses the tent, not the pad. Each general-supply crate adds 5 to that FARP. Those crates can then be drawn back out at the tent as ground-unit crates.

Not in this build, and not to be assumed: an "all crates or one crate" menu, a flattened troop menu, or joining NASAMS and Roland pieces into one group.

### FARPs and logistics

Player FARPs are marked in the mission and written into the next campaign file as real pads (see Campaign files). `logistics.spawnBuilt` only fills the warehouse of a pad that is already there. When the hosted file has no pad for it, it falls back to `SPAWNSTATIC:InitFARP` (dynamic spawn on, and hot start left as a player choice). A pad with hot start locked off forces every spawn cold and hides that switch. The dynamic spawn screen is where the player picks the helicopter, the pylon loadout, and hot or cold. Air-to-ground missiles are not on that shelf until a delivery is in the warehouse. `RH_FARP_Bassel` in the current save is the logistics center at the tent, and it is not built.

The editor pads and player-built pads share one warehouse rule. `warehouseReset` is a one-time clear: the first launch after that flag is missing writes 0 kg of jet fuel and 0 of the saved air-to-ground missiles, including the old Hellfire and Vikhr grant, then sets the flag. A later delivery is saved and comes back on the next launch. A new pad starts with 0 kg of jet fuel and no air-to-ground missiles. Guns, rockets, pods, air-to-air missiles, and helicopter dynamic-spawn slots are written back to the high shelf counts on each launch. Fuel and air-to-ground missiles are not. `logistics.capturePads` reads the live warehouse about every 30 seconds, after a 25 second hold so the startup write cannot be saved as an empty tank. The numbers land on `RH.state.padStock` and on that FARP's `liquids` and `ammoItems`. The next launch writes those numbers back. A count at or above one million is treated as unlimited and is not saved. A logistics center pad is not written, so the airfield warehouse stays unlimited.

Names come from `config.farp.names` (COPPERHEAD, RATTLESNAKE, MUSTANG, LONGBOW, DAGGER, OUTLAW, WARHORSE, SWITCHBLADE, IRONCLAD, GHOST). A name is taken until that FARP record is gone. The map label sits just east of the tent, white on a dark box, for blue: the name, then `Crates: N`. The mark is created once and its text is updated in place. It stays up. The blue load circle is separate and lasts 60 seconds. CTLD > Show logistics zones draws those circles again and registers the same circle as the CTLD load zone. A logistics center uses a 500 m circle. A FARP tent uses 150 m. A saved `loadZoneReady` flag does not skip that zone on the next launch. `RH_FARP_Bassel` stays the logistics center and reads `Crates: unlimited`.

The Chinook and the C-130 move fuel and air-to-ground missiles with the DCS rearm/refuel window while the aircraft is being serviced by that FARP pad. This script does not define a drop radius for that warehouse, does not spawn that cargo, and does not add a count when the aircraft unloads. It only records whatever the FARP warehouse already holds. The 150 m tent circle, and the 500 m logistics-center circle, are the CTLD crate zones. Cargo left on the ground in those circles does not enter the warehouse. Crate stock is a different number, owned by the CTLD menu.

A script-built FARP that lands within 400 m of an editor pad or tent is a duplicate. `logistics.dropStackedFarps` deletes that copy, including `FARP 01` and its tent, depots, and Humvee, and the editor pad keeps the crate count. A marked FARP in an empty field is still spawned.

The editor tent is a CTLD load zone. Troops can always be picked up there. Ground-unit crates can be picked up only while the FARP stock covers them. Hovering into the zone does not load crates. `logistics.oneHumvee` keeps a single M1025 (DCS type Hummer) 25 m east of the tent and deletes any other service Hummer within 120 m of that spot. A crate-built vehicle whose name contains `RH_TPL_` or `#` is left alone. A renamed FARP no longer restores the old service Humvee from the world save. The same pass writes the pad's saved fuel and air-to-ground missiles, so rearm uses the warehouse that was already in the mission.

The CH-47 loads and unloads crates with the rearm/refuel cargo menu, which is what changes the aircraft weight. CTLD Get Crates only puts the crates on the ground for that helicopter. UH helicopters still load and drop with CTLD. Return crates to tent counts the crates on the ground after that unload. General supply is not taken into the tent until that command.

### MASH and CSAR

A MASH exists only after a player builds the 6-crate MASH kit. An editor zone named `MASH` is not registered. On start, `logistics.spawnPlayerMashes` drops every saved MASH that a player did not build, deletes the hospital tents (including the one the old zone left at the north end of the airfield), and spawns tents only for player MASHes. The logistics tent stays. The world save does not keep hospital tents, because `logistics` spawns them from `RH.state.mashes`.

The only build check is distance. `logistics.validateMashSite` allows the build when the point is within 1 km of a FARP or Logistics Center, including that site's load points. Pads, statics, and ground units do not block it. Outside that 1 km the build is refused and the pilot is told they are not within 1000 m of a FARP or Logistics Center. CTLD's load circle is separate: 150 m around a FARP tent (`config.farp.loadRadius`) and 500 m around a logistics center (`config.farp.lcLoadRadius`). `nobuildinloadzones` is off, so a crate set can be built inside that circle. The hospital is a `Tent04` named `<name> tent`. `ctld.ensureKitTemplate` copies `RH_TPL_BLUE_MASH_KIT` when that group is missing, so **FARP AND MASH** lists MASH Crate. Building it calls `logistics.buildMash`.

CTLD Pack crates decommissions a player MASH within 100 m. `logistics.packMash` deletes the tent, the map mark, and the save entry. CTLD then places the same 6 MASH crates on the ground beside the helicopter. Those are normal cargo statics: a utility helicopter loads them with CTLD, and the Chinook loads them from the rearm and refuel cargo menu. Packing does not take crates out of FARP stock. The crates can be hauled to a FARP or a logistics center and returned there like any other crate.

Each player MASH keeps a blue map mark that says `MASH`, sitting just east of the tent. The mark is drawn again on start and about every 30 seconds, so a MASH already in the save gets one too. The save key stays unique. The name pilots see is the 10 km MGRS square, such as `MASH YE72`: the 100 km letters plus the first easting digit and the first northing digit. CSAR > MASH > Check MASH status, and `-mash`, list every MASH that way, closest to the player first, as `MASH YE72 - 1.2 km - 4/30 pilots`.

CSAR uses `RH_TPL_DOWNED_PILOT` and the MOOSE CSAR module. Drop-off is that tent, on the ground, within 150 m. A MASH holds 30 pilots. A full one stops taking rescues until a transport task frees slots.

A crash, ejection, stranded crew, or disembark inside the block does not leave a downed pilot. The block is 400 m around every FARP pad and load point (`config.csar.blockFarp`), 400 m around a friendly ship or small pad, and 2500 m around a friendly airfield beacon (`config.csar.blockAirfield`). The pilot hears "No CSAR" and the life rules are unchanged. Pilots already standing in that block, including ones reloaded from the CSAR save, are deleted on launch and about every 30 seconds. `world` does not write `RH Pilot` or `Downed Pilot` groups into the next mission file.

### The rest

Outposts, factories, red air, paratroopers, lives, map markers, convoys, and the live map each have their own module and start from `RH.start`. Red ground units in this build spawn from templates again. They are not saved and restored as live groups. That persistence was removed with the MASH rollback.

## Test server

A Windows VM (hostname `Chucks_Win_VM`, user `chuck`) runs a DCS dedicated server that agents use to check a build without the owner flying it. No players use it. Agents may start and stop `DCS_server.exe`. Ask the owner before editing `MissionScripting.lua`, deleting a save folder, or installing or updating DCS. The paths in the rest of this file (`Hill`, `D:\Games\DCS World`) do not exist on this VM.

| What | Where |
| --- | --- |
| Repo | `C:\rotorheads`. GitHub is `Chuck-Actual/thunderdome` (the old `rotorheads` address redirects there). The DCS server list name is separate and is `Rotorheads Private`. |
| Server install | `C:\Program Files\Eagle Dynamics\DCS World Server` (registry `HKCU:\Software\Eagle Dynamics\DCS World Server`) |
| Server exe | `bin\DCS_server.exe`. 2.9.34.31370 after the 2026-12-17 update, branch `dcs_server.release`. Syria is installed. |
| MissionScripting.lua | `C:\Program Files\Eagle Dynamics\DCS World Server\Scripts\MissionScripting.lua` |
| Saved Games (`lfs.writedir()`) | `C:\Users\chuck\Saved Games\DCS.dcs_serverrelease`. `DCS.release_server` beside it is unused and holds only `Config`. |
| Server config | `DCS.dcs_serverrelease\Config\serverSettings.lua`. Port 10308, password unchanged, server name left as it was. The mission list is `Missions\td_syria_start.miz`. `serverSettings.lua.rh-backup` is an older mission list. Leave that backup where it is. |
| Log | `DCS.dcs_serverrelease\Logs\dcs.log`, timestamps in UTC. The VM clock is America/Chicago. |

`dcs_start_options.lua` in the install sets `norender=true`, `servermode=1`, and `webgui=true`. Starting `bin\DCS_server.exe` with no arguments therefore runs headless and hosts `missionList[listStartIndex]` by itself.

The Cursor worker on this VM is `agent worker start --name dcs-test-vm`, run from `C:\Users\chuck\AppData\Local\cursor-agent\cursor-agent.ps1`. It is a personal My Machines worker. An idle worker exits after an hour, which drops the chat. The desktop shortcut `Connect Cursor Agent` runs `C:\Scripts\connect-cursor-agent.ps1`: if that worker is already running it says so, otherwise it starts one and stays up until the window is closed. The scheduled task `Cursor dcs-test-vm` is the same start command at logon, and it had never run as of 2026-12-03. Do not start a second worker while one is running.

The owner's own server scripts are in `C:\Scripts`. The scheduled task `DCS Watchdog` runs every 2 minutes and relaunches DCS when port 10308 is down. `DCS Auto Restart` kills and relaunches DCS at 6:00, 12:00, and 18:00 local time. Both do nothing while `C:\Scripts\dcs_enabled.txt` is missing. On 2026-12-17 at 12:12 PM America/Chicago that flag was missing, so those tasks were idle. The server was started anyway after the DCS update. At 12:16 PM the owner asked for the watchdog, and `CScriptsenable_dcs_watchdog.bat` created the flag again. A healthy watchdog run then exited without restarting DCS. Do not create or delete that flag unless the owner asks. The Discord intel bot is the scheduled task `CTD Intel Bot`: `node index.js` in `Missions\Thunderdome\intel-bot`. It was started at 12:16 PM and left running. `ThunderdomeLiveMap` is the live-map pusher. `C:\Scripts\thunderdome-livemap.ps1` still names `C:\Users\chuck\Saved Games\DCS.dcs_serverrelease\thunderdome\livemap.json`, and the ingest token stays in the user env file. On 2026-12-18 at 3:16 PM America/Chicago the owner asked the public map to draw the personal LAN PC's war. `DESKTOP-UP24NHU` answered on the LAN, and a UNC read of `C:\Users\Hill\Saved Games\DCS\thunderdome\livemap.json` was rejected at login. The name `thunderdome` did not resolve. The task was disabled and left in Task Scheduler, and its node process was stopped. DCS stayed up (pid 7216). `C:\Scripts\ensure_livemap.ps1` still tries to start that task when DCS is up and stops it when DCS is down. The watchdog calls it on a healthy check and after a crash recovery, and the 6:00, 12:00, and 18:00 restart does the same. While the task stays disabled those starts do not run. At 3:17 PM America/Chicago the watchdog logged that `ThunderdomeLiveMap` could not run because it is disabled, and no pusher process was left running. Do not copy those scripts into the repo: they contain a Discord webhook.

On 2026-12-17 the dedicated server was updated from 2.9.33.31054 to 2.9.34.31370. The update put `sanitizeModule('os')`, `sanitizeModule('io')`, and `sanitizeModule('lfs')` back. They were commented out again before launch. DCS came back as pid 11472 at 12:12 PM, hosting `td_syria_b.miz`. The log shows `DCS/2.9.34.31370` and `[CTD] starting Chuck's Thunderdome, build 3fcaa72d` at 12:14 PM, with no `[CTD] failed` line. SRS came back on port 5002.

Those scheduled tasks open no lasting console. `restart_dcs.bat` hands off to `run_hidden.vbs` and exits, and the PowerShell scripts hide their window as soon as they start. `restart_now.bat` still shows a window, because that one is started by hand.

On 2026-12-15 at 5:24 PM America/Chicago the dedicated server was restarted onto `td_syria_b.miz` with `thunderdome.lua` taken from Origin `hill-code/dcs-home-base` commit `e9a9433`. That file's SHA1 is `a8616a57c1ca94def75bb0f4a663a1ca31eb5bb3`. The previous file is `thunderdome.lua.bak-20261215-172137` beside it. This machine cannot `git fetch` Origin, so the bytes were read from that commit's blob and checked for LF, blob id `bd568e7c`, and that SHA1.

At 5:56 PM the same day the live `thunderdome.lua` was replaced with Origin `main` commit `da5fafa` (blob `dcc345bb`, 550364 bytes, LF, file SHA1 `c1d812e8cca05c1117e32c5e5ceb05d10a71ac9c`). The `e9a9433` file is `thunderdome.lua.bak-20261215-175608`. DCS was left running (pid 3560, up since 5:24 PM) so the 6:00 PM `DCS Auto Restart` task loads the new script. That commit registers a sortie when a dynamic slot is born before the player name exists, on player enter, on a two-second pass, or on the death itself, and a spawn at zero lives goes to spectators and is destroyed. Life text reads `<type> lives: N of 3`.

On 2026-12-16 at 12:20 AM America/Chicago `tools\windows\update-server-script.ps1 -OwnerAsked` was run from a clone of Origin `hill-code/dcs-home-base` at `C:\Users\chuck\src\dcs-home-base`, which was on `main` commit `6e5c7cac`. It replaced `thunderdome.lua` (SHA1 `3c2d7a5c8f7ec996939fc6161c1c970b92259879`, backup `thunderdome.lua.bak-20261216-002046`) and `Scripts\Hooks\ctd_hooks.lua` (SHA1 `4201b8cafcc1aa9a766b36823431d2972a224341`, backup `ctd_hooks.lua.bak-20261216-002046`). DCS was left running (pid 3160, up since 12:01 AM). The mission script loads on the next mission start. The hook loads the next time DCS starts. The campaign save and the `.miz` files were not touched.

At 1:06 AM the same script was run again from that clone after `git fetch origin main`. Main was `77c1a7b`. `thunderdome.lua` is now SHA1 `f8c7fc776797eb8095899f98f114914d04429c3c` (backup `thunderdome.lua.bak-20261216-010616`). `ctd_hooks.lua` was already that commit and was not copied again. `DCS Auto Restart` then ran. DCS came back as pid 7700 at 1:07 AM, hosting `td_syria_b.miz`. The log shows `[CTD hook] loaded 2026-12-16a` and `[CTD] starting Chuck's Thunderdome` at 1:08 AM, with no `[CTD] failed` line. SRS came back on port 5002. That commit moves the FARP windsock.

At 5:47 PM the same day the script ran again. Origin main was `951deeaceb45e8449594a7a81d2212b6e7ce15aa`. `thunderdome.lua` is SHA1 `d7abe0ceda515929f8186f3008cb4ef03c86bdfe` (backup `thunderdome.lua.bak-20261216-174756`). `ctd_hooks.lua` was already that commit, SHA1 `4201b8cafcc1aa9a766b36823431d2972a224341`. DCS was left running (pid 4712, up since 12:00 PM). The new mission script loads on the next mission start. That commit drops prisoner and document spawns to 5 percent and removes a site's dotted ring once the square is exact.

At 6:06 PM the script ran for Origin main `2cc93d44aa17daeea2880fd70d9d7eb2e2a840c7`. `thunderdome.lua` is SHA1 `51a976da3e57baf7dcb7063728cc061483f1dd3a` (backup `thunderdome.lua.bak-20261216-180621`). The hook was already current. `DCS Auto Restart` then ran. DCS came back as pid 9876 at 6:06 PM, hosting `td_syria_b.miz`. The log shows `[CTD hook] loaded 2026-12-16a` and `[CTD] starting Chuck's Thunderdome` at 6:08 PM, with no `[CTD] failed` line. That commit returns a delivered CSAR pilot's life to his player and aircraft type, and names him on delivery. The hook loads the newer of the two campaign files: at 6:01 PM it started `td_syria_b.miz` and switched to `td_syria_a.miz` because A was newer.

At 6:47 PM the script ran for Origin main `d51575efba91d01e8cbccc584fe7e7ed209cc33b`. `thunderdome.lua` is SHA1 `d1f83e9eb68ee34e99c1cb07f7cd95201f2101fe` (backup `thunderdome.lua.bak-20261216-184708`). The hook was already current. At 6:53 PM `DCS Auto Restart` ran so that copy would load. DCS came back as pid 7452, and the hook started `td_syria_b.miz` then switched to `td_syria_a.miz` because A was newer. The log shows `[CTD] starting Chuck's Thunderdome, build b3e177d6` at 6:55 PM, which is the build id inside that file, and no `[CTD] failed` line. SRS came back on port 5002. This commit restores a delivered CSAR pilot's life at drop-off, keeps lives counts private to that player, and logs the build.

At 7:11 PM the script ran for Origin main `de68f8427d89b3db8814420bd994c98fa0585199`. `thunderdome.lua` was SHA1 `3e4bf1cd28af2d79ab6d78b8626586c27e6407b7` and `CTD_BUILD` was `37ae41b5` (backup `thunderdome.lua.bak-20261216-191157`). The hook was already current. DCS was left running, so that build never loaded. It gives a crashed player's CSAR pilot his real aircraft type, so delivery restores that life.

At 8:14 PM the script ran for Origin main `5b4a14d26808b50f4e3a2ec918d7d0d85e1c6356`. `thunderdome.lua` was SHA1 `0a4c43ba18133002c66626a48bb20371c5ec29ff` and `CTD_BUILD` was `3bc268e7` (backup `thunderdome.lua.bak-20261216-201459`). The hook was already current. At 8:18 PM `DCS Auto Restart` ran. DCS came back as pid 956, hosting `td_syria_b.miz`. The log shows `[CTD] starting Chuck's Thunderdome, build 3bc268e7` at 8:19 PM, with no `[CTD] failed` line. SRS came back on port 5002. It keeps the CSAR aircraft-type fix and rebuilds the mission script with one relief column per launch.

At 10:56 PM the script ran for Origin main `8832bf3af171c9e1f4d3b3e6da332636ed66e843`. `thunderdome.lua` is SHA1 `06fc29ed1364e388010aac4f760f281eb210a6a2` and `CTD_BUILD` is `3fcaa72d` (backup `thunderdome.lua.bak-20261216-225623`). The hook was already current. `DCS Auto Restart` then ran. DCS came back as pid 7828 at 10:56 PM. The hook started `td_syria_b.miz` and switched to `td_syria_a.miz` because A was newer. The log shows `[CTD] starting Chuck's Thunderdome, build 3fcaa72d` at 10:58 PM, with no `[CTD] failed` line. SRS came back on port 5002. This commit destroys a factory hall when one 2000 lb bomb hits it or lands beside it.

At 3:24 PM on 2026-12-17 the script ran for Origin main `accc0ca312e541c32ee94bf9d2a0c93f48490328`. `thunderdome.lua` was SHA1 `43277c5855a0f7e7e6aa3904fe6dc698c4ee5fbc` and `CTD_BUILD` was `1cbb19d3` (backup `thunderdome.lua.bak-20261217-152442`). The hook was already current. `DCS Auto Restart` then ran. DCS came back as pid 12488 at 3:25 PM. The hook started `td_syria_b.miz` and switched to `td_syria_a.miz` because A was newer. The log shows `[CTD] starting Chuck's Thunderdome, build 1cbb19d3` at 3:26 PM, with no `[CTD] failed` line. SRS came back on port 5002 and the live map pushed again. A cleared roadblock stays empty, and an infantry squad is one Paratrooper RPG-16 and one SA-18 placed on land.

At 6:58 PM on 2026-12-18 the script ran for Origin main `1f31746c84772523e867cc9cd4aebf20058d5aec`. `thunderdome.lua` was SHA1 `c6ada192846d133ce1a76ff7879365b04aa707c9` and `CTD_BUILD` was `d783271c` (backup `thunderdome.lua.bak-20261218-185815`). The hook was already current. Fronts send every 10 minutes, and that file is the merge that drops the live-map heat layer. At 7:03 PM `DCS Auto Restart` loaded it. The log shows `[CTD] starting Chuck's Thunderdome, build d783271c` at 7:08 PM on `td_syria_b.miz`, with no `[CTD] failed` line. The process then shut down at 7:11 PM. At 7:13 PM another restart was skipped because `C:\Scripts\dcs_enabled.txt` was missing. That flag was left missing.

At 7:19 PM the script ran for Origin main `c3d69b64bc3a7ea34db72a2f9974281eb3a84bbc`. `thunderdome.lua` is SHA1 `ab676750a1936dd3e2abaafad4d0740ecdf3d820` and `CTD_BUILD` is `6e7513fd` (backup `thunderdome.lua.bak-20261218-191918`). The hook was already current. `serverSettings.lua` `listStartIndex` was 2, which starts `td_syria_b.miz`, and B was newer than A, so the hook would have stayed on B. The previous A was saved as `td_syria_a.miz.bak-20261218-1919`, A was replaced with that newer B snapshot, and `listStartIndex` was set to 1. DCS was started directly because the watchdog flag was missing. It came back as pid 9880 at 7:19 PM. The log shows `loadMission` of `td_syria_a.miz` and `[CTD] starting Chuck's Thunderdome, build 6e7513fd` at 7:20 PM, with no switch to B and no `[CTD] failed` line. Port 10308 is listening. SRS was already up (pid 2956) and was left running. This commit puts the SA-5 roll back to 2.

The same scripts also keep SRS beside the dedicated server. The program is `C:\Program Files\DCS-SimpleRadio-Standalone\Server\SRS-Server.exe`, and it listens on TCP and UDP port 5002. A scheduled restart stops SRS and starts it again with DCS. The watchdog starts SRS when that port is down and leaves DCS running. `restart_now.bat` restarts both. Players point the SRS client at this machine's LAN address, port 5002.

State on 2026-12-03: none of the Rotorheads files are installed on this server (no `Missions\Rotorheads`, campaign `.miz`, `rh_hooks.lua`, or `rotorheads` save folder). The owner approved desanitizing, and `MissionScripting.lua` now has `sanitizeModule('os')`, `sanitizeModule('io')`, and `sanitizeModule('lfs')` commented out. The untouched copy is `MissionScripting.lua.rh-backup` beside it. `lua5.1` is not installed on this VM, so `tests/run.lua` cannot run here yet.

Install a build: `powershell -ExecutionPolicy Bypass -File tools\windows\install.ps1 -Server` copies `rotorheads.lua`, the hook, `rh_miz.lua`, and `inflate.lua`, and downloads MOOSE. It does not copy `mission\dist\rh_loader.lua` or the mission; copy those to `Missions\Rotorheads\rh_loader.lua` and `Missions\RH Manual.miz` by hand. `-Desanitize` needs an Administrator shell and the owner's approval.

On 2026-12-14 the owner installed Chuck's Thunderdome from Origin `hill-code/dcs-home-base` commit `3580f6e` as a fresh war. `D:\Games\DCS World Server` does not exist on this VM. The dedicated server is `C:\Program Files\Eagle Dynamics\DCS World Server`, and Saved Games is `C:\Users\chuck\Saved Games\DCS.dcs_serverrelease`. The live mission is `Missions\td_syria_start.miz`. Do not copy `td_syria_a.miz`, `td_syria_b.miz`, or a `thunderdome` save into the live folders. `MissionScripting.lua` on that install has `sanitizeModule('os')`, `sanitizeModule('io')`, and `sanitizeModule('lfs')` commented out. The server was left stopped. The loader waits two seconds on a mission timer, and that timer does not move while the mission is paused. The server rewrites `serverSettings.lua` as it shuts down, so check the mission list after a stop before trusting it.

The first run was 2026-12-03 6:33 PM (America/Chicago), commit `9db0766`. `main` had nothing newer. `origin/cursor/csar-block-pads-1902` is behind `main`. The mission loaded in about a minute. The log showed `[RH hook] loaded`, `[RH] starting Rotorheads Private`, `[RH] no campaign save found, starting a fresh campaign`, and `[RH] campaign saved`, with no `[RH] failed` line. Missing templates were skipped: `RH_TPL_RED_APC`, `RH_TPL_RED_IFV`, `RH_TPL_RED_PARA_RPG`, `RH_TPL_RED_PARA_MANPADS`, `RH_TPL_RED_ARTY`. The hook wrote `RH Campaign A.miz`, then B, then A again, and the last note says to host A. That first run created `rotorheads\campaign.lua` and `world.lua`. Do not delete that folder without asking. Hundreds of `No suitable driver found to mount` lines, and MOOSE `Norm of wind is zero`, are normal on this headless server. `dcs.log` is replaced on each launch, so read the current file. The server was stopped afterward. The owner then said to leave the Rotorheads campaign in place, so the live settings file was pointed at `RH Campaign A.miz` under the name `Rotorheads Private`.

What the log shows: every campaign line starts with `[RH]`. A good start logs `[RH] starting Rotorheads Private`, then `[RH] campaign saved` (saved only when desanitized). A failure logs `[RH] failed while loading <module>.lua:`, `[RH] failed during start:`, or `[RH] failed to start:` (the loader). The "is live" text and the `ROTORHEADS failed …` text are on-screen `outText` only. They never reach `dcs.log`, so do not wait for them there.

## Do not repeat

- Do not rebuild a FARP with `coalition.addGroup`. The dynamic-spawn list uses `coalition.addStaticObject` with `dynamicSpawn = true`, or the pad already saved in the mission.
- Do not zero a warehouse to make it limited.
- Do not respawn units from `persistence/Rotorheads.json` inside a `.miz`.
- Do not export over the mission that is being hosted. Write the other campaign slot.
- Do not compute the zip checksum bit by bit. The hook runs on the host's main thread every 30 seconds.
