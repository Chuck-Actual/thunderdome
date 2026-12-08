local RADIUS = 1828.8

local function field(w)
  w.zones = {
    { name = "CTD_REDAIRFIELD-1", point = { x = 0, y = 0 }, radius = RADIUS },
  }
  -- One east-west runway through the center, a taxiway beside it, and an apron to the north.
  w.paved = {
    { -1400, -30, 1400, 30 },
    { -1400, 100, 1400, 130 },
    { 300, 130, 600, 400 },
  }
  w.field = {
    bases = { { name = "Red Field", point = { x = 0, y = 0 }, side = "red" } },
    runways = { { x = 0, y = 0, ux = 1, uy = 0, length = 2800, width = 60 } },
    parking = { { x = 400, y = 300 }, { x = 500, y = 300 } },
  }
end

local function garrison(w, label)
  local out = {}
  local prefix = "Red airfield " .. label .. " "
  for name, g in pairs(w.groups) do
    if name:sub(1, #prefix) == prefix and g.alive > 0 then out[#out + 1] = g end
  end
  return out
end

local function count(list, template)
  local n = 0
  for _, g in ipairs(list) do if g.template == template then n = n + 1 end end
  return n
end

T.test("a red airfield zone gets 6 to 12 vehicles with two Tors, two tanks, and two IFVs", function()
  local seen = {}
  for seed = 1, 12 do
    local w = T.fresh()
    math.randomseed(seed)
    field(w)
    CTD.airfields.start()
    local g = garrison(w, "1")
    T.ok(#g >= 6 and #g <= 12, "total " .. #g)
    T.ok(count(g, "CTD_TPL_RED_TOR") >= 2, "Tors")
    T.ok(count(g, "CTD_TPL_RED_ARMOR") >= 2, "tanks")
    T.ok(count(g, "CTD_TPL_RED_IFV") >= 2, "IFVs")
    seen[#g] = true
  end
  local sizes = 0
  for _ in pairs(seen) do sizes = sizes + 1 end
  T.ok(sizes >= 3, "the total is random")
end)

T.test("no airfield vehicle sits on or beside a runway, taxiway, apron, or parking spot", function()
  for seed = 1, 10 do
    local w = T.fresh()
    math.randomseed(seed)
    field(w)
    CTD.airfields.start()
    for _, g in ipairs(garrison(w, "1")) do
      T.ok(CTD.util.distance(g.pos, { x = 0, y = 0 }) <= RADIUS, "inside the zone")
      T.ok(math.abs(g.pos.y) > 30 + 150 or math.abs(g.pos.x) > 1400 + 150, "off the runway " .. g.pos.x .. "," .. g.pos.y)
      for _, r in ipairs(w.paved) do
        local inside = g.pos.x >= r[1] - 30 and g.pos.x <= r[3] + 30 and g.pos.y >= r[2] - 30 and g.pos.y <= r[4] + 30
        T.ok(not inside, "off paved ground")
      end
      for _, spot in ipairs(w.field.parking) do
        T.ok(CTD.util.distance(g.pos, spot) >= 80, "off the parking spots")
      end
    end
  end
end)

T.test("airfield vehicles spread over the whole zone on random headings", function()
  local w = T.fresh()
  math.randomseed(7)
  field(w)
  CTD.config.redAirfield.min = 12
  CTD.airfields.start()
  local g = garrison(w, "1")
  T.eq(#g, 12)
  local far, headings, closest = 0, {}, math.huge
  for i, a in ipairs(g) do
    if CTD.util.distance(a.pos, { x = 0, y = 0 }) > RADIUS * 0.6 then far = far + 1 end
    headings[a.heading] = true
    for j = i + 1, #g do
      local d = CTD.util.distance(a.pos, g[j].pos)
      if d < closest then closest = d end
    end
  end
  T.ok(far >= 4, "uses the outer ring of the zone: " .. far)
  T.ok(closest >= CTD.config.redAirfield.spacing / 2, "spaced out: " .. closest)
  local n = 0
  for _ in pairs(headings) do n = n + 1 end
  T.ok(n >= 8, "random headings")
end)

T.test("an airfield garrison stays through a restart and rolls when the counter goes up", function()
  local w = T.fresh()
  field(w)
  CTD.airfields.start()
  local first = #garrison(w, "1")
  T.ok(first >= 6)
  CTD.airfields.start()
  T.eq(#garrison(w, "1"), first, "no second garrison")
  for _, g in ipairs(garrison(w, "1")) do g.alive = 0 end
  CTD.airfields.start()
  T.eq(#garrison(w, "1"), 0, "a destroyed garrison stays destroyed")
  CTD.config.redAirfield.roll = CTD.config.redAirfield.roll + 1
  CTD.airfields.start()
  T.ok(#garrison(w, "1") >= 6, "the roll puts a fresh garrison down")
end)

T.test("a zone whose airfield is blue gets no red garrison", function()
  local w = T.fresh()
  field(w)
  w.field.bases[1].side = "blue"
  CTD.airfields.start()
  T.eq(#garrison(w, "1"), 0)
end)

T.test("the bare CTD_REDAIRFIELD zone is airfield 0 and does not take the CTD_REDAIR_ fighter zones", function()
  local w = T.fresh()
  w.zones = {
    { name = "CTD_REDAIRFIELD", point = { x = 0, y = 0 }, radius = RADIUS },
    { name = "CTD_REDAIR_NORTH", point = { x = 90000, y = 0 }, radius = 3000 },
  }
  CTD.airfields.start()
  T.eq(CTD.airfields.label("CTD_REDAIRFIELD"), "0")
  T.eq(CTD.airfields.label("CTD_REDAIRFIELD_4"), "4")
  T.eq(#CTD.airfields.list, 1)
  T.ok(#garrison(w, "0") >= 6)
end)

T.test("a red FARP gets its guards even with its truck already parked, and rolls with the counter", function()
  local w = T.fresh()
  w.zones = { { name = "CTD_REDFARP-1", point = { x = 0, y = 0 }, radius = 300 } }
  w.groups["Red FARP 1 Truck"] = { template = "UAZ-469", alias = "Red FARP 1 Truck", pos = { x = 0, y = -45 }, alive = 1, side = "red", kind = "ground" }
  CTD.factories.seedRedFarps()
  local guards = CTD.factories.redFarpGuards("Red FARP 1")
  T.ok(#guards >= 4 and #guards <= 8, "guards " .. #guards)
  T.eq(w.groups["Red FARP 1 Truck"].alive, 1)
  CTD.factories.seedRedFarps()
  T.eq(#CTD.factories.redFarpGuards("Red FARP 1"), #guards, "no second set")
  CTD.config.redFarp.roll = CTD.config.redFarp.roll + 1
  CTD.factories.seedRedFarps()
  for _, name in ipairs(guards) do T.eq(w.groups[name].alive, 0, "old guard removed") end
  T.ok(#CTD.factories.redFarpGuards("Red FARP 1") >= 4, "fresh guards")
end)

T.test("pieces of a red FARP whose zone was deleted are removed", function()
  local w = T.fresh()
  w.zones = { { name = "CTD_REDFARP-1", point = { x = 0, y = 0 }, radius = 300 } }
  w.groups["Red FARP 2 Humvee"] = { template = "UAZ-469", alias = "Red FARP 2 Humvee", pos = { x = 5000, y = 0 }, alive = 1, side = "red", kind = "ground" }
  w.statics["Red FARP 2 Ammo"] = { side = "red", point = { x = 5040, y = 0 }, alive = true }
  w.statics["Red FARP 2 Windsock"] = { side = "red", point = { x = 5050, y = 0 }, alive = true }
  CTD.factories.seedRedFarps()
  T.eq(w.groups["Red FARP 2 Humvee"].alive, 0)
  T.eq(w.statics["Red FARP 2 Ammo"].alive, false)
  T.eq(w.statics["Red FARP 2 Windsock"].alive, false)
  T.ok(w.statics["Red FARP 1"] ~= nil, "the live red FARP stays")
end)

T.test("a captured airfield is saved blue and a contested one keeps its last owner", function()
  local w = T.fresh()
  w.airbases = {
    { name = "Larnaca", id = 48, kind = "airdrome", coalition = "blue", point = { x = 0, y = 0 } },
    { name = "Nicosia", id = 51, kind = "airdrome", coalition = "red", point = { x = 9000, y = 0 } },
  }
  local state = {}
  CTD.world.describeAirfields(state)
  T.eq(#state.airfields, 2)
  w.airbases[2].coalition = nil
  local again = {}
  CTD.world.describeAirfields(again)
  for _, f in ipairs(again.airfields) do
    if f.name == "Nicosia" then T.eq(f.side, "red", "contested keeps red") end
    if f.name == "Larnaca" then T.eq(f.side, "blue") end
  end
end)

T.test("the next campaign file makes a captured airfield blue and leaves its editor slots alone", function()
  T.fresh()
  CTD_INFLATE = dofile("src/ctd/inflate.lua")
  local miz = dofile("src/ctd/miz.lua")
  local wh = {
    warehouses = {},
    airports = {
      [48] = { coalition = "RED", dynamicSpawn = false, allowHotStart = false, size = 100 },
      [51] = { coalition = "RED", dynamicSpawn = false, allowHotStart = false },
      [46] = { coalition = "BLUE", dynamicSpawn = true, allowHotStart = false },
      [44] = { coalition = "BLUE", dynamicSpawn = false, allowHotStart = false },
    },
  }
  local world = { airfields = {
    { name = "Larnaca", id = 48, side = "blue" }, { name = "Nicosia", id = 51, side = "red" },
    { name = "Paphos", id = 46, side = "blue" }, { name = "Akrotiri", id = 44, side = "blue" },
  } }
  local out = miz.patchWarehouses(wh, { newPads = {}, padIds = {} }, world)
  T.eq(out.airports[48].coalition, "BLUE")
  T.eq(out.airports[48].dynamicSpawn, false, "a captured field keeps the editor's dynamic spawn")
  T.eq(out.airports[48].allowHotStart, false, "a captured field keeps the editor's hot start")
  T.eq(out.airports[48].size, 100, "the rest of the entry stays")
  T.eq(out.airports[51].coalition, "RED")
  T.eq(out.airports[51].dynamicSpawn, false)
  T.eq(out.airports[46].dynamicSpawn, true, "the starting field keeps the dynamic spawn set in the editor")
  T.eq(out.airports[46].allowHotStart, false)
  T.eq(out.airports[44].dynamicSpawn, false, "a field already blue in the file keeps its editor slots")
end)
