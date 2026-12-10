local MILE = 1609.344

local function setup(state)
  local w = T.fresh()
  if state then for k, v in pairs(state) do CTD.state[k] = v end end
  w.zones = {
    { name = "CTD_FACTORY_1", point = { x = 0, y = 0 }, radius = 300 },
    { name = "CTD_OUTPOST_1", point = { x = 60000, y = 0 }, radius = 400 },
    { name = "CTD_ROADBLOCK_1", point = { x = 0, y = 60000 }, radius = 200 },
  }
  w.statics.hall = { side = "red", point = { x = 0, y = 0 }, alive = true, typeName = "Shelter" }
  CTD.dcs.mgrsGrid = function(p) return p.x == 0 and p.y == 0 and "WD04" or "YE72" end
  CTD.outposts.start()
  CTD.factories.start()
  CTD.intel.start()
  return w
end

local function ring(w, name) return w.drawings["intel-" .. name] end

local function onlyShelter(_, t) return t.z ~= nil and t.x == 0 and t.z == 0 and t.y >= 6 end

T.test("no ring until a blue unit has seen the site", function()
  local w = setup()
  w.addUnit("blue", { x = -11 * MILE, y = 0 })
  w.advance(11)
  T.eq(ring(w, "CTD_FACTORY_1"), nil)
  T.eq(ring(w, "CTD_OUTPOST_1"), nil)
  T.eq(ring(w, "CTD_ROADBLOCK_1"), nil)
end)

T.test("seeing the Shelter from 9 miles draws a dotted 5 mile ring that says Factory Located and the grid", function()
  local w = setup()
  w.lineOfSight = onlyShelter
  w.addUnit("blue", { x = -9 * MILE, y = 0 })
  w.advance(11)
  local r = ring(w, "CTD_FACTORY_1")
  T.ok(r, "ring drawn")
  T.eq(r.kind, "intel")
  T.eq(r.side, "blue")
  T.eq(r.radius, 2.5 * MILE)
  T.eq(r.text, "Factory Located WD04")
  T.ok(CTD.util.distance(r.point, { x = 0, y = 0 }) <= 0.6 * r.radius + 0.01, "factory inside the ring")
  T.ok(w.anyMessage("Factory Located WD04"))
end)

T.test("a plane overhead does not locate a factory a ground unit can see", function()
  local w = setup()
  w.addUnit("blue", { x = 1000, y = 0 }, { ground = false })
  w.advance(11)
  T.eq(ring(w, "CTD_FACTORY_1"), nil)
  w.addUnit("blue", { x = 1200, y = 0 })
  w.advance(11)
  T.ok(ring(w, "CTD_FACTORY_1"))
end)

T.test("infantry locates a site the same way any other ground unit does", function()
  local w = setup()
  w.addUnit("blue", { x = 800, y = 0 }, { ground = false, typeName = "UH-1H" })
  w.advance(11)
  T.eq(ring(w, "CTD_FACTORY_1"), nil)
  w.addUnit("blue", { x = 900, y = 0 }, { typeName = "Soldier M4" })
  w.advance(11)
  T.ok(ring(w, "CTD_FACTORY_1"))
  T.ok(w.anyMessage("Factory Located WD04"))
end)

T.test("no line of sight, no ring", function()
  local w = setup()
  w.lineOfSight = function() return false end
  w.addUnit("blue", { x = 1000, y = 0 })
  w.advance(11)
  T.eq(ring(w, "CTD_FACTORY_1"), nil)
end)

T.test("seeing a roadblock vehicle locates the roadblock", function()
  local w = setup()
  local guard = w.addUnit("red", { x = 50, y = 60050 }, { name = "rb guard" })
  w.lineOfSight = function(_, t) return t == guard.pos end
  w.addUnit("blue", { x = 0, y = 60000 + 8 * MILE })
  w.advance(11)
  T.eq(ring(w, "CTD_ROADBLOCK_1").text, "Roadblock Located YE72")
  T.eq(ring(w, "CTD_FACTORY_1"), nil)
end)

T.test("the ring stays when blue leaves and comes back in the same place after a restart", function()
  local w = setup()
  local u = w.addUnit("blue", { x = 60500, y = 0 })
  w.advance(11)
  local first = ring(w, "CTD_OUTPOST_1")
  T.eq(first.text, "Outpost Located YE72")
  u.alive = false
  w.advance(30)
  T.ok(ring(w, "CTD_OUTPOST_1"), "ring stays")
  local w2 = setup({ intel = CTD.state.intel })
  local again = ring(w2, "CTD_OUTPOST_1")
  T.ok(again, "ring drawn on launch")
  T.eq(again.point.x, first.point.x)
  T.eq(again.point.y, first.point.y)
end)

T.test("destroying the site takes the ring down and forgets it", function()
  local w = setup()
  w.addUnit("blue", { x = 1000, y = 0 })
  w.advance(11)
  T.ok(ring(w, "CTD_FACTORY_1"))
  CTD.state.factories.CTD_FACTORY_1.status = "destroyed"
  w.advance(11)
  T.eq(ring(w, "CTD_FACTORY_1"), nil)
  T.eq(CTD.state.intel.CTD_FACTORY_1, nil)
  local w2 = setup({ intel = CTD.state.intel, factories = { CTD_FACTORY_1 = { status = "destroyed" } } })
  T.eq(ring(w2, "CTD_FACTORY_1"), nil)
end)

T.test("a cleared roadblock loses its ring", function()
  local w = setup()
  w.addUnit("red", { x = 50, y = 60050 }, { name = "rb guard" })
  w.addUnit("blue", { x = 0, y = 61000 })
  w.advance(11)
  T.ok(ring(w, "CTD_ROADBLOCK_1"))
  CTD.state.roadblocks.CTD_ROADBLOCK_1 = { cleared = true }
  w.advance(11)
  T.eq(ring(w, "CTD_ROADBLOCK_1"), nil)
end)

T.test("a build that keeps the zone size as radius instead of zoneRadius still works", function()
  local w = setup()
  for _, o in ipairs(CTD.outposts.list) do o.radius, o.zoneRadius = o.zoneRadius, nil end
  for _, rb in ipairs(CTD.outposts.roadblocks) do rb.zoneRadius, rb.radius = rb.radius, nil end
  w.addUnit("blue", { x = 60500, y = 0 })
  w.advance(11)
  T.ok(ring(w, "CTD_OUTPOST_1"))
end)

T.test("a failing first check does not stop the campaign from starting", function()
  T.fresh()
  CTD.outposts = { list = { { name = "CTD_OUTPOST_X", point = { x = 0, y = 0 } } }, roadblocks = {},
    status = function() error("boom") end }
  CTD.intel.start()
  T.ok(true)
end)
