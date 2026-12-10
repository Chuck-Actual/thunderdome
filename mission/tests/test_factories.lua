local function setup()
  local w = T.fresh()
  w.zones = {
    { name = "CTD_FACTORY_IDLIB", point = { x = 0, y = 0 }, radius = 300 },
    { name = "CTD_AO_SARAQIB", point = { x = 20000, y = 0 }, radius = 3000 },
    { name = "CTD_AO_ARIHA", point = { x = 0, y = 20000 }, radius = 3000 },
    { name = "CTD_REDFARP_ABU", point = { x = -10000, y = 0 }, radius = 300 },
    { name = "CTD_REDHELI_ABU", point = { x = -30000, y = 0 }, radius = 300 },
  }
  w.statics.hall1 = { side = "red", point = { x = 50, y = 0 }, alive = true }
  w.statics.hall2 = { side = "red", point = { x = -50, y = 0 }, alive = true }
  CTD.outposts.start()
  CTD.factories.start()
  return w
end

local function groupsWithAlias(w, prefix)
  local out = {}
  for name, g in pairs(w.groups) do
    if g.alias:sub(1, #prefix) == prefix and g.alive > 0 then table.insert(out, name) end
  end
  return out
end

T.test("a 2000 lb bomb removes the hall it hits and a 500 lb bomb does not", function()
  local w = setup()
  T.eq(CTD.factories.heavyBomb("GBU-31(V)1/B"), true)
  T.eq(CTD.factories.heavyBomb("GBU-31(V)3/B"), true)
  T.eq(CTD.factories.heavyBomb("Mk-84"), true)
  T.eq(CTD.factories.heavyBomb("GBU-12"), false)
  T.eq(CTD.factories.heavyBomb("GBU-38"), false)
  CTD.events.dispatch({ id = "hit", targetName = "hall1", weaponName = "GBU-12" })
  T.ok(w.statics.hall1.alive)
  CTD.events.dispatch({ id = "hit", targetName = "Red factory 1 #1", weaponName = "GBU-31(V)1/B" })
  T.ok(w.statics.hall1.alive, "a garrison vehicle is not the hall")
  CTD.events.dispatch({ id = "hit", targetName = "hall1", weaponName = "GBU-31(V)1/B" })
  T.ok(not w.statics.hall1.alive)
  T.eq(CTD.factories.status(CTD.factories.list[1]), "active", "the other hall is still standing")
  CTD.events.dispatch({ id = "hit", targetName = "hall2", weaponName = "GBU-31(V)3/B" })
  T.eq(CTD.factories.status(CTD.factories.list[1]), "destroyed")
  T.eq(w.notifications[1].kind, "factory_destroyed")
end)

local function destroyFactory(w)
  for _, n in ipairs({ "hall1", "hall2" }) do
    w.statics[n].alive = false
    CTD.events.dispatch({ id = "dead", initiatorName = n })
  end
end

T.test("a factory does not garrison the big area circle", function()
  local w = setup()
  T.eq(#groupsWithAlias(w, "Garrison"), 0)
end)

T.test("factory 1 feeds outpost 1 and 1-2, and factory 2 feeds outpost 2", function()
  local w = T.fresh()
  w.zones = {
    { name = "CTD_FACTORY_1", point = { x = 0, y = 0 }, radius = 300 },
    { name = "CTD_FACTORY_2", point = { x = 50000, y = 0 }, radius = 300 },
    { name = "CTD_FACTORY_10", point = { x = 90000, y = 0 }, radius = 300 },
  }
  CTD.factories.start()
  T.eq(CTD.factories.forOutpost("CTD_OUTPOST_1").label, "1")
  T.eq(CTD.factories.forOutpost("CTD_OUTPOST_1-2").label, "1")
  T.eq(CTD.factories.forOutpost("CTD_OUTPOST_2").label, "2")
  T.eq(CTD.factories.forOutpost("CTD_OUTPOST_2-3").label, "2")
  T.eq(CTD.factories.forOutpost("CTD_OUTPOST_10").label, "10")
  T.eq(CTD.factories.forOutpost("CTD_OUTPOST_10-1").label, "10")
  local n = CTD.factories.reliefColumn({ name = "CTD_OUTPOST_1-2", label = "1-2", point = { x = 8000, y = 0 }, radius = 3000 })
  T.ok(n >= 10 and n <= 20, "column size " .. n)
  local sam, seen = 0, {}
  for _, g in pairs(w.groups) do
    if g.alias:sub(1, 7) == "Relief " then
      T.ok(not g.template:find("INF", 1, true), g.template)
      local d = CTD.util.distance(g.routedTo, { x = 8000, y = 0 })
      T.ok(d <= 3000 and d >= 150, "waypoint " .. d)
      local key = g.routedTo.x .. ":" .. g.routedTo.y
      T.ok(not seen[key], "shared waypoint")
      seen[key] = true
      if g.template == "CTD_TPL_RED_SAM" then sam = sam + 1 end
    end
  end
  T.eq(sam, 1)
end)

T.test("destroying both buildings disables the factory and pops red smoke", function()
  local w = setup()
  destroyFactory(w)
  local f = CTD.factories.list[1]
  T.eq(CTD.factories.status(f), "destroyed")
  w.advance(31)
  T.ok(#w.smokes >= 1)
  T.eq(w.smokes[1].color, CTD.config.markers.smokeColors.red)
  T.eq(w.notifications[1].kind, "factory_destroyed")
end)

T.test("a Mi-26 six miles out rebuilds the factory after two minutes on the ground", function()
  local w = setup()
  destroyFactory(w)
  local circle = w.drawings["factory-CTD_FACTORY_IDLIB"]
  T.eq(circle.radius, 300)
  T.eq(circle.side, "all")
  T.ok(w.anyMessage("lifting off from Red FARP ABU"))
  local halos = groupsWithAlias(w, "Mi-26")
  T.eq(#halos, 1)
  local halo = w.groups[halos[1]]
  T.eq(halo.pos.x, -10000)
  T.eq(halo.hot, true)
  T.ok(CTD.util.distance(halo.routedTo, { x = 0, y = 0 }) < 1)
  halo.pos = { x = 100, y = 0 }
  halo.landed = true
  w.advance(31)
  T.eq(CTD.factories.status(CTD.factories.list[1]), "destroyed")
  w.advance(CTD.config.factory.repairGroundSeconds + 40)
  T.eq(CTD.factories.status(CTD.factories.list[1]), "active")
  T.ok(w.statics.hall1.alive)
  T.ok(w.statics.hall2.alive)
end)

T.test("a ground-start Mi-26 template is rewritten to an airborne waypoint", function()
  T.fresh()
  local saved = CTD.dcs
  world = { event = setmetatable({}, { __index = function() return 0 end }) }
  dofile("src/ctd/dcs.lua")
  local prepare = CTD.dcs.prepareAirTemplate
  CTD.dcs = saved
  world = nil
  local tpl = {
    route = { points = { { type = "TakeOffGround", action = "From Ground Area", alt = 0, alt_type = "RADIO", speed = 0 } } },
    units = { { alt = 0, alt_type = "RADIO", speed = 0 } },
  }
  prepare(tpl, 900)
  T.eq(tpl.route.points[1].type, "Turning Point")
  T.eq(tpl.route.points[1].action, "Turning Point")
  T.eq(tpl.route.points[1].alt_type, "BARO")
  T.eq(tpl.route.points[1].alt, 900)
  T.eq(tpl.route.points[1].speed, 60)
  T.eq(tpl.units[1].alt, 900)
  T.eq(tpl.units[1].alt_type, "BARO")
  T.eq(tpl.units[1].speed, 60)
end)

T.test("the Mi-26 is created airborne with coalition.addGroup, not from the ground template", function()
  T.fresh()
  local saved = CTD.dcs
  world = { event = setmetatable({}, { __index = function() return 0 end }) }
  local captured = {}
  Group = {
    Category = { HELICOPTER = 1 },
    getByName = function() return nil end,
  }
  country = { id = { RUSSIA = 0, USA = 2 } }
  land = {
    getHeight = function(p)
      captured.samples = (captured.samples or 0) + 1
      local n = p.z or p.y or 0
      if n < -1000 then return 250 end
      return 40
    end,
  }
  coalition = {
    addGroup = function(countryId, category, data)
      captured.countryId = countryId
      captured.category = category
      captured.data = data
      return { getName = function() return data.name end, getController = function() return nil end }
    end,
  }
  dofile("src/ctd/dcs.lua")
  local name = CTD.dcs.spawnHeloLanding("CTD_TPL_RED_MI26", { x = 1000, y = -5000 }, { x = 10000, y = -5000 }, "Mi-26 1")
  local data = captured.data
  T.eq(name, data.name)
  T.ok(name:find("^Mi%-26 1#", 1) ~= nil)
  T.eq(captured.category, 1)
  T.eq(captured.countryId, 0)
  T.eq(data.lateActivation, false)
  T.eq(data.units[1].type, "Mi-26")
  T.eq(data.units[1].x, 1000)
  T.eq(data.units[1].y, -5000)
  T.eq(data.units[1].alt_type, "RADIO")
  T.eq(data.units[1].speed, 60)
  T.eq(data.units[1].alt, 304.8)
  T.ok(captured.samples > 0)
  local checked = CTD.dcs.altitudeAboveGround({ x = 1000, y = -5000 }, 304.8)
  T.eq(checked.alt_type, "RADIO")
  T.eq(checked.agl, 304.8)
  T.eq(checked.ground, 250)
  T.eq(data.units[1].payload.fuel, 9600)
  T.eq(data.route.points[1].type, "Turning Point")
  T.eq(data.route.points[1].action, "Turning Point")
  T.eq(data.route.points[1].alt_type, "RADIO")
  T.eq(data.route.points[1].alt, 304.8)
  T.eq(data.route.points[1].speed, 60)
  local last = data.route.points[#data.route.points]
  T.eq(last.x, 10000)
  T.eq(last.y, -5000)
  T.eq(last.alt_type, "RADIO")
  T.eq(last.alt, 304.8)
  T.eq(last.speed, 25)
  for _, point in ipairs(data.route.points) do
    T.eq(point.alt_type, "RADIO")
    T.eq(point.alt, 304.8)
    T.ok(point.type ~= "Land" and point.type ~= "TakeOffGround")
    T.ok(point.action ~= "Landing" and point.action ~= "From Ground Area")
  end
  local tasked
  Group.getByName = function()
    return {
      isExist = function() return true end,
      getController = function(self)
        return { setTask = function(_, task) tasked = task end }
      end,
    }
  end
  T.eq(CTD.dcs.orderLanding(name, { x = 10, y = 20 }), true)
  T.eq(tasked.id, "Land")
  T.eq(tasked.params.point.x, 10)
  T.eq(tasked.params.point.y, 20)
  T.eq(tasked.params.durationFlag, true)
  T.eq(tasked.params.duration, 3600)
  CTD.dcs = saved
  world, Group, country, land, coalition = nil, nil, nil, nil, nil
end)

T.test("a Mi-26 that appears below the measured ground is placed 1000 ft above that ground", function()
  T.fresh()
  local saved = CTD.dcs
  world = { event = setmetatable({}, { __index = function() return 0 end }) }
  local calls = {}
  Group = { Category = { HELICOPTER = 1 }, getByName = function() return nil end }
  country = { id = { RUSSIA = 0 } }
  land = { getHeight = function() return 250 end }
  coalition = {
    addGroup = function(_, _, data)
      local last = data.route.points[#data.route.points]
      calls[#calls + 1] = {
        name = data.name,
        alt = data.units[1].alt,
        alt_type = data.units[1].alt_type,
        first_type = data.route.points[1].alt_type,
        last_type = last.alt_type,
        last_alt = last.alt,
      }
      if #calls == 1 then
        return {
          destroy = function() end,
          getUnit = function()
            return { getPoint = function() return { x = 1000, y = 100, z = -5000 } end }
          end,
        }
      end
      return { getName = function() return data.name end }
    end,
  }
  dofile("src/ctd/dcs.lua")
  local name = CTD.dcs.spawnHeloLanding("CTD_TPL_RED_MI26", { x = 1000, y = -5000 }, { x = 10000, y = -5000 }, "Mi-26 1")
  T.eq(#calls, 2)
  T.eq(calls[1].alt_type, "RADIO")
  T.eq(calls[1].alt, 304.8)
  T.eq(calls[2].alt_type, "BARO")
  T.ok(math.abs(calls[2].alt - (250 + 304.8)) < 0.01)
  T.eq(calls[2].first_type, "BARO")
  T.eq(calls[2].last_type, "RADIO")
  T.eq(calls[2].last_alt, 304.8)
  T.eq(name, calls[2].name)
  CTD.dcs = saved
  world, Group, country, land, coalition = nil, nil, nil, nil, nil
end)

T.test("the Mi-26 starts hot on the pad and the route climbs 1000 ft above the ground", function()
  T.fresh()
  local saved = CTD.dcs
  world = { event = setmetatable({}, { __index = function() return 0 end }) }
  local captured
  Group = { Category = { HELICOPTER = 1 }, getByName = function() return nil end }
  country = { id = { RUSSIA = 0 } }
  land = { getHeight = function() return 80 end }
  coalition = {
    addGroup = function(_, category, data)
      captured = { category = category, data = data }
      return { getName = function() return data.name end }
    end,
  }
  dofile("src/ctd/dcs.lua")
  local name = CTD.dcs.spawnHeloHot("CTD_TPL_RED_MI26", { x = 500, y = -2000 }, { x = 8000, y = -2000 }, "Mi-26 1")
  local data = captured.data
  T.eq(name, data.name)
  T.eq(captured.category, 1)
  T.eq(data.units[1].alt, 0)
  T.eq(data.units[1].speed, 0)
  T.eq(data.route.points[1].type, "TakeOffGroundHot")
  T.eq(data.route.points[1].action, "From Ground Area Hot")
  local last = data.route.points[#data.route.points]
  T.eq(last.alt_type, "RADIO")
  T.eq(last.alt, 304.8)
  CTD.dcs = saved
  world, Group, country, land, coalition = nil, nil, nil, nil, nil
end)

T.test("the Mi-26 flies at full speed and slows only for the last 2 km", function()
  T.fresh()
  local saved = CTD.dcs
  world = { event = setmetatable({}, { __index = function() return 0 end }) }
  local captured
  Group = { Category = { HELICOPTER = 1 }, getByName = function() return nil end }
  country = { id = { RUSSIA = 0 } }
  land = { getHeight = function() return 80 end }
  coalition = { addGroup = function(_, _, data) captured = data return {} end }
  dofile("src/ctd/dcs.lua")
  CTD.dcs.spawnHeloHot("CTD_TPL_RED_MI26", { x = 0, y = 0 }, { x = 20000, y = 0 }, "Mi-26 1")
  local pts = captured.route.points
  T.eq(#pts, 4)
  T.eq(pts[2].speed, CTD.config.factory.repairSpeed)
  T.eq(pts[3].speed, CTD.config.factory.repairSpeed)
  T.eq(pts[3].x, 18000)
  T.eq(pts[4].speed, CTD.config.factory.repairApproachSpeed)
  T.ok(CTD.config.factory.repairSpeed >= 75, "full speed")
  CTD.dcs = saved
  world, Group, country, land, coalition = nil, nil, nil, nil, nil
end)

T.test("a red airfield closer than any red FARP launches the Mi-26", function()
  local w = setup()
  w.airbases = {
    { name = "Abu al-Duhur", point = { x = 3000, y = 0 }, kind = "airdrome", coalition = "red", logistics = true },
    { name = "Blue Field", point = { x = 500, y = 0 }, kind = "airdrome", coalition = "blue", logistics = true },
    { name = "Red Helipad", point = { x = 800, y = 0 }, kind = "helipad", coalition = "red", logistics = false },
  }
  destroyFactory(w)
  local halos = groupsWithAlias(w, "Mi-26")
  T.eq(#halos, 1)
  T.eq(w.groups[halos[1]].pos.x, 3000)
  T.ok(w.anyMessage("Abu al%-Duhur"))
end)

T.test("a red FARP closer than the red airfield launches the Mi-26", function()
  local w = setup()
  w.airbases = { { name = "Far Field", point = { x = 50000, y = 0 }, kind = "airdrome", coalition = "red", logistics = true } }
  destroyFactory(w)
  T.eq(w.groups[groupsWithAlias(w, "Mi-26")[1]].pos.x, -10000)
end)

T.test("a rebuilt factory gets fresh defenders up to the zone maximum", function()
  local w = setup()
  for i = 1, 5 do
    w.groups["Red factory IDLIB #" .. i .. "#00" .. i] = { template = "CTD_TPL_RED_ARMOR", alias = "Red factory IDLIB #" .. i, pos = { x = 100, y = i * 10 }, alive = 1, side = "red", kind = "ground" }
  end
  destroyFactory(w)
  local halo = w.groups[groupsWithAlias(w, "Mi-26")[1]]
  halo.pos = { x = 100, y = 0 }
  halo.landed = true
  w.advance(CTD.config.factory.repairGroundSeconds + 40)
  T.eq(CTD.factories.status(CTD.factories.list[1]), "active")
  local fresh, inZone = 0, 0
  for name, g in pairs(w.groups) do
    if g.alive > 0 and g.side == "red" and CTD.util.distance(g.pos, { x = 0, y = 0 }) <= 300 and g.kind ~= "halo" then
      inZone = inZone + 1
    end
    if g.alive > 0 and g.alias:find("Red factory IDLIB #1", 1, true) and name:find("#10", 1, true) then fresh = fresh + 1 end
  end
  T.ok(inZone <= CTD.config.factory.seedVehicles, "in zone " .. inZone)
  T.ok(inZone >= CTD.config.factory.seedVehicles - 1, "topped up " .. inZone)
  T.ok(fresh > 0, "new defenders")
  T.ok(w.anyMessage("fresh defenders"))
end)

T.test("a factory that already holds the maximum gets no extra defenders when rebuilt", function()
  local w = setup()
  for i = 1, CTD.config.factory.seedVehicles do
    w.groups["Red factory IDLIB #" .. i .. "#0" .. i] = { template = "CTD_TPL_RED_ARMOR", alias = "Red factory IDLIB #" .. i, pos = { x = 100, y = i }, alive = 1, side = "red", kind = "ground" }
  end
  T.eq(CTD.factories.topUp(CTD.factories.list[1]), 0)
end)

T.test("a red FARP tent is never a blue FARP", function()
  local w = setup()
  T.eq(CTD.logistics.isRedFarpPiece({ name = "Red FARP 1 Tent", side = "red" }), true)
  T.eq(CTD.logistics.isRedFarpPiece({ name = "FARP Pinto Tent", side = "blue" }), false)
  w.statics["Red FARP ABU Tent"] = { side = "red", point = { x = -10070, y = 0 }, alive = true, typeName = "FARP Tent" }
  CTD.state.farps["Red FARP ABU Tent"] = { name = "Red FARP ABU Tent", x = -10070, y = 0, editor = true, label = "FARP LONGBOW", crates = 10 }
  w.groups["Red FARP ABU Tent Humvee"] = { template = "Hummer", alias = "Red FARP ABU Tent Humvee", pos = { x = -10000, y = 0 }, alive = 1, side = "blue", kind = "ground" }
  CTD.logistics.dropRedFarps()
  CTD.logistics.discoverEditorPads()
  T.eq(CTD.state.farps["Red FARP ABU Tent"], nil)
  T.eq(w.groups["Red FARP ABU Tent Humvee"].alive, 0)
  for _, farp in pairs(CTD.state.farps) do
    T.ok(CTD.util.distance(farp, { x = -10000, y = 0 }) > 300, "no blue FARP at the red pad: " .. tostring(farp.name))
  end
end)

T.test("no Mi-26 is on a red FARP until a factory is destroyed", function()
  local w = setup()
  T.eq(#groupsWithAlias(w, "Mi-26"), 0)
  T.ok(w.statics["Red FARP ABU"] ~= nil)
end)

T.test("a Mi-26 that dies in the first seconds is replaced, and a later death sends another after the wait", function()
  local w = setup()
  destroyFactory(w)
  local halos = groupsWithAlias(w, "Mi-26")
  w.groups[halos[1]].alive = 0
  w.advance(2)
  T.eq(CTD.factories.status(CTD.factories.list[1]), "destroyed")
  T.eq(#groupsWithAlias(w, "Mi-26"), 1)
  T.ok(w.anyMessage("crashed on spawn"))
  local again = groupsWithAlias(w, "Mi-26")
  CTD.factories.list[1].repairLaunchedAt = -100
  w.groups[again[1]].alive = 0
  w.advance(2)
  T.eq(CTD.factories.status(CTD.factories.list[1]), "destroyed", "a dead Mi-26 alone does not give blue the factory")
  T.eq(#groupsWithAlias(w, "Mi-26"), 0)
  T.ok(w.lastMessage():find("Another Mi%-26 lifts off in 5 minutes"))
  w.advance(CTD.config.factory.repairRelaunchSeconds - 40)
  T.eq(#groupsWithAlias(w, "Mi-26"), 0)
  w.advance(70)
  T.eq(#groupsWithAlias(w, "Mi-26"), 1, "the next Mi-26 is up")
end)

T.test("the Mi-26 spawns on the nearest red FARP, and a dead Mi-26 with no blue in the circle leaves the factory red", function()
  local w = setup()
  table.insert(w.zones, { name = "CTD_FARP_WEST", point = { x = -20000, y = 0 }, radius = 200 })
  destroyFactory(w)
  local halos = groupsWithAlias(w, "Mi-26")
  T.eq(w.groups[halos[1]].pos.x, -10000)
  CTD.factories.list[1].repairLaunchedAt = -100
  w.groups[halos[1]].alive = 0
  w.advance(2)
  T.eq(CTD.factories.status(CTD.factories.list[1]), "destroyed")
  T.ok(w.lastMessage():find("Mi%-26 is down"))
end)

T.test("four blue holding the circle do not capture while the Mi-26 is alive", function()
  local w = setup()
  destroyFactory(w)
  for i = 1, 4 do w.addUnit("blue", { x = 100 + i, y = 0 }) end
  w.advance(61)
  T.eq(CTD.factories.status(CTD.factories.list[1]), "destroyed")
  CTD.factories.list[1].repairLaunchedAt = -100
  w.groups[groupsWithAlias(w, "Mi-26")[1]].alive = 0
  w.advance(2)
  T.eq(CTD.factories.status(CTD.factories.list[1]), "captured", "the Mi-26 died with blue already holding")
  T.ok(w.anyMessage("Mi%-26 is dead and blue holds the circle, 4 blue to 0 red"))
end)

T.test("blue winning the circle still loses the factory when the Mi-26 stays down for two minutes", function()
  local w = setup()
  destroyFactory(w)
  for i = 1, 6 do w.addUnit("blue", { x = 100 + i, y = 0 }) end
  local halo = w.groups[groupsWithAlias(w, "Mi-26")[1]]
  halo.pos = { x = 100, y = 0 }
  halo.landed = true
  w.advance(5)
  local troops = groupsWithAlias(w, "Red factory IDLIB #T")
  T.eq(#troops, CTD.config.factory.repairTroops, "the Mi-26 unloads one squad")
  for _, name in ipairs(troops) do
    T.eq(w.groups[name].template, CTD.config.templates.factoryTroops)
    T.ok(CTD.util.distance(w.groups[name].pos, { x = 0, y = 0 }) <= 300)
  end
  T.ok(w.anyMessage("unloading troops"))
  w.advance(CTD.config.factory.repairGroundSeconds + 40)
  T.eq(CTD.factories.status(CTD.factories.list[1]), "active")
  T.eq(#groupsWithAlias(w, "Red factory IDLIB #T"), CTD.config.factory.repairTroops, "one squad per landing")
end)

T.test("a dead Mi-26 does not hand over a circle where blue does not outnumber red", function()
  local w = setup()
  destroyFactory(w)
  for i = 1, 4 do w.addUnit("blue", { x = 100 + i, y = 0 }) end
  local reds = {}
  for i = 1, 4 do reds[i] = w.addUnit("red", { x = 80, y = i }) end
  CTD.factories.list[1].repairLaunchedAt = -100
  w.groups[groupsWithAlias(w, "Mi-26")[1]].alive = 0
  w.advance(31)
  T.eq(CTD.factories.status(CTD.factories.list[1]), "destroyed", "four against four is a tie")
  T.ok(w.anyMessage("4 ground units in the circle to red's 4"))
  reds[1].alive = false
  w.advance(31)
  T.eq(CTD.factories.status(CTD.factories.list[1]), "captured", "four blue now outnumber three red")
end)

T.test("three blue are not enough even with no red and no Mi-26", function()
  local w = setup()
  destroyFactory(w)
  CTD.factories.list[1].repairLaunchedAt = -100
  w.groups[groupsWithAlias(w, "Mi-26")[1]].alive = 0
  for i = 1, 3 do w.addUnit("blue", { x = 100 + i, y = 0 }) end
  w.advance(61)
  T.eq(CTD.factories.status(CTD.factories.list[1]), "destroyed")
  w.addUnit("blue", { x = 120, y = 0 })
  w.advance(31)
  T.eq(CTD.factories.status(CTD.factories.list[1]), "captured")
  local saved = CTD.util.serialize(CTD.state)

  local w2 = T.fresh()
  w2.zones = w.zones
  w2.statics.hall1 = { side = "red", point = { x = 50, y = 0 }, alive = true }
  w2.statics.hall2 = { side = "red", point = { x = -50, y = 0 }, alive = true }
  w2.files["save/campaign.lua"] = saved
  CTD.persistence.load()
  CTD.outposts.start()
  CTD.factories.start()
  T.eq(CTD.factories.status(CTD.factories.list[1]), "captured")
  T.eq(w2.statics.hall1.alive, false)
  T.eq(#groupsWithAlias(w2, "Garrison"), 0, "no supplier left, so no garrisons")
end)

T.test("a destroyed factory stays destroyed on restart and another Mi-26 launches", function()
  local w = setup()
  destroyFactory(w)
  local saved = CTD.util.serialize(CTD.state)
  local w2 = T.fresh()
  w2.zones = w.zones
  w2.statics.hall1 = { side = "red", point = { x = 50, y = 0 }, alive = true }
  w2.statics.hall2 = { side = "red", point = { x = -50, y = 0 }, alive = true }
  w2.files["save/campaign.lua"] = saved
  CTD.persistence.load()
  CTD.outposts.start()
  CTD.factories.start()
  T.eq(CTD.factories.status(CTD.factories.list[1]), "destroyed")
  T.eq(w2.statics.hall1.alive, false)
  T.eq(#groupsWithAlias(w2, "Mi-26"), 1)
end)

T.test("the capture circle stays down until that factory's hall is destroyed", function()
  local w = T.fresh()
  w.zones = {
    { name = "CTD_FACTORY_1", point = { x = 0, y = 0 }, radius = 400 },
    { name = "CTD_FACTORY_2", point = { x = 80000, y = 0 }, radius = 900 },
  }
  CTD.factories.start()
  T.eq(w.drawings["factory-CTD_FACTORY_1"], nil)
  T.eq(w.drawings["factory-CTD_FACTORY_2"], nil)
  w.statics["Red factory 2 hall"].alive = false
  CTD.events.dispatch({ id = "dead", initiatorName = "Red factory 2 hall" })
  T.eq(w.drawings["factory-CTD_FACTORY_1"], nil)
  T.eq(w.drawings["factory-CTD_FACTORY_2"].radius, 900)
  T.eq(w.drawings["factory-CTD_FACTORY_2"].side, "all")
end)

T.test("an empty factory zone is filled once with a hall, a Tor, and two Strelas", function()
  local w = T.fresh()
  w.zones = { { name = "CTD_FACTORY_1", point = { x = 0, y = 0 }, radius = 3000 } }
  CTD.factories.start()
  local f = CTD.factories.list[1]
  T.eq(#f.statics, 1)
  T.ok(w.statics["Red factory 1 hall"].alive)
  T.eq(w.statics["Red factory 1 hall"].type, "Shelter")
  local n, tor, sam = 0, 0, 0
  for _, g in pairs(w.groups) do
    if g.alias:find("Red factory 1 #", 1, true) and g.alive > 0 then
      n = n + 1
      if g.template == "CTD_TPL_RED_TOR" then tor = tor + 1 end
      if g.template == "CTD_TPL_RED_SAM" then sam = sam + 1 end
      local d = CTD.util.distance(g.pos, { x = 0, y = 0 })
      T.ok(d >= 80 and d <= 600, "inside the factory cluster " .. d)
    end
  end
  T.eq(n, 16)
  T.ok(tor >= 2 and tor <= 4, "SA-15 count " .. tor)
  T.eq(sam, 2)
  local ordered = {}
  for _, g in pairs(w.groups) do
    if g.alias:find("Red factory 1 #", 1, true) and g.alive > 0 then
      ordered[#ordered + 1] = { num = tonumber(g.alias:match("#(%d+)$")) or 0, template = g.template }
    end
  end
  table.sort(ordered, function(a, b) return a.num < b.num end)
  for i = 2, #ordered do
    T.ok(ordered[i].template ~= ordered[i - 1].template, "repeat " .. ordered[i].template)
  end
  CTD.factories.start()
  local again = 0
  for _, g in pairs(w.groups) do
    if g.alias:find("Red factory 1 #", 1, true) and g.alive > 0 then again = again + 1 end
  end
  T.eq(again, 16)
end)

T.test("a water check that flags every point still spawns the factory and the column on the zone", function()
  local w = T.fresh()
  w.zones = {
    { name = "CTD_FACTORY_1", point = { x = 0, y = 0 }, radius = 3000 },
  }
  CTD.dcs.inWater = function() return true end
  CTD.factories.start()
  T.ok(w.statics["Red factory 1 hall"] and w.statics["Red factory 1 hall"].alive)
  local n = 0
  for _, g in pairs(w.groups) do
    if g.alias:find("Red factory 1 #", 1, true) and g.alive > 0 then n = n + 1 end
  end
  T.eq(n, 16)
  local column = CTD.factories.reliefColumn({ name = "CTD_OUTPOST_1", label = "1", point = { x = 8000, y = 0 } })
  T.ok(column >= 10, "column " .. column)
end)

T.test("a destroyed factory rolls back to a live hall and the outpost column stays", function()
  local w = T.fresh()
  w.zones = {
    { name = "CTD_FACTORY_1", point = { x = 0, y = 0 }, radius = 3000 },
    { name = "CTD_OUTPOST_1", point = { x = 8000, y = 0 }, radius = 3000 },
  }
  w.statics["Red factory 1 hall"] = { side = "red", point = { x = 0, y = 0 }, alive = false, type = "Shelter" }
  w.groups["Red factory 1 #1"] = { template = "CTD_TPL_RED_ARMOR", alias = "Red factory 1 #1", pos = { x = 200, y = 0 }, alive = 1, side = "red", kind = "ground" }
  w.groups["Column 1#001"] = { template = "CTD_TPL_RED_ARMOR", alias = "Column 1", pos = { x = 4000, y = 0 }, alive = 1, side = "red", kind = "ground" }
  w.groups["Red outpost 1"] = { template = "outpost", alias = "Red outpost 1", pos = { x = 8000, y = 0 }, alive = 1, side = "red", kind = "ground" }
  CTD.state.factories.CTD_FACTORY_1 = { status = "destroyed", seeded = true, layout = CTD.config.factory.layout, hallSeen = true }
  CTD.state.outposts.CTD_OUTPOST_1 = { status = "intact", seeded = true, built = true, layout = CTD.config.factory.layout, columnSent = true }
  CTD.outposts.start()
  CTD.factories.start()
  T.eq(CTD.factories.status(CTD.factories.list[1]), "active")
  T.ok(w.statics["Red factory 1 hall"].alive)
  T.eq(CTD.state.factories.CTD_FACTORY_1.fill, CTD.config.factory.fill)
  T.eq(#groupsWithAlias(w, "Mi-26"), 0)
  T.eq(w.groups["Column 1#001"].alive, 1)
  T.eq(CTD.state.outposts.CTD_OUTPOST_1.columnSent, true)
  T.eq(w.groups["Red outpost 1"].alive, 1)
end)

T.test("a factory that already has a building is left as it was placed", function()
  local w = setup()
  T.eq(#groupsWithAlias(w, "Red factory"), 0)
end)

T.test("a factory marked destroyed before its hangar existed is filled on the next start", function()
  local w = T.fresh()
  w.zones = { { name = "CTD_FACTORY_1", point = { x = 0, y = 0 }, radius = 3000 } }
  CTD.state.factories.CTD_FACTORY_1 = { status = "destroyed", seeded = true }
  CTD.factories.start()
  T.eq(CTD.factories.status(CTD.factories.list[1]), "active")
  T.ok(w.statics["Red factory 1 hall"].alive)
  T.eq(w.statics["Red factory 1 hall"].type, "Shelter")
end)

T.test("relief vehicles are spaced and the next start keeps them", function()
  local w = T.fresh()
  w.zones = {
    { name = "CTD_FACTORY_1", point = { x = 0, y = 0 }, radius = 3000 },
    { name = "CTD_OUTPOST_1", point = { x = 20000, y = 0 }, radius = 3000 },
  }
  w.statics["Red factory 1 hall"] = { side = "red", point = { x = 0, y = 0 }, alive = true, type = "Shelter" }
  CTD.factories.start()
  local o = { name = "CTD_OUTPOST_1", label = "1", point = { x = 20000, y = 0 } }
  local n = CTD.factories.reliefColumn(o)
  T.ok(n >= 10, "column " .. n)
  local xs = {}
  for _, g in pairs(w.groups) do
    if g.alias:find("Relief 1", 1, true) and g.alive > 0 then xs[#xs + 1] = g.pos.x end
  end
  table.sort(xs)
  T.ok(#xs >= 2)
  for i = 2, #xs do
    T.ok(xs[i] - xs[i - 1] >= 100, "gap " .. (xs[i] - xs[i - 1]))
  end
  T.eq(CTD.world.excluded("Relief 1 1#001"), false)
  CTD.factories.start()
  local left = 0
  for _, g in pairs(w.groups) do
    if g.alias:find("Relief", 1, true) and g.alive > 0 then left = left + 1 end
  end
  T.eq(left, n)
end)

T.test("a column does not line up into the water or stack on one point", function()
  local w = T.fresh()
  w.zones = {
    { name = "CTD_FACTORY_1", point = { x = 0, y = 0 }, radius = 3000 },
    { name = "CTD_OUTPOST_1", point = { x = 20000, y = 0 }, radius = 3000 },
  }
  w.statics["Red factory 1 hall"] = { side = "red", point = { x = 0, y = 0 }, alive = true, type = "Shelter" }
  CTD.dcs.inWater = function(p)
    local v = CTD.util.toVec2(p)
    return v.x < 50
  end
  CTD.factories.start()
  local n = CTD.factories.reliefColumn({ name = "CTD_OUTPOST_1", label = "1", point = { x = 20000, y = 0 } })
  T.ok(n >= 10, "column " .. n)
  local xs = {}
  for _, g in pairs(w.groups) do
    if g.alias:find("Relief 1", 1, true) and g.alive > 0 then
      T.ok(g.pos.x >= 50, "on land " .. g.pos.x)
      xs[#xs + 1] = g.pos.x
    end
  end
  table.sort(xs)
  for i = 2, #xs do
    T.ok(xs[i] - xs[i - 1] >= 100, "gap " .. (xs[i] - xs[i - 1]))
  end
  local dests = {}
  for _, g in pairs(w.groups) do
    if g.alias:find("Relief 1", 1, true) and g.alive > 0 then
      T.ok(not g.template:find("INF", 1, true), "no infantry " .. g.template)
      T.ok(g.routedTo, "has a waypoint")
      T.ok(CTD.util.distance(g.routedTo, { x = 20000, y = 0 }) <= 3000, "inside the outpost")
      T.ok(CTD.util.distance(g.routedTo, { x = 20000, y = 0 }) >= 150, "off the building")
      dests[#dests + 1] = g.routedTo.x .. ":" .. g.routedTo.y
    end
  end
  local seen = {}
  for _, key in ipairs(dests) do
    T.ok(not seen[key], "shared waypoint " .. key)
    seen[key] = true
  end
end)

T.test("a factory nobody takes in 30 minutes is rebuilt for red", function()
  local w = setup()
  destroyFactory(w)
  local f = CTD.factories.list[1]
  local limit = CTD.config.factory.captureTimeoutSeconds
  CTD.state.factories[f.name].destroyedFor = limit - 20
  w.advance(10)
  T.eq(CTD.factories.status(f), "destroyed", "still inside the 30 minutes")
  f.repairLaunchedAt = -100
  w.groups[groupsWithAlias(w, "Mi-26")[1]].alive = 0
  w.advance(15)
  T.eq(CTD.factories.status(f), "active")
  T.ok(w.statics.hall1.alive)
  T.ok(w.anyMessage("not taken in 30 minutes"))
  T.eq(#groupsWithAlias(w, "Mi-26"), 0, "the inbound Mi-26 is gone and no replacement lifts")
end)

T.test("blue holding the circle keeps the factory when the 30 minutes run out, even with the Mi-26 alive", function()
  local w = setup()
  destroyFactory(w)
  local f = CTD.factories.list[1]
  for i = 1, 6 do w.addUnit("blue", { x = 40 + i, y = 0 }) end
  CTD.state.factories[f.name].destroyedFor = CTD.config.factory.captureTimeoutSeconds - 5
  w.advance(10)
  T.eq(CTD.factories.status(f), "captured")
  T.eq(w.statics.hall1.alive, false, "a blue win does not rebuild the hall")
  T.ok(w.anyMessage("30 minutes ran out and blue holds the circle"))
  T.eq(#groupsWithAlias(w, "Mi-26"), 0, "the Mi-26 is removed with the decision")
end)

T.test("red holding the circle keeps the factory when the 30 minutes run out", function()
  local w = setup()
  destroyFactory(w)
  local f = CTD.factories.list[1]
  for i = 1, 4 do w.addUnit("blue", { x = 40 + i, y = 0 }) end
  for i = 1, 5 do w.addUnit("red", { x = 10, y = i }) end
  CTD.state.factories[f.name].destroyedFor = CTD.config.factory.captureTimeoutSeconds - 5
  w.advance(10)
  T.eq(CTD.factories.status(f), "active")
  T.ok(w.statics.hall1.alive)
  T.ok(w.anyMessage("is red after 30 minutes"))
end)

T.test("a tie or fewer than four blue at 30 minutes gives the factory back to red", function()
  local w = setup()
  destroyFactory(w)
  local f = CTD.factories.list[1]
  for i = 1, 4 do w.addUnit("blue", { x = 40 + i, y = 0 }) end
  for i = 1, 4 do w.addUnit("red", { x = 10, y = i }) end
  f.repairLaunchedAt = -100
  w.groups[groupsWithAlias(w, "Mi-26")[1]].alive = 0
  CTD.state.factories[f.name].destroyedFor = CTD.config.factory.captureTimeoutSeconds - 5
  w.advance(10)
  T.eq(CTD.factories.status(f), "active")
  T.ok(w.statics.hall1.alive)
  T.ok(w.anyMessage("circle was open"))
end)

T.test("five minutes from the cap, the factory warns and stays destroyed", function()
  local w = setup()
  destroyFactory(w)
  local f = CTD.factories.list[1]
  CTD.state.factories[f.name].destroyedFor = CTD.config.factory.captureTimeoutSeconds - 310
  w.advance(20)
  T.eq(CTD.factories.status(f), "destroyed")
  T.ok(w.anyMessage("has 5 minutes left"))
end)

T.test("a restart keeps the time already spent on a destroyed factory", function()
  local w = setup()
  destroyFactory(w)
  local name = CTD.factories.list[1].name
  CTD.state.factories[name].destroyedFor = CTD.config.factory.captureTimeoutSeconds - 40
  local saved = CTD.util.serialize(CTD.state)
  local w2 = T.fresh()
  w2.zones = w.zones
  w2.statics.hall1 = { side = "red", point = { x = 50, y = 0 }, alive = true }
  w2.statics.hall2 = { side = "red", point = { x = -50, y = 0 }, alive = true }
  w2.files["save/campaign.lua"] = saved
  CTD.persistence.load()
  CTD.outposts.start()
  CTD.factories.start()
  T.eq(CTD.factories.status(CTD.factories.list[1]), "destroyed")
  w2.advance(20)
  T.eq(CTD.factories.status(CTD.factories.list[1]), "destroyed")
  w2.advance(25)
  T.eq(CTD.factories.status(CTD.factories.list[1]), "active")
  T.ok(w2.anyMessage("not taken in 30 minutes"))
  T.ok(w2.statics.hall1.alive)
end)

T.test("a factory already past 30 minutes is rebuilt on the next launch", function()
  local w = setup()
  destroyFactory(w)
  CTD.state.factories[CTD.factories.list[1].name].destroyedFor = CTD.config.factory.captureTimeoutSeconds + 5
  local saved = CTD.util.serialize(CTD.state)
  local w2 = T.fresh()
  w2.zones = w.zones
  w2.statics.hall1 = { side = "red", point = { x = 50, y = 0 }, alive = true }
  w2.statics.hall2 = { side = "red", point = { x = -50, y = 0 }, alive = true }
  w2.files["save/campaign.lua"] = saved
  CTD.persistence.load()
  CTD.outposts.start()
  CTD.factories.start()
  T.eq(CTD.factories.status(CTD.factories.list[1]), "active")
  T.eq(#groupsWithAlias(w2, "Mi-26"), 0)
  T.ok(w2.statics.hall1.alive)
end)

T.test("the factory circle stays gray until four blue outnumber red", function()
  local w = setup()
  destroyFactory(w)
  local f = CTD.factories.list[1]
  local key = "factory-" .. f.name
  local function shown()
    CTD.factories.drawZone(f)
    return w.drawings[key].text
  end
  T.eq(CTD.factories.evaluateColor(f), "neutral")
  T.eq(shown(), "Factory IDLIB — open")
  local blues = {}
  for i = 1, 3 do blues[i] = w.addUnit("blue", { x = 20 + i, y = 0 }) end
  T.eq(CTD.factories.evaluateColor(f), "neutral", "three blue in an empty circle")
  T.eq(shown(), "Factory IDLIB — open")
  blues[4] = w.addUnit("blue", { x = 30, y = 0 })
  T.eq(CTD.factories.evaluateColor(f), "blue")
  T.eq(shown(), "Factory IDLIB — blue in the circle")
  local reds = {}
  for i = 1, 4 do reds[i] = w.addUnit("red", { x = 10, y = i }) end
  T.eq(CTD.factories.evaluateColor(f), "neutral", "four against four")
  reds[5] = w.addUnit("red", { x = 10, y = 5 })
  T.eq(CTD.factories.evaluateColor(f), "red")
  T.eq(shown(), "Factory IDLIB — red holds")
  reds[4].alive = false
  reds[5].alive = false
  T.eq(CTD.factories.evaluateColor(f), "blue", "four blue to three red")
end)
