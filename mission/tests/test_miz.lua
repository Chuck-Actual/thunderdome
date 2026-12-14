local function loadMiz()
  CTD_INFLATE = dofile("src/ctd/inflate.lua")
  return dofile("src/ctd/miz.lua")
end

local function sampleMission()
  return {
    theatre = "Syria",
    coalition = {
      blue = {
        country = {
          {
            id = 2,
            vehicle = {
              group = {
                {
                  name = "Tank 1",
                  task = "Ground Nothing",
                  x = 0, y = 0,
                  groupId = 10,
                  route = { points = { { x = 0, y = 0, action = "On Road" } } },
                  units = { { name = "Tank 1", type = "M-1 Abrams", x = 0, y = 0, unitId = 11, skill = "Excellent" } },
                },
                {
                  name = "CTD_TPL_BLUE_HMMWV_TOW",
                  x = 5, y = 5,
                  units = { { name = "CTD_TPL_BLUE_HMMWV_TOW", type = "Hummer", x = 5, y = 5, unitId = 12 } },
                },
              },
            },
            plane = {
              group = {
                { name = "Viper", units = { { name = "Viper", type = "F-16C_50", unitId = 40 } } },
              },
            },
          },
        },
      },
    },
  }
end

T.test("editor patch adds a Humvee, moves a tank, and deletes a dead one", function()
  local miz = loadMiz()
  local mission = sampleMission()
  mission.coalition.blue.country[1].vehicle.group[#mission.coalition.blue.country[1].vehicle.group + 1] = {
    name = "Old Truck", x = 1, y = 1, units = { { name = "Old Truck", type = "Ural-375", unitId = 13 } },
  }
  miz.patch(mission, {
    baseline = { ["Tank 1"] = true, ["Old Truck"] = true },
    farps = { { name = "FARP 01", x = 8, y = 9, pending = true } },
    objects = {
      { name = "Tank 1", kind = "vehicle", origin = "baseline", x = 30, y = 40, units = { { name = "Tank 1", x = 30, y = 40, heading = 1.5 } } },
      { name = "CTD_TPL_BLUE_HMMWV_TOW#001", kind = "vehicle", origin = "runtime", coalition = "blue", country = 2, x = 100, y = 200,
        units = { { name = "Humvee unit", type = "Hummer", x = 100, y = 200, heading = 0.2 } } },
      { name = "FARP 01", kind = "static", origin = "farp", coalition = "blue", country = 2, farp = true, type = "FARP",
        x = 8, y = 9, heading = 0, freq = 127.5 },
    },
  })
  local groups = mission.coalition.blue.country[1].vehicle.group
  local names = {}
  for _, g in ipairs(groups) do names[g.name] = g end
  T.ok(names["Tank 1"], "tank stays")
  T.eq(names["Tank 1"].x, 30)
  T.eq(names["Tank 1"].units[1].skill, "Excellent")
  T.eq(names["Tank 1"].route.points[1].action, "On Road")
  T.ok(names["CTD_TPL_BLUE_HMMWV_TOW"], "template stays")
  T.ok(names["CTD_TPL_BLUE_HMMWV_TOW#001"], "built humvee added")
  T.eq(names["Old Truck"], nil)
  T.eq(mission.coalition.blue.country[1].plane.group[1].name, "Viper")
  local statics = mission.coalition.blue.country[1].static.group
  T.eq(statics[1].name, "FARP 01")
  T.eq(statics[1].units[1].dynamicSpawn, true)
  T.eq(statics[1].units[1].allowHotStart, true)
  T.eq(statics[1].units[1].category, "Heliports")
end)

T.test("red ground groups are hidden from the slot map and blue groups are left as they were", function()
  local miz = loadMiz()
  local mission = sampleMission()
  mission.coalition.blue.country[1].vehicle.group[1].visible = true
  mission.coalition.blue.country[1].vehicle.group[1].hidden = false
  mission.coalition.red = {
    country = {
      {
        id = 0,
        name = "Russia",
        vehicle = { group = {
          { name = "SA-6", visible = true, hidden = false, x = 1, y = 2, groupId = 50,
            units = { { name = "SA-6", type = "Kub 1S91 str", x = 1, y = 2, unitId = 51 } } },
        } },
        static = { group = {
          { name = "Red Shed", hidden = false, x = 3, y = 4,
            units = { { name = "Red Shed", type = "Shelter", x = 3, y = 4, unitId = 52 } } },
        } },
      },
    },
  }
  miz.patch(mission, {
    baseline = {},
    seen = {},
    objects = {
      { name = "Red Tank", kind = "vehicle", coalition = "red", country = 0, x = 9, y = 9,
        units = { { name = "Red Tank", type = "T-72B", x = 9, y = 9 } } },
    },
  })
  local redGroups = {}
  for _, g in pairs(mission.coalition.red.country[1].vehicle.group) do redGroups[g.name] = g end
  T.eq(redGroups["SA-6"].hidden, true)
  T.eq(redGroups["SA-6"].visible, false)
  T.eq(redGroups["Red Tank"].hidden, true)
  T.eq(redGroups["Red Tank"].visible, false)
  T.eq(mission.coalition.red.country[1].static.group[1].hidden, false)
  local blue = {}
  for _, g in pairs(mission.coalition.blue.country[1].vehicle.group) do blue[g.name] = g end
  T.eq(blue["Tank 1"].hidden, false)
  T.eq(blue["Tank 1"].visible, true)
end)

T.test("miz round trip keeps a deflated options file and the patched mission", function()
  local miz = loadMiz()
  local builder = os.tmpname() .. ".py"
  local bf = assert(io.open(builder, "w"))
  bf:write([[
import zipfile
mission = """mission = {
  theatre = "Syria",
  coalition = {
    blue = { country = { { id = 2, vehicle = { group = { { name = "Tank 1", x = 0, y = 0, units = { { name = "Tank 1", type = "M-1 Abrams", x = 0, y = 0 } } } } } } } },
  },
}
"""
with zipfile.ZipFile("/tmp/rh-sample.miz", "w", compression=zipfile.ZIP_DEFLATED) as z:
    z.writestr("mission", mission)
    z.writestr("options", "options = { keep = true }")
]])
  bf:close()
  assert(os.execute("python3 " .. builder) == 0, "could not build sample miz")
  os.remove(builder)
  local src = assert(io.open("/tmp/rh-sample.miz", "rb"))
  local raw = src:read("*a")
  src:close()
  local world = {
    baseline = { ["Tank 1"] = true },
    objects = {
      { name = "Tank 1", kind = "vehicle", origin = "baseline", coalition = "blue", country = 2, x = 12, y = 34,
        units = { { name = "Tank 1", type = "M-1 Abrams", x = 12, y = 34 } } },
      { name = "Field Humvee", kind = "vehicle", origin = "runtime", coalition = "blue", country = 2, x = 70, y = 80,
        units = { { name = "Field Humvee", type = "Hummer", x = 70, y = 80 } } },
    },
  }
  local out, err = miz.exportBytes(raw, world)
  T.ok(out, err)
  local f = assert(io.open("/tmp/rh-editor-test.miz", "wb"))
  f:write(out)
  f:close()
  local checker = os.tmpname() .. ".py"
  local cf = assert(io.open(checker, "w"))
  cf:write([[
import zipfile
z = zipfile.ZipFile("/tmp/rh-editor-test.miz")
opts = z.read("options").decode()
mission = z.read("mission").decode()
print(opts)
print("HUMVEE" if "Field Humvee" in mission else "NOHUMVEE")
print("MOVED" if "x = 12" in mission else "NOMOVE")
print("TANKSKILL" if "M-1 Abrams" in mission else "NOTANK")
]])
  cf:close()
  local check = assert(io.popen("python3 " .. checker, "r"))
  local report = check:read("*a")
  check:close()
  os.remove(checker)
  T.ok(report:find("keep = true", 1, true), report)
  T.ok(report:find("HUMVEE"), report)
  T.ok(report:find("MOVED"), report)
  T.ok(report:find("TANKSKILL"), report)
end)

local function readFile(path)
  local f = assert(io.open(path, "rb"))
  local s = f:read("*a")
  f:close()
  return s
end

-- Python unpacks the zip so the check does not trust the packer it is testing.
local function unpack(bytes)
  local path = os.tmpname() .. ".miz"
  local f = assert(io.open(path, "wb"))
  f:write(bytes)
  f:close()
  local dir = path .. ".d"
  assert(os.execute(string.format("mkdir -p %q && cd %q && python3 -c 'import zipfile,sys; zipfile.ZipFile(sys.argv[1]).extractall()' %q", dir, dir, path)) == 0, "python could not open the export")
  local list = assert(io.popen(string.format("cd %q && find . -type f | sort", dir)))
  local names = {}
  for line in list:lines() do names[line:gsub("^%./", "")] = true end
  list:close()
  return dir, names
end

local function staticsNamed(mission)
  local out = {}
  for _, side in pairs(mission.coalition) do
    for _, country in pairs(side.country or {}) do
      for _, bucket in ipairs({ "static", "vehicle" }) do
        for _, group in pairs(country[bucket] and country[bucket].group or {}) do
          out[group.name] = out[group.name] and (out[group.name] + 1) or 1
          out[group.name .. "#group"] = group
        end
      end
    end
  end
  return out
end

local function manualWorld()
  return {
    savedAt = 1700000000,
    baseline = {},
    seen = {},
    objects = {},
    farps = {
      { name = "FARP Pinto", x = 41000, y = 12000, pending = true },
      { name = "static1-4", x = 40763, y = 9580, editor = true },
    },
    pads = { ["FARP Pinto"] = 2500, ["static1-4"] = 900 },
    farpServices = {
      { kind = "static", label = "Tent", typeName = "FARP Tent", shape = "PalatkaB", category = "Fortifications", dist = 70, bearing = 270, heading = 90 },
      { kind = "vehicle", label = "Humvee", typeName = "Hummer", dist = 45, bearing = 270, heading = 90 },
    },
    airframes = 999,
    helicopters = { "UH-1H", "CH-47Fbl1" },
  }
end

T.test("a marked FARP goes into td_syria_start.miz as a real pad with a limited dynamic-spawn warehouse", function()
  local miz = loadMiz()
  local out, err = miz.exportBytes(readFile("td_syria_start.miz"), manualWorld())
  T.ok(out, err)
  local dir, names = unpack(out)
  T.ok(names["mission"] and names["warehouses"] and names["options"], "the main files are kept")
  for name in pairs(names) do T.ok(name:sub(1, 12) ~= "persistence/", "the hidden Save Mission copy is dropped: " .. name) end
  local mission = assert(miz.loadMission(readFile(dir .. "/mission")))
  local wh = assert(miz.loadTable(readFile(dir .. "/warehouses"), "warehouses"))
  local found = staticsNamed(mission)
  local pad = found["FARP Pinto#group"]
  T.ok(pad, "pad written")
  local unit = pad.units[1]
  T.eq(unit.category, "Heliports")
  T.eq(unit.type, "FARP")
  T.eq(unit.shape_name, "FARPS")
  T.eq(unit.dynamicSpawn, true)
  T.eq(unit.allowHotStart, true)
  T.ok(found["FARP Pinto Tent#group"], "tent written")
  T.ok(math.abs(found["FARP Pinto Tent#group"].x - 41000) < 0.01, "tent is due west, so x is unchanged")
  T.ok(math.abs(found["FARP Pinto Tent#group"].y - (12000 - 70)) < 0.01, "tent is 70 m west")
  T.eq(found["FARP Pinto Humvee#group"].units[1].type, "Hummer")
  local entry = wh.warehouses[unit.unitId]
  T.ok(entry, "the new pad has a warehouse entry")
  T.eq(entry.dynamicSpawn, true)
  T.eq(entry.allowHotStart, true)
  T.eq(entry.unlimitedFuel, false)
  T.eq(entry.unlimitedMunitions, false)
  T.eq(entry.unlimitedAircrafts, false)
  T.eq(entry.jet_fuel.InitFuel, 2.5, "the saved 2500 kg shows as 2.5 tons in the editor")
  T.eq(entry.aircrafts.helicopters["CH-47Fbl1"].initialAmount, 999)
  T.eq(entry.aircrafts.helicopters["CH-47Fbl1"].unlimited, false)
  for name, a in pairs(entry.aircrafts.planes) do T.eq(a.initialAmount, 0, "no fixed wing at a FARP: " .. name) end
  T.ok(next(entry.aircrafts.planes) ~= nil, "planes are listed at 0, so the editor does not fill them with 100")
  local hellfire, rockets = 0, 0
  for _, w in ipairs(entry.weapons) do
    if miz.isAirToGround(w.wsType) then
      T.eq(w.initialAmount, 0)
      hellfire = hellfire + 1
    else
      T.eq(w.initialAmount, miz.FARP_STOCK)
      rockets = rockets + 1
    end
  end
  T.ok(hellfire > 50 and rockets > 500, "the whole weapon list is written")
  local srcDir = unpack(readFile("td_syria_start.miz"))
  local before = assert(miz.loadTable(readFile(srcDir .. "/warehouses"), "warehouses"))
  local oldFound = staticsNamed(assert(miz.loadMission(readFile(srcDir .. "/mission"))))
  local editorGroup = found["static1-4#group"]
  local editorPadId = editorGroup and editorGroup.units[1].unitId
  local newIdFor = {}
  for key, group in pairs(oldFound) do
    if type(group) == "table" and found[key] then
      for i, u in ipairs(group.units or {}) do newIdFor[u.unitId] = found[key].units[i] and found[key].units[i].unitId end
    end
  end
  for id, old in pairs(before.warehouses) do
    local new = wh.warehouses[newIdFor[id] or id]
    T.ok(new, "editor warehouse " .. tostring(id) .. " is kept under the unit's new id")
    T.eq(new.dynamicSpawn, old.dynamicSpawn)
    T.eq(new.unlimitedFuel, old.unlimitedFuel)
  end
  if editorPadId then
    local editorEntry = wh.warehouses[editorPadId]
    if editorEntry and editorEntry.unlimitedFuel == false then
      T.eq(editorEntry.jet_fuel.InitFuel, 0.9, "the editor pad shows its saved fuel")
    end
  end
  os.execute(string.format("rm -rf %q", srcDir))
  local zones = {}
  for _, z in pairs(mission.triggers.zones) do zones[z.name] = z end
  T.ok(zones.CTD_SAVE_COPY, "the save marker is written")
  T.eq(zones.CTD_SAVE_COPY.properties[1].value, "1700000000")
  T.ok(zones.CTD_SAVE_COPY.hidden)
  T.ok(next(wh.airports) ~= nil, "airfield warehouses are kept")
  os.execute(string.format("rm -rf %q", dir))
end)

T.test("exporting the save copy again keeps one pad, one id, and one warehouse entry", function()
  local miz = loadMiz()
  local world = manualWorld()
  local first = assert(miz.exportBytes(readFile("td_syria_start.miz"), world))
  local dir1 = unpack(first)
  local m1 = assert(miz.loadMission(readFile(dir1 .. "/mission")))
  local padId = staticsNamed(m1)["FARP Pinto#group"].units[1].unitId
  -- Next session: the pad is up and alive, fuel was delivered, a Humvee was built and then killed.
  world.farps[1].pending = false
  world.farps[1].built = true
  world.pads["FARP Pinto"] = 4000
  world.objects = {
    { name = "FARP Pinto", kind = "static", origin = "farp", coalition = "blue", country = 2, farp = true, type = "FARP", x = 41000, y = 12000, heading = 0 },
    { name = "FARP Pinto Tent", kind = "static", origin = "farp", coalition = "blue", country = 2, type = "FARP Tent", x = 41000, y = 11930, heading = 0 },
    { name = "FARP Pinto Humvee", kind = "vehicle", origin = "farp", coalition = "blue", country = 2, x = 41000, y = 11955,
      units = { { name = "FARP Pinto Humvee", type = "Hummer", x = 41000, y = 11955 } } },
  }
  world.seen = { ["FARP Pinto"] = true, ["FARP Pinto Tent"] = true, ["FARP Pinto Humvee"] = true, ["Dead Humvee"] = true }
  local second = assert(miz.exportBytes(first, world))
  local dir2 = unpack(second)
  local m2 = assert(miz.loadMission(readFile(dir2 .. "/mission")))
  local wh = assert(miz.loadTable(readFile(dir2 .. "/warehouses"), "warehouses"))
  local found = staticsNamed(m2)
  T.eq(found["FARP Pinto"], 1, "one pad")
  T.eq(found["FARP Pinto Tent"], 1, "one tent")
  T.eq(found["FARP Pinto#group"].units[1].unitId, padId, "the pad keeps its id")
  T.eq(wh.warehouses[padId].jet_fuel.InitFuel, 4, "the delivered fuel is shown")
  local markers = 0
  for _, z in pairs(m2.triggers.zones) do if z.name == "CTD_SAVE_COPY" then markers = markers + 1 end end
  T.eq(markers, 1)
  os.execute(string.format("rm -rf %q %q", dir1, dir2))
end)

T.test("no group or unit id in the campaign file is in the range DCS gives dynamic-slot aircraft", function()
  local miz = loadMiz()
  local bytes = readFile("td_syria_start.miz")
  local dir0 = unpack(bytes)
  local before = assert(miz.loadTable(readFile(dir0 .. "/warehouses"), "warehouses"))
  local out = assert(miz.exportBytes(bytes, { baseline = {}, seen = {}, objects = {} }))
  local dir = unpack(out)
  local mission = assert(miz.loadMission(readFile(dir .. "/mission")))
  local wh = assert(miz.loadTable(readFile(dir .. "/warehouses"), "warehouses"))
  local groupIds, unitIds, high = {}, {}, 0
  for _, side in pairs(mission.coalition) do
    for _, country in pairs(side.country or {}) do
      for _, bucket in ipairs({ "vehicle", "ship", "static", "plane", "helicopter" }) do
        for _, group in pairs(country[bucket] and country[bucket].group or {}) do
          if group.groupId >= miz.DYNAMIC_ID_START then high = high + 1 end
          T.ok(not groupIds[group.groupId], "group id " .. group.groupId .. " is used once")
          groupIds[group.groupId] = true
          for _, unit in pairs(group.units or {}) do
            if unit.unitId >= miz.DYNAMIC_ID_START then high = high + 1 end
            T.ok(not unitIds[unit.unitId], "unit id " .. unit.unitId .. " is used once")
            unitIds[unit.unitId] = true
          end
        end
      end
    end
  end
  T.eq(high, 0)
  local nBefore, nAfter = 0, 0
  for id in pairs(before.warehouses) do nBefore = nBefore + 1; T.ok(id >= miz.DYNAMIC_ID_START, "the start file has a high warehouse id") end
  for id in pairs(wh.warehouses) do
    nAfter = nAfter + 1
    T.ok(unitIds[id], "warehouse " .. id .. " belongs to a unit in the file")
  end
  T.eq(nAfter, nBefore)
  os.execute(string.format("rm -rf %q %q", dir0, dir))
end)

T.test("a saved unit that died leaves the file, and so does its warehouse entry", function()
  local miz = loadMiz()
  local mission = sampleMission()
  mission.coalition.blue.country[1].static = { group = {
    { name = "FARP Gone", units = { { name = "FARP Gone", type = "FARP", category = "Heliports", unitId = 77 } } },
  } }
  mission.coalition.blue.country[1].vehicle.group[3] = {
    name = "Built Truck", units = { { name = "Built Truck", type = "Ural-375", unitId = 78 } },
  }
  local world = { baseline = {}, seen = { ["FARP Gone"] = true, ["Built Truck"] = true }, objects = {} }
  local _, result = miz.patch(mission, world)
  local found = staticsNamed(mission)
  T.eq(found["FARP Gone"], nil)
  T.eq(found["Built Truck"], nil)
  T.ok(found["CTD_TPL_BLUE_HMMWV_TOW"], "a template the save never held stays")
  local wh = miz.patchWarehouses({ warehouses = { [77] = { dynamicSpawn = true } } }, result, world)
  T.eq(wh.warehouses[77], nil)
end)

T.test("a decommissioned FARP pad leaves the file even while the live snapshot still has it", function()
  local miz = loadMiz()
  local mission = sampleMission()
  mission.coalition.blue.country[1].static = { group = {
    { name = "static1-4", x = 1, y = 1, units = { { name = "static1-4", type = "FARP", category = "Heliports", unitId = 77, x = 1, y = 1 } } },
    { name = "FARP SWITCHBLADE", x = 1, y = 2, units = { { name = "FARP SWITCHBLADE", type = "FARP", category = "Heliports", unitId = 78, x = 1, y = 2 } } },
  } }
  mission.coalition.red = { country = { { id = 0, static = { group = {
    { name = "Red Pad", x = 9, y = 9, units = { { name = "Red Pad", type = "FARP", category = "Heliports", unitId = 79, x = 9, y = 9 } } },
  } } } } }
  miz.patch(mission, {
    baseline = {},
    seen = {},
    retired = { "static1-4", "FARP SWITCHBLADE" },
    objects = {
      { name = "static1-4", kind = "static", type = "FARP", category = "Heliports", x = 1, y = 1, coalition = "blue", country = 2, farp = true },
      { name = "FARP SWITCHBLADE", kind = "static", type = "FARP", category = "Heliports", x = 1, y = 2, coalition = "blue", country = 2, farp = true },
    },
    farps = { { name = "FARP MUSTANG", x = 80000, y = 0, pending = true } },
    farpServices = {},
  })
  local found = staticsNamed(mission)
  T.eq(found["static1-4"], nil)
  T.eq(found["FARP SWITCHBLADE"], nil)
  T.eq(found["Red Pad"], 1)
  T.eq(found["FARP MUSTANG"], 1)
  local moved = staticsNamed(mission)["FARP MUSTANG#group"]
  T.eq(moved.x, 80000)
end)

T.test("a FARP that reuses a decommissioned name is written as a pad with its services and the file shelf", function()
  local miz = loadMiz()
  local mission = sampleMission()
  local world = {
    baseline = {},
    -- The old FARP OUTLAW and its pieces were seen before decommission. The new one is not alive
    -- in the snapshot, because DCS lists a pad as an airbase and the pieces are not built yet.
    seen = {
      ["FARP OUTLAW"] = true, ["FARP OUTLAW Tent"] = true, ["FARP OUTLAW Ammo"] = true,
      ["static1-9"] = true,
    },
    objects = {},
    farps = {
      { name = "FARP OUTLAW", x = 60000, y = 5000, pending = true },
      { name = "static1-9", x = 50000, y = 9510, editor = true },
    },
    farpServices = { { kind = "static", label = "Tent", typeName = "FARP Tent", shape = "PalatkaB", dist = 70, bearing = 270 } },
    pads = {},
    airframes = 999,
    helicopters = { "UH-1H" },
  }
  mission.coalition.blue.country[1].static = { group = {
    { name = "static1-9", x = 50000, y = 9510, units = { { name = "static1-9", type = "FARP Tent", shape_name = "PalatkaB", category = "Fortifications", unitId = 79, x = 50000, y = 9510 } } },
  } }
  local _, result = miz.patch(mission, world)
  local found = staticsNamed(mission)
  T.eq(found["FARP OUTLAW"], 1, "the pad is written")
  T.eq(found["FARP OUTLAW Tent"], 1, "its tent is written")
  T.eq(found["static1-9"], nil, "a dead editor tent still leaves the file")
  local padId = found["FARP OUTLAW#group"].units[1].unitId
  local wh = miz.patchWarehouses({ warehouses = {} }, result, world)
  local entry = wh.warehouses[padId]
  T.ok(entry, "the pad has a warehouse entry")
  T.eq(entry.unlimitedMunitions, false)
  T.eq(entry.jet_fuel.InitFuel, 0)
  local shelf, a2g = 0, 0
  for _, w in pairs(entry.weapons) do
    if miz.isAirToGround(w.wsType) then
      T.eq(w.initialAmount, 0)
      a2g = a2g + 1
    else
      T.eq(w.initialAmount, miz.FARP_STOCK)
      shelf = shelf + 1
    end
  end
  T.ok(shelf > 0 and a2g > 0)
  T.eq(entry.aircrafts.helicopters["UH-1H"].initialAmount, 999)
end)

T.test("a blue pad whose tent is gone leaves the file even when the live mission never listed it", function()
  local miz = loadMiz()
  local mission = sampleMission()
  local function pad(name, x, y, id)
    return { name = name, x = x, y = y, units = { { name = name, type = "FARP", category = "Heliports", unitId = id, x = x, y = y } } }
  end
  mission.coalition.blue.country[1].static = { group = {
    pad("static1-4", 40763, 9580, 77),
    pad("static1-5", 50000, 9580, 78),
    { name = "static1-9", x = 50000, y = 9510, units = { { name = "static1-9", type = "FARP Tent", shape_name = "PalatkaB", category = "Fortifications", unitId = 79, x = 50000, y = 9510 } } },
    pad("FARP Pinto", 41000, 12000, 80),
    pad("FARP Shot", 60000, 9580, 81),
    { name = "Shot Tent", x = 60000, y = 9510, units = { { name = "Shot Tent", type = "FARP Tent", category = "Fortifications", unitId = 82, x = 60000, y = 9510 } } },
  } }
  mission.coalition.red = { country = { { id = 0, static = { group = { pad("Static FARP-1-1", 9, 9, 83) } } } } }
  T.eq(table.concat(miz.barePads(mission, {}, {}), ","), "FARP Pinto,static1-4")
  miz.patch(mission, {
    baseline = { ["Shot Tent"] = true }, seen = {}, objects = {},
    farps = { { name = "FARP Pinto", x = 41000, y = 12000, pending = true } },
    farpServices = {},
  })
  local found = staticsNamed(mission)
  T.eq(found["static1-4"], nil)
  T.eq(found["static1-5"], 1)
  T.eq(found["FARP Pinto"], 1, "a marked FARP keeps its pad before its tent is built")
  T.eq(found["Static FARP-1-1"], 1)
  T.eq(found["Shot Tent"], nil)
  T.eq(found["FARP Shot"], nil, "a pad whose tent left the file goes with it")
end)

T.test("a living group in the file keeps its id and loses only its dead unit", function()
  local miz = loadMiz()
  local mission = sampleMission()
  mission.coalition.blue.country[1].vehicle.group[3] = {
    name = "Convoy Pair", groupId = 50,
    units = { { name = "Pair 1", type = "Ural-375", unitId = 51 }, { name = "Pair 2", type = "Ural-375", unitId = 52 } },
  }
  miz.patch(mission, { baseline = {}, seen = {}, objects = {
    { name = "Convoy Pair", kind = "vehicle", origin = "runtime", x = 9, y = 9, units = { { name = "Pair 2", x = 9, y = 9 } } },
  } })
  local group = staticsNamed(mission)["Convoy Pair#group"]
  T.eq(group.groupId, 50)
  T.eq(#group.units, 1)
  T.eq(group.units[1].unitId, 52)
  T.eq(group.units[1].x, 9)
end)

T.test("an editor save that put 100 of everything back is reset on the next export", function()
  local miz = loadMiz()
  local mission = sampleMission()
  mission.coalition.blue.country[1].static = { group = {
    { name = "FARP OUTLAW", units = { { name = "FARP OUTLAW", type = "FARP", category = "Heliports", unitId = 61 } } },
    { name = "LC Pad", units = { { name = "LC Pad", type = "FARP", category = "Heliports", unitId = 62 } } },
  } }
  local world = { baseline = {}, seen = {}, pads = { ["FARP OUTLAW"] = 6559 }, airframes = 999, farps = {
    { name = "FARP OUTLAW", x = 0, y = 0, built = true },
    { name = "LC Pad", x = 0, y = 0, lc = true },
  }, objects = {
    { name = "FARP OUTLAW", kind = "static", farp = true, x = 0, y = 0 },
    { name = "LC Pad", kind = "static", farp = true, x = 0, y = 0 },
  } }
  local _, result = miz.patch(mission, world)
  local function editorEntry(unlimited)
    return {
      unlimitedMunitions = unlimited, unlimitedAircrafts = unlimited, unlimitedFuel = unlimited, dynamicSpawn = true,
      jet_fuel = { InitFuel = 1 },
      aircrafts = {
        helicopters = { ["UH-1H"] = { initialAmount = 100, unlimited = false, linkDynTempl = 0, wsType = { 1, 2, 6, 166 } } },
        planes = { ["F-16C bl.50"] = { initialAmount = 100, unlimited = false, linkDynTempl = 0, wsType = { 1, 1, 1, 7 } } },
      },
      weapons = {
        { wsType = { 4, 4, 8, 59 }, initialAmount = 100 },
        { wsType = { 4, 4, 7, 24 }, initialAmount = 100 },
        { wsType = { 4, 7, 33, 147 }, initialAmount = 100 },
        { wsType = { 4, 5, 9, 31 }, initialAmount = 100 },
      },
    }
  end
  local wh = miz.patchWarehouses({ warehouses = { [61] = editorEntry(false), [62] = editorEntry(true) } }, result, world)
  local pad = wh.warehouses[61]
  T.eq(pad.unlimitedMunitions, false)
  T.eq(pad.unlimitedFuel, false)
  T.eq(pad.jet_fuel.InitFuel, 6.559)
  T.eq(pad.weapons[1].initialAmount, 0, "Hellfire starts at 0")
  T.eq(pad.weapons[2].initialAmount, miz.FARP_STOCK, "air-to-air")
  T.eq(pad.weapons[3].initialAmount, miz.FARP_STOCK, "rockets")
  T.eq(pad.weapons[4].initialAmount, miz.FARP_STOCK, "bombs")
  T.eq(#pad.weapons, 4, "the editor's list is the template, no duplicates")
  T.eq(pad.aircrafts.helicopters["UH-1H"].unlimited, false)
  T.eq(pad.aircrafts.planes["F-16C bl.50"].initialAmount, 0)
  local lc = wh.warehouses[62]
  T.eq(lc.unlimitedMunitions, true, "an unlimited pad is left alone")
  T.eq(lc.weapons[1].initialAmount, 100)
  local again = miz.patchWarehouses(wh, result, world)
  T.eq(#again.warehouses[61].weapons, 4, "a second export changes nothing")
end)

T.test("a logistics center pad gets an unlimited warehouse", function()
  local miz = loadMiz()
  local entry = miz.warehouseEntry({ lc = true })
  T.eq(entry.unlimitedFuel, true)
  T.eq(entry.unlimitedMunitions, true)
  T.eq(entry.unlimitedAircrafts, true)
  T.eq(entry.dynamicSpawn, true)
end)

T.test("the fast checksum matches zlib", function()
  local miz = loadMiz()
  local cases = { "", "a", "123456789", string.rep("\255\0\128", 1000) }
  for _, s in ipairs(cases) do
    local path = os.tmpname()
    local f = assert(io.open(path, "wb"))
    f:write(s)
    f:close()
    local p = assert(io.popen("python3 -c 'import zlib,sys;print(zlib.crc32(open(sys.argv[1],\"rb\").read()))' " .. path))
    local want = tonumber(p:read("*l"))
    p:close()
    os.remove(path)
    T.eq(miz.crc32(s), want, "crc of " .. #s .. " bytes")
  end
end)

T.test("the export works in the DCS hook environment, which has no io.type, io.stderr, os.remove or os.rename", function()
  local saved = { iotype = io.type, stderr = io.stderr, remove = os.remove, rename = os.rename }
  local dest = os.tmpname() .. " td_syria_a.miz"
  local worldText = '{ savedAt = 1700000000, baseline = {}, seen = {}, objects = {}, farps = { { name = "FARP Pinto", x = 41000, y = 12000, pending = true } }, pads = { ["FARP Pinto"] = 0 }, airframes = 999, helicopters = { "UH-1H" } }'
  local ok, result, err = pcall(function()
    local miz = loadMiz()
    io.type, io.stderr, os.remove, os.rename = nil, nil, nil, nil
    return miz.exportText("td_syria_start.miz", worldText, dest)
  end)
  io.type, io.stderr, os.remove, os.rename = saved.iotype, saved.stderr, saved.remove, saved.rename
  T.ok(ok, tostring(result))
  T.ok(result, tostring(err))
  local dir, names = unpack(readFile(dest))
  T.ok(names["mission"] and names["warehouses"], "the campaign file opens")
  T.ok(readFile(dir .. "/mission"):find("FARP Pinto", 1, true), "the marked FARP is in it")
end)

-- The field lists below are what the Mission Editor writes in td_syria_start.miz. A group missing them keeps the editor on its loading screen.
local EDITOR_FIELDS = {
  vehicleGroup = { "groupId", "hidden", "name", "probability", "route", "start_time", "task", "taskSelected", "tasks", "uncontrollable", "units", "visible", "x", "y" },
  vehicleUnit = { "coldAtStart", "heading", "name", "playerCanDrive", "skill", "type", "unitId", "x", "y" },
  vehiclePoint = { "ETA", "ETA_locked", "action", "alt", "alt_type", "formation_template", "speed", "speed_locked", "task", "type", "x", "y" },
  staticGroup = { "dead", "groupId", "heading", "name", "route", "units", "x", "y" },
  staticUnit = { "category", "heading", "name", "type", "unitId", "x", "y" },
  staticPoint = { "action", "alt", "formation_template", "name", "speed", "type", "x", "y" },
}

local function missing(t, fields)
  local out = {}
  for _, f in ipairs(fields) do if t[f] == nil then out[#out + 1] = f end end
  return table.concat(out, ",")
end

T.test("every group in the campaign file has the fields the Mission Editor needs to open it", function()
  local miz = loadMiz()
  local world = manualWorld()
  world.objects = {
    { name = "Built Abrams", kind = "vehicle", coalition = "blue", country = 2, x = 41100, y = 9600, heading = 1,
      units = { { name = "Built Abrams-1", type = "M-1 Abrams", x = 41100, y = 9600, heading = 1 } } },
    { name = "Odd Country Truck", kind = "vehicle", coalition = "blue", country = 3, x = 41200, y = 9600,
      units = { { name = "Odd Country Truck-1", type = "M 818", x = 41200, y = 9600 } } },
    { name = "CTLD crate 4", kind = "static", coalition = "neutral", country = 80, type = "container_cargo", category = "Fortifications", x = 41300, y = 9600 },
    { name = "Sandbags", kind = "static", coalition = "blue", country = 2, type = "Sandbox", category = "Fortifications", x = 41400, y = 9600 },
    { name = "Stolen Name", kind = "vehicle", coalition = "blue", country = 2, x = 41500, y = 9600,
      units = { { name = "CTD_TPL_BLUE_HMMWV_MG-1", type = "Hummer", x = 41500, y = 9600 } } },
    { name = "Carrier", kind = "ship", coalition = "blue", country = 2, x = 0, y = 0, units = { { name = "Carrier-1", type = "LHA_Tarawa", x = 0, y = 0 } } },
  }
  local out, err = miz.exportBytes(readFile("td_syria_start.miz"), world)
  T.ok(out, err)
  local dir = unpack(out)
  local mission = assert(miz.loadMission(readFile(dir .. "/mission")))
  local groupIds, unitIds, names, countryIds = {}, {}, {}, {}
  local problems = {}
  local function problem(text) problems[#problems + 1] = text end
  for sideName, side in pairs(mission.coalition) do
    for _, country in pairs(side.country or {}) do
      if type(country.name) ~= "string" then problem("country " .. tostring(country.id) .. " on " .. sideName .. " has no name") end
      if countryIds[country.id] then problem("country " .. tostring(country.id) .. " is listed twice") end
      countryIds[country.id] = true
      for _, bucket in ipairs({ "vehicle", "static", "ship", "plane", "helicopter" }) do
        for _, group in pairs(country[bucket] and country[bucket].group or {}) do
          if groupIds[group.groupId] then problem("duplicate groupId " .. tostring(group.groupId)) end
          groupIds[group.groupId] = true
          if names[group.name] then problem("duplicate group name " .. tostring(group.name)) end
          names[group.name] = true
          local kind = bucket == "static" and "static" or (bucket == "vehicle" and "vehicle" or nil)
          if kind then
            local m = missing(group, EDITOR_FIELDS[kind .. "Group"])
            if m ~= "" then problem(group.name .. " group lacks " .. m) end
            local point = group.route and group.route.points and group.route.points[1]
            if not point then problem(group.name .. " has no route point")
            else
              m = missing(point, EDITOR_FIELDS[kind .. "Point"])
              if m ~= "" then problem(group.name .. " route point lacks " .. m) end
            end
          end
          for _, unit in pairs(group.units or {}) do
            if unit.name ~= group.name and names[unit.name] then problem("duplicate unit name " .. tostring(unit.name)) end
            if unit.name ~= group.name then names[unit.name] = true end
            if unitIds[unit.unitId] then problem("duplicate unitId " .. tostring(unit.unitId)) end
            unitIds[unit.unitId] = true
            if kind then
              local m = missing(unit, EDITOR_FIELDS[kind .. "Unit"])
              if m ~= "" then problem(tostring(unit.name) .. " lacks " .. m) end
            end
          end
        end
      end
    end
  end
  T.eq(table.concat(problems, "\n"), "")
  local groups = staticsNamed(mission)
  T.ok(groups["Built Abrams"] and groups["Odd Country Truck"] and groups["Sandbags"], "added groups are in the file")
  T.eq(groups["CTLD crate 4#group"].units[1].category, "Cargos", "a cargo type is written as cargo")
  T.eq(groups["Carrier"], nil, "a ship that is not in the file is not invented")
  T.eq(groups["Stolen Name"], nil, "a group whose unit repeats a name already in the file stays out")
  for _, zone in pairs(mission.triggers.zones) do
    if zone.name == "CTD_SAVE_COPY" then T.eq(zone.heading, 0) end
  end
end)

T.test("a moving column is written with a road route to its waypoint", function()
  local miz = loadMiz()
  local mission = sampleMission()
  local function column()
    for _, group in ipairs(mission.coalition.blue.country[1].vehicle.group) do
      if group.name == "Column 1#001" then return group end
    end
  end
  local function tankRoute()
    for _, group in ipairs(mission.coalition.blue.country[1].vehicle.group) do
      if group.name == "Tank 1" then return group.route.points[1].action end
    end
  end
  miz.patch(mission, {
    baseline = { ["Tank 1"] = true },
    seen = {},
    objects = {
      { name = "Tank 1", kind = "vehicle", x = 0, y = 0, units = { { name = "Tank 1", x = 0, y = 0 } } },
      { name = "Column 1#001", kind = "vehicle", coalition = "blue", country = 2, x = 100, y = 40,
        units = { { name = "Column 1#001-01", type = "T-72B", x = 100, y = 40, heading = 0 } },
        route = { x = 8000, y = 40, onRoad = true, speed = 80 } },
    },
  })
  local g = column()
  T.ok(g, "the column is in the mission")
  T.eq(#g.route.points, 2)
  T.eq(g.route.points[1].x, 100)
  T.eq(g.route.points[1].action, "On Road")
  T.eq(g.route.points[1].type, "Turning Point")
  T.eq(g.route.points[1].speed_locked, true)
  T.eq(g.route.points[1].ETA_locked, true)
  T.eq(g.route.points[2].ETA_locked, false)
  T.eq(g.route.points[2].speed_locked, true)
  T.eq(g.probability, 1)
  T.eq(g.route.points[2].x, 8000)
  T.eq(g.route.points[2].y, 40)
  T.eq(missing(g.route.points[2], EDITOR_FIELDS.vehiclePoint), "")
  T.eq(tankRoute(), "On Road", "a parked group keeps the route it already had")
  miz.patch(mission, {
    baseline = { ["Tank 1"] = true },
    seen = { ["Column 1#001"] = true },
    objects = {
      { name = "Tank 1", kind = "vehicle", x = 0, y = 0, units = { { name = "Tank 1", x = 0, y = 0 } } },
      { name = "Column 1#001", kind = "vehicle", coalition = "blue", country = 2, x = 500, y = 40,
        units = { { name = "Column 1#001-01", type = "T-72B", x = 500, y = 40, heading = 0 } },
        route = { x = 8000, y = 40, onRoad = true, speed = 80 } },
    },
  })
  T.eq(g.route.points[1].x, 500)
  T.eq(g.route.points[2].x, 8000)
  T.eq(g.units[1].x, 500)
  miz.patch(mission, {
    baseline = { ["Tank 1"] = true },
    seen = { ["Column 1#001"] = true },
    objects = {
      { name = "Tank 1", kind = "vehicle", x = 0, y = 0, units = { { name = "Tank 1", x = 0, y = 0 } } },
      { name = "Column 1#001", kind = "vehicle", x = 7900, y = 40,
        units = { { name = "Column 1#001-01", type = "T-72B", x = 7900, y = 40 } },
        route = { hold = true } },
    },
  })
  T.eq(#g.route.points, 1)
  T.eq(g.route.points[1].action, "Off Road")
  T.eq(g.route.points[1].speed, 0)
  T.eq(g.route.points[1].speed_locked, true)
end)

T.test("a column route already in the file gets a locked speed on its last waypoint", function()
  local miz = loadMiz()
  local mission = sampleMission()
  local groups = mission.coalition.blue.country[1].vehicle.group
  groups[#groups + 1] = {
    name = "Relief 1 1#053",
    x = 100, y = 40,
    probability = 1,
    route = { points = {
      { x = 100, y = 40, type = "On Road", action = "On Road", speed = 22.2, speed_locked = false, ETA_locked = true },
      { x = 8000, y = 40, type = "On Road", action = "On Road", speed = 22.2, speed_locked = false, ETA_locked = false },
    } },
    units = { { name = "Relief 1 1#053", type = "T-72B", x = 100, y = 40, unitId = 90 } },
  }
  groups[#groups + 1] = {
    name = "Relief old",
    x = 1, y = 1,
    route = { points = {
      { x = 1, y = 1, speed_locked = false, ETA_locked = false },
      { x = 2, y = 2, speed_locked = false, ETA_locked = false },
    } },
    units = { { name = "Relief old", type = "T-72B", x = 1, y = 1, unitId = 91 } },
  }
  miz.patch(mission, { baseline = {}, seen = {}, objects = {} })
  local fixed, old
  for _, g in ipairs(mission.coalition.blue.country[1].vehicle.group) do
    if g.name == "Relief 1 1#053" then fixed = g end
    if g.name == "Relief old" then old = g end
  end
  T.eq(fixed.route.points[1].type, "Turning Point")
  T.eq(fixed.route.points[1].speed_locked, true)
  T.eq(fixed.route.points[1].ETA_locked, true)
  T.eq(fixed.route.points[2].type, "Turning Point")
  T.eq(fixed.route.points[2].speed_locked, true)
  T.eq(fixed.route.points[2].ETA_locked, false)
  T.eq(old.route.points[1].ETA_locked, true)
  T.eq(old.route.points[2].speed_locked, true)
  T.eq(old.probability, 1)
end)

T.test("a logistics center is written as a tent on the zone center, not as a pad", function()
  local miz = loadMiz()
  local mission = sampleMission()
  miz.patch(mission, {
    baseline = {}, seen = {}, objects = {}, farpServices = {
      { kind = "static", label = "Tent", typeName = "FARP Tent", dist = 70, bearing = 270 },
    },
    farps = {
      { name = "CTD_FARP_Paphos", x = -18484, y = -313543, lc = true },
      { name = "FARP COPPERHEAD", x = 40000, y = 0, pending = true },
    },
  })
  local found = staticsNamed(mission)
  T.eq(found["CTD_FARP_Paphos"], nil)
  local tent = found["CTD_FARP_Paphos Tent#group"]
  T.ok(tent)
  T.eq(tent.x, -18484)
  T.eq(tent.y, -313543)
  T.eq(tent.units[1].type, "FARP Tent")
  T.eq(found["FARP COPPERHEAD"], 1)
  T.eq(found["FARP COPPERHEAD Tent"], 1)
end)

T.test("a Fat Cow left in the file is not written into the next campaign slot", function()
  local miz = loadMiz()
  local mission = sampleMission()
  mission.coalition.blue.country[1].static = { group = {
    { name = "TENT - Fat Cow 2259", x = 1, y = 1, units = { { name = "TENT - Fat Cow 2259", type = "FARP Tent", category = "Fortifications", unitId = 90, x = 1, y = 1 } } },
    { name = "Fat Cow 2259", x = 1, y = 1, units = { { name = "Fat Cow 2259", type = "Invisible FARP", category = "Heliports", unitId = 91, x = 1, y = 1 } } },
    { name = "CTD_FARP_Paphos Tent", x = 5, y = 5, units = { { name = "CTD_FARP_Paphos Tent", type = "FARP Tent", category = "Fortifications", unitId = 92, x = 5, y = 5 } } },
  } }
  mission.coalition.blue.country[1].vehicle = { group = {
    { name = "Service", x = 2, y = 2, units = { { name = "TENT - Fat Cow 2259 Humvee", type = "Hummer", unitId = 93, x = 2, y = 2 } } },
    { name = "FARP COPPERHEAD Humvee", x = 8, y = 8, units = { { name = "FARP COPPERHEAD Humvee", type = "Hummer", unitId = 94, x = 8, y = 8 } } },
  } }
  miz.patch(mission, { baseline = {}, seen = {}, objects = {}, farps = {} })
  local found = staticsNamed(mission)
  T.eq(found["TENT - Fat Cow 2259"], nil)
  T.eq(found["Fat Cow 2259"], nil)
  T.eq(found["CTD_FARP_Paphos Tent"], 1)
  local vehicles = {}
  for _, group in pairs(mission.coalition.blue.country[1].vehicle.group) do vehicles[group.name] = group end
  T.eq(vehicles["Service"], nil)
  T.eq(vehicles["FARP COPPERHEAD Humvee"].units[1].type, "Hummer")
end)
