# Chuck's Thunderdome

A persistent DCS World helicopter campaign server, built on the open-source
[MOOSE](https://github.com/FlightControl-Master/MOOSE) framework.

## What you get

**Campaign scripts** (`mission/`) for a persistent PvE war:

- **Factories** send reinforcement convoys by road to the areas REDFOR occupies. Destroy both buildings to slow
  them (red smoke marks the ruins), stop the Mi-26 repair flights, and hold the ruins with 4 ground units to
  capture the factory at the next restart.
- **Outposts** (three red containers) open a yellow contested zone when destroyed and launch a Mi-28 Havoc.
  Clear it and hold it with blue units: it turns blue, and after a hidden timer the outpost is captured and
  the front moves. If REDFOR holds it instead, it turns red and the outpost is repaired.
- **Enemy air**: Havocs when attack helicopters are spotted, MiG-29s / F-4s when blue fixed wing are detected,
  and paratroopers dropped after every restart.
- **Logistics** through MOOSE CTLD: troop squads sized per airframe, crates with real weights, sling loading,
  CH-47 dynamic cargo, repacking to repair and rearm. Each FARP has its own crate stock, while Logistics
  Centers and ships are unlimited.
- **Construction**: FARPs (6 CDS crates, at least 1 mile from any FARP or Logistics Center, built on the
  next restart with no fuel or ammo; fuel and ammo then persist), Logistics Centers (the tent at a friendly
  airfield, or a FARP built within 1 NM of one), MASHes (4 crates, inside a blue zone, 16 km apart),
  blue outposts, and 30-minute "Fat Cow" repair points.
- **Lives and CSAR**: 3 lives on attack and fixed-wing airframes, unlimited on utility helicopters. A life is
  lost if you die, eject, or leave the aircraft away from a base, and comes back after 24 hours or when your
  pilot is rescued to a MASH or airfield. MASHes hold 30 patients; transport tasks empty them. Friendly
  fire costs a life and makes your weapons fail until you land at a FARP.
- **F10 marker commands**: `-smoke,<color>`, `-illumination`, `-wpzone`, `-farp?`, `-extract`.
- **Convoy escort side mission** for armed utility helicopters.
- **Persistence** across restarts, plus a live map export.

**Server hook** (`server/Hooks/ctd_hooks.lua`): chat commands (`-time`, `-lives`, `-farps`, `-mash`,
`-help`), warnings before restart, an automatic restart every 5 hours, and an early restart when the
server has been empty for a while.

**Live map** (`livemap/`): a web app showing the front line, spotted threats (fading red blobs), enemy aircraft,
FARP crate stock, MASH capacity, downed pilots and the convoy. Without a server connected it shows a sample
Syria campaign.

## Run the live map locally

```bash
cd livemap
npm install
npm run dev          # http://localhost:4317
```

To show your own server, either:

- run it on the DCS machine and point it at the export:
  `LIVEMAP_STATE_FILE="C:\Users\YOU\Saved Games\DCS.dcs_serverrelease\thunderdome\livemap.json" npm run start`, or
- host it anywhere with `LIVEMAP_INGEST_TOKEN=<random secret>` set, and run the pusher on the DCS machine:
  `LIVEMAP_URL=https://your-map LIVEMAP_INGEST_TOKEN=<same secret> node livemap/scripts/push-state.mjs <path to livemap.json>`.
  Pushed state is kept in memory, so use one long-running server instance.

## Test it in your own DCS first

Follow [docs/LOCAL_TESTING.md](docs/LOCAL_TESTING.md): run `tools\windows\install.ps1`, build a small test
mission, host it from your game and work through the checklist.

## Set up the DCS server

You need a Windows machine with the DCS World dedicated server, the Syria map (or any other map), and
optionally [SRS](http://dcssimpleradio.com/) for radios.

1. **Allow file access for persistence.** Edit `<DCS install>\Scripts\MissionScripting.lua` and comment out
   the sanitize lines so they read:
   ```lua
   --sanitizeModule('os')
   --sanitizeModule('io')
   --sanitizeModule('lfs')
   ```
   This lets mission scripts write files, so only run missions you trust. DCS updates overwrite this file, so
   redo it after every update.
2. **Install the scripts and hook.** Run `tools\windows\install.ps1 -Server -Desanitize` from an Administrator
   PowerShell (it also does step 1). Add your UCID to `admins` in `ctd_hooks.lua` if you want `-save`.
3. **Build the mission.** Follow [docs/MISSION_EDITOR.md](docs/MISSION_EDITOR.md): load `Moose_.lua` and
   `mission/dist/thunderdome.lua` with triggers, then place the named zones, statics and template groups.
4. **Configure the server.** Use `server/serverSettings.example.lua` as
   `Saved Games\DCS.dcs_serverrelease\Config\serverSettings.lua` (set a password to keep it private).
5. Start the server. Saves and the live map export are written to `Saved Games\DCS.dcs_serverrelease\thunderdome\`.
   Delete that folder to start a fresh campaign.

Tune any number (lives, restart time, crate counts, capture radii, airframe capacities) in
`mission/src/ctd/config.lua`, or override it from the mission with `CTD_CONFIG_OVERRIDES` without rebuilding.

## Discord factory guess

The mission reads grids from `thunderdome\intel_inbox.jsonl` under the Saved Games profile that is running. A small bot on that same machine copies one Discord channel into that file and posts the mission's replies back. It does not decide whether a grid is close to a factory or an outpost.

The live bot runs on `Chucks_Win_VM`, next to `DCS_server.exe`. `THUNDERDOME_DIR` there is `C:\Users\chuck\Saved Games\DCS.dcs_serverrelease\thunderdome`. A scheduled task named `CTD Intel Bot` starts it at logon. Replacing `thunderdome.lua` on that server does nothing until `DCS_server.exe` is fully quit and the mission is launched again.

On the LAN test PC, in PowerShell:

```powershell
cd tools\intel-bot
copy .env.example .env
npm install
```

Put the three values in `.env`, or set them in the shell. Leave the token out of git.

- `DISCORD_TOKEN` is the bot token. In the Discord developer portal, turn on the Message Content intent or the bot cannot read the grid.
- `DISCORD_CHANNEL_ID` is the one channel it watches.
- `THUNDERDOME_DIR` on the test PC is `C:\Users\Hill\Saved Games\DCS\thunderdome`. On the dedicated server it is `C:\Users\chuck\Saved Games\DCS.dcs_serverrelease\thunderdome`.

Then run `node index.js` and leave the window open. The bot and the mission each wait 180 seconds before the same Discord user can send another grid. Only one process may use the bot token. Quit is closing that window.

When a pilot hands prisoners or a document case over at a blue FARP or airfield, the bot also posts who brought them back and what that turn uncovered. The same reply file carries both.

## Develop the scripts

The campaign logic is plain Lua 5.1 (the DCS scripting version). All DCS and MOOSE calls go through
`mission/src/ctd/dcs.lua`, so the rest is tested here against an in-memory fake.

```bash
cd mission
lua5.1 tests/run.lua      # 45 tests: factories, outposts, lives, logistics, convoy, markers, live map
lua5.1 tools/build.lua    # bundles src/ctd/*.lua into dist/thunderdome.lua
```

| Path | Contents |
| --- | --- |
| `mission/src/ctd/config.lua` | Every tunable value and template name |
| `mission/src/ctd/factories.lua`, `outposts.lua`, `redair.lua` | The REDFOR side of the war |
| `mission/src/ctd/logistics.lua`, `ctld.lua`, `csar.lua` | FARPs, LCs, MASH, crates, troops, rescue |
| `mission/src/ctd/lives.lua`, `markers.lua`, `convoy.lua` | Lives, F10 marker commands, side mission |
| `mission/src/ctd/livemap.lua`, `core.lua` | Live map export, events, scheduling, save files |
| `mission/src/ctd/dcs.lua` | The only file that touches the DCS / MOOSE API |
| `server/` | Server hook and example server settings |
| `livemap/` | Next.js live map |

## Known gaps

- The DCS side has only been tested against the fake, not inside DCS. Expect a round of in-game fixes.
  Check `dcs.log` for lines starting with `[CTD]`.
- Patreon slots, Discord registration codes, and Combined Arms unit-control menus from the original
  server are not included.
- FARPs damaged by REDFOR cannot be repaired with repair crates yet.
