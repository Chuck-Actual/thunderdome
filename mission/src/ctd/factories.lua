CTD = CTD or {}

local util = CTD.util

-- Enemy factories feed reinforcement convoys to the areas of operation (AOs) they supply.
-- Factory lifecycle: active -> destroyed (slower spawns, red smoke, Mi-26 repair flights) -> captured at the next restart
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

-- CTD_FACTORY_1 serves CTD_OUTPOST_1 and CTD_OUTPOST_1-2. A longer key wins, so 10 is not factory 1.
function factories.serves(f, outpostName)
  local prefix = CTD.config.prefixes.outpost
  if not f or type(outpostName) ~= "string" or not util.startsWith(outpostName, prefix) then return false end
  local suffix = outpostName:sub(#prefix + 1)
  local key = f.label or ""
  if key == "" then return false end
  return suffix == key or suffix:sub(1, #key + 1) == key .. "-"
end

function factories.forOutpost(outpostName)
  local best, bestLen
  for _, f in ipairs(factories.list) do
    if factories.serves(f, outpostName) and (not bestLen or #f.label > bestLen) then
      best, bestLen = f, #f.label
    end
  end
  return best
end

-- One column from the named factory. 10 to 20 vehicles, the last of them a Strela, on the road at 40 km/h.
function factories.reliefColumn(outpost)
  if not outpost then return 0 end
  local f = factories.forOutpost(outpost.name)
  if not f or factories.status(f) == "captured" then return 0 end
  local pool = CTD.config.outpost.roadblockTemplates or {}
  if #pool == 0 then return 0 end
  local n = math.random(10, 20)
  local spawned = 0
  local function send(template, i)
    local spot = util.randomPointInCircle(f.point, math.max(80, (f.radius or 100) * 0.4))
    local name = CTD.dcs.spawnGroup(template, spot, string.format("Relief %s %d", outpost.label, i))
    if name and CTD.dcs.routeGroup then CTD.dcs.routeGroup(name, outpost.point, true) end
    if name then spawned = spawned + 1 end
  end
  for i = 1, n - 1 do send(pool[((i - 1) % #pool) + 1], i) end
  send("CTD_TPL_RED_SAM", n)
  return spawned
end

-- Applied once after loading the save. A captured factory stays gone. A destroyed one stays destroyed.
function factories.applySavedState()
  for _, f in ipairs(factories.list) do
    local st = factoryState(f.name)
    st.captureHeld = nil
    if st.status == "captured" or st.status == "destroyed" then
      for _, s in ipairs(f.statics) do CTD.dcs.destroyStatic(s.name) end
    end
  end
end

function factories.areaHeld(area)
  if CTD.outposts and CTD.outposts.areaCaptured and CTD.outposts.areaCaptured(area) then return false end
  return true
end

function factories.supplierFor(area)
  local best, bestDist
  for _, f in ipairs(factories.list) do
    if factories.status(f) ~= "captured" then
      local d = util.distance(f.point, area.point)
      if not bestDist or d < bestDist then best, bestDist = f, d end
    end
  end
  return best
end

local function pruneGroups(groups)
  local alive = {}
  for _, g in ipairs(groups) do
    if CTD.dcs.groupAliveCount(g) > 0 then table.insert(alive, g) end
  end
  return alive
end

function factories.spawnGarrisons()
  local tpl = CTD.config.templates.garrison
  for _, area in ipairs(factories.areas) do
    if factories.areaHeld(area) and factories.supplierFor(area) then
      for i = 1, CTD.config.area.garrisonGroups do
        local p = util.randomPointInCircle(area.point, area.radius * 0.8)
        local g = CTD.dcs.spawnGroup(tpl[math.random(#tpl)], p, "Garrison " .. area.name)
        if g then table.insert(area.groups, g) end
      end
    end
  end
end

function factories.reinforce(f, now)
  if now < f.nextSpawnAt then return end
  local status = factories.status(f)
  if status == "captured" then return end
  f.convoys = pruneGroups(f.convoys)
  local interval = status == "destroyed" and cfg().reinforceIntervalDamaged or cfg().reinforceInterval
  f.nextSpawnAt = now + interval
  if #f.convoys >= cfg().maxConvoysPerFactory then return end

  local target
  for _, area in ipairs(factories.areas) do
    area.groups = pruneGroups(area.groups)
    if factories.areaHeld(area) and factories.supplierFor(area) == f and #area.groups < CTD.config.area.garrisonGroups then
      if not target or #area.groups < #target.groups then target = area end
    end
  end
  if not target then return end

  local tpl = CTD.config.templates.reinforcements
  local spawnPoint = util.randomPointInCircle(f.point, math.max(100, f.radius * 0.5))
  local g = CTD.dcs.spawnGroup(tpl[math.random(#tpl)], spawnPoint, "Convoy " .. f.label)
  if not g then return end
  CTD.dcs.routeGroup(g, util.randomPointInCircle(target.point, target.radius * 0.7), true)
  table.insert(f.convoys, g)
  table.insert(target.groups, g)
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
  f.nextSmokeAt = 0
  CTD.dcs.message("all", string.format("Factory %s destroyed. Four blue ground units inside the zone capture it. A Mi-26 is inbound to rebuild it.",
    f.label), 20)
  CTD.dcs.notify("factory_destroyed", { factory = f.label })
  factories.launchRepair(f)
end

function factories.repair(f)
  local st = factoryState(f.name)
  if st.status ~= "destroyed" then return end
  for _, s in ipairs(f.statics) do CTD.dcs.respawnStatic(s) end
  st.status = "active"
  st.captureHeld = nil
  CTD.dcs.message("all", string.format("REDFOR Mi-26 rebuilt factory %s. The buildings are back.", f.label), 15)
end

function factories.zoneRadius(f)
  if f.radius and f.radius > 0 then return f.radius end
  return cfg().captureRadius
end

-- The buildings are dead, every red ground unit in the zone is dead, and four blue are inside it.
function factories.canCapture(f)
  if not factories.allStaticsDead(f) then return false end
  local radius = factories.zoneRadius(f)
  if #CTD.dcs.groundUnitsInRadius("red", f.point, radius) > 0 then return false end
  return #CTD.dcs.groundUnitsInRadius("blue", f.point, radius) >= cfg().captureUnitsRequired
end

function factories.markCaptured(f)
  local st = factoryState(f.name)
  if st.status == "captured" then return end
  st.status = "captured"
  f.groundSince = nil
  if f.repairFlight and CTD.dcs.destroyGroup then CTD.dcs.destroyGroup(f.repairFlight) end
  f.repairFlight = nil
  CTD.dcs.message("all", string.format("Factory %s has been captured by BLUFOR.", f.label), 20)
  CTD.dcs.notify("factory_captured", { factory = f.label })
end

-- Ten minutes of flight at the route speed, on the side away from the nearest blue FARP.
function factories.inboundPoint(f)
  local meters = (cfg().repairSpeedKmh / 3.6) * cfg().repairInboundSeconds
  local bearing = 0
  if CTD.dcs.nearestZone and CTD.config.prefixes.farp then
    local farp = CTD.dcs.nearestZone(CTD.config.prefixes.farp, f.point)
    if farp and farp.point then
      local dx, dy = f.point.x - farp.point.x, f.point.y - farp.point.y
      bearing = math.atan2(dy, dx)
    end
  end
  return util.offset(f.point, bearing, meters)
end

function factories.launchRepair(f)
  if f.repairFlight or factories.status(f) ~= "destroyed" then return end
  local from = factories.inboundPoint(f)
  f.repairFlight = CTD.dcs.spawnHeloLanding(CTD.config.templates.repairHelo, from, f.point, "Mi-26 " .. f.label)
  f.groundSince = nil
  if f.repairFlight then
    CTD.dcs.message("blue", string.format("Intel: REDFOR Mi-26 inbound to repair factory %s.", f.label), 15)
  end
end

function factories.updateDestroyed(f, now)
  if factories.canCapture(f) then
    factories.markCaptured(f)
    return
  end

  if now >= f.nextSmokeAt then
    CTD.dcs.smoke(f.point, CTD.config.markers.smokeColors.red)
    f.nextSmokeAt = now + cfg().smokeInterval
  end

  if not f.repairFlight then
    factories.launchRepair(f)
    return
  end
  local g = f.repairFlight
  if CTD.dcs.groupAliveCount(g) == 0 then
    f.repairFlight = nil
    f.groundSince = nil
    return
  end
  local pos = CTD.dcs.groupPosition(g)
  local down = pos and util.distance(pos, f.point) <= cfg().repairLandingRadius and CTD.dcs.groupLanded(g)
  if not down then
    f.groundSince = nil
    return
  end
  f.groundSince = f.groundSince or now
  if now - f.groundSince >= cfg().repairGroundSeconds then
    f.repairFlight = nil
    f.groundSince = nil
    factories.repair(f)
    CTD.after(120, function() CTD.dcs.destroyGroup(g) end)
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
  for _, f in ipairs(factories.list) do
    if factories.status(f) == "destroyed" then factories.launchRepair(f) end
  end
  CTD.events.on("dead", factories.onDead)
  CTD.every(30, factories.tick, 10)
end

return factories
