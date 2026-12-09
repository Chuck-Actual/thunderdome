# Chuck's Thunderdome framework

Agents read this before editing. When you change a mechanic, update that mechanic's section in this file before you finish. The next agent learns from this file, not from your chat.

## How an agent works here

- Open new agents on this same project, on `main`. `main` is the copy the game runs. A branch is a separate copy, and an open pull request is not in the running mission. `.cursor/rules/dcs-host.mdc` is always applied and points here.
- Land finished work onto `main` in small pieces and keep `lua5.1 tests/run.lua` green. Do not merge a branch that replaces `outposts.lua` or `factories.lua`. The other red-side copy uses a 2 minute hold and a different repair flight. This copy keeps the drive-time hold and the Mi-26 that lands beside the factory.
- Stay inside the mechanic you were asked about. FARP warehouse and pad stock are not part of a CTLD task.
- Edit `mission/src/ctd/*.lua`. From `mission/`, run `lua5.1 tests/run.lua` and then `lua5.1 tools/build.lua`. Commit `mission/dist/thunderdome.lua` with the source change.
- The owner replaces `C:\Users\Hill\Saved Games\DCS\Missions\Thunderdome\thunderdome.lua`, quits the mission to the main menu, and hosts the newest `td_syria_a.miz` or `td_syria_b.miz` (see Campaign files). Replacing the script does not reload a mission that is already running.
- Editor changes go into the newest campaign file, saved under the same name with the server stopped. `td_syria_start.miz` is only the start of a fresh war.

### The host PC

The owner runs a private worker named `thunderdome` on the personal PC used for LAN testing. Worker id: `4a27248c-f9ca-4f4d-ba27-adaab909f4a5`. Its folder is `C:\Users\Hill\Saved Games\DCS`. The PowerShell window that started `cursor-agent worker start` has to stay open. Closing it disconnects the machine.

That PC is not the dedicated server. The dedicated server is a different computer and is not in use yet. The project moves there later. Its paths are not set. Files this worker reads are the LAN test copies. `docs/LOCAL_TESTING.md` has the move steps.

Cloud agents cannot see that disk. When you need the live log, a mission, or the campaign save, place the work on the worker named `thunderdome` and ask for the file. Do not guess what `dcs.log` or a `.miz` contains.

Ask for one of these:

- `Logs\dcs.log`, the lines that start with `[CTD]`
- `Missions\Thunderdome\hook_status.txt` and `last_export.txt`
- Which of `Missions\td_syria_a.miz` and `td_syria_b.miz` is newer
- `thunderdome\campaign.lua` and `thunderdome\world.lua`
- The zones and groups inside a `.miz`. A `.miz` is a zip.

That worker reads and reports. It does not stop the mission, open the Mission Editor, delete `Saved Games\DCS\thunderdome`, or save over the hosted `.miz` unless the owner said to. The game client profile is `Saved Games\DCS`. `Saved Games\DCS.dcs_serverrelease` is a different folder on the same PC.

## Names

The campaign is Chuck's Thunderdome. Player-facing text says `Chuck's Thunderdome` or `Thunderdome`. On-screen warnings start with `THUNDERDOME`. Mission files use `td_`, as in `td_syria_a.miz` and `td_syria_b.miz`. A new map uses `td_<map>_a.miz` and `td_<map>_b.miz`, with `td_<map>_start.miz` for a fresh war. The code tag stays `CTD` because the mission groups and the save already use it. Do not rename those groups in the Mission Editor.

| What | Name |
| --- | --- |
| Mission title (Briefing tab, Mission Name), shown in the server list | `Chuck's Thunderdome \| Syria` |
| Server name in `serverSettings.lua` or Multiplayer, New Server | `Chuck's Thunderdome` |
| Fresh-war mission | `td_syria_start.miz` (`mission/td_syria_start.miz` in the repo) |
| Campaign slots the hook writes | `td_syria_a.miz`, `td_syria_b.miz` |
| Script folder | `Missions\Thunderdome` |
| Save folder | `Saved Games\DCS\thunderdome` |
| Script, loader, hook, packer | `thunderdome.lua`, `ctd_loader.lua`, `ctd_hooks.lua`, `ctd_miz.lua` |
| Lua namespace and source folder | `CTD`, `mission/src/ctd` |
| Editor group and zone prefix | `CTD_` (`CTD_TPL_*`, `CTD_FARP_*`, `CTD_SAVE_COPY`, `CTD_CONFIG_OVERRIDES`) |
| Script aliases | `CTD Pilot N` (rescue pilots), `CTD CSAR`, `CTD Logistics` |
| Log tags in `dcs.log` | `[CTD]`, `[CTD hook]`, `[CTD migrate]` |

A new map gets the title `Chuck's Thunderdome | <Map>`. The slot names are fixed in `CTDHook.slots` in `ctd_hooks.lua`, so change them there and in `mission/tests/test_hooks.lua` together. The server list shows the mission title, and falls back to the file name when the title is empty.

Editor names are matched by length in two places: `world.lua` checks the first 8 characters for `CTD_TPL_`, and `csar.lua` checks the first 10 for `CTD Pilot `. Change the length with the prefix.

### Moving a war from the old names

`tools/migrate/ctd_migrate.lua` is the only file that still names the old folders and files, because it has to find them. `install.ps1 -Migrate` copies it into `Scripts\Hooks`. On the next DCS start, before any mission, it:

- copies every file in the old save folder into `thunderdome`, with the names converted (`RH_` to `CTD_`, the `RH` namespace and aliases to `CTD`, the old folder name to `Thunderdome`);
- converts the newer of the two old campaign slots into `td_syria_a.miz`, and the old fresh-war file into `td_syria_start.miz`: the load trigger points at `Missions\Thunderdome\ctd_loader.lua`, every editor name gets `CTD_`, an empty mission title becomes `Chuck's Thunderdome | Syria`, and `persistence/` is dropped;
- writes `thunderdome\migration.txt` and `[CTD migrate]` lines, then deletes itself from Hooks. When a step fails it stays and runs again on the next start.

It never overwrites a new-name file or folder that already exists, and it leaves the old files as a backup. It uses `miz.rewriteBytes` from the hook packer, the same zip writer the hook uses for the campaign slots. `install.ps1` also deletes `rh_hooks.lua` and `rh_miz.lua` from `Scripts\Hooks`, because an old hook beside `ctd_hooks.lua` would write a second pair of campaign files.

## What runs

`ctd_loader.lua` loads MOOSE, then `thunderdome.lua`. `tools/build.lua` concatenates the modules in this order, each inside its own `pcall`:

`util`, `config`, `core`, `dcs`, `world`, `logistics`, `outposts`, `factories`, `airfields`, `intel`, `prisoners`, `redair`, `lives`, `markers`, `convoy`, `livemap`, `ctld`, `csar`, `main`

`CTD.start` in `main.lua` loads the save, restores the world, then starts logistics, outposts, factories, red airfields, intel, prisoners, red air, paratroopers, lives, markers, convoy, CTLD, CSAR, and the live map. `CTD.persistence.save` writes `Saved Games\DCS\thunderdome\campaign.lua`. Everything under `CTD.state` is that file.

`server/Hooks/ctd_hooks.lua` is the server hook. It cannot see mission globals through `net.dostring_in`. Mission calls go through `a_do_script`.

`mission/src/ctd/dcs.lua` is the only module that calls the DCS API and MOOSE. Tests replace `CTD.dcs` with `mission/tests/fake_dcs.lua`.

## Mission files

| File | Role |
| --- | --- |
| `Missions\Thunderdome\thunderdome.lua` | The campaign script the mission loads. |
| `Missions\Thunderdome\Moose_.lua` | MOOSE. Load it before the campaign script. |
| `Missions\td_syria_start.miz` | The start of a fresh war. FARP warehouse flags live in its `warehouses` file. |
| `Missions\td_syria_a.miz`, `td_syria_b.miz` | The war written back into a mission by the hook. The newest one is hosted and is the one to open in the editor. |
| `Saved Games\DCS\thunderdome\campaign.lua` | The war: FARPs, lives, factories, pad stock. |
| `Saved Games\DCS\thunderdome\world.lua` | Ground units and statics captured from the running mission. |

`static1-4` and `static1-5` are the editor FARP pads (unit ids 1000011 and 1000023). The mission editor names statics that way. They are heliports, not a script group. Their warehouse entries must keep `dynamicSpawn = true` and `unlimitedFuel`, `unlimitedMunitions`, and `unlimitedAircrafts` false. `mission/tools/patch_farp_warehouses.py` rewrites those two entries. Writing `0` with `setLiquidAmount` or `setItem` does not turn an unlimited warehouse into an empty one.

## Campaign files

`server/Hooks/ctd_hooks.lua` writes the war into a mission about every 30 seconds and when the mission stops. It uses `mission/src/ctd/miz.lua`, installed beside the hook as `ctd_miz.lua`. The hosted file is locked, so it writes the other one of `td_syria_a.miz` and `td_syria_b.miz` (from `td_syria_start.miz` it writes the older slot). The scheduled restart hosts the file it just wrote. On the first frame, before the campaign script loads, a hosted slot that is older than the other slot is swapped for the newer one. Paths come from `lfs.writedir()`, so the same hook works in `Saved Games\DCS` and in `Saved Games\DCS.dcs_serverrelease` on another PC.

The hook writes a campaign file only when Thunderdome is the mission running on this PC. A client on someone else's server (`DCS.isMultiplayer()` and not `DCS.isServer()`) gets no write and no slot swap. Any other mission, hosted or single player, is skipped when `thunderdome\world.lua` is older than `CTDHook.worldFreshSeconds` (180) after the hook asks for a save. The mission rewrites that file every 30 seconds, so an old file means the campaign script is not running. `dcs.log` gets one `campaign files left alone` line with the reason. Before 2026-12-08a, joining another server rebuilt both slots from `td_syria_start.miz` every 30 seconds, and that wiped every factory, outpost, red FARP, and red airfield zone from both files.

`miz.patch` works from `world.lua`. A group already in the file is moved in place and keeps its ids and warehouse. A name in `baseline` or `seen` that is no longer alive leaves the file, with its warehouse entry. A FARP in `world.farps` with no pad yet, including one marked this session, is written as a `Heliports` static (`FARP`, `FARPS`, dynamic spawn, hot start allowed) plus its `config.farp.services` pieces. Each new pad gets a `warehouses` entry: limited fuel, munitions, and aircraft, 999 of each helicopter, no planes, and `jet_fuel.InitFuel` set from the saved kilograms in tons. A logistics center pad gets the unlimited entry. Pads already in the file only have `InitFuel` updated. `persistence/` is dropped from the copy. The trigger zone `CTD_SAVE_COPY` marks the file as a save, with property `savedAt` set to the world save time.

When `CTD_SAVE_COPY` is present, `world.restore` keeps the units as they are in the file: nothing is respawned, moved back, or removed, and new editor units are adopted. `logistics.dropDeletedFarps` retires a built FARP whose pad is gone (deleted in the editor), and moves the record of a pad that was moved. A marked FARP with no pad still spawns from script. When `savedAt` is more than 5 minutes older than the world save, the file is treated as stale: the old restore runs and the host is told to use the newer file.

A FARP built during a session is spawned at once only on the next restart, when it is already in the mission file. DCS does not finish setting up a heliport created by a script after mission start.

## Mechanics

### CTLD

`ctld.lua` builds the MOOSE CTLD menu from `config.lua` `troops`, `vehicles`, and `kits`. Every buildable group is a late-activated mission group named `CTD_TPL_BLUE_*`. If a kit template is missing, `ctld.ensureKitTemplate` copies `CTD_TPL_BLUE_HMMWV_TOW` so the crate still appears. Built vehicles are moved behind the helicopter by `ctld.placeBehind`.

`config.testVehicleCrates` is `1` while ground units are being tested. The real count stays on each vehicle. Set the override to `nil` to use those counts again. Logistics Centers and ships have unlimited crates. General supply is loaded only there. Its template is `CTD_TPL_BLUE_SUPPLY`, separate from the FARP kit. Build does not accept general supply, and it does not mark a FARP. Only the FARP Crate kit marks a FARP. After general supply is dropped at a FARP, park within 150 m of that FARP tent and use F10 > CTLD > **Return crates to tent** (also under Manage Crates). The check uses the tent, not the pad. Each general-supply crate adds 5 to that FARP. Those crates can then be drawn back out at the tent as ground-unit crates.

Not in this build, and not to be assumed: an "all crates or one crate" menu, a flattened troop menu, or joining NASAMS and Roland pieces into one group.

### FARPs and logistics

Player FARPs are marked in the mission and written into the next campaign file as real pads (see Campaign files). `logistics.spawnBuilt` only fills the warehouse of a pad that is already there. When the hosted file has no pad for it, it falls back to `SPAWNSTATIC:InitFARP` (dynamic spawn on, and hot start left as a player choice). A pad with hot start locked off forces every spawn cold and hides that switch. The dynamic spawn screen is where the player picks the helicopter, the pylon loadout, and hot or cold. Air-to-ground missiles are not on that shelf until a delivery is in the warehouse. `CTD_FARP_Bassel` in the current save is the logistics center at the tent, and it is not built.

The editor pads and player-built pads share one warehouse rule. `warehouseReset` is a one-time clear: the first launch after that flag is missing writes 0 kg of jet fuel and 0 of the saved air-to-ground missiles, including the old Hellfire and Vikhr grant, then sets the flag. A later delivery is saved and comes back on the next launch. A new pad starts with 0 kg of jet fuel and no air-to-ground missiles. Guns, rockets, pods, air-to-air missiles, and helicopter dynamic-spawn slots are written back to the high shelf counts on each launch. Fuel and air-to-ground missiles are not. `logistics.capturePads` reads the live warehouse about every 30 seconds, after a 25 second hold so the startup write cannot be saved as an empty tank. The numbers land on `CTD.state.padStock` and on that FARP's `liquids` and `ammoItems`. The next launch writes those numbers back. A count at or above one million is treated as unlimited and is not saved. A logistics center pad is not written, so the airfield warehouse stays unlimited.

Names come from `config.farp.names` (COPPERHEAD, RATTLESNAKE, MUSTANG, LONGBOW, DAGGER, OUTLAW, WARHORSE, SWITCHBLADE, IRONCLAD, GHOST). A name is taken until that FARP record is gone. The map label sits just east of the tent, white on a dark box, for blue: the name, then `Crates: N`. The mark is created once and its text is updated in place. It stays up. The blue load circle is separate and lasts 60 seconds. CTLD > Show logistics zones draws those circles again and registers the same circle as the CTLD load zone. A logistics center uses a 500 m circle. A FARP tent uses 150 m. A saved `loadZoneReady` flag does not skip that zone on the next launch. `CTD_FARP_Bassel` stays the logistics center and reads `Crates: unlimited`.

The Chinook and the C-130 move fuel and air-to-ground missiles with the DCS rearm/refuel window while the aircraft is being serviced by that FARP pad. This script does not define a drop radius for that warehouse, does not spawn that cargo, and does not add a count when the aircraft unloads. It only records whatever the FARP warehouse already holds. The 150 m tent circle, and the 500 m logistics-center circle, are the CTLD crate zones. Cargo left on the ground in those circles does not enter the warehouse. Crate stock is a different number, owned by the CTLD menu.

A script-built FARP that lands within 400 m of an editor pad or tent is a duplicate. `logistics.dropStackedFarps` deletes that copy, including `FARP 01` and its tent, depots, and Humvee, and the editor pad keeps the crate count. A marked FARP in an empty field is still spawned.

The editor tent is a CTLD load zone. Troops can always be picked up there. Ground-unit crates can be picked up only while the FARP stock covers them. Hovering into the zone does not load crates. `logistics.oneHumvee` keeps a single M1025 (DCS type Hummer) 25 m east of the tent and deletes any other service Hummer within 120 m of that spot. A crate-built vehicle whose name contains `CTD_TPL_` or `#` is left alone. A renamed FARP no longer restores the old service Humvee from the world save. The same pass writes the pad's saved fuel and air-to-ground missiles, so rearm uses the warehouse that was already in the mission.

The CH-47 loads and unloads crates with the rearm/refuel cargo menu, which is what changes the aircraft weight. CTLD Get Crates only puts the crates on the ground for that helicopter. UH helicopters still load and drop with CTLD. Return crates to tent counts the crates on the ground after that unload. General supply is not taken into the tent until that command.

### MASH and CSAR

A MASH exists only after a player builds the 6-crate MASH kit. An editor zone named `MASH` is not registered. On start, `logistics.spawnPlayerMashes` drops every saved MASH that a player did not build, deletes the hospital tents (including the one the old zone left at the north end of the airfield), and spawns tents only for player MASHes. The logistics tent stays. The world save does not keep hospital tents, because `logistics` spawns them from `CTD.state.mashes`.

The only build check is distance. `logistics.validateMashSite` allows the build when the point is within 1 km of a FARP or Logistics Center, including that site's load points. Pads, statics, and ground units do not block it. Outside that 1 km the build is refused and the pilot is told they are not within 1000 m of a FARP or Logistics Center. CTLD's load circle is separate: 150 m around a FARP tent (`config.farp.loadRadius`) and 500 m around a logistics center (`config.farp.lcLoadRadius`). `nobuildinloadzones` is off, so a crate set can be built inside that circle. The hospital is a `Tent04` named `<name> tent`. `ctld.ensureKitTemplate` copies `CTD_TPL_BLUE_MASH_KIT` when that group is missing, so **FARP AND MASH** lists MASH Crate. Building it calls `logistics.buildMash`.

CTLD Pack crates decommissions a player MASH within 100 m. `logistics.packMash` deletes the tent, the map mark, and the save entry. CTLD then places the same 6 MASH crates on the ground beside the helicopter. Those are normal cargo statics: a utility helicopter loads them with CTLD, and the Chinook loads them from the rearm and refuel cargo menu. Packing does not take crates out of FARP stock. The crates can be hauled to a FARP or a logistics center and returned there like any other crate.

Each player MASH keeps a blue map mark that says `MASH`, sitting just east of the tent. The mark is drawn again on start and about every 30 seconds, so a MASH already in the save gets one too. The save key stays unique. The name pilots see is the 10 km MGRS square, such as `MASH YE72`: the 100 km letters plus the first easting digit and the first northing digit. CSAR > MASH > Check MASH status, and `-mash`, list every MASH that way, closest to the player first, as `MASH YE72 - 1.2 km - 4/30 pilots`.

CSAR uses `CTD_TPL_DOWNED_PILOT` and the MOOSE CSAR module. Drop-off is that tent, on the ground, within 150 m. A MASH holds 30 pilots. A full one stops taking rescues until a transport task frees slots.

A crash, ejection, stranded crew, or disembark inside the block does not leave a downed pilot. The block is 400 m around every FARP pad and load point (`config.csar.blockFarp`), 400 m around a friendly ship or small pad, and 2500 m around a friendly airfield beacon (`config.csar.blockAirfield`). The pilot hears "No CSAR" and the life rules are unchanged. Pilots already standing in that block, including ones reloaded from the CSAR save, are deleted on launch and about every 30 seconds. `world` does not write `CTD Pilot` or `Downed Pilot` groups into the next mission file.

Reslot and disconnect do not cost a life and do not leave a pilot. The server hook marks the player in `onPlayerTryChangeSlot` when they already hold a slot, and in `onPlayerDisconnect`. A crash or leave in the next few seconds ends the sortie with the life still there, and a pilot spawned in that moment is removed. A crash, ejection, or stranded crew over shallow water or open water (`land.getSurfaceType` 2 or 3) is the same: no CSAR and no life. A pilot already in the water is removed on the same pass as the pad cleanup, and one life lost in the last day for that player is returned.

### The rest

Outposts, factories, red airfields, intel, prisoners, red air, paratroopers, lives, map markers, convoys, and the live map each have their own module and start from `CTD.start`. Red ground units in this build spawn from templates again. They are not saved and restored as live groups. That persistence was removed with the MASH rollback.

### Outposts, roadblocks, and factories

`docs/RED_SIDE.md` is the sketch these rules came from. The zone sizes are whatever the host draws. The script does not resize them.

A `CTD_OUTPOST_` zone with no red statics gets one `outpost_road` static at its centre. It also gets a starting handful of vehicles inside the zone, at least 4 and at most 12, denser as the zone gets bigger. When those statics are dead, the clock starts and the nearest factory that is not captured sends one column. The column is 10 to 20 vehicles drawn from the armor, IFV, APC, AAA, and infantry templates, plus one vehicle from `CTD_TPL_RED_SAM` (the Strela). It drives on the road at 40 km/h. The clock is that same drive, at least 60 seconds. With no factory left, the clock is 15 minutes and no column spawns.

The circle on the map is 5 statute miles across (`config.outpost.captureRadius` is the radius) for every coalition. Red ground inside it paints the circle red, including when blue is in there too. No red, and at least one blue, paints it blue. Nobody inside paints it yellow. When the clock ends, blue captures the outpost. The nearest `CTD_AO_` within 20 km is not seeded again on a later start. Red repairs the statics and the circle comes down. Yellow leaves the outpost destroyed. Red walking in after that repairs it. Blue walking in after that does not capture it.

Every other red ground unit killed inside the editor zone (not the 5-mile circle) is replaced by one vehicle from the armor, IFV, APC, AAA, artillery, or infantry templates. The replacement stays put. The count is saved on that outpost.

A `CTD_ROADBLOCK_` zone seeds 4 to 10 vehicles once, from those same templates except the SAM template. A live type whose name contains Strela, Tor, or SA-15 is destroyed and rolled again. Nothing replaces a roadblock loss. When every seeded vehicle is dead, the save marks that zone cleared and later mission starts do not seed it. A restart while the vehicles are still alive seeds a new set, because those vehicles are not in the save.

A `CTD_REDFARP_` zone spawns a red FARP pad. It is not a player slot. The repair Mi-26 is spawned on that pad when a factory is destroyed, engines running. Its first waypoint is a hot takeoff. Its second waypoint is a landing 150 m beside the factory. The factory is rebuilt on the tick that sees that Mi-26 on the ground within 400 m of the ruins. A helo still in the air does not rebuild it. `CTD_REDHELI_` is only the launch point when no red FARP zone exists. The Mi-28 still launches in the air from the nearest of those two. Factory capture is unchanged: 4 blue ground units inside 500 m, applied on the next start.

A `CTD_AO_` zone seeds clusters of 2 to 6 vehicles, spread across the zone. One cluster per 30 square kilometres, and no more than 16 clusters. Nothing replaces them. When every vehicle in that zone is dead, the save marks it cleared and later starts do not seed it. A restart while some are still alive seeds a new set, because those vehicles are not in the save. A captured outpost within 20 km keeps that area from being seeded.

Every other red ground loss inside an outpost zone is counted. A `CTD Prisoner` group is not a red unit for that count, and its death does not spawn a replacement. The same exclusion is in `dcs.collect`, so a prisoner standing in the 5-mile circle does not paint it red.

### Intel

A blue ground unit within 10 statute miles, with line of sight to the building or the roadblock vehicles, locates a factory, an outpost, or a roadblock. Planes and helicopters do not. The mark is a dotted black ring, 5 statute miles across, drawn for blue only. Its centre is offset from the site, up to 0.6 of the ring radius, so the ring gives the area and not the spot. The text is `Factory Located` plus the MGRS square, and the same shape for an outpost or a roadblock. The offset is saved on `CTD.state.intel` and the ring is drawn again on the next launch. Destroying the site, or clearing the roadblock, takes the ring down and forgets it. A factory is gone when its status is not `active`. An outpost is gone when its status is not `intact`.

A factory and the outposts fed by the nearest factory are one set (`factories.forOutpost`). Prisoner intel marks that whole set before it moves to the next set.

### Prisoners and document cases

A red ground vehicle that was hit and then destroyed has a 25 percent chance to leave survivors. Infantry leaves none. An IFV or APC leaves 2 to 4. A tank leaves 1 or 2. They spawn 8 seconds later, 40 m from the wreck, as `CTD Prisoner` groups of `Infantry AK`. A factory column can also drop a document case, at 25 percent. This build names that column `Column `. The prefix `Relief ` is accepted too. Other red groups do not drop a case.

A blue helicopter on the ground within 150 m boards them. They walk to it. Lifting off cancels the walk. Another landing at a blue FARP (within 500 m) or a blue airfield (within 3000 m) hands them over. Each prisoner and each case is one step of intel: a ring for a site in the closest set that has none, then the exact square on each outpost in that set, then the exact square on its factory, then the next set. Survivors, cases, and whatever a helicopter is carrying are not saved.

### Red airfields

A `CTD_REDAIRFIELD` zone, with or without a number, gets a garrison of 6 to 12 single-vehicle groups. Two come from `CTD_TPL_RED_TOR`, two from `CTD_TPL_RED_ARMOR`, and two from `CTD_TPL_RED_IFV`. The rest are drawn from the red pool, including SA-8 and MANPADS. They are spread across the zone on random headings, off the runway, taxiway, apron, and parking, and clear of pads. A zone whose airfield is blue gets no garrison. `CTD_REDAIR_` fighter zones are not airfield garrisons.

These vehicles are not written into the campaign file. A launch that finds none places a garrison. A launch that still has them does not add a second set. Raising `config.redAirfield.roll` removes the old set and places a new one. The saved coalition of a captured airfield, and the red FARP guard roll from the other copy, are not in this build.

## Do not repeat

- Do not rebuild a FARP with `coalition.addGroup`. The dynamic-spawn list uses `coalition.addStaticObject` with `dynamicSpawn = true`, or the pad already saved in the mission.
- Do not zero a warehouse to make it limited.
- Do not respawn units from `persistence/Thunderdome.json` inside a `.miz`.
- Do not export over the mission that is being hosted. Write the other campaign slot.
- Do not compute the zip checksum bit by bit. The hook runs on the host's main thread every 30 seconds.
- Do not let the hook write campaign files from a mission that is not Thunderdome, including another server's mission when this PC joins as a client.
- Do not replace the outpost clock, the column mix, the circle colors, the 5 km factory reveal, or the Mi-26 that lands beside the factory. The other red-side copy is a different fight, and its hold is 2 minutes.
- Do not count a `CTD Prisoner` group as red inside an outpost, and do not spawn a replacement when one of them dies.
