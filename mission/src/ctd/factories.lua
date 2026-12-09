CTD = CTD or {}

local util = CTD.util

-- Factories are destroyed, smoked, and rebuilt by an Mi-26 that lifts hot from a red FARP and lands beside the ruins.
-- An AO seeds sparse clusters once. Those vehicles are not reinforced.
-- Factory lifecycle: active -> destroyed (red smoke, Mi-26 repair flight) -> captured at the next restart
-- if at least four blue ground units hold the ruins when the campaign is saved.
local factories = { list = {}, byName = {}, areas = {}, staticOwner = {} }
CTD.factories = factories

local function cfg() return CTD.config.factory end

local function factoryState(name)
  CTD.state.factories[name] = CTD.state.factories[name] or { status = "active" }
  return CTD.state.factories[name]
end

function factories.discover()
  local prefixes = CTD.config.prefixes
  factories.list, factories.byName, factories.staticOwner = {}, {}, {}
  for _, zone in ipairs(CTD.dcs.zonesWithPrefix(prefixes.factory)) do
    local f = {
      name = zone.name,
      label = zone.name:sub(#prefixes.factory + 1),
      point = zone.point,
      radius = zone.radius,
      statics = CTD.dcs.staticsInZone(zone, "red"),
      convoys = {},
      repairFlight = nil,
      revealed = false,
      nextSpawnAt = 0,
      nextRepairFlightAt = 0,
      nextSmokeAt = 0,
    }
    table.insert(factories.list, f)
    factories.byName[f.name] = f
    for _, s in ipairs(f.statics) do factories.staticOwner[s.name] = f end
  end

  factories.areas = {}
  for _, zone in ipairs(CTD.dcs.zonesWithPrefix(prefixes.area)) do
    table.insert(factories.areas, {
      name = zone.name,
      point = zone.point,
      radius = zone.radius > 0 and zone.radius or CTD.config.area.radius,
      groups = {},
    })
  end
  util.log("factories: %d factories, %d areas of operation", #factories.list, #factories.areas)
end

function factories.status(f)
  return factoryState(f.name).status
end

-- The factory that feeds an outpost: the nearest one still in the war. Intel uses this to keep
-- a factory and its outposts as one set, so prisoner intel marks that set before the next.
function factories.forOutpost(name)
  if not CTD.outposts or not CTD.outposts.list or not CTD.outposts.nearestFactory then return nil end
  for _, o in ipairs(CTD.outposts.list) do
    if o.name == name then return CTD.outposts.nearestFactory(o.point) end
  end
  return nil
end

-- Applied once after loading the save: destroyed factories are rebuilt on restart, captured ones stay gone.
function factories.applySavedState()
  for _, f in ipairs(factories.list) do
    local st = factoryState(f.name)
    if st.captureHeld and st.status ~= "captured" then
      st.status = "captured"
      CTD.dcs.message("all", string.format("Factory %s has been captured by BLUFOR.", f.label), 20)
    end
    st.captureHeld = nil
    if st.status == "captured" then
      for _, s in ipairs(f.statics) do CTD.dcs.destroyStatic(s.name) end
    elseif st.status == "destroyed" then
      st.status = "active"
    end
  end
end

function factories.areaHeld(area)
  if CTD.outposts and CTD.outposts.areaCaptured and CTD.outposts.areaCaptured(area) then return false end
  return true
end

local function areaState(name)
  CTD.state.areas = CTD.state.areas or {}
  CTD.state.areas[name] = CTD.state.areas[name] or {}
  return CTD.state.areas[name]
end

function factories.clusterCount(radius)
  local km2 = math.pi * (radius / 1000) * (radius / 1000)
  local n = math.floor(km2 / CTD.config.area.km2PerCluster + 0.5)
  if n < 1 then n = 1 end
  if n > CTD.config.area.maxClusters then n = CTD.config.area.maxClusters end
  return n
end

function factories.spawnClusters()
  local pool = CTD.config.area.templates
  local spread = CTD.config.area.clusterSpread
  for _, area in ipairs(factories.areas) do
    local st = areaState(area.name)
    if not st.cleared and factories.areaHeld(area) then
      local clusters = factories.clusterCount(area.radius)
      for _ = 1, clusters do
        local center = util.randomPointInCircle(area.point, area.radius * 0.7)
        local n = math.random(CTD.config.area.clusterMin, CTD.config.area.clusterMax)
        for _ = 1, n do
          local spot = util.offset(center, math.random() * 2 * math.pi, math.random(20, spread))
          local name = CTD.dcs.spawnOne(pool[math.random(#pool)], spot, "Cluster " .. area.name)
          if name then
            CTD.dcs.holdGroup(name)
            area.groups[#area.groups + 1] = name
          end
        end
      end
      st.seeded = #area.groups > 0
    end
  end
  util.log("areas: seeded clusters in %d zones", #factories.areas)
end

function factories.tickAreas()
  for _, area in ipairs(factories.areas) do
    local st = areaState(area.name)
    if st.seeded and not st.cleared then
      local alive = false
      for _, name in ipairs(area.groups) do
        if CTD.dcs.groupAliveCount(name) > 0 then alive = true end
      end
      if #area.groups > 0 and not alive then st.cleared = true end
    end
  end
end

function factories.spawnRedFarps()
  for _, zone in ipairs(CTD.dcs.zonesWithPrefix(CTD.config.prefixes.redFarp)) do
    CTD.dcs.spawnRedFarp(zone.name, zone.point)
  end
end

function factories.allStaticsDead(f)
  if #f.statics == 0 then return false end
  for _, s in ipairs(f.statics) do
    if CTD.dcs.isStaticAlive(s.name) then return false end
  end
  return true
end

function factories.markDestroyed(f)
  local st = factoryState(f.name)
  if st.status ~= "active" then return end
  st.status = "destroyed"
  f.nextRepairFlightAt = CTD.dcs.now() + cfg().repairFlightInterval
  f.nextSmokeAt = 0
  CTD.dcs.message("all", string.format("Factory %s destroyed! Capture it with %d ground units within %dm before it is repaired.",
    f.label, cfg().captureUnitsRequired, cfg().captureRadius), 20)
  CTD.dcs.notify("factory_destroyed", { factory = f.label })
end

function factories.repair(f)
  local st = factoryState(f.name)
  if st.status ~= "destroyed" then return end
  for _, s in ipairs(f.statics) do CTD.dcs.respawnStatic(s) end
  st.status = "active"
  st.captureHeld = nil
  CTD.dcs.spawnGroup(CTD.config.templates.factoryTroops, util.randomPointInCircle(f.point, 150), "Factory troops " .. f.label)
  CTD.dcs.message("all", string.format("REDFOR Mi-26 reached factory %s. The factory has been repaired.", f.label), 15)
end

function factories.blueUnitsAtRuins(f)
  return #CTD.dcs.groundUnitsInRadius("blue", f.point, cfg().captureRadius)
end

function factories.updateDestroyed(f, now)
  local st = factoryState(f.name)
  st.captureHeld = factories.blueUnitsAtRuins(f) >= cfg().captureUnitsRequired

  if now >= f.nextSmokeAt then
    CTD.dcs.smoke(f.point, CTD.config.markers.smokeColors.red)
    f.nextSmokeAt = now + cfg().smokeInterval
  end

  if f.repairFlight then
    local g = f.repairFlight
    if CTD.dcs.groupAliveCount(g) == 0 then
      f.repairFlight = nil
    else
      local pos = CTD.dcs.groupPosition(g)
      -- On the ground at the ruins. A helo still in the air does not rebuild the factory.
      if pos and util.distance(pos, f.point) <= cfg().repairLandingRadius and CTD.dcs.groupLanded(g) then
        f.repairFlight = nil
        factories.repair(f)
        CTD.after(120, function() CTD.dcs.destroyGroup(g) end)
      end
    end
  elseif now >= f.nextRepairFlightAt then
    local base = CTD.dcs.nearestZone(CTD.config.prefixes.redFarp, f.point)
      or CTD.dcs.nearestZone(CTD.config.prefixes.redHeliBase, f.point)
    if base then
      f.repairFlight = CTD.dcs.spawnHeloLanding(CTD.config.templates.repairHelo, base.point, f.point, "Mi-26 " .. f.label)
      if f.repairFlight then
        CTD.dcs.message("blue", string.format("Intel: REDFOR Mi-26 inbound to repair factory %s.", f.label), 15)
      end
    end
    f.nextRepairFlightAt = now + cfg().repairFlightInterval
  end
end

function factories.updateVisibility(f)
  if f.revealed or factories.status(f) == "captured" then return end
  if #CTD.dcs.unitsInRadius("blue", f.point, cfg().visibilityRange) > 0 then
    f.revealed = true
    CTD.dcs.drawCircle("factory-" .. f.name, "blue", f.point, 600, { 1, 0, 0, 1 }, { 1, 0, 0, 0.15 }, "Factory " .. f.label)
    CTD.dcs.message("blue", string.format("Factory %s spotted.", f.label), 10)
  end
end

function factories.tick()
  local now = CTD.dcs.now()
  for _, f in ipairs(factories.list) do
    local status = factories.status(f)
    if status ~= "captured" then
      if status == "active" and factories.allStaticsDead(f) then factories.markDestroyed(f) end
      if factories.status(f) == "destroyed" then factories.updateDestroyed(f, now) end
      factories.updateVisibility(f)
    end
  end
  factories.tickAreas()
end

function factories.onDead(event)
  local name = event.initiatorName
  if not name then return end
  local f = factories.staticOwner[name]
  if f and factories.status(f) == "active" and factories.allStaticsDead(f) then
    factories.markDestroyed(f)
  end
end

function factories.start()
  factories.discover()
  factories.applySavedState()
  factories.spawnRedFarps()
  factories.spawnClusters()
  CTD.events.on("dead", factories.onDead)
  CTD.every(30, factories.tick, 10)
end

return factories
