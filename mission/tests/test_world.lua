T.test("world restore brings back a dropped Humvee and drops a destroyed editor unit", function()
  T.fresh()
  CTD.state.farps["FARP 01"] = { x = 1, y = 2, built = true }
  local saved = {
    baselineReady = true,
    baseline = { ["Tank 1"] = true, ["Shed"] = true },
    objects = {
      { name = "Shed", kind = "static", x = 10, y = 10, origin = "baseline" },
      { name = "CTD_TPL_BLUE_HMMWV_TOW#001", kind = "vehicle", x = 50, y = 80, origin = "runtime" },
      { name = "FARP 01", kind = "static", x = 1, y = 2, origin = "farp", farp = true },
      { name = "FARP 01 Humvee", kind = "vehicle", x = 3, y = 4, origin = "farp" },
    },
  }
  local alive = {
    { name = "Tank 1", x = 0, y = 0 },
    { name = "Shed", x = 10, y = 10 },
    { name = "New Truck", x = 5, y = 5 },
    { name = "Garrison Alpha", x = 9, y = 9 },
    { name = "CTD_TPL_BLUE_HMMWV_TOW", x = 1, y = 1 },
  }
  local plan = CTD.world.plan(saved, alive)
  T.eq(#plan.spawn, 1)
  T.eq(plan.spawn[1].name, "CTD_TPL_BLUE_HMMWV_TOW#001")
  T.eq(#plan.destroy, 1)
  T.eq(plan.destroy[1], "Tank 1")
  T.eq(#plan.adopt, 1)
  T.eq(plan.adopt[1], "New Truck")
  T.eq(#plan.refresh, 0)
end)

T.test("a renamed FARP does not restore its old service Humvee", function()
  T.fresh()
  CTD.state.farps["static1-4"] = { name = "static1-4", label = "FARP MUSTANG", x = 1, y = 2, editor = true }
  local plan = CTD.world.plan({
    baseline = {},
    objects = {
      { name = "FARP MUSTANG Humvee", kind = "vehicle", x = 3, y = 4 },
      { name = "CTD_TPL_BLUE_HMMWV_TOW#001", kind = "vehicle", x = 50, y = 80 },
    },
  }, {})
  T.eq(#plan.spawn, 1)
  T.eq(plan.spawn[1].name, "CTD_TPL_BLUE_HMMWV_TOW#001")
  T.ok(CTD.world.farpOwned("FARP MUSTANG Humvee"))
  T.ok(CTD.world.farpOwned("static1-4 Tent"))
end)

T.test("a moved Humvee is respawned at the saved point", function()
  T.fresh()
  local saved = {
    baseline = {},
    objects = {
      { name = "CTD_TPL_BLUE_HMMWV_TOW-1", kind = "vehicle", x = 1000, y = 2000, origin = "runtime" },
    },
  }
  local plan = CTD.world.plan(saved, { { name = "CTD_TPL_BLUE_HMMWV_TOW-1", x = 0, y = 0 } })
  T.eq(#plan.refresh, 1)
  T.eq(#plan.spawn, 0)
end)

T.test("the hook can reassemble the world save from slices", function()
  T.fresh()
  CTD.world._payload = "{\n  name = \"Humvee #1\",\n}\n"
  T.eq(CTD.world.payloadSlice(1, 10), "{\n  name =")
  T.eq(CTD.world.payloadSlice(2, 10), " \"Humvee #")
  local n = #CTD.world._payload
  local parts = {}
  for i = 1, math.ceil(n / 10) do parts[#parts + 1] = CTD.world.payloadSlice(i, 10) end
  T.eq(table.concat(parts), CTD.world._payload)
end)

T.test("world capture leaves a decommissioned pad out of the object list and names it for the export", function()
  local w = T.fresh()
  CTD.state.retiredPads = { ["static1-4"] = true }
  w.dcs.snapshotGround = function()
    return {
      { name = "static1-4", kind = "static", x = 5, y = 5 },
      { name = "Shed", kind = "static", x = 1, y = 2 },
    }
  end
  T.ok(CTD.world.capture())
  local names = {}
  for _, obj in ipairs(CTD.state.world.objects) do names[obj.name] = true end
  T.eq(names["static1-4"], nil)
  T.eq(names["Shed"], true)
  T.eq(CTD.state.world.seen["static1-4"], true)
  T.eq(CTD.state.world.retired[1], "static1-4")
end)

T.test("world capture records a runtime Humvee and keeps the editor baseline", function()
  local w = T.fresh()
  local roster = {
    { name = "Shed", kind = "static", x = 1, y = 2 },
    { name = "Garrison North", kind = "vehicle", x = 3, y = 4 },
  }
  w.dcs.snapshotGround = function() return roster end
  T.ok(CTD.world.capture())
  T.eq(CTD.state.world.baseline["Shed"], true)
  T.eq(CTD.state.world.baselineReady, true)
  roster = {
    { name = "Shed", kind = "static", x = 1, y = 2 },
    { name = "CTD_TPL_BLUE_HMMWV_TOW#001", kind = "vehicle", x = 8, y = 9 },
    { name = "Garrison North", kind = "vehicle", x = 3, y = 4 },
  }
  T.ok(CTD.world.capture())
  T.eq(CTD.state.world.baseline["CTD_TPL_BLUE_HMMWV_TOW#001"], nil)
  local origins = {}
  for _, obj in ipairs(CTD.state.world.objects) do origins[obj.name] = obj.origin end
  T.eq(origins["Shed"], "baseline")
  T.eq(origins["CTD_TPL_BLUE_HMMWV_TOW#001"], "runtime")
  T.eq(origins["Garrison North"], nil)
  T.ok(w.files["save/world.lua"]:find("HMMWV"))
end)

T.test("world capture lists FARPs, pad fuel, and every name it has saved for the mission file", function()
  local w = T.fresh()
  CTD.state.farps["FARP Mustang"] = { name = "FARP Mustang", x = 100, y = 200, built = true, label = "FARP Mustang" }
  CTD.state.farps["FARP Bronco"] = { name = "FARP Bronco", x = 300, y = 400, pending = true, label = "FARP Bronco" }
  CTD.state.farps["CTD_FARP_Zone"] = { name = "CTD_FARP_Zone", x = 1, y = 1, lc = true }
  CTD.state.padStock = { ["FARP Mustang"] = { fuelKg = 1500, missiles = {}, granted = true }, Huge = { fuelKg = 5000000 } }
  local roster = { { name = "Truck", kind = "vehicle", x = 1, y = 2 } }
  w.dcs.snapshotGround = function() return roster end
  CTD.world.capture()
  roster = {}
  CTD.world.capture()
  local saved = CTD.state.world
  T.eq(saved.seen["Truck"], true, "a dead truck stays known so the export can remove it")
  local names = {}
  for _, rec in ipairs(saved.farps) do names[rec.name] = rec end
  T.ok(names["FARP Mustang"] and names["FARP Bronco"], "built and marked FARPs are listed")
  T.eq(names["FARP Bronco"].pending, true)
  T.eq(names["CTD_FARP_Zone"], nil, "a zone-only record with no pad is left out")
  T.eq(saved.pads["FARP Mustang"], 1500)
  T.eq(saved.pads.Huge, nil, "an unlimited reading is not a delivery")
  T.eq(#saved.farpServices, 5)
  T.eq(saved.airframes, 999)
  local hasC130 = false
  for _, typeName in ipairs(saved.helicopters) do if typeName == "C-130J-30" then hasC130 = true end end
  T.eq(hasC130, false, "fixed wing never gets a FARP slot")
end)

local function hostedSaveCopy(w, stamp)
  table.insert(w.zones, { name = "CTD_SAVE_COPY", point = { x = 0, y = 0 }, radius = 50 })
  w.dcs.zoneProperty = function(zone, key)
    if zone == "CTD_SAVE_COPY" and key == "savedAt" then return stamp end
  end
end

T.test("a save copy keeps the units the editor left in it", function()
  local w = T.fresh()
  CTD.state.world = {
    baselineReady = true, savedAt = 5000,
    baseline = { Shed = true },
    objects = {
      { name = "Shed", kind = "static", x = 1, y = 2 },
      { name = "Deleted Humvee", kind = "vehicle", x = 5, y = 5 },
      { name = "Moved Tank", kind = "vehicle", x = 0, y = 0 },
    },
  }
  hostedSaveCopy(w, "4990")
  local spawned, destroyed = {}, {}
  w.dcs.spawnSnapshot = function(obj) spawned[#spawned + 1] = obj.name end
  w.dcs.destroyNamed = function(name) destroyed[#destroyed + 1] = name end
  w.dcs.groundRoster = function()
    return { { name = "Moved Tank", x = 900, y = 900 }, { name = "Editor Truck", x = 7, y = 7 } }
  end
  local plan = CTD.world.restore()
  T.eq(CTD.world.hostingSaveCopy, true)
  T.eq(#spawned, 0, "a vehicle deleted in the editor stays deleted, and a shed the editor removed is not rebuilt")
  T.eq(#destroyed, 0, "a tank moved in the editor is not dragged back")
  T.eq(plan.adopt[1], "Editor Truck")
  T.eq(CTD.state.world.baseline["Editor Truck"], true)
end)

T.test("an old save copy falls back to putting units back from the save", function()
  local w = T.fresh()
  CTD.state.world = {
    baselineReady = true, savedAt = 100000, baseline = {},
    objects = { { name = "Built Humvee", kind = "vehicle", x = 5, y = 5 } },
  }
  hostedSaveCopy(w, "1000")
  local spawned = {}
  w.dcs.spawnSnapshot = function(obj) spawned[#spawned + 1] = obj.name end
  w.dcs.groundRoster = function() return {} end
  CTD.world.restore()
  T.eq(CTD.world.hostingSaveCopy, false)
  T.eq(spawned[1], "Built Humvee")
  T.ok(w.messages[#w.messages].text:find("older than the save"), "the host is told to use the newer file")
end)

local function nasams(name, typeName, x, y)
  return { name = name, type = typeName, x = x, y = y, heading = 0 }
end

T.test("a stacked NASAMS group keeps one vehicle of each type", function()
  T.fresh()
  local units = {}
  for i = 1, 99 do
    units[i] = nasams("LN-" .. i, "NASAMS_LN_C", 1000, 2000)
  end
  units[#units + 1] = nasams("CP-1", "NASAMS_Command_Post", 1001, 2000)
  units[#units + 1] = nasams("RD-1", "NASAMS_Radar_MPQ64F1", 1002, 2004)
  local plan = CTD.world.planNasamsSites({
    { name = "CTD_TPL_BLUE_NASAMS_LNC#001", kind = "vehicle", x = 1000, y = 2000, units = units },
  })
  T.eq(#plan.spawn, 0)
  T.eq(#plan.destroyGroups, 0)
  T.eq(#plan.destroyUnits, 98)
end)

T.test("NASAMS pieces within 500 m become one site and keep their positions", function()
  T.fresh()
  local plan = CTD.world.planNasamsSites({
    { name = "CTD_TPL_BLUE_NASAMS_C2#001", x = 0, y = 0, units = { nasams("C2", "NASAMS_Command_Post", 0, 0) } },
    { name = "CTD_TPL_BLUE_NASAMS_RADAR#001", x = 80, y = 0, units = { nasams("RD", "NASAMS_Radar_MPQ64F1", 80, 0) } },
    { name = "CTD_TPL_BLUE_NASAMS_LNC#001", x = 40, y = 30, units = { nasams("LN", "NASAMS_LN_C", 40, 30) } },
    { name = "Roland", x = 10, y = 10, units = { { name = "R", type = "Roland ADS", x = 10, y = 10 } } },
  })
  T.eq(#plan.spawn, 1)
  T.eq(plan.spawn[1].name, "NASAMS SITE 01")
  T.eq(#plan.spawn[1].units, 3)
  T.eq(plan.spawn[1].units[1].skill, "Excellent")
  T.eq(plan.spawn[1].units[2].x, 40)
  T.eq(#plan.destroyGroups, 3)
  T.eq(plan.destroyGroups[1], "CTD_TPL_BLUE_NASAMS_C2#001")
end)

T.test("a second launcher beside an existing NASAMS site gets a new site name", function()
  T.fresh()
  local plan = CTD.world.planNasamsSites({
    {
      name = "NASAMS SITE 01", x = 0, y = 0,
      units = {
        nasams("NASAMS SITE 01-1", "NASAMS_Command_Post", 0, 0),
        nasams("NASAMS SITE 01-2", "NASAMS_Radar_MPQ64F1", 30, 0),
      },
    },
    { name = "CTD_TPL_BLUE_NASAMS_LNB#004", x = 60, y = 10, units = { nasams("LN", "NASAMS_LN_B", 60, 10) } },
  })
  T.eq(plan.spawn[1].name, "NASAMS SITE 02")
  T.eq(#plan.spawn[1].units, 3)
  T.eq(#plan.destroyGroups, 2)
end)

T.test("NASAMS pieces more than 500 m apart stay separate", function()
  T.fresh()
  local plan = CTD.world.planNasamsSites({
    { name = "CTD_TPL_BLUE_NASAMS_C2#001", x = 0, y = 0, units = { nasams("C2", "NASAMS_Command_Post", 0, 0) } },
    { name = "CTD_TPL_BLUE_NASAMS_RADAR#001", x = 800, y = 0, units = { nasams("RD", "NASAMS_Radar_MPQ64F1", 800, 0) } },
  })
  T.eq(#plan.spawn, 0)
  T.eq(#plan.destroyGroups, 0)
  T.eq(#plan.destroyUnits, 0)
end)

T.test("a NASAMS template is thinned and is not merged into the player site", function()
  T.fresh()
  local plan = CTD.world.planNasamsSites({
    {
      name = "CTD_TPL_BLUE_NASAMS_LNC", x = 15, y = 15,
      units = {
        nasams("CTD_TPL_BLUE_NASAMS_LNC-1", "NASAMS_LN_C", 15, 15),
        nasams("CTD_TPL_BLUE_NASAMS_LNC-2", "NASAMS_LN_C", 15, 15),
      },
    },
    { name = "CTD_TPL_BLUE_NASAMS_C2#001", x = 0, y = 0, units = { nasams("C2", "NASAMS_Command_Post", 0, 0) } },
  })
  T.eq(#plan.spawn, 0)
  T.eq(#plan.destroyGroups, 0)
  T.eq(plan.destroyUnits[1], "CTD_TPL_BLUE_NASAMS_LNC-2")
end)

T.test("td_syria_start.miz has no marker, so missing units come back as before", function()
  local w = T.fresh()
  CTD.state.world = { baselineReady = true, baseline = {}, objects = { { name = "Built Humvee", kind = "vehicle", x = 5, y = 5 } } }
  local spawned = {}
  w.dcs.spawnSnapshot = function(obj) spawned[#spawned + 1] = obj.name end
  w.dcs.groundRoster = function() return {} end
  CTD.world.restore()
  T.eq(CTD.world.hostingSaveCopy, false)
  T.eq(spawned[1], "Built Humvee")
end)

T.test("a relief column is saved with the waypoint it has not reached", function()
  local w = T.fresh()
  CTD.world.rememberRoute("Column 1#001", { x = 5000, y = 0 }, true, 80)
  CTD.world.rememberRoute("Relief 1-2 3#009", { x = 9000, y = 40 }, true, 80)
  w.dcs.snapshotGround = function()
    return {
      { name = "Column 1#001", kind = "vehicle", x = 100, y = 0, coalition = "red",
        units = { { name = "Column 1#001-01", type = "T-72B", x = 100, y = 0 } } },
      { name = "Relief 1-2 3#009", kind = "vehicle", x = 200, y = 40, coalition = "red",
        units = { { name = "Relief 1-2 3#009-01", type = "BMP-2", x = 200, y = 40 } } },
    }
  end
  T.ok(CTD.world.capture())
  T.eq(CTD.world.excluded("Column 1#001"), false)
  T.eq(CTD.world.excluded("Relief 1 1#001"), false)
  local byName = {}
  for _, obj in ipairs(CTD.state.world.objects) do byName[obj.name] = obj end
  T.eq(byName["Column 1#001"].route.x, 5000)
  T.eq(byName["Column 1#001"].route.onRoad, true)
  T.eq(byName["Relief 1-2 3#009"].route.y, 40)
  T.ok(w.files["save/world.lua"]:find("Column 1#001", 1, true))
end)

T.test("a column that arrived is parked and a dead column's waypoint is dropped", function()
  local w = T.fresh()
  CTD.state.routes = {
    ["Column 1#001"] = { x = 100, y = 0, onRoad = true, speed = 80 },
    ["Column 1#002"] = { x = 9000, y = 0, onRoad = true, speed = 80 },
  }
  w.dcs.snapshotGround = function()
    return { { name = "Column 1#001", kind = "vehicle", x = 80, y = 0, units = { { name = "Column 1#001-01", x = 80, y = 0 } } } }
  end
  CTD.world.capture()
  T.eq(CTD.state.world.objects[1].route.hold, true)
  T.eq(CTD.state.routes["Column 1#001"], nil)
  T.eq(CTD.state.routes["Column 1#002"], nil)
end)

T.test("mission start tasks a saved column onward and leaves one that arrived parked", function()
  local w = T.fresh()
  CTD.state.routes = {
    ["Column 1#001"] = { x = 5000, y = 0, onRoad = true, speed = 80 },
    ["Column 1#002"] = { x = 90, y = 0, onRoad = true, speed = 80 },
  }
  w.groups["Column 1#001"] = { pos = { x = 100, y = 0 }, alive = 1, side = "red", alias = "Column 1" }
  w.groups["Column 1#002"] = { pos = { x = 80, y = 0 }, alive = 1, side = "red", alias = "Column 1" }
  CTD.world.resumeRoutes()
  T.eq(w.groups["Column 1#001"].routedTo.x, 5000)
  T.eq(w.groups["Column 1#002"].routedTo, nil)
  T.eq(CTD.state.routes["Column 1#002"], nil)
  T.eq(CTD.state.routes["Column 1#001"].x, 5000)
end)
