local NM = 1852

local function setup()
  local w = T.fresh()
  w.airbases = {
    { name = "Bassel Al-Assad", point = { x = 0, y = 0 }, kind = "airdrome", coalition = "blue" },
    { name = "Aleppo", point = { x = 200000, y = 0 }, kind = "airdrome", coalition = "red" },
    { name = "Hama", point = { x = 0, y = 150000 }, kind = "airdrome", coalition = "neutral" },
  }
  CTD.logistics.register("LC Bassel", { x = 500, y = 0 }, { lc = true, airbase = "Bassel Al-Assad" })
  CTD.logistics.register("CTD_FARP_ALPHA", { x = 40000, y = 0 })
  return w
end

T.test("a new FARP warehouse starts empty and a later launch keeps delivered fuel and Hellfires", function()
  T.fresh()
  local stock, fresh = CTD.logistics.ensurePadStock("FARP COPPERHEAD")
  T.ok(fresh)
  T.eq(stock.fuelKg, 0)
  T.eq(stock.missiles["weapons.missiles.AGM_114K"], nil)
  stock.fuelKg = 2500
  stock.missiles["weapons.missiles.AGM_114K"] = 8
  local again, second = CTD.logistics.ensurePadStock("FARP COPPERHEAD")
  T.ok(not second)
  T.eq(again.fuelKg, 2500)
  T.eq(again.missiles["weapons.missiles.AGM_114K"], 8)

  CTD.state.farps["LC Bassel"] = { name = "LC Bassel", lc = true }
  local written = {}
  CTD.dcs.farpPads = function() return { "FARP COPPERHEAD", "LC Bassel" } end
  CTD.dcs.writePadStock = function(name, pad) written[name] = pad.fuelKg end
  CTD.dcs.restockPad = function(name) written[name .. "-shelf"] = true end
  CTD.logistics.syncPads()
  T.eq(written["FARP COPPERHEAD"], 2500)
  T.eq(written["LC Bassel"], nil)
  T.eq(written["FARP COPPERHEAD-shelf"], true)

  CTD.logistics.padHold["FARP COPPERHEAD"] = -1
  CTD.dcs.readPadStock = function()
    return {
      fuelKg = 1800,
      missiles = { ["weapons.missiles.AGM_114K"] = 6 },
    }
  end
  CTD.logistics.capturePads()
  T.eq(CTD.state.padStock["FARP COPPERHEAD"].fuelKg, 1800)
  T.eq(CTD.state.padStock["FARP COPPERHEAD"].missiles["weapons.missiles.AGM_114K"], 6)
  T.eq(CTD.state.padStock["LC Bassel"], nil)
end)

T.test("saved FARP fuel and missiles are zeroed once, then a delivery stays", function()
  T.fresh()
  CTD.state.farps["FARP MUSTANG"] = {
    name = "FARP MUSTANG", x = 0, y = 0, coalition = "blue", built = true,
    liquids = { [0] = 10000 },
    ammoItems = { ["weapons.missiles.AGM_114K"] = 40 },
  }
  CTD.state.farps["LC Bassel"] = {
    name = "LC Bassel", lc = true, liquids = { [0] = 10000 },
  }
  CTD.state.padStock["FARP MUSTANG"] = {
    fuelKg = 10000,
    missiles = { ["weapons.missiles.AGM_114K"] = 40, ["weapons.missiles.AGM_114"] = 2 },
    granted = true,
  }
  CTD.logistics.clearCarriedStock()
  T.eq(CTD.state.padStock["FARP MUSTANG"], nil)
  T.eq(CTD.state.farps["FARP MUSTANG"].liquids, nil)
  T.eq(CTD.state.farps["LC Bassel"].liquids[0], 10000)
  T.eq(CTD.state.warehouseReset, 1)
  T.eq(CTD.state.warehouseWipe["weapons.missiles.AGM_114K"], 0)
  T.eq(CTD.state.warehouseWipe["weapons.missiles.AGM_114"], 0)
  T.eq(CTD.state.warehouseWipe["weapons.missiles.Vikhr_M"], 0)

  local written = {}
  CTD.dcs.writePadStock = function(name, stock) written[name] = stock end
  CTD.dcs.restockPad = function() end
  CTD.dcs.farpPads = function() return { "FARP MUSTANG" } end
  CTD.logistics.syncPads()
  T.eq(written["FARP MUSTANG"].fuelKg, 0)
  T.eq(written["FARP MUSTANG"].missiles["weapons.missiles.AGM_114K"], 0)
  T.eq(written["FARP MUSTANG"].missiles["weapons.missiles.Vikhr_M"], 0)

  CTD.state.warehouseWipe = nil
  CTD.state.padStock["FARP MUSTANG"].fuelKg = 800
  CTD.state.padStock["FARP MUSTANG"].missiles["weapons.missiles.AGM_114K"] = 4
  CTD.logistics.clearCarriedStock()
  T.eq(CTD.state.padStock["FARP MUSTANG"].fuelKg, 800)
  T.eq(CTD.state.padStock["FARP MUSTANG"].missiles["weapons.missiles.AGM_114K"], 4)
  CTD.logistics.syncPads()
  T.eq(written["FARP MUSTANG"].fuelKg, 800)
  T.eq(written["FARP MUSTANG"].missiles["weapons.missiles.AGM_114K"], 4)
  T.eq(written["FARP MUSTANG"].missiles["weapons.missiles.Vikhr_M"], nil)
end)

T.test("a save that already kept the default 100s loses those counts once and keeps its fuel", function()
  T.fresh()
  CTD.state.warehouseReset = 1
  CTD.state.padStock["FARP OUTLAW"] = {
    fuelKg = 2500, granted = true,
    missiles = { ["weapons.missiles.AGM_114K"] = 100, ["weapons.missiles.9M120"] = 100 },
  }
  CTD.state.farps["FARP OUTLAW"] = {
    name = "FARP OUTLAW", ammoItems = { ["weapons.missiles.AGM_114K"] = 100 },
  }
  CTD.logistics.clearCarriedStock()
  T.eq(CTD.state.padStock["FARP OUTLAW"].fuelKg, 2500)
  T.eq(next(CTD.state.padStock["FARP OUTLAW"].missiles), nil)
  T.eq(CTD.state.farps["FARP OUTLAW"].ammoItems, nil)
  CTD.state.padStock["FARP OUTLAW"].missiles["weapons.missiles.AGM_114K"] = 6
  CTD.logistics.clearCarriedStock()
  T.eq(CTD.state.padStock["FARP OUTLAW"].missiles["weapons.missiles.AGM_114K"], 6)
end)

T.test("a delivery to a player FARP the static list does not return is saved and written back after a restart", function()
  T.fresh()
  CTD.state.warehouseReset = 1
  CTD.state.a2gDefaultCleared = true
  CTD.state.farps["FARP WARHORSE"] = { name = "FARP WARHORSE", x = 1000, y = 2000, built = true, crates = 0 }
  CTD.state.farps["LC Bassel"] = { name = "LC Bassel", x = 0, y = 0, lc = true, built = true }
  CTD.state.farps["static1-5 tent"] = { name = "static1-5 tent", x = 5000, y = 0, editor = true }
  -- In DCS a FARP pad is an airbase. coalition.getStaticObjects leaves it out.
  CTD.dcs.farpPads = function() return {} end
  local writes = {}
  CTD.dcs.writePadStock = function(name, stock) writes[#writes + 1] = { name = name, stock = stock } return true end
  CTD.dcs.restockPad = function() end
  local live = { fuelKg = 0, missiles = {} }
  CTD.dcs.readPadStock = function(name) if name == "FARP WARHORSE" then return live end end

  T.eq(table.concat(CTD.logistics.limitedPads(), ","), "FARP WARHORSE", "player pad found by its record, not the LC or the editor tent")
  CTD.logistics.syncPads()
  T.eq(writes[1].name, "FARP WARHORSE")
  T.eq(writes[1].stock.fuelKg, 0, "a fresh FARP starts empty")
  T.ok(CTD.logistics.padHold["FARP WARHORSE"], "the launch write starts the read-back hold")

  live = { fuelKg = 4000, missiles = {
    ["weapons.missiles.AGM_114K"] = 32, ["weapons.missiles.AGM_114L"] = 32, ["weapons.missiles.Vikhr_M"] = 24,
  } }
  CTD.logistics.padHold["FARP WARHORSE"] = -1
  CTD.logistics.captureStocks()
  local saved = CTD.state.padStock["FARP WARHORSE"]
  T.eq(saved.fuelKg, 4000)
  T.eq(saved.missiles["weapons.missiles.AGM_114K"], 32)
  T.eq(saved.missiles["weapons.missiles.Vikhr_M"], 24)
  T.eq(CTD.state.farps["FARP WARHORSE"].liquids[0], 4000)

  local state = {}
  CTD.world.describeFarps(state)
  T.eq(state.pads["FARP WARHORSE"], 4000, "the campaign file gets the delivered fuel")

  -- Next launch: the same save, a fresh session.
  local campaign = CTD.util.deserialize(CTD.util.serialize(CTD.state))
  T.fresh()
  for k, v in pairs(campaign) do CTD.state[k] = v end
  CTD.dcs.farpPads = function() return {} end
  writes = {}
  CTD.dcs.writePadStock = function(name, stock) writes[#writes + 1] = { name = name, stock = stock } return true end
  CTD.dcs.restockPad = function() end
  CTD.logistics.clearCarriedStock()
  CTD.logistics.syncPads()
  T.eq(writes[1].name, "FARP WARHORSE")
  T.eq(writes[1].stock.fuelKg, 4000)
  T.eq(writes[1].stock.missiles["weapons.missiles.AGM_114K"], 32)
  T.eq(writes[1].stock.missiles["weapons.missiles.AGM_114L"], 32)
  T.eq(writes[1].stock.missiles["weapons.missiles.Vikhr_M"], 24)
end)

T.test("a retired pad name is not written or read", function()
  T.fresh()
  CTD.state.farps["FARP GHOST"] = { name = "FARP GHOST", built = true }
  CTD.state.retiredPads = { ["FARP GHOST"] = true, ["FARP OLD"] = true }
  CTD.dcs.farpPads = function() return { "FARP OLD" } end
  T.eq(#CTD.logistics.limitedPads(), 0)
end)

T.test("a pad that has not been written yet is not read back, so the default 100 is not saved", function()
  T.fresh()
  CTD.state.padStock["FARP OUTLAW"] = { fuelKg = 0, missiles = {}, granted = true }
  CTD.dcs.farpPads = function() return { "FARP OUTLAW" } end
  CTD.dcs.readPadStock = function()
    return { fuelKg = 0, missiles = { ["weapons.missiles.AGM_114K"] = 100 } }
  end
  CTD.logistics.capturePads()
  T.eq(next(CTD.state.padStock["FARP OUTLAW"].missiles), nil)
  CTD.logistics.padHold["FARP OUTLAW"] = -1
  CTD.logistics.capturePads()
  T.eq(CTD.state.padStock["FARP OUTLAW"].missiles["weapons.missiles.AGM_114K"], 100)
end)

T.test("seeding a pad from the mission file writes only air-to-ground missiles", function()
  T.fresh()
  local saved = CTD.dcs
  local savedWorld = world
  world = { event = setmetatable({}, { __index = function() return 0 end }) }
  dofile("src/ctd/dcs.lua")
  world = savedWorld
  local seed = CTD.dcs.seedFarpSupplies
  CTD.dcs = saved
  ENUMS = { Storage = { weapons = {
    missiles = { AGM_114K = "weapons.missiles.AGM_114K", AGR_20A = "weapons.missiles.AGR_20A", AIM_9X = "weapons.missiles.AIM_9X" },
    bombs = { MK82 = "weapons.bombs.Mk_82" },
    nurs = { HYDRA = "weapons.nurs.HYDRA_70_M151" },
  } } }
  local written = {}
  seed({ setItem = function(_, item, count) written[item] = count end }, { missiles = { ["weapons.missiles.AGM_114K"] = 4 } })
  ENUMS = nil
  T.eq(written["weapons.missiles.AGM_114K"], 4)
  T.eq(written["weapons.missiles.AGR_20A"], 0, "APKWS is limited")
  T.eq(written["weapons.missiles.AIM_9X"], nil)
  T.eq(written["weapons.bombs.Mk_82"], nil)
  T.eq(written["weapons.nurs.HYDRA_70_M151"], nil)
end)

T.test("seeding a pad built this session fills the shelf and sets air-to-ground missiles to the saved amount or zero", function()
  T.fresh()
  local saved = CTD.dcs
  local savedWorld = world
  world = { event = setmetatable({}, { __index = function() return 0 end }) }
  dofile("src/ctd/dcs.lua")
  world = savedWorld
  local seed = CTD.dcs.seedFarpSupplies
  CTD.dcs = saved
  ENUMS = { Storage = { weapons = {
    missiles = { AGM_114K = "weapons.missiles.AGM_114K", AIM_9X = "weapons.missiles.AIM_9X" },
    bombs = { MK82 = "weapons.bombs.Mk_82" },
    nurs = { HYDRA = "weapons.nurs.HYDRA_70_M151" },
  } } }
  local written = {}
  seed({ setItem = function(_, item, count) written[item] = count end }, { missiles = { ["weapons.missiles.AGM_114K"] = 4 } }, true)
  ENUMS = nil
  T.eq(written["weapons.missiles.AGM_114K"], 4)
  T.eq(written["weapons.missiles.AIM_9X"], 10000)
  T.eq(written["weapons.bombs.Mk_82"], 10000)
  T.eq(written["weapons.nurs.HYDRA_70_M151"], 10000)
end)

T.test("FARP Mustang keeps the Humvee east of the tent and deletes the extra", function()
  local w = setup()
  local farp = { name = "FARP MUSTANG", x = 1000, y = 2000, coalition = "blue", built = true }
  CTD.state.farps["FARP MUSTANG"] = farp
  w.statics.tent = { alive = true, point = { x = 1000, y = 1930 }, typeName = "FARP Tent", display = "FARP Tent" }
  local units = {
    { name = "FARP MUSTANG Humvee", typeName = "Hummer", pos = { x = 1000, y = 1955 }, alive = true },
    { name = "FARP 01 Humvee", typeName = "Hummer", pos = { x = 1000, y = 1900 }, alive = true },
    { name = "CTD_TPL_BLUE_HMMWV_JTAC#001", typeName = "Hummer", pos = { x = 1000, y = 1940 }, alive = true },
  }
  local destroyed = {}
  CTD.dcs.groundUnitsInRadius = function()
    local out = {}
    for _, unit in ipairs(units) do
      if unit.alive then out[#out + 1] = { name = unit.name, typeName = unit.typeName, pos = unit.pos } end
    end
    return out
  end
  CTD.dcs.destroyNamed = function(name)
    destroyed[name] = true
    for _, unit in ipairs(units) do if unit.name == name then unit.alive = false end end
  end
  CTD.dcs.destroyUnit = function(name) destroyed[name] = true end
  CTD.dcs.objectExists = function(name)
    for _, unit in ipairs(units) do if unit.name == name and unit.alive then return true end end
    return false
  end
  local spawned = {}
  CTD.dcs.spawnVehicle = function(name) spawned[name] = true end
  local spot = CTD.logistics.humveePoint(farp)
  T.eq(spot.y, 1955)
  CTD.logistics.oneHumvee(farp)
  T.eq(destroyed["FARP 01 Humvee"], true)
  T.eq(destroyed["FARP MUSTANG Humvee"], nil)
  T.eq(destroyed["CTD_TPL_BLUE_HMMWV_JTAC#001"], nil)
  T.eq(spawned["FARP MUSTANG Humvee"], nil)
  T.ok(not CTD.logistics.isServiceHumvee({ name = "CTD_TPL_BLUE_HMMWV_JTAC#001", typeName = "Hummer" }))
end)

T.test("a new FARP starts with no crates and general supply is worth five", function()
  setup()
  T.eq(CTD.state.farps.CTD_FARP_ALPHA.crates, 0)
  T.eq(CTD.logistics.crateWorth("General supply x10"), 5)
  T.eq(CTD.logistics.crateWorth("Humvee TOW"), 1)
  T.ok(not CTD.logistics.takeCrates(CTD.state.farps.CTD_FARP_ALPHA, 1))
end)

T.test("FARP stock is consumed and refilled up to the cap", function()
  setup()
  local farp = CTD.state.farps.CTD_FARP_ALPHA
  farp.crates = 40
  T.ok(CTD.logistics.takeCrates(farp, 10))
  T.eq(farp.crates, 30)
  T.ok(not CTD.logistics.takeCrates(farp, 1000), "cannot take more than stock")
  local added = CTD.logistics.returnCrates(farp, 1000)
  T.eq(farp.crates, CTD.config.farp.maxCrates)
  T.eq(added, CTD.config.farp.maxCrates - 30)
end)

T.test("Logistics Centers have unlimited crates", function()
  setup()
  local lc = CTD.state.farps["LC Bassel"]
  T.ok(CTD.logistics.hasUnlimitedCrates(lc))
  T.ok(CTD.logistics.takeCrates(lc, 100000))
end)

T.test("editor pads take two different bank names and keep a crate count", function()
  local w = setup()
  local random = math.random
  math.random = function() return 1 end
  w.statics["static1-4"] = { alive = true, point = { x = 40763, y = 9580 }, typeName = "FARP" }
  w.statics["static1-4 tent"] = { alive = true, point = { x = 40763, y = 9510 }, typeName = "FARP Tent" }
  w.statics["static1-5"] = { alive = true, point = { x = 46469, y = 6473 }, typeName = "FARP" }
  w.statics["static1-5 tent"] = { alive = true, point = { x = 46469, y = 6403 }, typeName = "FARP Tent" }
  CTD.logistics.discoverEditorPads()
  math.random = random
  local first = CTD.state.farps["static1-4"]
  local second = CTD.state.farps["static1-5"]
  T.eq(first.label, "FARP COPPERHEAD")
  T.eq(second.label, "FARP RATTLESNAKE")
  T.eq(second.crates, 0)
  T.eq(CTD.logistics.mapLabelText(second), "FARP RATTLESNAKE\nCrates: 0")
  CTD.logistics.refreshMapLabels()
  local label = w.drawings["farp-stock-static1-5"]
  T.eq(label.text, "FARP RATTLESNAKE\nCrates: 0")
  T.eq(label.side, "blue")
  T.eq(label.fontSize, 18)
  local markId = label.markId
  second.crates = 74
  CTD.logistics.refreshMapLabels()
  T.eq(w.drawings["farp-stock-static1-5"].text, "FARP RATTLESNAKE\nCrates: 74")
  T.eq(w.drawings["farp-stock-static1-5"].markId, markId)
  CTD.state.farps["static1-4"] = nil
  math.random = function() return 1 end
  T.eq(CTD.logistics.pickFarpName(), "FARP COPPERHEAD")
  math.random = random
  CTD.logistics.spawnBuilt()
  for _, name in ipairs(w.farpsSpawned) do T.ok(name ~= "static1-4" and name ~= "static1-5") end
end)

T.test("the repair kit tent is not labeled as a FARP and leaves the map", function()
  local w = setup()
  w.statics["CTD_TPL_BLUE_UHREPAIR_KIT-1"] = { alive = true, point = { x = 1, y = 2 }, typeName = "FARP Tent" }
  w.drawings["farp-stock-CTD_TPL_BLUE_UHREPAIR_KIT-1"] = { text = "FARP MUSTANG" }
  CTD.state.farps["CTD_TPL_BLUE_UHREPAIR_KIT-1"] = {
    name = "CTD_TPL_BLUE_UHREPAIR_KIT-1", label = "FARP MUSTANG", editor = true, x = 1, y = 2,
  }
  CTD.state.farps["FARP MUSTANG"] = { name = "FARP MUSTANG", label = "FARP MUSTANG", x = 90000, y = 0, built = true }
  CTD.state.world = {
    objects = { { name = "CTD_TPL_BLUE_UHREPAIR_KIT-1" }, { name = "FARP MUSTANG" } },
    baseline = { ["CTD_TPL_BLUE_UHREPAIR_KIT-1"] = true },
    seen = {},
  }
  CTD.logistics.hideRepairKit()
  CTD.logistics.discoverEditorPads()
  T.eq(CTD.state.farps["CTD_TPL_BLUE_UHREPAIR_KIT-1"], nil)
  T.eq(CTD.state.farps["FARP MUSTANG"].label, "FARP MUSTANG")
  T.ok(not w.statics["CTD_TPL_BLUE_UHREPAIR_KIT-1"].alive)
  T.eq(w.drawings["farp-stock-CTD_TPL_BLUE_UHREPAIR_KIT-1"], nil)
  T.ok(CTD.state.world.seen["CTD_TPL_BLUE_UHREPAIR_KIT-1"])
  T.ok(CTD.world.excluded("CTD_TPL_BLUE_UHREPAIR_KIT-1"))
  T.ok(not CTD.world.excluded("CTD_TPL_BLUE_UHREPAIR_KIT#001"))
  T.ok(not CTD.logistics.isTent({ name = "CTD_TPL_BLUE_UHREPAIR_KIT-1", typeName = "FARP Tent" }))
end)

T.test("an editor tent shows crates at startup, limits pulls, and gets one Humvee", function()
  local w = setup()
  w.statics.tent = { alive = true, point = { x = 80000, y = 1000 }, typeName = "FARP Tent" }
  table.insert(w.airbases, { name = "static-pad", point = { x = 80040, y = 1000 }, kind = "helipad", coalition = "blue" })
  local spawned = {}
  local fueled = {}
  CTD.dcs.objectExists = function(name) return spawned[name] ~= nil end
  CTD.dcs.spawnVehicle = function(name, typeName) spawned[name] = typeName end
  CTD.dcs.writePadStock = function(name, stock) fueled[name] = stock.fuelKg end
  CTD.logistics.discoverEditorPads()
  local farp
  for _, f in pairs(CTD.state.farps) do
    if f.editor and f.x == 80000 then farp = f end
  end
  T.eq(farp.crates, 0)
  T.ok(string.find(CTD.logistics.mapLabelText(farp), "Crates: 0", 1, true) ~= nil)
  CTD.logistics.equipEditorFarps()
  CTD.logistics.equipEditorFarps()
  T.eq(spawned[farp.name .. " Humvee"], "Hummer")
  T.eq(fueled["static-pad"], 0)
  local n = 0
  for _ in pairs(spawned) do n = n + 1 end
  T.eq(n, 1)

  dofile("src/ctd/ctld.lua")
  ZONE = { FindByName = function() return nil end }
  ZONE_RADIUS = { New = function() end }
  CTLD = { CargoZoneType = { LOAD = "load" } }
  SMOKECOLOR = { Blue = 1 }
  local zones = {}
  local inst = {
    AddCTLDZone = function(_, name) zones[#zones + 1] = name end,
    _SendMessage = function(_, text) end,
  }
  CTD.ctld.instance = inst
  T.eq(CTD.ctld.addFarpZone(farp), true)
  T.eq(#zones, 1)
  T.eq(CTD.ctld.addFarpZone(farp), true)
  T.eq(#zones, 1)
  CTD.ctld.installHooks(inst)
  local unit = { GetVec2 = function() return { x = 80005, y = 1005 } end }
  local cargo = { GetName = function() return "Avenger" end, GetCratesNeeded = function() return 1 end }
  T.eq(inst:CanGetCrates({}, unit, cargo, 1), false)
  T.eq(farp.crates, 0)
  farp.crates = 25
  T.eq(inst:CanGetCrates({}, unit, cargo, 1), true)
  T.eq(farp.crates, 24)
  T.eq(inst:CanGetCrates({}, unit, cargo, 30), false)
  T.eq(farp.crates, 24)
end)

T.test("the load circle sits on the FARP tent, not the pad", function()
  local w = setup()
  dofile("src/ctd/ctld.lua")
  local farp = CTD.state.farps.CTD_FARP_ALPHA
  w.statics.pad = { alive = true, point = { x = farp.x, y = farp.y }, typeName = "FARP" }
  w.statics.fuel = { alive = true, point = { x = farp.x + 70, y = farp.y }, typeName = "FARP Fuel Depot" }
  w.statics.tent = { alive = true, point = { x = farp.x, y = farp.y - 70 }, typeName = "FARP Tent" }
  local points, atTent = CTD.ctld.tentPoints(farp)
  T.eq(atTent, true)
  T.eq(#points, 1)
  T.eq(points[1].y, farp.y - 70)
end)

T.test("a repair kit tent cannot take the load circle from a real FARP tent", function()
  local w = setup()
  dofile("src/ctd/ctld.lua")
  local farp = CTD.state.farps.CTD_FARP_ALPHA
  w.statics["FARP MUSTANG Tent"] = { alive = true, point = { x = farp.x, y = farp.y - 70 }, typeName = "FARP Tent" }
  w.statics["CTD_TPL_BLUE_UHREPAIR_KIT-1"] = { alive = true, point = { x = farp.x + 40, y = farp.y }, typeName = "FARP Tent" }
  w.statics["MASH 01 tent"] = { alive = true, point = { x = farp.x, y = farp.y + 30 }, typeName = "Tent04", display = "M92_Tent04" }
  w.statics.fuel = { alive = true, point = { x = farp.x + 75, y = farp.y }, typeName = "FARP Fuel Depot" }
  local points, atTent = CTD.ctld.tentPoints(farp)
  T.eq(atTent, true)
  T.eq(#points, 1)
  T.eq(points[1].y, farp.y - 70)
  T.eq(CTD.ctld.zoneRadius(farp), 150)
  T.eq(CTD.ctld.zoneRadius(CTD.state.farps["LC Bassel"]), 500)
  w.statics["FARP MUSTANG Tent"].alive = false
  points, atTent = CTD.ctld.tentPoints(farp)
  T.eq(atTent, false)
  T.eq(points[1].x, farp.x)
  T.eq(points[1].y, farp.y)
  w.statics["FARP MUSTANG Tent"].alive = true
  CTD.state.farps["FARP MUSTANG"] = { name = "FARP MUSTANG", label = "FARP MUSTANG", x = 90000, y = 0, built = true }
  CTD.logistics.hideRepairKit()
  T.ok(w.statics["FARP MUSTANG Tent"].alive)
  T.ok(w.statics["MASH 01 tent"].alive)
  T.ok(w.statics.fuel.alive)
  T.ok(not w.statics["CTD_TPL_BLUE_UHREPAIR_KIT-1"].alive)
  T.eq(CTD.state.farps["FARP MUSTANG"].label, "FARP MUSTANG")
  T.ok(not CTD.world.excluded("CTD_TPL_BLUE_UHREPAIR_KIT#001"))
end)

T.test("Return crates to tent is on the CTLD menu", function()
  T.fresh()
  dofile("src/ctd/ctld.lua")
  T.eq(CTD.config.testVehicleCrates, 1)
  local added = {}
  MENU_GROUP_COMMAND = { New = function(_, _, label, parent)
    table.insert(added, { label = label, parent = parent })
    return { Refresh = function() end }
  end }
  local group = {}
  local unit = { GetGroup = function() return group end, GetVec2 = function() return { x = 10, y = 10 } end }
  UNIT = { FindByName = function(_, name) if name == "Heli-1" then return unit end end }
  local inst = { CtldUnits = { ["Heli-1"] = "Heli-1" }, CrateDistance = 50 }
  function inst:_RefreshF10Menus()
    group.CTLDTopmenu = group.CTLDTopmenu or { name = "top" }
    group.MyTopCratesMenu = group.MyTopCratesMenu or { name = "crates" }
  end
  local removed = 0
  function inst:_RemoveCratesNearby()
    removed = removed + 1
    T.eq(inst.CrateDistance, CTD.config.farp.loadRadius)
  end
  CTD.ctld.installMenus(inst)
  inst:_RefreshF10Menus()
  inst:_RefreshF10Menus()
  T.eq(#added, 6)
  T.eq(added[1].label, "Show logistics zones")
  T.eq(added[1].parent.name, "top")
  T.eq(added[2].label, "Return crates to tent")
  T.eq(added[3].label, "Decommission FARP")
  T.eq(added[4].parent.name, "crates")
  T.eq(added[5].label, "Return crates to tent")
  T.eq(added[6].label, "Decommission FARP")
  CTD.ctld.instance = { _SendMessage = function() end }
  CTD.ctld.returnCratesToTent(inst, group, unit)
  T.eq(removed, 0)
  CTD.logistics.register("static1-5", { x = 10, y = 10 }, { editor = true, label = "FARP BRAVO" })
  CTD.ctld.returnCratesToTent(inst, group, unit)
  T.eq(removed, 1)
  T.eq(inst.CrateDistance, 50)
  MENU_GROUP_COMMAND = nil
  UNIT = nil
  CTD.ctld.instance = nil
end)

T.test("show logistics zones draws a circle and leaves the crate count", function()
  local w = setup()
  dofile("src/ctd/ctld.lua")
  local farp = CTD.logistics.register("FARP MUSTANG", { x = 80000, y = 0 }, { label = "FARP MUSTANG", crates = 4 })
  farp.loadPoints = { { x = 80000, y = -70 } }
  CTD.logistics.refreshMapLabels()
  T.ok(CTD.ctld.showLoadZones({}) >= 1)
  T.eq(w.drawings["rh-load-FARP MUSTANG-1"].text, "Load")
  T.eq(w.drawings["farp-stock-FARP MUSTANG"].text, "FARP MUSTANG\nCrates: 4")
  w.advance(60)
  T.eq(w.drawings["rh-load-FARP MUSTANG-1"], nil)
  T.eq(w.drawings["farp-stock-FARP MUSTANG"].text, "FARP MUSTANG\nCrates: 4")
end)

T.test("a saved FARP and the Bassel logistics center get a zone and a crate label", function()
  local w = setup()
  dofile("src/ctd/ctld.lua")
  local old = CTD.logistics.register("static1-4", { x = 90000, y = 0 }, { editor = true, label = "FARP Tent", crates = 12 })
  old.loadZoneReady = true
  local lc = CTD.state.farps["LC Bassel"]
  lc.loadZoneReady = true
  CTD.logistics.assignFarpNames()
  T.ok(CTD.logistics.isBankName(old.label))
  T.eq(old.loadZoneReady, nil)
  T.ok(not CTD.logistics.isBankName(lc.label))
  CTD.logistics.refreshMapLabels()
  T.eq(w.drawings["farp-stock-static1-4"].text, old.label .. "\nCrates: 12")
  T.eq(w.drawings["farp-stock-LC Bassel"].text, "LC Bassel\nCrates: unlimited")
  local created = {}
  local added = {}
  ZONE = { FindByName = function() return nil end }
  ZONE_RADIUS = { New = function(_, name, _, radius) created[#created + 1] = { name = name, radius = radius } end }
  CTLD = { CargoZoneType = { LOAD = "load" } }
  SMOKECOLOR = { Blue = 1 }
  CTD.ctld.instance = { AddCTLDZone = function(_, name) added[#added + 1] = name end }
  CTD.ctld.zoneReady = {}
  old.loadZoneReady = true
  lc.loadZoneReady = true
  CTD.ctld.ensureFarpZone(lc)
  CTD.ctld.ensureFarpZone(old)
  T.eq(created[1].radius, 500)
  T.eq(created[2].radius, 150)
  T.eq(#added, 2)
  CTD.ctld.ensureFarpZone(lc)
  T.eq(#added, 2)
  CTD.ctld.showLoadZones({})
  T.eq(w.drawings["rh-load-LC Bassel-1"].radius, 500)
  T.eq(w.drawings["rh-load-static1-4-1"].radius, 150)
  ZONE, ZONE_RADIUS, CTLD, SMOKECOLOR = nil, nil, nil, nil
  CTD.ctld.instance = nil
end)

T.test("the Chinook does not load or drop crates through CTLD", function()
  T.fresh()
  dofile("src/ctd/ctld.lua")
  local calls = {}
  local inst = {
    hoverautoloading = true,
    _GetAndLoad = function() calls.get = true end,
    _LoadCratesNearby = function() calls.load = true end,
    _UnloadCrates = function() calls.drop = true end,
    _UnloadSingleCrateSet = function() calls.one = true end,
    _SendMessage = function(_, text) calls.msg = text end,
  }
  CTD.ctld.guardChinook(inst)
  T.eq(inst.hoverautoloading, false)
  local chinook = { GetTypeName = function() return "CH-47Fbl1" end }
  local uh = { GetTypeName = function() return "UH-1H" end }
  T.eq(inst:_GetAndLoad({}, chinook), inst)
  T.eq(inst:_LoadCratesNearby({}, chinook), inst)
  T.eq(inst:_UnloadCrates({}, chinook), inst)
  T.eq(calls.get, nil)
  T.ok(string.find(calls.msg, "cargo menu", 1, true) ~= nil)
  chinook.GetName = function() return "Hook" end
  chinook.InAir = function() return false end
  chinook.GetVec2 = function() return { x = 0, y = 0 } end
  chinook.GetHeading = function() return 0 end
  inst.Loaded_Cargo = { Hook = { Cratesloaded = 1, Cargo = {
    { GetName = function() return "Fatcow Crate" end },
  } } }
  CTD.ctld.instance = inst
  T.eq(inst:_UnloadCrates({}, chinook), inst)
  T.eq(inst.Loaded_Cargo.Hook.Cratesloaded, 0)
  T.eq(calls.drop, nil)
  inst:_GetAndLoad({}, uh)
  inst:_UnloadCrates({}, uh)
  T.eq(calls.get, true)
  T.eq(calls.drop, true)
  CTD.ctld.instance = nil
end)

T.test("Chinook ground crew crates are not CTLD boarded cargo", function()
  T.fresh()
  dofile("src/ctd/ctld.lua")
  CTLD_CARGO = { Enum = { GCLOADABLE = "gc", TROOPS = "troops", VEHICLE = "vehicle" } }
  UNIT = { FindByName = function(_, name)
    if name == "hook" then return { GetTypeName = function() return "CH-47Fbl1" end } end
    if name == "huey" then return { GetTypeName = function() return "UH-1H" end } end
  end }
  local inst = { Loaded_Cargo = {
    hook = { Cratesloaded = 2, Cargo = {
      { ClassName = "DYNAMICCARGO", GetType = function() return "gc" end, GetName = function() return "crate" end },
      { GetType = function() return "troops" end, GetName = function() return "Squad" end },
    } },
    huey = { Cratesloaded = 1, Cargo = {
      { GetType = function() return "vehicle" end, GetName = function() return "Avenger" end },
    } },
  } }
  CTD.ctld.forgetChinookGroundCrewCrates(inst)
  T.eq(#inst.Loaded_Cargo.hook.Cargo, 1)
  T.eq(inst.Loaded_Cargo.hook.Cratesloaded, 0)
  T.eq(#inst.Loaded_Cargo.huey.Cargo, 1)
  UNIT = nil
  CTLD_CARGO = nil
end)

T.test("return crates at the tent finds a FARP whose pad is more than 500 m away", function()
  local w = setup()
  dofile("src/ctd/ctld.lua")
  local farp = CTD.state.farps.CTD_FARP_ALPHA
  w.statics.tent = { alive = true, point = { x = farp.x, y = farp.y + 700 }, typeName = "FARP Tent", name = "CTD_FARP_ALPHA Tent" }
  local removed = 0
  local inst = { CrateDistance = 50, _RemoveCratesNearby = function() removed = removed + 1 end }
  CTD.ctld.instance = { _SendMessage = function() end }
  local unit = { IsAlive = function() return true end, GetVec2 = function() return { x = farp.x + 15, y = farp.y + 700 } end }
  CTD.ctld.returnCratesToTent(inst, nil, unit)
  T.eq(removed, 1)
  T.eq(inst.CrateDistance, 50)
  CTD.ctld.instance = nil
end)

T.test("a built vehicle stays on the crate", function()
  T.fresh()
  dofile("src/ctd/ctld.lua")
  local inst = {}
  CTD.ctld.installHooks(inst)
  local moved = false
  inst:OnAfterCratesBuild(nil, nil, nil, {}, { GetPlayerName = function() return "Hill" end }, {
    GetName = function() return "CTD_TPL_BLUE_HMMWV_TOW#001" end,
    Respawn = function() moved = true end,
    GetVec2 = function() return { x = 5, y = 6 } end,
  })
  T.eq(moved, false)
end)

T.test("a player entering gets the CTLD menu cleared before it is built again", function()
  T.fresh()
  dofile("src/ctd/ctld.lua")
  local reset = {}
  CTD.dcs.resetGroupMenu = function(group, root) reset[#reset + 1] = group.name .. ":" .. root end
  local function heli(name, unitName)
    local unit = { GetName = function() return unitName end, IsPlayer = function() return true end }
    return { name = name, CTLDTopmenu = { stale = true }, GetFirstUnitAlive = function() return unit end }
  end
  local entering, flying = heli("UH-1", "UH-1-1"), heli("UH-2", "UH-2-1")
  local inst = {
    MenusDone = { ["UH-2-1"] = true },
    PilotGroups = { GetSetObjects = function() return { entering, flying } end },
  }
  CTD.ctld.resetEnteringMenus(inst)
  T.eq(#reset, 1)
  T.eq(reset[1], "UH-1:CTLD")
  T.eq(entering.CTLDTopmenu, nil)
  T.ok(flying.CTLDTopmenu ~= nil, "a pilot already flying keeps the menu")
end)

T.test("clicking a troop entry loads one squad without a quantity submenu", function()
  T.fresh()
  dofile("src/ctd/ctld.lua")
  local added, removed = {}, 0
  MENU_GROUP_COMMAND = { New = function(_, group, text, parent, fn, inst, g, u, cargo)
    added[#added + 1] = { text = text, parent = parent, fn = fn, cargo = cargo }
    return {}
  end }
  local subcat = { name = "Anti-Air" }
  local group = { CTLD_TroopMenus = {
    ["Anti-Air (12)"] = { MenuText = "Anti-Air (12)", ParentMenu = subcat, Remove = function() removed = removed + 1 end },
  } }
  local loader = function() end
  local inst = { _LoadTroops = loader, _FindTroopsCargoObject = function(_, item) return { name = item } end }
  CTD.ctld.flattenTroopMenus(inst, group, {})
  T.eq(removed, 1)
  T.eq(#added, 1)
  T.eq(added[1].text, "Anti-Air (12)")
  T.eq(added[1].parent, subcat)
  T.eq(added[1].fn, loader)
  T.eq(added[1].cargo.name, "Anti-Air (12)")
  T.eq(next(group.CTLD_TroopMenus), nil, "MOOSE has no quantity menu left to refill")
  MENU_GROUP_COMMAND = nil
end)

T.test("a crate restored from the campaign file can be built again", function()
  T.fresh()
  dofile("src/ctd/ctld.lua")
  local function cargoType(name)
    return {
      GetName = function() return name end,
      GetTemplates = function() return { "CTD_TPL_BLUE_STRYKER" } end,
      GetType = function() return "vehicle" end,
      GetCratesNeeded = function() return 1 end,
      GetStaticTypeAndShape = function() return "Cargos", "container_cargo", nil end,
      PerCrateMass = 500,
    }
  end
  local made = {}
  CTLD_CARGO = { New = function(_, id, name, templates, sorte, moved, direct, need, positionable, dropped)
    local c = { id = id, name = name, positionable = positionable, dropped = dropped, need = need }
    function c:SetStaticTypeAndShape() end
    function c:GetPositionable() return self.positionable end
    made[#made + 1] = c
    return c
  end }
  STATIC = { FindByName = function(_, name) return { GetName = function() return name end } end }
  CTD.dcs.snapshotGround = function()
    return {
      { kind = "static", name = "M1126 Stryker ICV-76718" },
      { kind = "static", name = "NASAMS LN C-Container-11" },
      { kind = "static", name = "FARP OUTLAW Humvee-1" },
      { kind = "vehicle", name = "M1126 Stryker ICV-5" },
    }
  end
  local inst = { Cargo_Crates = { cargoType("M1126 Stryker ICV"), cargoType("NASAMS LN C") }, Spawned_Cargo = {} }
  T.eq(CTD.ctld.adoptCrates(inst), 2)
  T.eq(made[1].name, "M1126 Stryker ICV")
  T.eq(made[1].dropped, true, "Build only takes dropped crates")
  T.eq(made[1].positionable:GetName(), "M1126 Stryker ICV-76718")
  T.eq(made[2].name, "NASAMS LN C")
  T.eq(#inst.Spawned_Cargo, 2)
  T.eq(CTD.ctld.adoptCrates(inst), 0, "a crate CTLD already knows is not entered twice")
  CTLD_CARGO, STATIC = nil, nil
end)

T.test("general supply cannot be built into a FARP", function()
  setup()
  dofile("src/ctd/ctld.lua")
  T.ok(CTD.config.kits.generalSupply.template ~= CTD.config.kits.farp.template)
  local inst = {}
  local messages = {}
  CTD.ctld.instance = { _SendMessage = function(_, text) table.insert(messages, text) end }
  CTD.ctld.installHooks(inst)
  local before = 0
  for _ in pairs(CTD.state.farps) do before = before + 1 end
  T.eq(inst:OnBeforeCratesBuild(nil, nil, nil, {}, nil, "General supply x5"), false)
  local unit = { GetVec2 = function() return { x = 90000, y = 0 } end, GetPlayerName = function() return "Pilot" end, IsAlive = function() return true end }
  inst:OnAfterCratesBuildStarted(nil, nil, nil, {}, unit, "General supply x5")
  local destroyed = false
  inst:OnAfterCratesBuild(nil, nil, nil, {}, unit, {
    GetName = function() return "CTD_TPL_BLUE_SUPPLY-1" end,
    Destroy = function() destroyed = true end,
    GetVec2 = function() return { x = 90000, y = 0 } end,
  })
  local after = 0
  for _ in pairs(CTD.state.farps) do after = after + 1 end
  T.eq(after, before)
  T.eq(destroyed, true)
  T.ok(#messages > 0)
  CTD.ctld.instance = nil
end)

T.test("FARP must be 1 mile from other FARPs and Logistics Centers", function()
  setup()
  local mile = CTD.config.farp.minSeparation
  local ok, reason = CTD.logistics.validateFarpSite({ x = 40000 + mile * 0.5, y = 0 })
  T.eq(ok, false)
  T.ok(reason:find("needs 1 mile"), reason)
  ok, reason = CTD.logistics.validateFarpSite({ x = mile * 0.5, y = 0 })
  T.eq(ok, false)
  T.ok(reason:find("Logistics Center"), reason)
  ok = CTD.logistics.validateFarpSite({ x = 40000 + mile * 1.1, y = 0 })
  T.eq(ok, true)
end)

T.test("a FARP 10 NM from an airfield with no LC is allowed", function()
  setup()
  local ok, kind = CTD.logistics.validateFarpSite({ x = 0, y = 150000 - 10 * NM })
  T.eq(ok, true)
  T.eq(kind, "farp")
end)

T.test("a helicopter pad is not a Logistics Center and does not block a FARP", function()
  local w = setup()
  table.insert(w.airbases, { name = "HS02", point = { x = 9000, y = 0 }, kind = "airdrome", coalition = "blue", logistics = false })
  local ok, kind = CTD.logistics.validateFarpSite({ x = 9000, y = 400 })
  T.eq(ok, true)
  T.eq(kind, "farp")
end)

T.test("building within 1 NM of a friendly airfield makes an LC", function()
  local w = setup()
  local ok, kind, airfield = CTD.logistics.validateFarpSite({ x = 0, y = 150000 + 0.5 * NM })
  T.eq(ok, true)
  T.eq(kind, "lc")
  T.eq(airfield.name, "Hama")
  local farp = CTD.logistics.buildFarp({ x = 0, y = 150000 + 0.5 * NM }, "Viper")
  T.eq(farp.name, "LC Hama")
  T.ok(farp.lc)
  T.eq(farp.pending, true)
  T.eq(#w.farpsSpawned, 0)
  T.eq(w.statics["LC Hama Tent"].point.x, 0)
  T.eq(w.statics["LC Hama Tent"].point.y, 150000 + 0.5 * NM)
  CTD.logistics.start()
  T.eq(farp.built, true)
  T.eq(farp.pending, false)
  T.eq(#w.farpsSpawned, 0, "an LC does not spawn a pad")
  local hama = 0
  for _, name in ipairs(w.tentsSpawned or {}) do if name == "LC Hama Tent" then hama = hama + 1 end end
  T.eq(hama, 1, "the center tent is not spawned twice")
  local again, why = CTD.logistics.validateFarpSite({ x = 100, y = 150000 })
  T.eq(again, false)
  T.ok(why:find("1 mile"), why)
end)

T.test("a Fat Cow tent is not a FARP and its leftover M1025 is removed", function()
  local w = setup()
  w.statics["TENT - Fat Cow 2259"] = { alive = true, typeName = "FARP Tent", point = { x = -20933, y = -310248 }, side = "blue" }
  w.statics["Fat Cow 2259"] = { alive = true, typeName = "Invisible FARP", point = { x = -20933, y = -310248 }, side = "blue" }
  w.drawings["farp-stock-TENT - Fat Cow 2259"] = { text = "FARP GHOST" }
  table.insert(w.units, {
    name = "TENT - Fat Cow 2259 Humvee", typeName = "Hummer", side = "blue", ground = true, alive = true,
    pos = { x = -20900, y = -310220 },
  })
  CTD.dcs.snapshotGround = function()
    return { { name = "TENT - Fat Cow 2259 Humvee", units = { { name = "TENT - Fat Cow 2259 Humvee", type = "Hummer" } } } }
  end
  CTD.state.world = {
    objects = { { name = "TENT - Fat Cow 2259 Humvee", units = { { name = "TENT - Fat Cow 2259 Humvee" } } } },
    baseline = {},
    seen = {},
  }
  CTD.state.farps["TENT - Fat Cow 2259"] = {
    name = "TENT - Fat Cow 2259", label = "FARP GHOST", editor = true, x = -20933, y = -310248, crates = 0,
  }
  local dropped = CTD.logistics.dropFatCowSites()
  T.eq(dropped[1], "Fat Cow 2259")
  T.eq(CTD.state.farps["TENT - Fat Cow 2259"], nil)
  T.eq(w.drawings["farp-stock-TENT - Fat Cow 2259"], nil)
  T.eq(w.statics["TENT - Fat Cow 2259"].alive, false)
  T.eq(w.statics["Fat Cow 2259"].alive, false)
  T.eq(w.units[1].alive, false)
  T.eq(#CTD.state.world.objects, 0)
  T.ok(CTD.state.world.seen["TENT - Fat Cow 2259 Humvee"])
  T.ok(not CTD.logistics.isServiceHumvee({ name = "TENT - Fat Cow 2259 Humvee", typeName = "Hummer" }))
  CTD.logistics.discoverEditorPads()
  T.eq(CTD.state.farps["TENT - Fat Cow 2259"], nil)
  T.eq(CTD.state.farps["Fat Cow 2259"], nil)
  T.ok(not CTD.logistics.isTent({ name = "TENT - Fat Cow 2259", typeName = "FARP Tent" }))
  T.ok(CTD.world.excluded("TENT - Fat Cow 2259"))
  T.ok(CTD.world.excluded("TENT - Fat Cow 2259 Humvee"))
  T.ok(CTD.world.excluded("Chuck_Actual|08:03|PKG01"))
  T.ok(not CTD.world.excluded("CTD_FARP_Bassel Tent"))
end)

T.test("Fatcow crates load one at a time and the pad sits under the aircraft", function()
  local w = setup()
  dofile("src/ctd/ctld.lua")
  local drops = {}
  local seenTime
  local inst = {
    CrateDistance = 50,
    buildtime = 5,
    Loaded_Cargo = {},
    Spawned_Cargo = {},
    _GetUnitCapabilities = function() return { crates = true, cratelimit = 1, cargomaxweight = 1200 } end,
    IsUnitInZone = function() return true end,
    CanGetCrates = function(_, _, _, number) return CTD.logistics.takeCrates(CTD.state.farps["LC Bassel"], number) end,
    _GetCrates = function(_, _, _, cargo, number, drop)
      drops[#drops + 1] = { name = cargo:GetName(), number = number, drop = drop }
      return true
    end,
    _BuildCrates = function(self)
      seenTime = self.buildtime
      return self
    end,
  }
  CTD.ctld.installFatcow(inst)
  local unit = {
    name = "Huey",
    GetName = function(self) return self.name end,
    GetTypeName = function() return "UH-1H" end,
    GetVec2 = function() return { x = 100, y = 0 } end,
    GetHeading = function() return 0 end,
    InAir = function() return false end,
  }
  local group = {}
  local template = { GetName = function() return "Fatcow Crate" end, GetCratesNeeded = function() return 1 end }
  T.eq(inst:_GetCrates(group, unit, template, 3, false, false), true)
  T.eq(inst.Loaded_Cargo.Huey.Cratesloaded, 1, "one selection loads one crate")
  T.eq(inst:_GetCrates(group, unit, template, 1, false, false), true)
  T.eq(inst:_GetCrates(group, unit, template, 1, false, false), true)
  T.eq(inst.Loaded_Cargo.Huey.Cratesloaded, 3)
  T.eq(inst:_GetCrates(group, unit, template, 1, false, false), false)
  T.eq(inst.Loaded_Cargo.Huey.Cratesloaded, 3)
  T.eq(#drops, 0, "the crates stay aboard")
  T.eq(CTD.state.farps["LC Bassel"].crates, -1)
  T.eq(CTD.ctld.unloadFatcowCrate(inst, group, unit), true)
  T.eq(inst.Loaded_Cargo.Huey.Cratesloaded, 2)
  T.eq(drops[1].drop, true)
  T.eq(drops[1].number, 1)
  local behind = CTD.ctld.behindPoint(unit)
  T.ok(math.abs(behind.x - (100 - (15 / 2 + 10))) < 0.001)
  T.ok(math.abs(behind.y) < 0.001)
  local ahead = CTD.ctld.pointAhead(unit:GetVec2(), 0, 25)
  T.eq(ahead.x, 125)
  T.eq(ahead.y, 0)
  inst.Spawned_Cargo[1] = {
    GetName = function() return "Fatcow Crate" end,
    WasDropped = function() return true end,
    GetPositionable = function() return { x = 100, y = 0 } end,
  }
  inst:_BuildCrates(group, unit)
  T.eq(seenTime, 20, "one crate starts the 20 second build")
  T.eq(inst.buildtime, 5, "other builds keep the 5 second countdown")
  inst.Spawned_Cargo = {}
  inst:_BuildCrates(group, unit)
  T.eq(seenTime, 5)
  local spawned
  CTD.dcs.spawnFatcow = function(name, point, heading, freq)
    spawned = { name = name, point = point, heading = heading, freq = freq }
    return { name, name .. " Tent", name .. " Fuel", name .. " Ammo", name .. " Windsock" }
  end
  local cow = CTD.ctld.finishFatcow(group, unit)
  T.ok(cow)
  T.eq(spawned.point.x, 100, "the tent and the other pieces are placed from the aircraft")
  T.eq(spawned.point.y, 0)
  T.eq(cow.x, 100)
  T.eq(cow.y, 10, "the pad is 10 m to the side of the player marker")
  T.eq(spawned.heading, 0)
  T.eq(CTD.ctld.finishFatcow(group, unit), nil, "the next crate waits until this Fat Cow ends")
  T.ok(CTD.ctld.fatCows[cow.name])
  CTD.ctld.installHooks(inst)
  T.eq(inst:OnBeforeCratesBuild(nil, nil, nil, group, unit, "Fatcow Crate"), false)
  T.eq(CTD.state.farps[cow.name], nil)
  T.ok(CTD.logistics.isFatCow(cow.name))
  local wh = {
    fuel = 0, items = {},
    getLiquidAmount = function(self) return self.fuel end,
    setLiquidAmount = function(self, _, amount) self.fuel = amount end,
    getItemCount = function(self, item) return self.items[item] or 0 end,
    setItem = function(self, item, amount) self.items[item] = amount end,
  }
  CTD.dcs.farpWarehouse = function(name) if name == cow.name then return wh end end
  local cargo = {
    GetName = function() return "pallet" end,
    GetVec2 = function() return { x = spawned.point.x, y = spawned.point.y } end,
    GetStorageObject = function()
      return { GetInventory = function() return {}, { [0] = 400 }, { ["weapons.missiles.AGM_114K"] = 4 } end }
    end,
    Destroy = function(self) self.gone = true end,
  }
  T.eq(CTD.ctld.giveCargoToFatcow(cargo), cow.name)
  T.eq(wh.fuel, 400)
  T.eq(wh.items["weapons.missiles.AGM_114K"], 4)
  T.eq(cargo.gone, true)
  local empty = {
    GetName = function() return "Fatcow Crate" end,
    GetVec2 = function() return { x = spawned.point.x, y = 0 } end,
    GetStorageObject = function() return { GetInventory = function() return {}, {}, {} end } end,
    Destroy = function(self) self.gone = true end,
  }
  T.eq(CTD.ctld.giveCargoToFatcow(empty), nil)
  T.eq(empty.gone, nil)
  UNIT = { FindByName = function() return unit end }
  CTD.dcs.now = function() return 1000 end
  cow.expiresAt = 1000 + 1800
  cow.shownMinute = nil
  local notes = {}
  CTD.dcs.messageToUnit = function(_, text, duration, clear) notes[#notes + 1] = { text = text, duration = duration, clear = clear } end
  CTD.ctld.watchFatcows()
  T.eq(notes[1].text, "Fat Cow: 30 min left.")
  T.eq(notes[1].duration, 15)
  T.eq(notes[1].clear, true)
  cow.bornAt = 1000
  unit.InAir = function() return true end
  CTD.ctld.watchFatcows()
  T.ok(CTD.ctld.fatCows[cow.name], "a pad that just appeared stays up while the wheels settle")
  cow.bornAt = 0
  cow.airTicks = 0
  local removed = {}
  CTD.dcs.destroyNamed = function(name) removed[name] = true end
  CTD.dcs.destroyFatcowPad = function(name) removed[name] = true end
  CTD.ctld.watchFatcows()
  CTD.ctld.watchFatcows()
  T.ok(CTD.ctld.fatCows[cow.name])
  CTD.ctld.watchFatcows()
  T.eq(CTD.ctld.fatCows[cow.name], nil)
  T.ok(removed[cow.name])
  T.ok(removed[cow.name .. " Tent"])
  local labels = {}
  MENU_GROUP_COMMAND = { New = function(_, _, label) labels[#labels + 1] = label end }
  local cleared = false
  inst._RefreshDropCratesMenu = function(self)
    T.eq(#(self.Loaded_Cargo.Huey.Cargo or {}), 0, "the Fatcow crate is not listed as a set")
  end
  group.MyTopCratesMenu = { DropCratesMenu = { RemoveSubMenus = function() cleared = true end } }
  CTD.ctld.installFatcowDropMenu(inst)
  inst:_RefreshDropCratesMenu(group, unit)
  T.eq(labels[1], "Fatcow")
  T.eq(cleared, true)
  T.eq(inst.Loaded_Cargo.Huey.Cratesloaded, 2, "the crate is still aboard after the menu is built")
  MENU_GROUP_COMMAND = nil
  UNIT = nil
end)

T.test("a Fat Cow pad is under the aircraft, the tent is 25 m ahead, and the warehouse stays empty", function()
  T.fresh()
  dofile("src/ctd/ctld.lua")
  local saved = CTD.dcs
  world = { event = setmetatable({}, { __index = function() return 0 end }) }
  dofile("src/ctd/dcs.lua")
  local real = CTD.dcs
  CTD.dcs = saved
  local spawned = {}
  local liquids = {}
  local items = {}
  local restocked = false
  local function static()
    return {
      InitShape = function() end,
      InitCargoMass = function() end,
      InitCargo = function() end,
      InitFARP = function(self, callsign, freq, modulation, dynamicSpawn, dynamicHot)
        self.farp = { callsign = callsign, freq = freq, modulation = modulation, dynamicSpawn = dynamicSpawn, dynamicHot = dynamicHot }
      end,
      SpawnFromCoordinate = function(self, coord, heading, name)
        spawned[#spawned + 1] = { name = name, x = coord.x, y = coord.y, heading = heading, farp = self.farp, typeName = self.typeName }
      end,
    }
  end
  SPAWNSTATIC = {
    NewFromType = function(_, typeName, category, side)
      local obj = static()
      obj.typeName = typeName
      obj.category = category
      obj.side = side
      return obj
    end,
  }
  COORDINATE = { NewFromVec2 = function(_, vec) return { x = vec.x, y = vec.y } end }
  country = { id = { USA = 2 } }
  CALLSIGN = { FARP = { Berlin = 3 } }
  radio = { modulation = { AM = 0 } }
  local deferred
  CTD.after = function(_, fn) deferred = fn end
  real.objectExists = function() return false end
  real.restockPad = function() restocked = true end
  real.farpWarehouse = function()
    return {
      setLiquidAmount = function(_, id, amount) liquids[id] = amount end,
      setItem = function(_, item, amount) items[item] = amount end,
    }
  end
  local pieces = real.spawnFatcow("Fat Cow 100", { x = 100, y = 0 }, 0, 132.5)
  T.eq(pieces[1], "Fat Cow 100")
  T.eq(spawned[1].typeName, "Invisible FARP")
  T.eq(spawned[1].x, 100)
  T.eq(spawned[1].y, 10, "the pad is 10 m to the side of the aircraft")
  T.eq(spawned[1].farp.dynamicSpawn, false)
  T.eq(spawned[1].farp.callsign, 3)
  local tent, fuel, ammo, sock
  for i = 2, #spawned do
    if spawned[i].name == "Fat Cow 100 Tent" then tent = spawned[i]
    elseif spawned[i].name == "Fat Cow 100 Fuel" then fuel = spawned[i]
    elseif spawned[i].name == "Fat Cow 100 Ammo" then ammo = spawned[i]
    elseif spawned[i].name == "Fat Cow 100 Windsock" then sock = spawned[i]
    end
  end
  T.ok(math.abs(tent.x - 130) < 0.001, "the tent is 30 m ahead of the aircraft")
  T.ok(math.abs(tent.y) < 0.001)
  T.eq(tent.heading, 90)
  T.ok(fuel.x > 100 and math.abs(fuel.y) > 1)
  T.eq(fuel.heading, 180)
  T.ok(ammo.x > 100 and ammo.y < 0)
  T.eq(ammo.heading, 180)
  T.ok(math.abs(sock.x - 60) < 0.001)
  T.ok(math.abs(sock.y) < 0.001)
  T.eq(liquids[0], 0)
  T.eq(next(items), nil)
  T.eq(restocked, false)
  deferred()
  T.eq(liquids[0], 0)
  T.eq(restocked, false)
  SPAWNSTATIC, COORDINATE, country, CALLSIGN, radio, CTD.after, world = nil, nil, nil, nil, nil, nil, nil
end)

T.test("a delivered warehouse pack is removed and one that still holds stock is not", function()
  T.fresh()
  dofile("src/ctd/ctld.lua")
  CTD.state.farps = { Mustang = { x = 0, y = 0, name = "Mustang" } }
  local gone = {}
  CTD.dcs.destroyStatic = function(name) gone[name] = true end
  CTD.dcs.staticObjects = function()
    return { { name = "Chuck_Actual|08:03|PKG01" }, { name = "CTD_FARP_Bassel Tent" } }
  end
  T.eq(CTD.ctld.removeSavedWarehouseCargo(), 1)
  T.eq(gone["Chuck_Actual|08:03|PKG01"], true)
  T.eq(gone["CTD_FARP_Bassel Tent"], nil)
  local shell = {
    name = "Chuck_Actual|08:04|PKG04",
    GetName = function(self) return self.name end,
    GetVec2 = function() return { x = 10, y = 0 } end,
    GetStorageObject = function()
      return { GetInventory = function() error("inventory") end }
    end,
    Destroy = function(self) self.gone = true end,
  }
  local later
  CTD.after = function(_, fn) later = fn end
  T.eq(CTD.ctld.settleUnloadedCargo(shell), nil)
  T.eq(shell.gone, nil)
  later()
  T.eq(shell.gone, true)
  local held = {
    name = "Chuck_Actual|08:04|PKG05",
    GetName = function(self) return self.name end,
    GetVec2 = function() return { x = 5000, y = 0 } end,
    GetStorageObject = function()
      return { GetInventory = function() return {}, { [0] = 200 }, {} end }
    end,
    Destroy = function(self) self.gone = true end,
  }
  T.eq(CTD.ctld.settleUnloadedCargo(held), nil)
  T.eq(held.gone, nil)
end)

T.test("the Paphos logistics zone gets a tent on its center and no pad", function()
  local w = setup()
  local zone = { x = -18484, y = -313543 }
  table.insert(w.airbases, { name = "Paphos", point = { x = -18484, y = -313000 }, kind = "airdrome", coalition = "blue" })
  w.zones = { { name = "CTD_FARP_Paphos", point = zone, radius = 250 } }
  w.statics["TENT - Fat Cow 2259"] = { alive = true, typeName = "FARP Tent", point = { x = -20933, y = -310248 }, side = "blue" }
  CTD.logistics.start()
  local farp = CTD.state.farps["CTD_FARP_Paphos"]
  T.ok(farp and farp.lc)
  T.eq(farp.crates, -1)
  local tent = w.statics["CTD_FARP_Paphos Tent"]
  T.ok(tent)
  T.eq(tent.point.x, zone.x)
  T.eq(tent.point.y, zone.y)
  T.eq(tent.typeName, "FARP Tent")
  T.eq(#w.farpsSpawned, 0)
  local again = CTD.logistics.ensureLcTents()
  T.eq(#again, 0)
end)

T.test("FARP stocks guns, rockets, and air-to-air missiles, not air-to-ground", function()
  T.fresh()
  T.eq(CTD.logistics.farpSupplyCount("shells", "weapons.shells.M230_HEDP M789"), 10000)
  T.eq(CTD.logistics.farpSupplyCount("nurs", "weapons.nurs.HYDRA_70_M151"), 10000)
  T.eq(CTD.logistics.farpSupplyCount("containers", "weapons.containers.APK-9"), nil)
  T.eq(CTD.logistics.farpSupplyCount("gunmounts", "weapons.gunmounts.{CH47_AFT_M134D}"), 10000)
  T.eq(CTD.logistics.farpSupplyCount("missiles", "weapons.missiles.AIM_9X"), 10000)
  T.eq(CTD.logistics.farpSupplyCount("missiles", "weapons.missiles.FIM_92C"), 10000)
  T.eq(CTD.logistics.farpSupplyCount("missiles", "weapons.missiles.Mistral"), 10000)
  local keptOff = {
    "AGM_114K", "AGM_114", "Vikhr_M", "SA9M311", "ADM_141A", "ADM_141B", "AM39",
    "CM-400AKG", "M30", "M31", "HY-2", "Kh25MP_PRGS1VP", "Kh-66_Grom", "X_28",
    "LD-10", "M39A1", "M48", "P_500", "P_700", "S_25L", "SCUD_RAKETA", "V-1",
    "YJ-12", "YJ-62", "YJ-82", "P_9M117", "AGR_20A",
  }
  for _, name in ipairs(keptOff) do
    local item = "weapons.missiles." .. name
    T.eq(CTD.logistics.farpSupplyCount("missiles", item), nil)
    T.ok(CTD.logistics.keepHauledWeapon(item))
  end
  T.ok(not CTD.logistics.keepHauledWeapon("weapons.missiles.AIM_9X"))
  T.ok(not CTD.logistics.keepHauledWeapon("weapons.nurs.HYDRA_70_M151"))
  T.ok(not CTD.logistics.keepHauledWeapon("weapons.containers.APK-9"))
  T.ok(not CTD.logistics.keepHauledWeapon("weapons.bombs.Mk_82"))
  T.ok(not CTD.logistics.keepHauledWeapon("weapons.torpedoes.mk46torp_name"))
  T.eq(CTD.logistics.farpAirframeCount("UH-1H"), 999)
  T.eq(CTD.logistics.farpAirframeCount("AH-64D_BLK_II"), 999)
  T.eq(CTD.logistics.farpAirframeCount("C-130J-30"), 0)
end)

T.test("a FARP brings the services DCS needs to rearm and refuel", function()
  T.fresh()
  local types = {}
  for _, piece in ipairs(CTD.config.farp.services) do types[piece.typeName] = true end
  T.ok(types["FARP Tent"])
  T.ok(types["FARP Fuel Depot"])
  T.ok(types["FARP Ammo Dump Coating"])
  T.ok(types["Hummer"])
  T.ok(not types["M 818"])
end)

T.test("a built FARP stacked on an editor pad is dropped and the pad shows the crate count", function()
  local w = setup()
  w.statics["static1-4"] = { alive = true, point = { x = 80000, y = 0 }, typeName = "FARP" }
  w.statics.tent = { alive = true, point = { x = 80000, y = -70 }, typeName = "FARP Tent" }
  CTD.logistics.register("FARP 01", { x = 80020, y = -10 }, { built = true })
  CTD.logistics.register("FARP 02", { x = 120000, y = 0 }, { pending = true })
  CTD.state.world = { objects = { { name = "FARP 01" }, { name = "FARP 01 Tent" }, { name = "Humvee" } } }
  local dropped = CTD.logistics.dropStackedFarps()
  T.eq(#dropped, 1)
  T.eq(dropped[1], "FARP 01")
  T.eq(CTD.state.farps["FARP 01"], nil)
  T.eq(CTD.state.farps["FARP 02"].pending, true)
  T.eq(#CTD.state.world.objects, 1)
  T.eq(CTD.state.world.objects[1].name, "Humvee")
  CTD.logistics.discoverEditorPads()
  local labeled
  for _, farp in pairs(CTD.state.farps) do
    if farp.name == "static1-4" then labeled = farp end
  end
  T.eq(labeled.editor, true)
  T.ok(string.find(CTD.logistics.mapLabelText(labeled), "Crates: 0", 1, true) ~= nil)
  T.ok(not CTD.logistics.labelIsPlaceholder(labeled.label))
  CTD.logistics.spawnBuilt()
  T.eq(#w.farpsSpawned, 1)
  T.eq(w.farpsSpawned[1], "FARP 02")
end)

T.test("a marked FARP waits for the next restart and then spawns empty", function()
  local w = setup()
  local mile = CTD.config.farp.minSeparation
  local random = math.random
  math.random = function() return 1 end
  local farp = CTD.logistics.buildFarp({ x = 40000 + mile * 2, y = 0 }, "Viper")
  math.random = random
  T.eq(farp.name, "FARP COPPERHEAD")
  T.eq(farp.label, "FARP COPPERHEAD")
  T.eq(farp.crates, 0)
  T.eq(farp.liquids, nil)
  T.eq(farp.pending, true)
  T.ok(w.files["save/campaign.lua"]:find("FARP COPPERHEAD"), "mark is written immediately")
  CTD.logistics.spawnBuilt()
  T.eq(farp.built, true)
  T.eq(farp.liquids, nil)
  T.eq(farp.ammoItems, nil)
end)

T.test("cannot build an LC at a red airfield", function()
  setup()
  local ok, reason = CTD.logistics.validateFarpSite({ x = 200000, y = 500 })
  T.eq(ok, false)
  T.ok(reason:find("REDFOR"), reason)
end)

T.test("a MASH builds only within 1 km of a FARP or Logistics Center", function()
  local w = setup()
  w.statics["static1-7"] = { alive = true, typeName = "FARP", point = { x = 39745, y = 0 }, side = "blue" }
  w.statics["static1-3"] = { alive = true, typeName = "FARP", point = { x = 39503, y = 0 }, side = "blue" }
  table.insert(w.units, {
    name = "CTD_TPL_BLUE_LINEBACKER-23286#001-01", side = "blue", alive = true, ground = true, pos = { x = 39584, y = 0 },
  })
  local ok, reason = CTD.logistics.validateMashSite({ x = 100000, y = 0 })
  T.eq(ok, false)
  T.ok(reason:find("not within 1000 m"), reason)
  -- Inside the 150 m FARP load circle, and closer to a pad static. Neither blocks the build.
  T.ok(CTD.logistics.buildMash({ x = 39900, y = 0 }, "Medic"))
  T.eq(CTD.state.mashes["MASH 01"].player, true)
  -- 900 m from the FARP, still inside the 1 km limit, next to a pad and a blue vehicle.
  T.ok(CTD.logistics.buildMash({ x = 39100, y = 0 }, "Medic"))
  ok, reason = CTD.logistics.validateMashSite({ x = 41100, y = 0 })
  T.eq(ok, false)
  T.ok(reason:find("not within 1000 m"), reason)
  T.ok(CTD.logistics.buildMash({ x = 900, y = 0 }, "Medic"))
  T.eq(#w.mashesSpawned, 3)
end)

T.test("an editor MASH zone is not spawned and its tent is removed", function()
  local w = setup()
  w.zones = {
    { name = "CTD_BLUEZONE_WEST", point = { x = 0, y = 0 }, radius = 60000 },
    { name = "MASH Bassel", point = { x = 0, y = 800 }, radius = 100 },
  }
  CTD.state.mashes["MASH Bassel"] = { x = 0, y = 800, patients = 4 }
  CTD.state.mashes["MASH 01"] = { x = 10000, y = 0, patients = 2, player = true }
  w.statics["MASH Bassel tent"] = {
    alive = true, typeName = "Tent04", display = "M92_Tent04", point = { x = 0, y = 800 }, side = "blue",
  }
  w.statics["CTD_FARP_Bassel Tent"] = {
    alive = true, typeName = "FARP Tent", display = "PalatkaB", point = { x = 500, y = 0 }, side = "blue",
  }
  CTD.state.world = {
    objects = { { name = "MASH Bassel tent", x = 0, y = 800 } },
    baseline = { ["MASH Bassel tent"] = true },
  }
  CTD.logistics.spawnPlayerMashes()
  T.eq(CTD.state.mashes["MASH Bassel"], nil)
  T.eq(CTD.state.mashes["MASH 01"].patients, 2)
  T.eq(#w.mashesSpawned, 1)
  T.eq(w.mashesSpawned[1], "MASH 01")
  T.eq(w.statics["MASH Bassel tent"].alive, false)
  T.eq(w.statics["CTD_FARP_Bassel Tent"].alive, true)
  T.eq(#CTD.state.world.objects, 0)
  T.eq(CTD.state.world.baseline["MASH Bassel tent"], nil)
  T.ok(CTD.world.excluded("MASH Bassel tent"))
  T.ok(not CTD.world.excluded("CTD_FARP_Bassel Tent"))
end)

T.test("a pad with no tent is not adopted and leaves the campaign", function()
  local w = setup()
  w.statics["old pad"] = { alive = true, point = { x = 90000, y = 0 }, typeName = "FARP", side = "blue" }
  w.statics["kept pad"] = { alive = true, point = { x = 120000, y = 0 }, typeName = "FARP", side = "blue" }
  w.statics["kept tent"] = { alive = true, point = { x = 120000, y = -70 }, typeName = "FARP Tent", side = "blue" }
  CTD.logistics.register("old pad", { x = 90000, y = 0 }, { editor = true, built = true, label = "FARP GHOST" })
  local dropped = CTD.logistics.dropBarePads()
  T.eq(dropped[1], "old pad")
  T.eq(CTD.state.farps["old pad"], nil)
  T.eq(CTD.state.retiredPads["old pad"], true)
  CTD.logistics.discoverEditorPads()
  T.eq(CTD.state.farps["old pad"], nil)
  T.ok(CTD.state.farps["kept pad"])
  T.eq(CTD.logistics.farpNameInUse("FARP GHOST"), false)
end)

T.test("decommissioning a FARP removes the pad and places one crate", function()
  local w = setup()
  dofile("src/ctd/ctld.lua")
  CTD.logistics.register("FARP OUTLAW", { x = 80000, y = 0 }, { built = true, label = "FARP OUTLAW" })
  CTD.state.padStock["FARP OUTLAW"] = { fuelKg = 2500, missiles = {}, granted = true }
  w.statics["FARP OUTLAW"] = { alive = true, typeName = "FARP", point = { x = 80000, y = 0 }, side = "blue" }
  w.statics["static1-4"] = { alive = true, typeName = "FARP", point = { x = 80010, y = 0 }, side = "blue" }
  w.statics["FARP OUTLAW Tent"] = { alive = true, typeName = "FARP Tent", point = { x = 80000, y = -70 }, side = "blue" }
  w.statics["editor tent"] = { alive = true, typeName = "FARP Tent", point = { x = 80020, y = 0 }, side = "blue" }
  w.statics["Far crate"] = { alive = true, typeName = "container_cargo", point = { x = 90000, y = 0 }, side = "blue" }
  table.insert(w.units, { name = "vehicle1-3", typeName = "Hummer", side = "blue", ground = true, alive = true, pos = { x = 80040, y = 10 } })
  table.insert(w.units, { name = "CTD_TPL_BLUE_HMMWV_TOW#001-01", typeName = "Hummer", side = "blue", ground = true, alive = true, pos = { x = 80030, y = 10 } })
  table.insert(w.units, { name = "Far Humvee", typeName = "Hummer", side = "blue", ground = true, alive = true, pos = { x = 90000, y = 0 } })
  CTD.state.world = {
    objects = {
      { name = "FARP OUTLAW", x = 80000, y = 0 },
      { name = "FARP OUTLAW Tent", x = 80000, y = -70 },
      { name = "Keep Me", x = 1, y = 1 },
    },
    baseline = { ["FARP OUTLAW"] = true },
    seen = {},
  }
  w.drawings["farp-stock-FARP OUTLAW"] = true
  local calls = {}
  local cargo = { Name = "FARP Crate", GetName = function() return "FARP Crate" end }
  local inst = {
    Cargo_Crates = { cargo },
    _GetCrates = function(_, _, _, _, number, drop, pack, quiet)
      calls[#calls + 1] = { number = number, drop = drop, pack = pack, quiet = quiet }
      return true
    end,
    _SendMessage = function() end,
  }
  local unit = { GetVec2 = function() return { x = 80040, y = -70 } end }
  T.eq(CTD.logistics.farpCrateCount(), 1)
  T.eq(CTD.ctld.decommissionFarpNearby(inst, {}, unit), true)
  T.eq(calls[1].number, 1)
  T.eq(calls[1].pack, true)
  T.eq(calls[1].drop, false)
  T.eq(CTD.state.farps["FARP OUTLAW"], nil)
  T.eq(CTD.state.padStock["FARP OUTLAW"], nil)
  T.eq(CTD.logistics.farpNameInUse("FARP OUTLAW"), true)
  T.eq(CTD.state.retiredPads["FARP OUTLAW"], true)
  T.eq(CTD.state.retiredPads["static1-4"], true)
  T.eq(w.statics["static1-4"].alive, false)
  T.eq(w.statics["FARP OUTLAW"].alive, false)
  T.eq(w.statics["FARP OUTLAW Tent"].alive, false)
  T.eq(w.statics["editor tent"].alive, false)
  T.eq(w.statics["Far crate"].alive, true)
  T.eq(w.units[1].alive, false, "the editor M1025 beside the FARP is removed")
  T.eq(w.units[2].alive, true, "a crate Humvee the player unpacked stays")
  T.eq(w.units[3].alive, true)
  w.statics["FARP OUTLAW Tent"].alive = false
  T.eq(CTD.logistics.dropOrphanHumvees()[1], "Far Humvee")
  T.eq(w.units[3].alive, false)
  T.eq(w.units[2].alive, true)
  T.eq(CTD.state.world.seen["FARP OUTLAW"], true)
  T.eq(CTD.state.world.seen["editor tent"], true)
  T.eq(CTD.state.world.baseline["FARP OUTLAW"], nil)
  local names = {}
  for _, obj in ipairs(CTD.state.world.objects) do names[obj.name] = true end
  T.eq(names["FARP OUTLAW"], nil)
  T.eq(names["Keep Me"], true)
  T.eq(w.drawings["farp-stock-FARP OUTLAW"], nil)

  CTD.logistics.register("FARP MUSTANG", { x = 120000, y = 0 }, { built = true, label = "FARP MUSTANG" })
  T.eq(CTD.ctld.decommissionFarpNearby(inst, {}, unit), false)
  T.ok(CTD.state.farps["FARP MUSTANG"])
  inst._GetCrates = function() return false end
  T.eq(CTD.ctld.decommissionFarpNearby(inst, {}, { GetVec2 = function() return { x = 120010, y = 0 } end }), false)
  T.ok(CTD.state.farps["FARP MUSTANG"])
  T.eq(CTD.ctld.decommissionFarpNearby(inst, {}, { GetVec2 = function() return { x = 500, y = 0 } end }), false)
  T.ok(CTD.state.farps["LC Bassel"].lc)
end)

T.test("decommission retires an editor pad that DCS lists only as an airbase", function()
  local w = setup()
  dofile("src/ctd/ctld.lua")
  w.statics["static1-7"] = { alive = true, typeName = "FARP Tent", point = { x = 80000, y = -70 }, side = "blue" }
  w.airbasePads["static1-4"] = { point = { x = 80000, y = 0 } }
  CTD.logistics.discoverEditorPads()
  T.ok(CTD.state.farps["static1-7"], "the editor FARP is found through its tent")
  T.eq(CTD.logistics.retireOrphanPads()[1], nil, "a pad beside a tracked tent is not an orphan")
  CTD.state.world = { objects = {}, baseline = {}, seen = {} }
  local inst = {
    Cargo_Crates = { { Name = "FARP Crate", GetName = function() return "FARP Crate" end } },
    _GetCrates = function() return true end,
    _SendMessage = function() end,
  }
  T.eq(CTD.ctld.decommissionFarpNearby(inst, {}, { GetVec2 = function() return { x = 80030, y = -40 } end }), true)
  T.eq(CTD.state.farps["static1-7"], nil)
  T.eq(w.statics["static1-7"].alive, false)
  T.eq(CTD.state.retiredPads["static1-4"], true)
  T.eq(w.silenced["static1-4"], true)
  T.eq(w.airbasePads["static1-4"].side, "neutral")

  CTD.state.retiredPads = {}
  w.airbasePads["static1-4"].side = "blue"
  w.airbasePads["Fat Cow 1"] = { point = { x = 60000, y = 0 } }
  w.airbasePads["Static FARP-1-1"] = { point = { x = 70000, y = 0 }, side = "red" }
  w.airbasePads["Bassel helipad"] = { point = { x = 300, y = 300 } }
  w.statics["MUSTANG tent"] = { alive = true, typeName = "FARP Tent", point = { x = 100000, y = -70 }, side = "blue" }
  w.airbasePads["static1-5"] = { point = { x = 100000, y = 0 } }
  CTD.logistics.discoverEditorPads()
  local retired = CTD.logistics.retireOrphanPads()
  T.eq(#retired, 1)
  T.eq(retired[1], "static1-4")
  T.eq(CTD.state.retiredPads["static1-5"], nil)
  CTD.logistics.releaseRetiredPads()
  T.eq(CTD.state.retiredPads["static1-4"], true, "the name stays reserved while DCS still has the pad")
  w.airbasePads["static1-4"] = nil
  CTD.logistics.releaseRetiredPads()
  T.eq(CTD.state.retiredPads["static1-4"], nil)
end)

T.test("packing a MASH removes the tent and places the six build crates", function()
  local w = setup()
  dofile("src/ctd/ctld.lua")
  CTD.logistics.buildMash({ x = 40000, y = 0 }, "Medic")
  CTD.state.mashes["MASH 01"].patients = 2
  w.statics["MASH 01 tent"] = {
    alive = true, typeName = "Tent04", display = "M92_Tent04", point = { x = 40000, y = 0 }, side = "blue",
  }
  CTD.state.world = {
    objects = { { name = "MASH 01 tent", x = 40000, y = 0 } },
    baseline = { ["MASH 01 tent"] = true },
  }
  CTD.state.farps["CTD_FARP_ALPHA"].crates = 2
  local calls = {}
  local replies = {}
  local cargo = { Name = "MASH Crate", GetName = function() return "MASH Crate" end, GetCratesNeeded = function() return 6 end }
  local inst = {
    Cargo_Crates = { cargo },
    _GetCrates = function(self, group, unit, got, number, drop, pack, quiet)
      table.insert(calls, { number = number, drop = drop, pack = pack, quiet = quiet, cargo = got })
      return true
    end,
    _SendMessage = function(_, text) replies[#replies + 1] = text end,
  }
  CTD.ctld.instance = inst
  local unit = { GetVec2 = function() return { x = 40040, y = 0 } end }
  local packed, found = CTD.ctld.packMashNearby(inst, {}, unit, true)
  T.eq(packed, true)
  T.eq(found, true)
  T.eq(CTD.state.mashes["MASH 01"], nil)
  T.eq(w.statics["MASH 01 tent"].alive, false)
  T.eq(#CTD.state.world.objects, 0)
  T.eq(CTD.state.world.baseline["MASH 01 tent"], nil)
  T.eq(calls[1].number, 6)
  T.eq(calls[1].pack, true)
  T.eq(calls[1].drop, false)
  T.eq(calls[1].cargo, cargo)
  T.ok(replies[#replies]:find("6 MASH crates"))
  T.ok(replies[#replies]:find("2 patients"))
  CTD.logistics.buildMash({ x = 40000, y = 0 }, "Medic")
  packed, found = CTD.ctld.packMashNearby(inst, {}, { GetVec2 = function() return { x = 42000, y = 0 } end }, false)
  T.eq(packed, false)
  T.eq(found, false)
  T.ok(CTD.state.mashes["MASH 01"])
  inst._GetCrates = function() return false end
  packed, found = CTD.ctld.packMashNearby(inst, {}, unit, true)
  T.eq(packed, false)
  T.eq(found, true)
  T.ok(CTD.state.mashes["MASH 01"])
  CTD.ctld.installHooks(inst)
  local stock = CTD.state.farps["CTD_FARP_ALPHA"].crates
  T.eq(inst:CanGetCrates({}, unit, cargo, 6, false, true), true)
  T.eq(CTD.state.farps["CTD_FARP_ALPHA"].crates, stock)
  T.eq(inst:CanGetCrates({}, unit, cargo, 6), false)
  T.eq(CTD.state.farps["CTD_FARP_ALPHA"].crates, stock)
end)

T.test("a MASH holds 30 pilots and the status list is closest first", function()
  local w = setup()
  T.eq(CTD.util.mgrsSquare({ MGRSDigraph = "YE", Easting = "72345", Northing = "24567" }), "YE72")
  T.eq(CTD.util.mgrsSquare({ MGRSDigraph = "YE", Easting = 172345, Northing = 4321000 }), "YE72")
  CTD.dcs.mgrsGrid = function(point)
    if point.x < 1000 then return "YE81" end
    return "YE72"
  end
  local near = CTD.logistics.registerMash("MASH 01", { x = 100, y = 0 }, true)
  near.patients = 4
  local far = CTD.logistics.registerMash("MASH 02", { x = 5000, y = 0 }, true)
  far.patients = 0
  CTD.logistics.refreshMashLabels()
  T.eq(w.drawings["mash-MASH 01"].text, "MASH")
  T.eq(w.drawings["mash-MASH 01"].side, "blue")
  T.eq(w.drawings["mash-MASH 01"].color[3], 1)
  local status = CTD.logistics.mashStatus({ x = 0, y = 0 })
  T.eq(status, "MASH YE81 - 0.1 km - 4/30 pilots\nMASH YE72 - 5.0 km - 0/30 pilots")
  T.eq(CTD.logistics.admitPatients("MASH 01", 25), 25)
  T.eq(CTD.logistics.admitPatients("MASH 01", 10), 1)
  T.ok(CTD.logistics.mashFull("MASH 01"))
  T.eq(CTD.logistics.startTransport("herc", "MASH 01", 30), 30)
  T.eq(CTD.state.mashes["MASH 01"].patients, 0)
  T.eq(CTD.logistics.completeTransport("herc"), 30)
  CTD.logistics.packMash("MASH 01")
  T.eq(w.drawings["mash-MASH 01"], nil)
end)

T.test("FARP crate template is copied from the Humvee so Get crates can list it", function()
  T.fresh()
  dofile("src/ctd/ctld.lua")
  _DATABASE = { Templates = { Groups = {
    CTD_TPL_BLUE_HMMWV_TOW = {
      GroupName = "CTD_TPL_BLUE_HMMWV_TOW",
      Template = { name = "CTD_TPL_BLUE_HMMWV_TOW", units = { { name = "tow" } } },
    },
  } } }
  T.ok(CTD.ctld.ensureKitTemplate("CTD_TPL_BLUE_FARP_KIT"))
  T.ok(CTD.ctld.ensureKitTemplate("CTD_TPL_BLUE_MASH_KIT"))
  T.ok(CTD.ctld.ensureKitTemplate("CTD_TPL_BLUE_UHREPAIR_KIT"))
  T.eq(_DATABASE.Templates.Groups.CTD_TPL_BLUE_MASH_KIT.Template.name, "CTD_TPL_BLUE_MASH_KIT")
  local kit = _DATABASE.Templates.Groups.CTD_TPL_BLUE_FARP_KIT
  T.eq(kit.Template.name, "CTD_TPL_BLUE_FARP_KIT")
  T.eq(kit.Template.units[1].name, "tow")
  kit.Template.units[1].name = "changed"
  T.eq(_DATABASE.Templates.Groups.CTD_TPL_BLUE_HMMWV_TOW.Template.units[1].name, "tow")
  _DATABASE = nil
end)

T.test("captured outposts extend the blue zone", function()
  local w = setup()
  w.zones = { { name = "CTD_OUTPOST_KAFR", point = { x = 90000, y = 0 }, radius = 200 } }
  CTD.outposts.discover()
  T.ok(not CTD.logistics.inBlueZone({ x = 90000, y = 0 }))
  CTD.state.outposts.CTD_OUTPOST_KAFR = { status = "captured" }
  T.ok(CTD.logistics.inBlueZone({ x = 90000, y = 1000 }))
end)

T.test("an existing FARP label stays up and the crate count is rewritten on it", function()
  local textCalls, updates = {}, {}
  trigger = { action = {
    textToAll = function(_, id, _, _, _, _, _, text) textCalls[#textCalls + 1] = { id = id, text = text } end,
    setMarkupText = function(id, text) updates[#updates + 1] = { id = id, text = text } end,
    setMarkupPositionStart = function() end,
    removeMark = function() end,
  } }
  land = { getHeight = function() return 0 end }
  world = { event = {
    S_EVENT_BIRTH = 1, S_EVENT_DEAD = 2, S_EVENT_UNIT_LOST = 3, S_EVENT_PILOT_DEAD = 4,
    S_EVENT_EJECTION = 5, S_EVENT_CRASH = 6, S_EVENT_PLAYER_LEAVE_UNIT = 7, S_EVENT_KILL = 8,
    S_EVENT_SHOT = 9, S_EVENT_LAND = 10, S_EVENT_MARK_ADDED = 11, S_EVENT_MARK_CHANGE = 12,
    S_EVENT_MARK_REMOVED = 13,
  } }
  local saved = CTD.dcs
  dofile("src/ctd/dcs.lua")
  CTD.dcs.drawLabel("farp-stock-static1-7", "blue", { x = 40763, y = 9510 }, "FARP COPPERHEAD\nCrates: 49", 18, 900001)
  CTD.dcs.drawLabel("farp-stock-static1-7", "blue", { x = 40763, y = 9510 }, "FARP COPPERHEAD\nCrates: 74", 18, 900001)
  T.eq(#textCalls, 1)
  T.ok(textCalls[1].id ~= 900001)
  T.eq(textCalls[1].text, "FARP COPPERHEAD\nCrates: 49")
  T.eq(#updates, 1)
  T.eq(updates[1].id, textCalls[1].id)
  T.eq(updates[1].text, "FARP COPPERHEAD\nCrates: 74")
  CTD.dcs = saved
  trigger, land, world = nil, nil, nil
end)

T.test("a save copy retires a built FARP whose pad was deleted in the editor", function()
  local w = T.fresh()
  CTD.world.hostingSaveCopy = true
  CTD.state.farps["FARP Mustang"] = { name = "FARP Mustang", label = "FARP Mustang", x = 0, y = 0, built = true, crates = 3 }
  CTD.state.farps["FARP Bronco"] = { name = "FARP Bronco", label = "FARP Bronco", x = 0, y = 0, built = true, crates = 3 }
  CTD.state.farps["FARP Pinto"] = { name = "FARP Pinto", label = "FARP Pinto", x = 0, y = 0, pending = true, crates = 0 }
  CTD.state.padStock = { ["FARP Mustang"] = { fuelKg = 800, missiles = {}, granted = true } }
  w.statics["FARP Bronco"] = { alive = true, typeName = "FARP", side = "blue", point = { x = 5000, y = 6000 } }
  local destroyed = {}
  w.dcs.objectExists = function(name) return w.statics[name] ~= nil end
  w.dcs.destroyNamed = function(name) destroyed[name] = true end
  local removed = CTD.logistics.dropDeletedFarps()
  T.eq(#removed, 1)
  T.eq(removed[1], "FARP Mustang")
  T.eq(CTD.state.farps["FARP Mustang"], nil, "the name goes back to the bank")
  T.eq(CTD.state.padStock["FARP Mustang"], nil)
  T.eq(destroyed["FARP Mustang Tent"], true, "its tent goes too, so it is not found again as an editor FARP")
  T.eq(CTD.state.farps["FARP Bronco"].x, 5000, "a pad moved in the editor moves its load zone")
  T.ok(CTD.state.farps["FARP Pinto"], "a marked FARP with no pad yet still spawns")
end)

T.test("a built logistics center survives every restart into a save copy and goes only when its tent is deleted", function()
  local w = T.fresh()
  CTD.world.hostingSaveCopy = true
  CTD.state.farps["LC Akrotiri"] = { name = "LC Akrotiri", x = 0, y = 0, lc = true, built = true, pending = false, crates = -1, airbase = "Akrotiri" }
  w.statics["LC Akrotiri Tent"] = { alive = true, typeName = "FARP Tent", side = "blue", point = { x = 0, y = 0 } }
  w.dcs.objectExists = function(name) return w.statics[name] ~= nil and w.statics[name].alive end
  w.dcs.destroyNamed = function() end
  for _ = 1, 3 do
    T.eq(#CTD.logistics.dropDeletedFarps(), 0, "a warehouse or slot change in the editor keeps the tent and the center")
  end
  T.ok(CTD.state.farps["LC Akrotiri"], "still a logistics center")
  T.eq(CTD.state.farps["LC Akrotiri"].crates, -1)
  w.statics["LC Akrotiri Tent"] = nil
  T.eq(CTD.logistics.dropDeletedFarps()[1], "LC Akrotiri", "deleting the tent in the editor retires it")
end)

T.test("a removed FARP's tent that DCS still lists is not adopted as an editor FARP", function()
  local w = T.fresh()
  CTD.world.hostingSaveCopy = true
  CTD.state.farps["FARP OUTLAW"] = { name = "FARP OUTLAW", label = "FARP OUTLAW", x = 60000, y = 5000, built = true, crates = 0 }
  -- The destroy has not taken effect yet, as in dcs.log on 2026-12-04.
  w.statics["FARP OUTLAW Tent"] = { alive = true, typeName = "FARP Tent", side = "blue", point = { x = 60000, y = 4930 } }
  w.dcs.objectExists = function(name) return w.statics[name] ~= nil and w.statics[name].alive end
  w.dcs.destroyNamed = function() end
  T.eq(CTD.logistics.dropDeletedFarps()[1], "FARP OUTLAW")
  CTD.logistics.discoverEditorPads()
  T.eq(CTD.state.farps["FARP OUTLAW Tent"], nil)
  T.eq(next(CTD.state.farps), nil)
end)

T.test("an editor FARP whose pad or tent is gone leaves the save with its label and Humvee", function()
  local w = T.fresh()
  CTD.world.hostingSaveCopy = true
  CTD.state.farps["FARP OUTLAW Tent"] = { name = "FARP OUTLAW Tent", label = "FARP OUTLAW", x = 60000, y = 4930, editor = true, crates = 0 }
  CTD.state.farps["static1-9"] = { name = "static1-9", label = "FARP MUSTANG", x = 50000, y = 9510, editor = true, crates = 4 }
  CTD.state.farps["static1-5"] = { name = "static1-5", label = "FARP GHOST", x = 70000, y = 0, editor = true, crates = 4 }
  CTD.state.farps["LC Bassel"] = { name = "LC Bassel", x = 0, y = 0, editor = true, lc = true, crates = -1 }
  w.statics["static1-9"] = { alive = true, typeName = "FARP Tent", side = "blue", point = { x = 50000, y = 9510 } }
  w.airbasePads["static1-5"] = { name = "static1-5", point = { x = 70000, y = 0 }, side = "blue" }
  local destroyed = {}
  w.dcs.objectExists = function(name) return w.statics[name] ~= nil and w.statics[name].alive end
  w.dcs.destroyNamed = function(name) destroyed[name] = true end
  w.drawings["farp-stock-FARP OUTLAW Tent"] = { text = "FARP OUTLAW" }
  local removed = CTD.logistics.dropGhostEditorFarps()
  T.eq(#removed, 1)
  T.eq(removed[1], "FARP OUTLAW Tent")
  T.eq(CTD.state.farps["FARP OUTLAW Tent"], nil)
  T.eq(destroyed["FARP OUTLAW Tent Humvee"], true, "its service Humvee goes")
  T.eq(w.drawings["farp-stock-FARP OUTLAW Tent"], nil, "its map label goes")
  T.ok(CTD.state.farps["static1-9"], "an editor FARP whose tent stands stays")
  T.ok(CTD.state.farps["static1-5"], "an editor FARP whose pad is only in the airbase list stays")
  T.ok(CTD.state.farps["LC Bassel"], "a logistics center stays")

  CTD.world.hostingSaveCopy = false
  CTD.state.farps["FARP OUTLAW Tent"] = { name = "FARP OUTLAW Tent", x = 60000, y = 4930, editor = true }
  T.eq(#CTD.logistics.dropGhostEditorFarps(), 0, "td_syria_start.miz is left alone")
end)

T.test("td_syria_start.miz never retires a FARP for a missing pad", function()
  local w = T.fresh()
  CTD.world.hostingSaveCopy = false
  CTD.state.farps["FARP Mustang"] = { name = "FARP Mustang", label = "FARP Mustang", x = 0, y = 0, built = true, crates = 3 }
  w.dcs.objectExists = function() return false end
  T.eq(#CTD.logistics.dropDeletedFarps(), 0)
  T.ok(CTD.state.farps["FARP Mustang"])
end)

T.test("a built FARP's tent left behind in the editor is not a new FARP", function()
  local w = T.fresh()
  CTD.state.farps["FARP Bronco"] = { name = "FARP Bronco", label = "FARP Bronco", x = 0, y = 0, built = true, crates = 3 }
  w.statics["FARP Bronco Tent"] = { alive = true, typeName = "FARP Tent", side = "blue", point = { x = 9000, y = 9000 } }
  CTD.logistics.discoverEditorPads()
  local count = 0
  for _ in pairs(CTD.state.farps) do count = count + 1 end
  T.eq(count, 1)
end)

T.test("crates and vehicles sitting on FARP landing spots are cleared so dynamic spawn has room", function()
  local w = T.fresh()
  local pad = { x = 40763.79, y = 9580.98 }
  local function at(dx, dy) return { x = pad.x + dx, y = pad.y + dy } end
  w.statics["static1-4"] = { alive = true, typeName = "FARP", side = "blue", point = at(0, 0) }
  w.statics["static1-11"] = { alive = true, typeName = "ammo_cargo", side = "blue", point = at(22, 23) }
  w.statics["static1-6"] = { alive = true, typeName = "Windsock", side = "blue", point = at(50, 0) }
  w.statics["static1"] = { alive = true, typeName = "FARP Fuel Depot", side = "blue", point = at(-37, -65) }
  w.statics["static1-7"] = { alive = true, typeName = "FARP Tent", side = "blue", point = at(0, -70) }
  w.statics["FARP Outlaw"] = { alive = true, typeName = "FARP", side = "blue", point = { x = 60000, y = 0 } }
  w.statics["CTLD crate 7"] = { alive = true, typeName = "container_cargo", side = "neutral", point = { x = 60010, y = 5 } }
  w.statics["Far crate"] = { alive = true, typeName = "ammo_cargo", side = "blue", point = at(0, 300) }
  w.units = {
    { name = "vehicle1-3", typeName = "Hummer", side = "blue", ground = true, pos = at(0, -45) },
    { name = "Built Abrams", typeName = "M-1 Abrams", side = "blue", ground = true, pos = at(8, 4) },
  }
  CTD.state.farps["FARP Outlaw"] = { name = "FARP Outlaw", label = "FARP Outlaw", x = 60000, y = 0, built = true }
  local removed = CTD.logistics.clearPads()
  table.sort(removed)
  T.eq(table.concat(removed, ","), "Built Abrams,CTLD crate 7,static1-11")
  T.ok(not w.statics["static1-11"].alive, "the editor ammo crate on static1-4 goes")
  T.ok(w.statics["static1-4"].alive and w.statics["FARP Outlaw"].alive, "pads stay")
  T.ok(w.statics["static1-6"].alive and w.statics["static1"].alive and w.statics["static1-7"].alive, "service pieces stay")
  T.ok(w.statics["Far crate"].alive, "crates away from the pad stay")
  T.eq(#w.destroyedUnits, 1)
  T.eq(#CTD.logistics.clearPads(), 0, "a second pass finds nothing")
end)

T.test("FARP WARHORSE is credited one ton of fuel and 10 crates once", function()
  T.fresh()
  CTD.state.farps["FARP WARHORSE"] = { name = "FARP WARHORSE", x = 0, y = 0, built = true, crates = 0 }
  CTD.state.padStock = { ["FARP WARHORSE"] = { fuelKg = 0, missiles = {}, granted = true } }
  CTD.logistics.applyCredits()
  T.eq(CTD.state.farps["FARP WARHORSE"].crates, 10)
  T.eq(CTD.state.padStock["FARP WARHORSE"].fuelKg, 1000)
  CTD.state.farps["FARP WARHORSE"].crates = 4
  CTD.state.padStock["FARP WARHORSE"].fuelKg = 200
  CTD.logistics.applyCredits()
  T.eq(CTD.state.farps["FARP WARHORSE"].crates, 4, "a later launch does not add the crates again")
  T.eq(CTD.state.padStock["FARP WARHORSE"].fuelKg, 200, "a later launch does not add the fuel again")
end)

T.test("a FARP tent hands out FARP crates from its stock and still refuses general supply", function()
  T.fresh()
  dofile("src/ctd/ctld.lua")
  CTD.state.farps["FARP WARHORSE"] = { name = "FARP WARHORSE", x = 0, y = 0, built = true, crates = 10 }
  local replies = {}
  local inst = { _SendMessage = function(_, text) replies[#replies + 1] = text end }
  CTD.ctld.instance = inst
  CTD.ctld.installHooks(inst)
  local unit = { GetVec2 = function() return { x = 10, y = 10 } end }
  local farpCrate = { GetName = function() return "FARP Crate" end, GetCratesNeeded = function() return 1 end }
  local supply = { GetName = function() return "General supply" end, GetCratesNeeded = function() return 1 end }
  T.eq(inst:CanGetCrates({}, unit, farpCrate, 1), true)
  T.eq(CTD.state.farps["FARP WARHORSE"].crates, 9)
  T.eq(inst:CanGetCrates({}, unit, supply, 1), false)
  T.eq(CTD.state.farps["FARP WARHORSE"].crates, 9, "general supply does not draw the stock")
  T.ok(replies[#replies]:find("General supply"))
end)
