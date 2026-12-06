local function setup()
  local w = T.fresh()
  w.zones = {
    { name = "CTD_OUTPOST_TAFTANAZ", point = { x = 0, y = 0 }, radius = 100 },
    { name = "CTD_AO_TAFTANAZ", point = { x = 3000, y = 0 }, radius = 2000 },
    { name = "CTD_REDHELI_ABU", point = { x = 50000, y = 0 }, radius = 300 },
  }
  for i = 1, 3 do w.statics["container" .. i] = { side = "red", point = { x = i, y = 0 }, alive = true } end
  CTD.outposts.start()
  -- The circle tests start from an empty circle. The zone's own vehicles are checked separately.
  for _, g in pairs(w.groups) do
    if g.alias:find("^Outpost ") then g.alive = 0 end
  end
  return w
end

local function destroyAll(w)
  for i = 1, 3 do
    w.statics["container" .. i].alive = false
    CTD.events.dispatch({ id = "dead", initiatorName = "container" .. i })
  end
end

T.test("destroying all containers opens a yellow contested zone and launches a Havoc", function()
  local w = setup()
  local o = CTD.outposts.list[1]
  w.statics.container1.alive = false
  CTD.events.dispatch({ id = "dead", initiatorName = "container1" })
  T.eq(CTD.outposts.status(o), "intact")
  destroyAll(w)
  T.eq(CTD.outposts.status(o), "contested")
  T.eq(o.color, "yellow")
  T.eq(w.drawings["outpost-CTD_OUTPOST_TAFTANAZ"].radius, CTD.config.outpost.captureRadius)
  T.ok(o.timerEndsAt ~= nil, "the hold starts when the statics die")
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
  w.advance(CTD.config.outpost.fallbackHold + 60)
  T.eq(CTD.outposts.status(o), "captured")
  T.ok(CTD.outposts.areaCaptured(CTD.factories.areas[1] or { name = "CTD_AO_TAFTANAZ", point = { x = 3000, y = 0 } }))
  T.ok(w.anyMessage("captured"))
end)

T.test("red presence in the zone repairs the outpost", function()
  local w = setup()
  destroyAll(w)
  w.addUnit("red", { x = 500, y = 0 })
  w.advance(CTD.config.outpost.fallbackHold + 120)
  local o = CTD.outposts.list[1]
  T.eq(CTD.outposts.status(o), "intact")
  T.ok(w.statics.container1.alive, "containers respawned")
  T.eq(w.drawings["outpost-CTD_OUTPOST_TAFTANAZ"], nil)
end)

T.test("red in the circle holds it even when blue is there too", function()
  local w = setup()
  destroyAll(w)
  w.addUnit("blue", { x = 500, y = 0 })
  w.addUnit("red", { x = -500, y = 0 })
  w.advance(60)
  local o = CTD.outposts.list[1]
  T.eq(o.color, "red")
  w.advance(CTD.config.outpost.fallbackHold)
  T.eq(CTD.outposts.status(o), "intact")
end)

T.test("an empty circle stays open when the hold ends, and late red repairs it", function()
  local w = setup()
  destroyAll(w)
  w.advance(CTD.config.outpost.fallbackHold + 60)
  local o = CTD.outposts.list[1]
  T.eq(o.color, "yellow")
  T.eq(CTD.outposts.status(o), "contested")
  w.addUnit("red", { x = 500, y = 0 })
  w.advance(60)
  T.eq(CTD.outposts.status(o), "intact")
end)

T.test("the hold lasts the drive from the factory and one column rolls", function()
  local w = setup()
  CTD.factories.list = { { name = "CTD_FACTORY_IDLIB", label = "IDLIB", point = { x = 40000, y = 0 }, radius = 300 } }
  CTD.state.factories.CTD_FACTORY_IDLIB = { status = "active" }
  destroyAll(w)
  w.addUnit("blue", { x = 500, y = 0 })
  local o = CTD.outposts.list[1]
  T.eq(o.timerEndsAt, 3600)
  local columns, strela = 0, 0
  for _, g in pairs(w.groups) do
    if g.alias:find("Column") and g.alive > 0 then
      columns = columns + 1
      if g.template == CTD.config.outpost.columnStrela then strela = strela + 1 end
      T.eq(g.alive, 1)
    end
  end
  T.ok(columns >= 10 and columns <= 20, "column size " .. columns)
  T.eq(strela, 1)
  w.advance(o.timerEndsAt - 5)
  T.eq(CTD.outposts.status(o), "contested")
  w.advance(40)
  T.eq(CTD.outposts.status(o), "captured")
end)

T.test("every other red loss inside the outpost zone spawns one replacement", function()
  local w = setup()
  CTD.outposts.list[1].zoneRadius = 3000
  local function kill(i)
    CTD.events.dispatch({
      id = "dead", initiatorName = "red" .. i, initiatorCoalition = "red",
      initiatorCategory = "ground", pos = { x = 100, y = 0 },
    })
  end
  local function replacements()
    local n = 0
    for _, g in pairs(w.groups) do
      if g.alias:find("Replace") and g.alive > 0 then n = n + 1 end
    end
    return n
  end
  kill(1)
  T.eq(replacements(), 0)
  kill(2)
  T.eq(replacements(), 1)
  T.eq(CTD.state.outposts.CTD_OUTPOST_TAFTANAZ.losses, 2)
  kill(2)
  T.eq(replacements(), 1)
end)

T.test("a roadblock spawns 4 to 10 vehicles once and does not come back", function()
  local w = setup()
  table.insert(w.zones, { name = "CTD_ROADBLOCK_M5", point = { x = 8000, y = 0 }, radius = 200 })
  CTD.outposts.seedRoadblocks()
  local names = {}
  for name, g in pairs(w.groups) do
    if g.alias:find("Roadblock") and g.alive > 0 then
      names[#names + 1] = name
      T.ok(g.template ~= CTD.config.outpost.columnStrela, g.template)
      T.eq(g.alive, 1)
    end
  end
  T.ok(#names >= 4 and #names <= 10, "roadblock size " .. #names)
  for _, name in ipairs(names) do w.groups[name].alive = 0 end
  w.advance(30)
  T.ok(CTD.state.roadblocks.CTD_ROADBLOCK_M5.cleared)
  local saved = CTD.util.serialize(CTD.state)
  local zones = w.zones
  local w2 = T.fresh()
  w2.zones = zones
  for i = 1, 3 do w2.statics["container" .. i] = { side = "red", point = { x = i, y = 0 }, alive = true } end
  w2.files["save/campaign.lua"] = saved
  CTD.persistence.load()
  CTD.outposts.start()
  local again = 0
  for _, g in pairs(w2.groups) do
    if g.alias:find("Roadblock") and g.alive > 0 then again = again + 1 end
  end
  T.eq(again, 0)
end)

T.test("an empty outpost zone grows a static and vehicles inside the zone", function()
  local w = T.fresh()
  w.zones = { { name = "CTD_OUTPOST_EMPTY", point = { x = 0, y = 0 }, radius = 2000 } }
  CTD.outposts.start()
  T.ok(w.statics["CTD_OUTPOST_EMPTY static"] ~= nil)
  T.eq(w.statics["CTD_OUTPOST_EMPTY static"].point.x, 0)
  local n = 0
  for _, g in pairs(w.groups) do
    if g.alias:find("^Outpost ") and g.alive > 0 then
      n = n + 1
      T.ok(CTD.util.distance(g.pos, { x = 0, y = 0 }) <= 2000)
      T.ok(CTD.util.distance(g.pos, { x = 0, y = 0 }) >= 40)
    end
  end
  T.eq(n, CTD.outposts.defenderCount(2000))
  T.ok(n >= CTD.config.outpost.defenderMin and n <= CTD.config.outpost.defenderMax)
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
