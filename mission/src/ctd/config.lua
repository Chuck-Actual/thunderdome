CTD = CTD or {}

-- Every tunable number in the campaign lives here. Values are the campaign defaults.
CTD.config = {
  campaignName = "Chuck's Thunderdome",

  -- Folder under Saved Games\DCS\ that holds save files and the live map export.
  saveFolder = "thunderdome",
  -- Ground units, statics, FARPs, and warehouses are written this often, and again on exit.
  saveInterval = 30,
  liveMapInterval = 30,

  -- Must match the restart interval in server/Hooks/ctd_hooks.lua.
  restartHours = 5,

  -- Mission Editor naming conventions. See docs/MISSION_EDITOR.md.
  prefixes = {
    factory = "CTD_FACTORY_",
    outpost = "CTD_OUTPOST_",
    roadblock = "CTD_ROADBLOCK_",
    -- CTD_SA5, CTD_SA5_1, and CTD_SA5-1 all match.
    sa5 = "CTD_SA5",
    area = "CTD_AO_",
    -- CTD_REDFARP-1 and CTD_REDFARP_1 both match. The hyphen is the name to draw.
    redFarp = "CTD_REDFARP",
    -- CTD_REDAIRFIELD, CTD_REDAIRFIELD-1, CTD_REDAIRFIELD_2. Not the CTD_REDAIR_ fighter zones.
    redAirfield = "CTD_REDAIRFIELD",
    redHeliBase = "CTD_REDHELI_",
    redAirBase = "CTD_REDAIR_",
    blueZone = "CTD_BLUEZONE_",
    farp = "CTD_FARP_",
    mash = "MASH",
    convoyRoute = "CTD_CONVOY_",
    paraZone = "CTD_PARA_",
    redTemplate = "CTD_TPL_RED_",
    blueTemplate = "CTD_TPL_BLUE_",
    playerHelos = "",
  },

  templates = {
    reinforcements = { "CTD_TPL_RED_ARMOR", "CTD_TPL_RED_IFV", "CTD_TPL_RED_AAA", "CTD_TPL_RED_SAM", "CTD_TPL_RED_APC", "CTD_TPL_RED_ARTY" },
    garrison = { "CTD_TPL_RED_ARMOR", "CTD_TPL_RED_IFV", "CTD_TPL_RED_AAA", "CTD_TPL_RED_APC", "CTD_TPL_RED_INF" },
    paratroopers = { "CTD_TPL_RED_PARA_RPG", "CTD_TPL_RED_PARA_MANPADS" },
    repairHelo = "CTD_TPL_RED_MI26",
    attackHelo = "CTD_TPL_RED_MI28",
    fighters = { "CTD_TPL_RED_MIG29", "CTD_TPL_RED_F4" },
    factoryTroops = "CTD_TPL_RED_INF",
    convoyTruck = "CTD_TPL_CONVOY_TRUCK",
    convoyEscort = "CTD_TPL_CONVOY_ESCORT",
    insurgents = { "CTD_TPL_RED_INSURGENT_TECH", "CTD_TPL_RED_INSURGENT_INF" },
  },

  factory = {
    visibilityRange = 5000,
    reinforceInterval = 240,
    reinforceIntervalDamaged = 900,
    maxConvoysPerFactory = 2,
    -- m/s. 80 is the Mi-26 at full speed (155 kt). It slows to 35 (68 kt) for the last 2 km.
    repairSpeed = 80,
    repairApproachSpeed = 35,
    repairSlowdownMeters = 2000,
    repairGroundSeconds = 120,
    repairLandingRadius = 400,
    -- After a Mi-26 goes down, the next one lifts off this many seconds later unless blue has captured the factory.
    repairRelaunchSeconds = 300,
    -- Soldiers the Mi-26 unloads when it lands. Each counts as red in the capture circle.
    repairTroops = 4,
    captureRadius = 500,
    -- Blue captures a destroyed factory with at least this many ground units in the zone, more blue than red, and no Mi-26 alive.
    captureUnitsRequired = 4,
    -- If the factory is still destroyed when this runs out, it is rebuilt for red. Mission time, kept across a restart.
    captureTimeoutSeconds = 1800,
    smokeInterval = 290,
    -- An empty CTD_FACTORY_ zone gets one hall and this many vehicles, inside this radius of the center.
    seedVehicles = 16,
    seedRadius = 600,
    seedKeepout = 80,
    -- Mission Editor: Structures, Shelter. The type id is Shelter. Do not pass a separate shape.
    hallType = "Shelter",
    -- 14 rolls every outpost garrison again and clears its column, so each outpost can send one again.
    layout = 14,
    -- 19 puts every factory hall and a full garrison back once.
    fill = 19,
    seedTorMin = 2,
    seedTorMax = 4,
    -- One Tor and two Strelas sit with the other vehicles. They are not part of a roadblock.
    seedTor = "CTD_TPL_RED_TOR",
    seedSam = "CTD_TPL_RED_SAM",
  },

  area = {
    garrisonGroups = 3,
    radius = 3000,
  },

  outpost = {
    contestedRadius = 1.5 * 1852,
    evaluateInterval = 30,
    -- The circle is up for this long after the outpost is destroyed. The color at the end decides it.
    holdSeconds = 600,
    -- An empty CTD_OUTPOST_ zone gets one road outpost, the same unit type the blue outpost uses.
    seedVehicles = 8,
    seedRadius = 500,
    seedKeepout = 130,
    structureType = "outpost",
    roadblockMin = 4,
    roadblockMax = 12,
    -- Raise this to roll every CTD_ROADBLOCK_ zone again on the next launch, including a cleared one.
    roadblockRoll = 4,
    -- Armor, soft vehicles, and AAA guns. No Strela and no Tor on a roadblock.
    roadblockTemplates = { "CTD_TPL_RED_ARMOR", "CTD_TPL_RED_IFV", "CTD_TPL_RED_APC", "CTD_TPL_RED_AAA", "CTD_TPL_RED_ARTY", "CTD_TPL_RED_INF" },
    -- The relief column is vehicles only. Infantry stay with the garrison.
    columnPool = { "CTD_TPL_RED_ARMOR", "CTD_TPL_RED_IFV", "CTD_TPL_RED_APC", "CTD_TPL_RED_AAA", "CTD_TPL_RED_ARTY" },
  },

  intel = {
    -- A blue ground unit this close with line of sight locates a factory, outpost, or roadblock.
    -- Planes and helicopters do not. 10 statute miles.
    spotRange = 10 * 1609.344,
    -- Metres above the ground a factory Shelter or outpost building is seen at.
    buildingHeight = 6,
    interval = 10,
    -- 5 statute miles across, the same size as the outpost circle.
    ringRadius = 2.5 * 1609.344,
    -- The site sits up to this fraction of the radius away from the ring centre. 0 centres it.
    offset = 0.6,
    -- Half the side of the precise square. 5 m is a 10 m square, centered on the building,
    -- so a coordinate taken from its middle is the aimpoint. A second square is map text
    -- and follows the F10 zoom the way the label does.
    squareHalf = 5,
    -- A Discord grid this close to a live factory marks that factory exactly.
    guessRadius = 500,
    -- Seconds before the same Discord user can send another grid.
    guessCooldown = 180,
    -- How often the mission reads thunderdome/intel_inbox.jsonl.
    guessInterval = 5,
  },

  prisoners = {
    -- Chance any destroyed red ground vehicle leaves survivors, in any zone or none. Only a vehicle that was hit
    -- counts, so a reroll leaves none.
    chance = 0.25,
    -- Survivors appear this long after the death, once the warhead and the first cook-off have gone off,
    -- this far from the wreck, and are immortal. Spawned at once, the killing warhead's blast takes them too.
    spawnDelay = 8,
    runDistance = 40,
    -- Unarmed infantry type the survivors spawn as. They hold fire and AI ignores them.
    infantryType = "Infantry AK",
    -- A player helicopter on the ground this close starts the walk. They walk 2 m/s.
    pickupRadius = 150,
    walkSpeed = 2,
    -- Survivors and cases left on the ground are removed after this many seconds.
    lifetime = 1800,
    -- Only a vehicle in a factory's relief column to an outpost may drop a document case.
    documentChance = 0.25,
    documentPickupRadius = 150,
    documentLifetime = 600,
    -- Landing within this of a blue FARP, or of a blue airfield, delivers what is aboard.
    farpRadius = 500,
    airfieldRadius = 3000,
    interval = 2,
  },

  redAir = {
    detectionRange = 8000,
    checkInterval = 60,
    maxAttackHelos = 3,
    maxFighters = 2,
    areaCooldown = 900,
    fighterCooldown = 600,
    attackHeloTypes = { "AH-64D_BLK_II", "Ka-50", "Ka-50_3", "Mi-24P", "SA342M", "SA342L", "SA342Mistral", "SA342Minigun", "OH58D", "AH-1W" },
  },

  paratroopers = {
    groupsPerRestart = 6,
  },

  lives = {
    max = 3,
    restoreAfter = 24 * 3600,
    -- Utility helicopters fly with unlimited lives.
    unlimitedTypes = { "UH-1H", "UH-60L", "Mi-8MT", "Mi-8MTV2", "CH-47Fbl1", "C-130J-30", "Hercules" },
    teamkillWeaponDelay = 1.5,
  },

  farp = {
    -- Six of the same small CDS crates make one FARP, so a Chinook can haul the whole kit.
    cratesForFarp = 6,
    -- While decommission is being tested, one crate builds a FARP and one crate comes back when it is packed.
    -- Set this to nil to use cratesForFarp again.
    testCratesForFarp = 1,
    -- Land within this distance of the pad or its tent to pack the FARP back into crates.
    packRadius = 150,
    farpCrateMass = 400,
    -- A new FARP has to sit at least a mile from every FARP and every Logistics Center.
    minSeparation = 1609.344,
    -- Testing distance from a real airfield that still has no Logistics Center.
    minDistanceFarp = 1 * 1852,
    -- Building inside this radius of an airfield reference point creates that airfield's Logistics Center.
    lcAirfieldRadius = 1 * 1852,
    -- A tent already placed on the airfield is the Logistics Center even if the zone sits off the beacon.
    placedLcRadius = 5 * 1852,
    startingCrates = 0,
    -- Testing: a FARP tent hands out FARP crates from its own stock. Set this false to put them back on logistics centers and ships only.
    farpCratesFromTents = true,
    -- One launch adds this. The id is saved on the FARP, so the same id never adds again.
    credits = {
      ["FARP WARHORSE"] = { id = 1, fuelKg = 1000, crates = 10 },
    },
    maxCrates = 80,
    zoneRadius = 250,
    -- Crates and troops load within this distance of a FARP tent.
    loadRadius = 150,
    -- A logistics center covers the apron, not only the tent. The blue circle uses this same radius.
    lcLoadRadius = 500,
    displayCirclesFor = 60,
    -- New FARPs take one of these. A name stays taken until that FARP is decommissioned.
    names = {
      "COPPERHEAD", "RATTLESNAKE", "MUSTANG", "LONGBOW", "DAGGER",
      "OUTLAW", "WARHORSE", "SWITCHBLADE", "IRONCLAD", "GHOST",
    },
    -- Helicopters are restocked to this count on each launch. Fuel and air-to-ground missiles are not.
    airframes = 999,
    -- On the shelf of a FARP built this session, before it is in a mission file: guns, rounds, rockets,
    -- pylons, pods, bombs, and air-to-air missiles. Air-to-ground missiles and fuel are not stocked.
    -- A pad in the mission file gets its shelf from the file (miz.FARP_STOCK). Keep these equal to it,
    -- so a pad the script had to spawn shows the same counts.
    supply = { shells = 10000, gunmounts = 10000, nurs = 10000, containers = 10000, adapters = 10000, missiles = 10000, bombs = 10000, torpedoes = 10000, droptanks = 10000 },
    -- Pad faces north. Tent, depots, and the Humvee sit on the west side and face east.
    services = {
      { kind = "static", label = "Tent", typeName = "FARP Tent", shape = "PalatkaB", category = "Fortifications", dist = 70, bearing = 270, heading = 90 },
      { kind = "static", label = "Fuel", typeName = "FARP Fuel Depot", shape = "GSM Rus", category = "Fortifications", dist = 75, bearing = 240, heading = 90 },
      { kind = "static", label = "Ammo", typeName = "FARP Ammo Dump Coating", shape = "SetkaKP", category = "Fortifications", dist = 75, bearing = 300, heading = 90 },
      { kind = "static", label = "Windsock", typeName = "Windsock", shape = "H-Windsock_RW", category = "Fortifications", dist = 50, bearing = 0, heading = 0 },
      { kind = "vehicle", label = "Humvee", typeName = "Hummer", dist = 45, bearing = 270, heading = 90 },
    },
  },

  -- A CTD_REDFARP zone. Same pad, tent, and depots as a blue FARP. The utility truck is a UAZ, and the country is red.
  redFarp = {
    padKeepout = 70,
    garrisonMin = 4,
    garrisonMax = 8,
    gunsMin = 1,
    gunsMax = 2,
    gunTemplate = "CTD_TPL_RED_AAA",
    garrisonTemplates = { "CTD_TPL_RED_ARMOR", "CTD_TPL_RED_IFV", "CTD_TPL_RED_APC", "CTD_TPL_RED_ARTY", "CTD_TPL_RED_INF" },
    utility = "UAZ-469",
    -- Raise this to roll every red FARP garrison again on the next launch.
    roll = 2,
  },

  -- A CTD_REDAIRFIELD zone. Spread over the whole zone, off every paved surface.
  redAirfield = {
    -- Raise this to roll every red airfield garrison again on the next launch.
    roll = 2,
    min = 6,
    max = 12,
    required = {
      { template = "CTD_TPL_RED_TOR", count = 2 },
      { template = "CTD_TPL_RED_ARMOR", count = 2 },
      { template = "CTD_TPL_RED_IFV", count = 2 },
    },
    pool = {
      "CTD_TPL_RED_ARMOR", "CTD_TPL_RED_IFV", "CTD_TPL_RED_APC", "CTD_TPL_RED_AAA", "CTD_TPL_RED_ARTY",
      "CTD_TPL_RED_SAM", "CTD_TPL_RED_SA8", "CTD_TPL_RED_MANPADS", "CTD_TPL_RED_INF",
    },
    -- Meters. Runways, taxiways, and aprons are one surface type in DCS, checked in two rings around the spot.
    pavedBuffer = 60,
    -- Past each side and each end of a runway from getRunways.
    runwayBuffer = 150,
    parkingBuffer = 80,
    padKeepout = 120,
    spacing = 200,
    objectBuffer = 30,
    maxRise = 4,
    edgeFraction = 0.97,
    attempts = 80,
    candidates = 10,
    -- DCS's own capture circle around the airbase center. Only logged.
    captureRadius = 2000,
  },

  -- A CTD_SA5 zone. One S-200 battery, all in a single group, facing the nearest blue FARP.
  -- DCS type names: Square Pair RPC_5N62V, Tin Shield RLS_19J6, launcher S-200_Launcher.
  -- The launchers do not fire without the Square Pair. The Tin Shield is the search radar.
  sa5 = {
    -- 2 spreads each battery across its own zone. 1 had packed every site into the same small ring.
    -- Every launch already places a full battery, so this is no longer a rebuild switch.
    roll = 2,
    launchers = 6,
    track = "RPC_5N62V",
    search = "RLS_19J6",
    launcher = "S-200_Launcher",
    truck = "Ural-375",
    -- SA-15 Tor. Its own group, inside the zone, not part of the SA-5 battery.
    tor = "Tor 9A331",
    -- Every unit in the SA-5 group. The Tor is Average.
    skill = "Excellent",
    torSkill = "Average",
    -- Meters the Tor keeps from the battery pieces.
    guardGap = 40,
    -- Launchers sit this far out, as a fraction of the zone radius, so they ring the border.
    edgeFraction = 0.95,
    -- Meters between the Square Pair and the Tin Shield when the zone can hold it. A 2000 lb bomb
    -- on one radar should not reach the other. A smaller zone uses as much of the middle as it has.
    radarSpacing = 150,
  },

  -- When any weapon on a red ground unit runs out, its group is put back in place after this wait
  -- with only its living units, which come back full. A DCS supply truck takes far longer.
  -- Blue is not refilled by the script.
  redRearm = {
    -- 1800 is 30 minutes.
    seconds = 1800,
    -- A group with a missile still in the air waits, up to this long, so the missile keeps guiding.
    inFlightSeconds = 180,
    tickSeconds = 10,
  },

  csar = {
    -- Each player keeps this many downed pilots. A newer death does not erase the earlier ones.
    keepPerPlayer = 3,
    -- The helicopter has to be on the ground inside this distance before the pilot runs over.
    landRadius = 1000,
    -- 25 m is 5 seconds, 100 m is 20 seconds. A full kilometer would be 200 seconds, so it caps here.
    -- The cap starts at 300 m: from there out to 1 km the pilot is aboard in 60 seconds.
    boardMaxSeconds = 60,
    -- Smoke and flare reach any pilot inside this distance. The menu lists them so you can pick one.
    signalRadius = 10000,
    -- A crash, ejection, or stranded crew inside this distance of a FARP pad does not leave a pilot there.
    blockFarp = 400,
    -- The same block around an airfield beacon. It covers the runway and the pads.
    blockAirfield = 2500,
    -- A downed pilot stays off the map until an on-duty helicopter lands inside this circle.
    zoneRadius = 300,
    -- The circle centre sits up to this fraction of the radius away from the pilot, so it shows the area.
    zoneOffset = 0.4,
    -- Show on map keeps the circles up this long.
    mapSeconds = 60,
  },

  -- Player blue outposts. The line starts at the first tent, 4 statute miles outside the outer tents.
  blueOutpost = {
    mile = 1609.344,
    edgeMiles = 4,
    maxPerArea = 5,
    -- CTLD Pack reaches the tent from this distance, the same reach as a MASH.
    packRadius = 100,
  },

  mash = {
    crates = 6,
    crateMass = 400,
    -- A MASH builds only inside this distance of a FARP or Logistics Center.
    nearSite = 1000,
    -- CTLD Pack crates reaches a hospital tent inside this distance of the helicopter.
    packRadius = 100,
    -- Pilots a hospital tent can hold. A full MASH stops taking rescues until a transport task frees slots.
    capacity = 30,
    -- Drop off rescued pilots within this distance of the hospital tent.
    radius = 150,
  },

  markers = {
    smokeRange = 15000,
    smokeColors = { green = 0, red = 1, white = 2, orange = 3, blue = 4 },
    illuminationBursts = 6,
    illuminationSpacing = 60,
    illuminationAltitude = 700,
    wpzoneRange = 1852,
    extractRange = 4000,
    extractMaxPilots = 4,
  },

  convoy = {
    restartDelay = 240,
    ambushIntervalMin = 240,
    ambushIntervalMax = 480,
    ambushDistanceMin = 500,
    ambushDistanceMax = 900,
    arrivalRadius = 300,
    cratesPerTruck = 5,
    trucks = 2,
    displayRadius = 6000,
  },

  -- Pieces built within radius become one vehicle group, which is how DCS runs a NASAMS battery.
  -- Same type stacked closer than `stack` meters is a duplicate and is removed.
  -- The template names stay out of that group so CTLD can still spawn the next piece.
  nasams = {
    radius = 500,
    stack = 20,
    templates = {
      "CTD_TPL_BLUE_NASAMS_C2",
      "CTD_TPL_BLUE_NASAMS_LNB",
      "CTD_TPL_BLUE_NASAMS_LNC",
      "CTD_TPL_BLUE_NASAMS_RADAR",
    },
  },

  -- CTLD/MASH/CSAR load points that are not FARP zones: ship unit names from the Mission Editor.
  ships = {
    { unit = "Tarawa", length = 225, width = 32 },
    { unit = "Theodore Roosevelt", length = 330, width = 76 },
  },

  -- Ground JTAC. The troop and vehicle entries below stay cargo only; this table is what
  -- makes a dropped squad or a built Humvee lase. CTLD names the live group "<template>-<random>#001".
  -- The template group itself does not lase. laserCodes: 1688, and 1113 for the Su-25T.
  -- laserSeconds is the fallback that turns the beam off. seeDistance is meters (10 statute miles).
  jtac = {
    laserCodes = { 1688, 1113 },
    laserSeconds = 300,
    seeDistance = 10 * 1609.344,
    smokeColor = "green",
    callsigns = { "Anvil", "Reaper", "Warlock", "Spectre", "Longbow", "Hammer", "Voodoo", "Outlaw", "Ghost", "Talon" },
    -- No practice row. Red targets are spawned in Olympus. A living red unit near Paphos
    -- locks that airfield's parking, so those units stay well clear of it.
    -- Set range to a table of airfield, miles, spacing, and vehicles to place a row again.
    range = nil,
    templates = {
      "CTD_TPL_BLUE_INF_JTAC_6",
      "CTD_TPL_BLUE_INF_JTAC_2",
      "CTD_TPL_BLUE_HMMWV_JTAC",
    },
  },

  -- Troop squads. Bigger squads only appear usable to airframes that can carry them (CTLD enforces trooplimit).
  -- Each entry needs a late-activated blue infantry group in the Mission Editor with the template name.
  troops = {
    { name = "Standard (12)", template = "CTD_TPL_BLUE_INF_STD_12", size = 12, subcat = "Infantry" },
    { name = "Standard (6)", template = "CTD_TPL_BLUE_INF_STD_6", size = 6, subcat = "Infantry" },
    { name = "Anti-Tank (12)", template = "CTD_TPL_BLUE_INF_AT_12", size = 12, subcat = "Anti-Tank" },
    { name = "Anti-Tank (6)", template = "CTD_TPL_BLUE_INF_AT_6", size = 6, subcat = "Anti-Tank" },
    { name = "Anti-Tank (2)", template = "CTD_TPL_BLUE_INF_AT_2", size = 2, subcat = "Anti-Tank" },
    { name = "Anti-Air (12)", template = "CTD_TPL_BLUE_INF_AA_12", size = 12, subcat = "Anti-Air" },
    { name = "Anti-Air (6)", template = "CTD_TPL_BLUE_INF_AA_6", size = 6, subcat = "Anti-Air" },
    { name = "Anti-Air (2)", template = "CTD_TPL_BLUE_INF_AA_2", size = 2, subcat = "Anti-Air" },
    { name = "Mortar (10)", template = "CTD_TPL_BLUE_INF_MORTAR_10", size = 10, subcat = "Mortar" },
    { name = "Mortar (6)", template = "CTD_TPL_BLUE_INF_MORTAR_6", size = 6, subcat = "Mortar" },
    { name = "JTAC (6)", template = "CTD_TPL_BLUE_INF_JTAC_6", size = 6, subcat = "JTAC" },
    { name = "JTAC (2)", template = "CTD_TPL_BLUE_INF_JTAC_2", size = 2, subcat = "JTAC" },
    { name = "Special Ops (6)", template = "CTD_TPL_BLUE_INF_SOF_6", size = 6, subcat = "Special Ops" },
    { name = "Special Ops (4)", template = "CTD_TPL_BLUE_INF_SOF_4", size = 4, subcat = "Special Ops" },
  },

  -- Ground model for every CTLD crate. This is the C-130J CDS box, the one a Hercules loads 22 of.
  crateModel = "cds_crate",

  -- Vehicle crates. `crates` is how many small CDS crates must sit within 50 m before Build works.
  -- `mass` is kg per crate. A Humvee is four crates. A Chinook (6 internal) can lift one in a single trip.
  -- Testing override. Set this to nil to use the crate counts on each vehicle again.
  testVehicleCrates = 1,
  vehicles = {
    { name = "M1045 HMMWV TOW", template = "CTD_TPL_BLUE_HMMWV_TOW", crates = 4, mass = 300, subcat = "ATV - HMMV - MRAP VEHICLES" },
    { name = "M1043 HMMWV MG", template = "CTD_TPL_BLUE_HMMWV_MG", crates = 2, mass = 300, subcat = "ATV - HMMV - MRAP VEHICLES" },
    { name = "MaxxPro MRAP", template = "CTD_TPL_BLUE_MAXXPRO", crates = 3, mass = 500, subcat = "ATV - HMMV - MRAP VEHICLES" },
    { name = "HMMWV M1025 JTAC", template = "CTD_TPL_BLUE_HMMWV_JTAC", crates = 3, mass = 300, subcat = "ATV - HMMV - MRAP VEHICLES" },

    { name = "M1A2C SEPV3", template = "CTD_TPL_BLUE_ABRAMS", crates = 11, mass = 2000, subcat = "HEAVY ARMOURED VEHICLES" },
    { name = "CHIEFTAIN MK3", template = "CTD_TPL_BLUE_CHIEFTAIN", crates = 10, mass = 2000, subcat = "HEAVY ARMOURED VEHICLES" },
    { name = "MERKAVA MK4", template = "CTD_TPL_BLUE_MERKAVA", crates = 12, mass = 2000, subcat = "HEAVY ARMOURED VEHICLES" },
    { name = "LECLERC", template = "CTD_TPL_BLUE_LECLERC", crates = 10, mass = 2000, subcat = "HEAVY ARMOURED VEHICLES" },
    { name = "LEOPARD 1A3", template = "CTD_TPL_BLUE_LEO1", crates = 10, mass = 2000, subcat = "HEAVY ARMOURED VEHICLES" },
    { name = "LEOPARD 2", template = "CTD_TPL_BLUE_LEO2", crates = 10, mass = 2000, subcat = "HEAVY ARMOURED VEHICLES" },

    { name = "IFV M2A2 Bradley", template = "CTD_TPL_BLUE_BRADLEY", crates = 7, mass = 1500, subcat = "LIGHT ARMOURED VEHICLES" },
    { name = "LAV-25", template = "CTD_TPL_BLUE_LAV25", crates = 4, mass = 1200, subcat = "LIGHT ARMOURED VEHICLES" },
    { name = "MARDER", template = "CTD_TPL_BLUE_MARDER", crates = 4, mass = 1500, subcat = "LIGHT ARMOURED VEHICLES" },
    { name = "VAB MEPHISTO", template = "CTD_TPL_BLUE_VAB", crates = 6, mass = 1200, subcat = "LIGHT ARMOURED VEHICLES" },
    { name = "TPZ FUCHS", template = "CTD_TPL_BLUE_FUCHS", crates = 3, mass = 1000, subcat = "LIGHT ARMOURED VEHICLES" },
    { name = "AAV7", template = "CTD_TPL_BLUE_AAV7", crates = 5, mass = 1500, subcat = "LIGHT ARMOURED VEHICLES" },
    { name = "M1126 Stryker ICV", template = "CTD_TPL_BLUE_STRYKER", crates = 4, mass = 1500, subcat = "LIGHT ARMOURED VEHICLES" },
    { name = "M1128 Stryker MGS", template = "CTD_TPL_BLUE_STRYKER_MGS", crates = 5, mass = 1500, subcat = "LIGHT ARMOURED VEHICLES" },

    { name = "C-RAM", template = "CTD_TPL_BLUE_CRAM", crates = 9, mass = 1500, subcat = "ANTI-AIR SHORT RANGE" },
    { name = "M6 LINEBACKER", template = "CTD_TPL_BLUE_LINEBACKER", crates = 8, mass = 1500, subcat = "ANTI-AIR SHORT RANGE" },
    { name = "VULCAN M163", template = "CTD_TPL_BLUE_VULCAN", crates = 5, mass = 1200, subcat = "ANTI-AIR SHORT RANGE" },
    { name = "GEPARD", template = "CTD_TPL_BLUE_GEPARD", crates = 6, mass = 1500, subcat = "ANTI-AIR SHORT RANGE" },
    { name = "ZU-23 AA GUN", template = "CTD_TPL_BLUE_ZU23", crates = 3, mass = 800, subcat = "ANTI-AIR SHORT RANGE" },
    { name = "M1097 AVENGER", template = "CTD_TPL_BLUE_AVENGER", crates = 4, mass = 1200, subcat = "ANTI-AIR SHORT RANGE" },

    { name = "NASAMS 2 CP", template = "CTD_TPL_BLUE_NASAMS_C2", crates = 6, mass = 1500, subcat = "ANTI-AIR LONG RANGE" },
    { name = "NASAMS LN B", template = "CTD_TPL_BLUE_NASAMS_LNB", crates = 8, mass = 1500, subcat = "ANTI-AIR LONG RANGE" },
    { name = "NASAMS LN C", template = "CTD_TPL_BLUE_NASAMS_LNC", crates = 9, mass = 1500, subcat = "ANTI-AIR LONG RANGE" },
    { name = "NASAMS RADAR", template = "CTD_TPL_BLUE_NASAMS_RADAR", crates = 6, mass = 1500, subcat = "ANTI-AIR LONG RANGE" },
    { name = "ROLAND ADS", template = "CTD_TPL_BLUE_ROLAND", crates = 8, mass = 1500, subcat = "ANTI-AIR LONG RANGE" },
    { name = "ROLAND RADAR", template = "CTD_TPL_BLUE_ROLAND_RADAR", crates = 6, mass = 1500, subcat = "ANTI-AIR LONG RANGE" },
    { name = "HAWK SITE", template = "CTD_TPL_BLUE_HAWK", crates = 6, mass = 1500, subcat = "ANTI-AIR LONG RANGE" },

    { name = "L118", template = "CTD_TPL_BLUE_L118", crates = 7, mass = 1500, subcat = "ARTILLERY" },
    { name = "T155 FIRTINA", template = "CTD_TPL_BLUE_FIRTINA", crates = 9, mass = 2000, subcat = "ARTILLERY" },
    { name = "M109 PALADIN", template = "CTD_TPL_BLUE_M109", crates = 8, mass = 1500, subcat = "ARTILLERY" },

    { name = "M939 SUPPORT TRUCK", template = "CTD_TPL_BLUE_AMMO", crates = 4, mass = 1000, subcat = "SUPPORT AND SUPPLIES" },
    { name = "M1083 SUPPORT TRUCK", template = "CTD_TPL_BLUE_M1083", crates = 4, mass = 1000, subcat = "SUPPORT AND SUPPLIES" },
    { name = "M978 FUEL TANKER", template = "CTD_TPL_BLUE_FUEL", crates = 4, mass = 1500, subcat = "SUPPORT AND SUPPLIES" },
  },

  -- Construction kits. These templates are placeholders: the script replaces them with the real structure.
  kits = {
    farp = { name = "FARP Crate", template = "CTD_TPL_BLUE_FARP_KIT" },
    mash = { name = "MASH Crate", template = "CTD_TPL_BLUE_MASH_KIT" },
    -- Testing build: one crate spawns and one crate builds the outpost. The real kit is 4.
    outpost = { name = "OUTPOST", template = "CTD_TPL_BLUE_OUTPOST_KIT", crates = 1, mass = 800 },
    -- One crate builds one Fat Cow. Get Crates loads that one crate into the CTLD hold, not the Chinook cargo bay.
    -- A utility helicopter can repeat that until `aboard` crates are loaded, even when its normal crate limit is 1.
    -- The build waits 20 seconds. The tent is `ahead` meters in front of the aircraft.
    -- The invisible pad is only `padSide` meters to the right, so the F10 icon is not under the player.
    uhRepair = {
      name = "Fatcow Crate", template = "CTD_TPL_BLUE_UHREPAIR_KIT", crates = 1, mass = 300,
      aboard = 3, lifetime = 1800, buildSeconds = 20, ahead = 25, padSide = 10,
    },
    -- One physical general-supply crate. Returned at a FARP tent it adds `worth` to that FARP's count.
    -- The logistics menu offers batches of 1, 5, and 10 of these crates. Logistics Centers only.
    -- This template must stay different from the FARP kit. CTLD tells crates apart by template, and Build
    -- must not turn a general-supply drop into a new FARP.
    generalSupply = { name = "General supply", template = "CTD_TPL_BLUE_SUPPLY", worth = 5, batches = { 1, 5, 10 }, mass = 400 },
  },

  -- Troops weigh 100 kg each (wiki). Internal crate counts are the wiki "Carry Capacity" table.
  -- Only small crates load internally. A Humvee is 4 crates, so a Chinook (6) can haul one in a single trip.
  -- Huey and Black Hawk hold 1, the Hip holds 2, the Hind holds 1. Sling load is a separate single crate.
  -- Fatcow crates are the exception. Any of these helicopters can hold 3, loaded one at a time.
  troopWeight = 100,
  airframes = {
    ["Mi-8MTV2"] = { crates = true, troops = true, cratelimit = 2, trooplimit = 12, length = 15, maxweight = 4000, csar = 12 },
    ["Mi-8MT"] = { crates = true, troops = true, cratelimit = 2, trooplimit = 12, length = 15, maxweight = 4000, csar = 12 },
    ["Mi-24P"] = { crates = true, troops = true, cratelimit = 1, trooplimit = 6, length = 18, maxweight = 1500, csar = 6 },
    ["UH-1H"] = { crates = true, troops = true, cratelimit = 1, trooplimit = 6, length = 15, maxweight = 1200, csar = 6 },
    ["UH-60L"] = { crates = true, troops = true, cratelimit = 1, trooplimit = 10, length = 16, maxweight = 3500, csar = 10 },
    ["CH-47Fbl1"] = { crates = true, troops = true, cratelimit = 6, trooplimit = 15, length = 20, maxweight = 10000, csar = 20 },
    ["SA342M"] = { crates = false, troops = true, cratelimit = 0, trooplimit = 2, length = 12, maxweight = 400, csar = 2 },
    ["SA342L"] = { crates = false, troops = true, cratelimit = 0, trooplimit = 2, length = 12, maxweight = 400, csar = 2 },
    ["SA342Mistral"] = { crates = false, troops = true, cratelimit = 0, trooplimit = 2, length = 12, maxweight = 400, csar = 2 },
    ["SA342Minigun"] = { crates = false, troops = true, cratelimit = 0, trooplimit = 1, length = 12, maxweight = 400, csar = 2 },
    ["OH58D"] = { crates = false, troops = true, cratelimit = 0, trooplimit = 2, length = 14, maxweight = 400, csar = 2 },
    ["OH-6A"] = { crates = false, troops = true, cratelimit = 0, trooplimit = 4, length = 7, maxweight = 550, csar = 4 },
    ["AH-64D_BLK_II"] = { crates = false, troops = false, cratelimit = 0, trooplimit = 0, length = 17, maxweight = 200, csar = 2 },
    ["Ka-50"] = { crates = false, troops = false, cratelimit = 0, trooplimit = 0, length = 15, maxweight = 200, csar = 2 },
    ["Ka-50_3"] = { crates = false, troops = false, cratelimit = 0, trooplimit = 0, length = 15, maxweight = 200, csar = 2 },
    -- Fixed wing stays in the crate list. FARPs do not stock it, so it cannot dynamic-spawn there.
    ["C-130J-30"] = { crates = true, troops = true, cratelimit = 22, trooplimit = 30, length = 35, maxweight = 21500, csar = 30, fixedWing = true },
  },
}

-- Optional overrides: define CTD_CONFIG_OVERRIDES in a DO SCRIPT trigger that runs before thunderdome.lua.
local function merge(into, from)
  for k, v in pairs(from) do
    if type(v) == "table" and type(into[k]) == "table" and #v == 0 then
      merge(into[k], v)
    else
      into[k] = v
    end
  end
end
if type(CTD_CONFIG_OVERRIDES) == "table" then merge(CTD.config, CTD_CONFIG_OVERRIDES) end

return CTD.config
