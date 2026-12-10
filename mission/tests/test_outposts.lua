local function setup()
  local w = T.fresh()
  w.zones = {
    { name = "CTD_OUTPOST_TAFTANAZ", point = { x = 0, y = 0 }, radius = 100 },
    { name = "CTD_AO_TAFTANAZ", point = { x = 3000, y = 0 }, radius = 2000 },
    { name = "CTD_REDHELI_ABU", point = { x = 50000, y = 0 }, radius = 300 },
  }
  for i = 1, 3 do w.statics["container" .. i] = { side = "red", point = { x = i, y = 0 }, alive = true } end
  CTD.outposts.start()
  return w
end

local function destroyAll(w)
  for i = 1, 3 do
    w.statics["container" .. i].alive = false
    CTD.events.dispatch({ id = "dead", initiatorName = "container" .. i })
  end
end

T.test("destroying all containers opens a neutral circle and launches a Havoc", function()
  local w = setup()
  local o = CTD.outposts.list[1]
  w.statics.container1.alive = false
  CTD.events.dispatch({ id = "dead", initiatorName = "container1" })
  T.eq(CTD.outposts.status(o), "intact")
  destroyAll(w)
  T.eq(CTD.outposts.status(o), "contested")
  T.eq(o.color, "neutral")
  T.ok(w.drawings["outpost-CTD_OUTPOST_TAFTANAZ"] ~= nil)
  local havocs = 0
  for _, g in pairs(w.groups) do if g.kind == "havoc" then havocs = havocs + 1 end end
  T.eq(havocs, 1)
end)

T.test("holding the zone with blue units captures the outpost after the hidden timer", function()
  local w = setup()
  destroyAll(w)
  w.addUnit("blue", { x = 500, y = 0 })
  w.advance(60)
  local o = CTD.outposts.list[1]
  T.eq(o.color, "blue")
  T.eq(CTD.outposts.status(o), "contested")
  w.advance(CTD.config.outpost.holdSeconds + 60)
  T.eq(CTD.outposts.status(o), "captured")
  T.ok(CTD.outposts.areaCaptured(CTD.factories.areas[1] or { name = "CTD_AO_TAFTANAZ", point = { x = 3000, y = 0 } }))
  T.ok(w.anyMessage("was destroyed"))
end)

T.test("red presence in the zone repairs the outpost", function()
  local w = setup()
  destroyAll(w)
  w.addUnit("red", { x = 500, y = 0 })
  w.advance(CTD.config.outpost.holdSeconds + 60)
  local o = CTD.outposts.list[1]
  T.eq(CTD.outposts.status(o), "intact")
  T.ok(w.statics.container1.alive, "containers respawned")
  T.eq(w.drawings["outpost-CTD_OUTPOST_TAFTANAZ"], nil)
end)

T.test("an even fight is neutral and red rebuilds the outpost when the clock ends", function()
  local w = setup()
  destroyAll(w)
  w.addUnit("blue", { x = 500, y = 0 })
  w.addUnit("red", { x = -500, y = 0 })
  w.advance(60)
  local o = CTD.outposts.list[1]
  T.eq(o.color, "neutral")
  T.eq(CTD.outposts.status(o), "contested")
  w.advance(CTD.config.outpost.holdSeconds)
  T.eq(CTD.outposts.status(o), "intact")
  T.ok(w.statics.container1.alive)
end)

T.test("captured outposts stay captured after a restart", function()
  local w = setup()
  CTD.state.outposts.CTD_OUTPOST_TAFTANAZ.status = "captured"
  local saved = CTD.util.serialize(CTD.state)
  local w2 = T.fresh()
  w2.zones = w.zones
  for i = 1, 3 do w2.statics["container" .. i] = { side = "red", point = { x = i, y = 0 }, alive = true } end
  w2.files["save/campaign.lua"] = saved
  CTD.persistence.load()
  CTD.outposts.start()
  T.eq(CTD.outposts.status(CTD.outposts.list[1]), "captured")
  T.eq(w2.statics.container1.alive, false)
end)

T.test("a roadblock spawns 4 to 12 mixed vehicles on the road, facing the farp", function()
  local w = T.fresh()
  w.zones = {
    { name = "CTD_FARP_Paphos", point = { x = 0, y = 0 }, radius = 250 },
    { name = "CTD_ROADBLOCK_Petra", point = { x = 8000, y = 0 }, radius = 200 },
  }
  CTD.outposts.seedRoadblocks()
  T.ok(not CTD.world.excluded("Roadblock Petra 1"), "the hook saves a roadblock with the other ground units")
  local names = {}
  local types = {}
  local farthest = 0
  for name, g in pairs(w.groups) do
    if g.alias:find("Roadblock") and g.alive > 0 then
      names[#names + 1] = name
      types[g.template] = true
      local d = CTD.util.distance(g.pos, { x = 8000, y = 0 })
      if d > farthest then farthest = d end
      T.ok(d <= 200, "inside the zone")
      T.eq(g.heading, 180, "faces back toward the farp")
      T.eq(w.drawings["rb-unit-" .. name], nil, "no vehicle mark on the F10 map")
    end
  end
  T.ok(farthest > 40, "spread across the zone " .. farthest)
  local mixed = 0
  for _ in pairs(types) do mixed = mixed + 1 end
  T.ok(#names >= 4 and #names <= 12, "roadblock size " .. #names)
  T.ok(mixed >= math.min(#names, #CTD.config.outpost.roadblockTemplates), "mixed types " .. mixed)
  T.eq(w.drawings["rb-zone-CTD_ROADBLOCK_Petra"], nil, "no zone mark on the F10 map")
  local survivors = {}
  for i, name in ipairs(names) do
    if i > 1 then
      local g = w.groups[name]
      survivors[#survivors + 1] = { name = name, kind = "vehicle", x = g.pos.x, y = g.pos.y }
    end
  end
  local plan = CTD.world.plan({ baseline = {}, objects = survivors }, {})
  T.eq(#plan.spawn, #names - 1, "a killed roadblock stays out of the save")
  for _, name in ipairs(names) do w.groups[name].alive = 0 end
  CTD.dcs.mgrsGrid = function() return "WD04" end
  CTD.outposts.tickRoadblocks()
  CTD.outposts.tickRoadblocks()
  T.ok(CTD.state.roadblocks.CTD_ROADBLOCK_Petra.cleared)
  local told = 0
  for _, m in ipairs(w.messages) do
    if m.text == "Roadblock in WD04 was destroyed" then
      told = told + 1
      T.eq(m.side, "all", "everyone on the server sees it")
    end
  end
  T.eq(told, 1, "the grid is announced once")
  local saved = CTD.util.serialize(CTD.state)
  local w2 = T.fresh()
  w2.zones = w.zones
  w2.files["save/campaign.lua"] = saved
  CTD.persistence.load()
  CTD.outposts.seedRoadblocks()
  local again = 0
  for _, g in pairs(w2.groups) do if g.alive > 0 then again = again + 1 end end
  T.eq(again, 0, "a cleared roadblock stays empty")
end)

T.test("a second launch does not roll a new roadblock", function()
  local w = T.fresh()
  w.zones = {
    { name = "CTD_FARP_Paphos", point = { x = 0, y = 0 }, radius = 250 },
    { name = "CTD_ROADBLOCK_Petra", point = { x = 8000, y = 0 }, radius = 200 },
  }
  CTD.outposts.seedRoadblocks()
  local first = {}
  for name, g in pairs(w.groups) do
    if g.alive > 0 then first[#first + 1] = { name = name, kind = "vehicle", x = g.pos.x, y = g.pos.y } end
  end
  local saved = CTD.util.serialize(CTD.state)
  local w2 = T.fresh()
  w2.zones = w.zones
  w2.files["save/campaign.lua"] = saved
  CTD.persistence.load()
  CTD.outposts.seedRoadblocks()
  local spawned = 0
  for _, g in pairs(w2.groups) do if g.alive > 0 then spawned = spawned + 1 end end
  T.eq(spawned, 0, "the saved block is not rolled again")
  local plan = CTD.world.plan({ baseline = {}, objects = first }, {})
  T.eq(#plan.spawn, #first, "the hook puts the same vehicles back")
end)

T.test("raising roadblockRoll rolls every roadblock again, including a cleared one", function()
  local w = T.fresh()
  w.zones = {
    { name = "CTD_FARP_Paphos", point = { x = 0, y = 0 }, radius = 250 },
    { name = "CTD_ROADBLOCK_Petra", point = { x = 8000, y = 0 }, radius = 200 },
    { name = "CTD_ROADBLOCK_Kato", point = { x = 12000, y = 0 }, radius = 200 },
  }
  w.groups["Roadblock Petra 1#900"] = { template = "CTD_TPL_RED_ARMOR", alias = "Roadblock Petra 1", pos = { x = 8000, y = 0 }, alive = 1, side = "red", kind = "ground" }
  CTD.state.roadblocks = {
    CTD_ROADBLOCK_Petra = { seeded = true, persistent = true, roll = CTD.config.outpost.roadblockRoll - 1 },
    CTD_ROADBLOCK_Kato = { seeded = true, persistent = true, cleared = true },
  }
  CTD.outposts.seedRoadblocks()
  T.eq(w.groups["Roadblock Petra 1#900"].alive, 0)
  local petra, kato = 0, 0
  for _, g in pairs(w.groups) do
    if g.alive > 0 and g.alias:find("Roadblock Petra", 1, true) then petra = petra + 1 end
    if g.alive > 0 and g.alias:find("Roadblock Kato", 1, true) then kato = kato + 1 end
  end
  T.ok(petra >= 4 and petra <= 12, "petra " .. petra)
  T.ok(kato >= 4 and kato <= 12, "kato " .. kato)
  T.eq(CTD.state.roadblocks.CTD_ROADBLOCK_Kato.roll, CTD.config.outpost.roadblockRoll)
  T.eq(CTD.state.roadblocks.CTD_ROADBLOCK_Kato.cleared, nil)
end)

T.test("replacing an outpost keeps the road outpost on the map and does not start the clock", function()
  local w = T.fresh()
  w.zones = { { name = "CTD_OUTPOST_1", point = { x = 0, y = 0 }, radius = 3000 } }
  CTD.outposts.start()
  w.groups["Red outpost 1"].mark = "kept"
  CTD.state.outposts.CTD_OUTPOST_1.layout = 0
  CTD.outposts.start()
  local o = CTD.outposts.list[1]
  T.eq(w.groups["Red outpost 1"].mark, "kept")
  T.ok(w.groups["Red outpost 1"].alive > 0)
  T.eq(CTD.outposts.status(o), "intact")
  T.eq(o.timerEndsAt, nil)
end)

T.test("destroying the road outpost starts the countdown after a restart", function()
  local w = T.fresh()
  w.zones = { { name = "CTD_OUTPOST_1", point = { x = 0, y = 0 }, radius = 3000 } }
  CTD.outposts.start()
  local o = CTD.outposts.list[1]
  o.statics = {}
  CTD.outposts.staticOwner = {}
  w.groups["Red outpost 1"].alive = 0
  CTD.state.outposts[o.name].built = true
  CTD.state.outposts[o.name].status = "intact"
  CTD.outposts.tick()
  T.eq(CTD.outposts.status(o), "contested")
  T.ok(o.timerEndsAt)
end)

T.test("the outpost unit death starts the countdown even when the unit name has a suffix", function()
  local w = T.fresh()
  w.zones = { { name = "CTD_OUTPOST_1", point = { x = 0, y = 0 }, radius = 3000 } }
  CTD.outposts.start()
  local o = CTD.outposts.list[1]
  CTD.events.dispatch({
    id = "dead",
    initiatorName = "Red outpost 1-01",
    initiatorType = "outpost",
    groupName = "Red outpost 1",
    pos = { x = 20, y = 0 },
  })
  T.eq(CTD.outposts.status(o), "contested")
  T.ok(o.timerEndsAt)
end)

T.test("a wet outpost zone does not stack its vehicles on the building", function()
  local w = T.fresh()
  w.zones = { { name = "CTD_OUTPOST_1", point = { x = 0, y = 0 }, radius = 3000 } }
  CTD.dcs.inWater = function() return true end
  CTD.outposts.start()
  local pts = {}
  for _, g in pairs(w.groups) do
    if g.alias:find("Red outpost 1 #", 1, true) and g.alive > 0 then pts[#pts + 1] = g.pos end
  end
  T.eq(#pts, 8)
  for i = 1, #pts do
    T.ok(CTD.util.distance(pts[i], { x = 0, y = 0 }) >= 70, "off the building")
    for j = i + 1, #pts do
      T.ok(CTD.util.distance(pts[i], pts[j]) >= 70, "apart")
    end
  end
end)

T.test("each outpost gets one convoy for the unit that died, and a restart keeps that", function()
  local w = T.fresh()
  w.zones = {
    { name = "CTD_FACTORY_1", point = { x = 0, y = 0 }, radius = 500 },
    { name = "CTD_OUTPOST_1", point = { x = 0, y = 0 }, radius = 3000 },
    { name = "CTD_OUTPOST_1-2", point = { x = 20000, y = 0 }, radius = 3000 },
  }
  CTD.factories.start()
  CTD.outposts.start()
  local function relief(label)
    local n = 0
    for _, g in pairs(w.groups) do
      if g.alias:find("Relief " .. label .. " ", 1, true) and g.alive > 0 then n = n + 1 end
    end
    return n
  end
  CTD.events.dispatch({
    id = "dead",
    initiatorName = "BMP-2",
    initiatorCoalition = "red",
    initiatorCategory = "ground",
    pos = { x = 100, y = 0 },
  })
  T.ok(relief("1") >= 10, "outpost 1 column " .. relief("1"))
  T.eq(relief("1-2"), 0)
  local first = relief("1")
  CTD.events.dispatch({
    id = "kill",
    pos = { x = 100, y = 0 },
    targetName = "Red outpost 1-2 #1#010-01",
    targetCoalition = "red",
    targetCategory = "ground",
    targetPos = { x = 20100, y = 0 },
  })
  T.ok(relief("1-2") >= 10, "outpost 1-2 column " .. relief("1-2"))
  T.eq(relief("1"), first, "the shooter zone does not take a second convoy")
  local second = relief("1-2")
  CTD.events.dispatch({
    id = "dead",
    initiatorName = "editor truck",
    initiatorCoalition = "red",
    initiatorCategory = "ground",
    pos = { x = 20200, y = 0 },
  })
  T.eq(relief("1-2"), second)
  local far
  for _, o in ipairs(CTD.outposts.list) do
    if o.label == "1-2" then far = o end
  end
  CTD.outposts.rebuild(far)
  CTD.events.dispatch({
    id = "dead",
    initiatorName = "editor truck 2",
    initiatorCoalition = "red",
    initiatorCategory = "ground",
    pos = { x = 20300, y = 0 },
  })
  T.eq(relief("1-2"), second, "recapture does not earn another convoy")
  CTD.outposts.start()
  CTD.events.dispatch({
    id = "dead",
    initiatorName = "editor truck 3",
    initiatorCoalition = "red",
    initiatorCategory = "ground",
    pos = { x = 20400, y = 0 },
  })
  T.eq(relief("1-2"), second, "a restart does not earn another convoy")
end)

T.test("a garrison unit the reroll tried to remove still sends the convoy", function()
  local w = T.fresh()
  w.zones = {
    { name = "CTD_FACTORY_1", point = { x = 0, y = 0 }, radius = 500 },
    { name = "CTD_OUTPOST_1", point = { x = 4000, y = 0 }, radius = 3000 },
  }
  CTD.factories.start()
  CTD.outposts.start()
  CTD.outposts.suppress("Red outpost 1 #9#099")
  CTD.events.dispatch({
    id = "dead",
    initiatorName = "Red outpost 1 #9#099-01",
    initiatorCoalition = "red",
    initiatorCategory = "ground",
  })
  local function relief()
    local n = 0
    for _, g in pairs(w.groups) do
      if g.alias:find("Relief 1 ", 1, true) and g.alive > 0 then n = n + 1 end
    end
    return n
  end
  T.eq(relief(), 0, "a removed group that is already gone does not call a convoy")
  CTD.outposts.remember()
  local victim, group
  for name, zone in pairs(CTD.outposts.unitZone) do
    if zone == "CTD_OUTPOST_1" and name:find("#", 1, true) then
      victim = name
      group = name:gsub("%-%d+$", "")
      break
    end
  end
  T.ok(victim, "the live garrison was recorded inside the zone")
  CTD.outposts.suppress(group)
  CTD.events.dispatch({
    id = "dead",
    initiatorName = victim,
    initiatorCoalition = "red",
    initiatorCategory = "ground",
  })
  T.ok(relief() >= 10, "the same name still in the zone calls the convoy")
end)

T.test("a dead outpost vehicle with no position still sends the factory column", function()
  local w = T.fresh()
  w.zones = {
    { name = "CTD_FACTORY_1", point = { x = 0, y = 0 }, radius = 500 },
    { name = "CTD_OUTPOST_1", point = { x = 4000, y = 0 }, radius = 3000 },
  }
  CTD.factories.start()
  CTD.outposts.start()
  CTD.events.dispatch({
    id = "dead",
    initiatorName = "Red outpost 1 #1#001-01",
    initiatorCoalition = "red",
    initiatorCategory = "ground",
  })
  local n = 0
  for _, g in pairs(w.groups) do
    if g.alias:find("Relief 1 ", 1, true) and g.alive > 0 then n = n + 1 end
  end
  T.ok(n >= 10, "column " .. n)
end)

T.test("the factory hall inside an outpost zone does not start the capture clock", function()
  local w = T.fresh()
  w.zones = { { name = "CTD_OUTPOST_1", point = { x = 0, y = 0 }, radius = 3000 } }
  w.statics["Red factory 1 hall"] = { side = "red", point = { x = 100, y = 0 }, alive = true }
  CTD.outposts.start()
  w.statics["Red factory 1 hall"].alive = false
  CTD.events.dispatch({ id = "dead", initiatorName = "Red factory 1 hall" })
  w.advance(40)
  T.eq(CTD.outposts.status(CTD.outposts.list[1]), "intact")
  T.eq(CTD.outposts.list[1].timerEndsAt, nil)
end)

T.test("a column already on the map is still there after the next start", function()
  local w = T.fresh()
  w.zones = {
    { name = "CTD_OUTPOST_1", point = { x = 0, y = 0 }, radius = 3000 },
    { name = "CTD_FACTORY_1", point = { x = 8000, y = 0 }, radius = 3000 },
  }
  w.groups["Red outpost 1"] = { template = "outpost", alias = "Red outpost 1", pos = { x = 0, y = 0 }, alive = 1, side = "red", kind = "ground" }
  w.statics["Red factory 1 hall"] = { side = "red", point = { x = 8000, y = 0 }, alive = true, type = "Shelter" }
  w.groups["Relief 1 1#001"] = { template = "CTD_TPL_RED_ARMOR", alias = "Relief 1 1", pos = { x = 1000, y = 0 }, alive = 1, side = "red", kind = "ground" }
  CTD.state.outposts.CTD_OUTPOST_1 = { status = "intact", seeded = true, built = true, layout = CTD.config.factory.layout, columnSent = true }
  CTD.state.factories.CTD_FACTORY_1 = { status = "active", seeded = true, layout = CTD.config.factory.layout, hallSeen = true }
  CTD.outposts.start()
  CTD.factories.start()
  T.eq(w.groups["Relief 1 1#001"].alive, 1)
  T.eq(CTD.state.outposts.CTD_OUTPOST_1.columnSent, true)
end)

T.test("a layout roll removes that outpost's column and leaves the next outpost's column", function()
  local w = T.fresh()
  w.zones = { { name = "CTD_OUTPOST_1", point = { x = 0, y = 0 }, radius = 3000 } }
  w.groups["Relief 1 1#001"] = { template = "CTD_TPL_RED_ARMOR", alias = "Relief 1 1", pos = { x = 1000, y = 0 }, alive = 1, side = "red", kind = "ground" }
  w.groups["Relief 1-1 1#001"] = { template = "CTD_TPL_RED_IFV", alias = "Relief 1-1 1", pos = { x = 2000, y = 0 }, alive = 1, side = "red", kind = "ground" }
  CTD.state.routes = { ["Relief 1 1#001"] = { x = 5000, y = 0, onRoad = true, speed = 80 } }
  CTD.state.outposts.CTD_OUTPOST_1 = { status = "intact", seeded = true, layout = 1, columnSent = true }
  CTD.outposts.start()
  T.eq(w.groups["Relief 1 1#001"].alive, 0)
  T.eq(w.groups["Relief 1-1 1#001"].alive, 1)
  T.eq(CTD.state.outposts.CTD_OUTPOST_1.columnSent, nil)
  T.eq(CTD.state.routes["Relief 1 1#001"], nil)
end)

T.test("a captured script outpost is rebuilt once when its layout is old", function()
  local w = T.fresh()
  w.zones = { { name = "CTD_OUTPOST_1", point = { x = 0, y = 0 }, radius = 3000 } }
  CTD.state.outposts.CTD_OUTPOST_1 = { status = "captured", seeded = true }
  CTD.outposts.start()
  T.eq(CTD.outposts.status(CTD.outposts.list[1]), "intact")
  T.ok(w.groups["Red outpost 1"] and w.groups["Red outpost 1"].alive > 0)
  local n = 0
  for _, g in pairs(w.groups) do
    if g.alias:find("Red outpost 1 #", 1, true) and g.alive > 0 then n = n + 1 end
  end
  T.eq(n, 8)
end)

T.test("an empty outpost zone is filled once and a placed outpost is left alone", function()
  local placed = setup()
  local extra = 0
  for _, g in pairs(placed.groups) do
    if g.alias:find("Red outpost", 1, true) and g.alive > 0 then extra = extra + 1 end
  end
  T.eq(extra, 0, "containers already in the zone")

  local w = T.fresh()
  w.zones = { { name = "CTD_OUTPOST_1", point = { x = 0, y = 0 }, radius = 3000 } }
  CTD.outposts.start()
  local o = CTD.outposts.list[1]
  T.eq(#o.statics, 1)
  T.eq(o.statics[1].kind, "unit")
  T.eq(w.groups["Red outpost 1"].template, "outpost")
  T.ok(w.groups["Red outpost 1"].alive > 0)
  local n, tor = 0, 0
  for _, g in pairs(w.groups) do
    if g.alias:find("Red outpost 1 #", 1, true) and g.alive > 0 then
      n = n + 1
      if g.template == "CTD_TPL_RED_TOR" then tor = tor + 1 end
      local d = CTD.util.distance(g.pos, { x = 0, y = 0 })
      T.ok(d >= 130 and d <= 500, "inside the outpost cluster " .. d)
    end
  end
  T.eq(n, 8)
  T.eq(tor, 0)
  CTD.outposts.start()
  local again = 0
  for _, g in pairs(w.groups) do
    if g.alias:find("Red outpost 1 #", 1, true) and g.alive > 0 then again = again + 1 end
  end
  T.eq(again, 8)
end)
