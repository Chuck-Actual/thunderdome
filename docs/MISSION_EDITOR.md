# Building the mission in the DCS Mission Editor

The scripts find everything by name, so the mission file only needs objects placed with the names below.
Nothing has to be scripted by hand. Start with one factory, one outpost, two areas of operation and one FARP,
check it works, then grow the map.

This page builds the starting mission (`td_syria_start.miz`). Once the war is running, the server hook writes it
into `td_syria_a.miz` or `td_syria_b.miz` beside the mission (see [LOCAL_TESTING.md](LOCAL_TESTING.md)).
Open the newest one to inspect, add, move, or delete units and FARPs, save it under the same name, and host it.
Leave the hidden trigger zone `CTD_SAVE_COPY` in place: it tells the campaign that the file is a save.

The examples use the **Syria** map (Latakia → Aleppo front), but any map works.

## 1. Load the scripts

Run `tools\windows\install.ps1` first (see [LOCAL_TESTING.md](LOCAL_TESTING.md)). It puts `Moose_.lua` and
`thunderdome.lua` in `Saved Games\DCS\Missions\Thunderdome\`. Then create two triggers that load them from disk:

| Trigger | Type | Condition | Action |
| --- | --- | --- | --- |
| `Load MOOSE` | MISSION START | (none) | DO SCRIPT → `dofile(lfs.writedir() .. [[Missions\Thunderdome\Moose_.lua]])` |
| `Load Chuck's Thunderdome` | ONCE | TIME MORE (2) | DO SCRIPT → `dofile(lfs.writedir() .. [[Missions\Thunderdome\thunderdome.lua]])` |

To change settings without rebuilding, put `CTD_CONFIG_OVERRIDES = { ... }` above the `dofile` line in the second
trigger (any key from `mission/src/ctd/config.lua`).

Loading from disk needs the desanitized `MissionScripting.lua` (which the campaign needs anyway to save) and
means script updates apply on the next mission start. If you would rather embed the scripts in the `.miz`, use
DO SCRIPT FILE with the same two files instead, and re-pick them after every update.

## 2. Trigger zones

Use circular trigger zones. The radius matters where noted.

| Name pattern | What it is | Radius |
| --- | --- | --- |
| `CTD_FACTORY_<Name>` | REDFOR factory. Place two red static buildings (e.g. *Workshop A*, *Factory* from *Structures*) inside the zone. Destroying all statics inside disables the factory. A landed Mi-26 inside 400 m rebuilds it. | covers the buildings. You set the radius |
| `CTD_AO_<Name>` | Area of operations REDFOR occupies. Three red groups garrison it and are replaced from the nearest factory by road. | you set the radius |
| `CTD_OUTPOST_<Name>` | REDFOR outpost. Stack the red outpost statics inside. Killing those statics starts the capture clock and the column. Every other red vehicle killed inside this zone is replaced. The 5-mile circle is drawn by the script and does not follow this radius. | the area the outpost's units occupy. You set the radius |
| `CTD_ROADBLOCK_<Name>` | One roadblock. The script seeds 4 to 10 vehicles here and does not replace them. No Strela and no Tor. | a few hundred meters, over the road. You set the radius |
| `CTD_REDFARP_<Name>` | Red FARP. Mi-26 repair flights and Mi-28 Havocs launch from the nearest one. | on the pad |
| `CTD_REDHELI_<Name>` | Fallback pad for those helicopters when no `CTD_REDFARP_` zone exists. | any |
| `CTD_REDAIR_<Name>` | Where red fighters scramble from (red airbase). | any |
| `CTD_PARA_<Name>` | Optional. Where paratroopers can be dropped after a restart. Defaults to the AOs. | 3–5 km |
| `CTD_BLUEZONE_<Name>` | Friendly area. MASHes can only be built inside a blue zone. One per Alpha / Bravo / Charlie AO is typical. | 10–15 km |
| `CTD_FARP_<Name>` | A FARP or airfield you start the war with. Put the zone on the FARP's main pad. If it is within 1 NM of an airfield it becomes a **Logistics Center** with unlimited crates. | ~250 m |
| `MASH <Name>` | Optional starting MASH. | ~100 m |

An AO "belongs" to the nearest outpost within 20 km. Capturing that outpost stops the AO from being reinforced,
which is how the front moves.

## 3. Template groups

Tick **Late Activation** on every template. The scripts copy them. Each one is a normal group placed anywhere
(off to the side of the map is fine). Missing templates are skipped with a line in `dcs.log`, so you can start small.

### REDFOR (country: Russia or Syria)

| Group name | Suggested contents |
| --- | --- |
| `CTD_TPL_RED_ARMOR` | 2× T-72B |
| `CTD_TPL_RED_IFV` | 2× BMP-2 |
| `CTD_TPL_RED_APC` | 2× BTR-80 |
| `CTD_TPL_RED_AAA` | ZSU-23-4 Shilka + Ural |
| `CTD_TPL_RED_SAM` | One SA-13 Strela-10. The outpost column spawns a single vehicle from this group. Do not put a Tor / SA-15 in it |
| `CTD_TPL_RED_ARTY` | 2× 2S9 Nona |
| `CTD_TPL_RED_INF` | 6× infantry AK + RPG |
| `CTD_TPL_RED_PARA_RPG` | 4× infantry RPG (paratroopers) |
| `CTD_TPL_RED_PARA_MANPADS` | 2× SA-18 Igla + 2× AK |
| `CTD_TPL_RED_MI26` | 1× Mi-26 (helicopter group) |
| `CTD_TPL_RED_MI28` | 1× Mi-28N with guns/rockets (Shturm optional) |
| `CTD_TPL_RED_MIG29` | 2× MiG-29A, air-to-air loadout |
| `CTD_TPL_RED_F4` | 2× F-4E, air-to-air loadout |
| `CTD_TPL_RED_INSURGENT_TECH` | 2× technical / pickup with DShK (insurgents country) |
| `CTD_TPL_RED_INSURGENT_INF` | 6× insurgent infantry |

### BLUFOR (country: USA or CJTF Blue)

Troop squads (all infantry). Only build the sizes you need:

| Group name | Contents |
| --- | --- |
| `CTD_TPL_BLUE_INF_STD_12` / `_6` | M4 riflemen + M249 + RPG |
| `CTD_TPL_BLUE_INF_AT_12` / `_6` / `_2` | RPG / Javelin heavy |
| `CTD_TPL_BLUE_INF_AA_12` / `_6` / `_2` | Stinger MANPADS + M4 |
| `CTD_TPL_BLUE_INF_MORTAR_10` / `_6` | 2B11 mortars + M4 |
| `CTD_TPL_BLUE_INF_JTAC_6` / `_2` | M4 + M249 (pair with a JTAC script if you like) |
| `CTD_TPL_BLUE_INF_SOF_6` / `_4` | M249 + RPG + Stinger |

Vehicles built from crates (one group each, see `mission/src/ctd/config.lua` for crate counts):
`CTD_TPL_BLUE_HMMWV_JTAC`, `CTD_TPL_BLUE_HMMWV_TOW`, `CTD_TPL_BLUE_STRYKER`, `CTD_TPL_BLUE_STRYKER_MGS`,
`CTD_TPL_BLUE_BRADLEY`, `CTD_TPL_BLUE_ABRAMS`, `CTD_TPL_BLUE_LEO2`, `CTD_TPL_BLUE_M109`, `CTD_TPL_BLUE_VULCAN`,
`CTD_TPL_BLUE_GEPARD`, `CTD_TPL_BLUE_AVENGER`, `CTD_TPL_BLUE_ROLAND`, `CTD_TPL_BLUE_NASAMS_RADAR`,
`CTD_TPL_BLUE_NASAMS_C2`, `CTD_TPL_BLUE_NASAMS_LN`, `CTD_TPL_BLUE_HAWK`, `CTD_TPL_BLUE_AMMO` (M939),
`CTD_TPL_BLUE_FUEL` (M978).

Construction kits. The kit group is a placeholder that the script removes and replaces with the real structure,
so any single cheap vehicle works (e.g. one HMMWV):
`CTD_TPL_BLUE_FARP_KIT`, `CTD_TPL_BLUE_MASH_KIT`, `CTD_TPL_BLUE_OUTPOST_KIT`, `CTD_TPL_BLUE_UHREPAIR_KIT`.

Other:

| Group name | Contents |
| --- | --- |
| `CTD_TPL_BLUE_MASH` | What a built MASH looks like: e.g. a field hospital tent + ambulance |
| `CTD_TPL_DOWNED_PILOT` | 1× infantry soldier (MOOSE CSAR uses it for downed pilots) |
| `CTD_TPL_CONVOY_TRUCK` | 2× ZIL-131, placed in a **neutral** country so REDFOR ignores them |
| `CTD_TPL_CONVOY_ESCORT` | 1× HMMWV (blue) |

## 4. Player slots

The campaign uses **dynamic slots**. On each FARP / airfield you want players to spawn at, open the warehouse
settings, enable *Dynamic Spawn*, and allow the airframes you want (UH-1H, UH-60L, Mi-8, CH-47F, AH-64D, Ka-50,
Mi-24P, OH-58D, Gazelle, C-130J…). FARPs built in-game are written into the campaign file as pads with dynamic slots enabled.

Keep the four landing spots empty. A crate under a spawn spot blows up the helicopter, and one beside it
starts the helicopter running a foot in the air. At launch the mission removes any static object within 40 m of
a FARP pad and any vehicle within 35 m. Put tents, depots, windsocks, and Humvees 45 m out or farther.

Add the ships as normal ship groups. If you name the units `Tarawa` and `Theodore Roosevelt` (or change
`ships` in `config.lua`) they become crate and troop load points.

## 5. Radios

Radio conventions: **250.000 MHz AM** for traffic and UH coordination, **30.000 MHz FM** for tactical
(rifle calls, AH coordination). Preset them in the slots where the module supports it.
