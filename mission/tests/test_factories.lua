local function setup()
  local w = T.fresh()
  w.zones = {
    { name = "CTD_FACTORY_IDLIB", point = { x = 0, y = 0 }, radius = 300 },
    { name = "CTD_AO_SARAQIB", point = { x = 20000, y = 0 }, radius = 3000 },
    { name = "CTD_AO_ARIHA", point = { x = 0, y = 20000 }, radius = 3000 },
    { name = "CTD_REDFARP_ABU", point = { x = -10000, y = 0 }, radius = 300 },
    { name = "CTD_REDHELI_ABU", point = { x = -80000, y = 0 }, radius = 300 },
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

local function destroyFactory(w)
  for _, n in ipairs({ "hall1", "hall2" }) do
    w.statics[n].alive = false
    CTD.events.dispatch({ id = "dead", initiatorName = n })
  end
end

T.test("areas seed sparse clusters and do not replace them", function()
  local w = setup()
  T.eq(CTD.factories.clusterCount(3000), 1)
  T.ok(CTD.factories.clusterCount(20000) > 1)
  T.eq(CTD.factories.clusterCount(100000), CTD.config.area.maxClusters)
  local clusters = groupsWithAlias(w, "Cluster")
  T.ok(#clusters >= 2 * CTD.config.area.clusterMin, "one cluster in each area")
  T.ok(#clusters <= 2 * CTD.config.area.clusterMax)
  for _, name in ipairs(clusters) do
    T.eq(w.groups[name].alive, 1)
    w.groups[name].alive = 0
  end
  w.advance(CTD.config.factory.reinforceInterval + 60)
  T.eq(#groupsWithAlias(w, "Cluster"), 0)
  T.eq(#groupsWithAlias(w, "Convoy"), 0)
  T.ok(CTD.state.areas.CTD_AO_SARAQIB.cleared)
  T.ok(CTD.state.areas.CTD_AO_ARIHA.cleared)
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

T.test("a Mi-26 that lands at the ruins repairs the factory", function()
  local w = setup()
  destroyFactory(w)
  w.advance(CTD.config.factory.repairFlightInterval + 60)
  local halos = groupsWithAlias(w, "Mi-26")
  T.eq(#halos, 1)
  local halo = w.groups[halos[1]]
  T.eq(halo.pos.x, -10000, "the Mi-26 launches from the red FARP")
  T.eq(halo.route[1], "TakeOffParkingHot")
  T.eq(halo.route[2], "Land")
  T.ok(CTD.util.distance(halo.routedTo, { x = 0, y = 0 }) > 100)
  T.ok(CTD.util.distance(halo.routedTo, { x = 0, y = 0 }) < 400)
  T.ok(w.statics.CTD_REDFARP_ABU ~= nil, "the red FARP zone spawns a pad")
  halo.pos = { x = 100, y = 0 }
  halo.landed = false
  w.advance(31)
  T.eq(CTD.factories.status(CTD.factories.list[1]), "destroyed")
  halo.landed = true
  w.advance(31)
  T.eq(CTD.factories.status(CTD.factories.list[1]), "active")
  T.ok(w.statics.hall1.alive)
  T.ok(#groupsWithAlias(w, "Factory troops") == 1)
end)

T.test("four blue units at the ruins capture the factory on the next restart", function()
  local w = setup()
  destroyFactory(w)
  for i = 1, 4 do w.addUnit("blue", { x = 100 + i, y = 0 }) end
  w.advance(31)
  T.ok(CTD.state.factories.CTD_FACTORY_IDLIB.captureHeld)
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
  T.ok(#groupsWithAlias(w2, "Cluster") >= CTD.config.area.clusterMin, "the AO still seeds from its zone")
end)

T.test("an uncaptured destroyed factory is rebuilt on restart", function()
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
  T.eq(CTD.factories.status(CTD.factories.list[1]), "active")
end)

T.test("factories are revealed only when a blue unit is within 5 km", function()
  local w = setup()
  w.advance(31)
  T.eq(w.drawings["factory-CTD_FACTORY_IDLIB"], nil)
  w.addUnit("blue", { x = 4000, y = 0 }, { ground = false })
  w.advance(31)
  T.ok(w.drawings["factory-CTD_FACTORY_IDLIB"] ~= nil)
end)
