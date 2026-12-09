CTD = CTD or {}

local util = CTD.util

-- REDFOR outposts are the red statics in a CTD_OUTPOST_ zone. Destroying those statics starts the
-- capture clock and sends one column from the nearest factory. The circle on the map is 5 miles
-- across. Red inside it paints the circle red, blue with no red paints it blue, and an empty
-- circle stays yellow. Roadblocks spawn once per mission and are not replaced.
local outposts = { list = {}, staticOwner = {}, areaOwner = {}, roadblocks = {}, counted = {} }
CTD.outposts = outposts

local COLORS = {
  yellow = { line = { 1, 0.85, 0, 1 }, fill = { 1, 0.85, 0, 0.15 } },
  blue = { line = { 0, 0.4, 1, 1 }, fill = { 0, 0.4, 1, 0.15 } },
  red = { line = { 1, 0, 0, 1 }, fill = { 1, 0, 0, 0.15 } },
}

local COLOR_TEXT = {
  yellow = "open",
  blue = "blue in the circle",
  red = "red holds",
}

local function cfg() return CTD.config.outpost end

local function outpostState(name)
  CTD.state.outposts[name] = CTD.state.outposts[name] or { status = "intact" }
  return CTD.state.outposts[name]
end

local function roadblockState(name)
  CTD.state.roadblocks = CTD.state.roadblocks or {}
  CTD.state.roadblocks[name] = CTD.state.roadblocks[name] or {}
  return CTD.state.roadblocks[name]
end

function outposts.bannedRoadblock(typeName)
  local n = string.lower(typeName or "")
  if string.find(n, "strela", 1, true) then return true end
  if string.find(n, "tor", 1, true) then return true end
  if string.find(n, "sa-15", 1, true) or string.find(n, "sa15", 1, true) then return true end
  if string.find(n, "9a331", 1, true) then return true end
  return false
end

function outposts.defenderCount(radius)
  local km2 = math.pi * (radius / 1000) * (radius / 1000)
  local n = math.floor(km2 / cfg().defenderKm2)
  if n < cfg().defenderMin then n = cfg().defenderMin end
  if n > cfg().defenderMax then n = cfg().defenderMax end
  return n
end

function outposts.defenderPoint(o)
  local radius = o.zoneRadius > 0 and o.zoneRadius or 80
  local inner = math.max(40, radius * 0.25)
  local outer = math.max(inner + 15, radius * 0.85)
  local dist = inner + math.random() * (outer - inner)
  return util.offset(o.point, math.random() * 2 * math.pi, dist)
end

function outposts.ensureStatic(o)
  if #o.statics > 0 or outposts.status(o) == "captured" then return end
  local name = o.name .. " static"
  local typeName = cfg().staticType
  local category = cfg().staticCategory
  if not CTD.dcs.spawnRedStatic(name, typeName, category, o.point) then
    util.log("outpost %s static failed to spawn", o.label)
    return
  end
  local info = {
    name = name,
    country = 0,
    data = { type = typeName, category = category, x = o.point.x, y = o.point.y, heading = 0 },
  }
  o.statics[#o.statics + 1] = info
  outposts.staticOwner[name] = o
end

function outposts.seedDefenders(o)
  if outposts.status(o) == "captured" then return end
  local pool = cfg().replaceTemplates
  local n = outposts.defenderCount(o.zoneRadius)
  o.defenders = {}
  for _ = 1, n do
    local spot = outposts.defenderPoint(o)
    local name = outposts.spawnOneAt(pool[math.random(#pool)], spot, 30, "Outpost " .. o.label)
    if name then
      CTD.dcs.holdGroup(name)
      o.defenders[#o.defenders + 1] = name
    end
  end
end

function outposts.travelSeconds(from, to)
  local mps = cfg().convoyKph * 1000 / 3600
  local seconds = util.distance(from, to) / mps
  if seconds < cfg().minHold then seconds = cfg().minHold end
  return math.floor(seconds + 0.5)
end

function outposts.nearestFactory(point)
  if not CTD.factories or not CTD.factories.list then return nil end
  local best, bestDist
  for _, f in ipairs(CTD.factories.list) do
    if CTD.factories.status(f) ~= "captured" then
      local d = util.distance(f.point, point)
      if not bestDist or d < bestDist then best, bestDist = f, d end
    end
  end
  return best
end

function outposts.discover()
  local prefix = CTD.config.prefixes.outpost
  outposts.list, outposts.staticOwner, outposts.areaOwner = {}, {}, {}
  for _, zone in ipairs(CTD.dcs.zonesWithPrefix(prefix)) do
    local o = {
      name = zone.name,
      label = zone.name:sub(#prefix + 1),
      point = zone.point,
      zoneRadius = zone.radius or 0,
      statics = CTD.dcs.staticsInZone(zone, "red"),
      color = nil,
      timerEndsAt = nil,
      timerFired = false,
      column = {},
    }
    table.insert(outposts.list, o)
    for _, s in ipairs(o.statics) do outposts.staticOwner[s.name] = o end
  end
  util.log("outposts: %d red outposts", #outposts.list)
end

function outposts.status(o)
  return outpostState(o.name).status
end

function outposts.applySavedState()
  for _, o in ipairs(outposts.list) do
    local st = outpostState(o.name)
    if st.status == "captured" then
      for _, s in ipairs(o.statics) do CTD.dcs.destroyStatic(s.name) end
      outposts.drawCircle(o, "blue", "Captured outpost " .. o.label)
    else
      st.status = "intact"
    end
  end
end

function outposts.drawCircle(o, color, text)
  local c = COLORS[color]
  CTD.dcs.drawCircle("outpost-" .. o.name, "all", o.point, cfg().captureRadius, c.line, c.fill, text)
end

function outposts.setColor(o, color)
  if o.color == color then return end
  o.color = color
  outposts.drawCircle(o, color, string.format("Outpost %s — %s", o.label, COLOR_TEXT[color] or color))
end

-- An AO belongs to the nearest outpost within 20 km; capturing that outpost takes the AO off the REDFOR front.
function outposts.areaCaptured(area)
  local owner = outposts.areaOwner[area.name]
  if owner == nil then
    local best, bestDist = false, 20000
    for _, o in ipairs(outposts.list) do
      local d = util.distance(o.point, area.point)
      if d < bestDist then best, bestDist = o, d end
    end
    outposts.areaOwner[area.name] = best
    owner = best
  end
  return owner and outposts.status(owner) == "captured" or false
end

function outposts.allStaticsDead(o)
  if #o.statics == 0 then return false end
  for _, s in ipairs(o.statics) do
    if CTD.dcs.isStaticAlive(s.name) then return false end
  end
  return true
end

function outposts.spawnOneAt(template, point, radius, alias, reject)
  for _ = 1, 3 do
    local spot = util.randomPointInCircle(point, math.max(radius, 30) * 0.8)
    local name = CTD.dcs.spawnOne(template, spot, alias)
    if not name then return nil end
    local kind = CTD.dcs.firstUnitType(name)
    if reject and reject(kind) then
      CTD.dcs.destroyGroup(name)
    else
      return name
    end
  end
  return nil
end

function outposts.spawnColumn(o, factory)
  local n = math.random(cfg().columnMin, cfg().columnMax)
  local pool = cfg().columnPool
  local names = {}
  for i = 1, n do
    local template = (i == n) and cfg().columnStrela or pool[math.random(#pool)]
    local name = outposts.spawnOneAt(template, factory.point, factory.radius or 100, "Column " .. o.label)
    if name then
      CTD.dcs.routeGroup(name, o.point, true)
      names[#names + 1] = name
    end
  end
  o.column = names
  util.log("outpost %s column: %d vehicles from %s", o.label, #names, factory.label or factory.name)
  return names
end

function outposts.markDestroyed(o)
  local st = outpostState(o.name)
  if st.status ~= "intact" then return end
  st.status = "contested"
  o.color = nil
  o.timerFired = false
  local factory = outposts.nearestFactory(o.point)
  if factory then
    o.timerEndsAt = CTD.dcs.now() + outposts.travelSeconds(factory.point, o.point)
    outposts.spawnColumn(o, factory)
  else
    o.timerEndsAt = CTD.dcs.now() + cfg().fallbackHold
    util.log("outpost %s destroyed with no factory, hold is %ds", o.label, cfg().fallbackHold)
  end
  outposts.setColor(o, outposts.evaluateColor(o))
  CTD.dcs.message("all", string.format(
    "REDFOR outpost %s destroyed. The circle is 5 miles across. Clear it and hold it with a ground unit.", o.label), 20)
  if CTD.redair then CTD.redair.respondToOutpostLoss(o.point) end
  CTD.dcs.notify("outpost_destroyed", { outpost = o.label })
end

function outposts.evaluateColor(o)
  local radius = cfg().captureRadius
  local red = #CTD.dcs.groundUnitsInRadius("red", o.point, radius)
  local blue = #CTD.dcs.groundUnitsInRadius("blue", o.point, radius)
  if red > 0 then return "red" end
  if blue > 0 then return "blue" end
  return "yellow"
end

function outposts.capture(o)
  local st = outpostState(o.name)
  st.status = "captured"
  o.timerEndsAt = nil
  o.timerFired = true
  outposts.drawCircle(o, "blue", "Captured outpost " .. o.label)
  o.color = "blue"
  CTD.dcs.message("all", string.format("Outpost %s captured. The REDFOR front has been pushed back.", o.label), 20)
  CTD.dcs.notify("outpost_captured", { outpost = o.label })
end

function outposts.repair(o)
  local st = outpostState(o.name)
  st.status = "intact"
  o.color = nil
  o.timerEndsAt = nil
  o.timerFired = false
  for _, s in ipairs(o.statics) do CTD.dcs.respawnStatic(s) end
  CTD.dcs.removeDrawing("outpost-" .. o.name)
  CTD.dcs.message("all", string.format("REDFOR has repaired outpost %s.", o.label), 15)
end

function outposts.tick()
  local now = CTD.dcs.now()
  for _, o in ipairs(outposts.list) do
    local status = outposts.status(o)
    if status == "intact" and outposts.allStaticsDead(o) then
      outposts.markDestroyed(o)
    elseif status == "contested" then
      local color = outposts.evaluateColor(o)
      outposts.setColor(o, color)
      if o.timerEndsAt and now >= o.timerEndsAt then
        o.timerEndsAt = nil
        o.timerFired = true
        if color == "blue" then
          outposts.capture(o)
        elseif color == "red" then
          outposts.repair(o)
        end
      elseif o.timerFired and color == "red" then
        outposts.repair(o)
      end
    end
  end
  outposts.tickRoadblocks()
end

function outposts.lossFrom(event)
  if event.id == "kill" then
    return event.targetName, event.targetCoalition, event.targetCategory, event.targetPos or event.pos
  end
  if event.id == "dead" then
    return event.initiatorName, event.initiatorCoalition, event.initiatorCategory, event.pos
  end
end

function outposts.onLoss(event)
  local name, side, category, pos = outposts.lossFrom(event)
  if not name or side ~= "red" or category ~= "ground" or not pos or outposts.counted[name] then return end
  if CTD.dcs.isPrisoner and CTD.dcs.isPrisoner(name) then return end
  local point = util.toVec2(pos)
  for _, o in ipairs(outposts.list) do
    if outposts.status(o) ~= "captured" and o.zoneRadius > 0 and util.distance(point, o.point) <= o.zoneRadius then
      outposts.counted[name] = true
      outposts.reinforceLoss(o)
      return
    end
  end
end

function outposts.reinforceLoss(o)
  local st = outpostState(o.name)
  st.losses = (st.losses or 0) + 1
  if st.losses % 2 ~= 0 then return end
  local pool = cfg().replaceTemplates
  local template = pool[math.random(#pool)]
  local name = outposts.spawnOneAt(template, o.point, o.zoneRadius, "Replace " .. o.label)
  if name then CTD.dcs.holdGroup(name) end
end

function outposts.onDead(event)
  local o = event.initiatorName and outposts.staticOwner[event.initiatorName]
  if o and outposts.status(o) == "intact" and outposts.allStaticsDead(o) then
    outposts.markDestroyed(o)
  end
  outposts.onLoss(event)
end

function outposts.seedRoadblocks()
  outposts.roadblocks = {}
  local prefix = CTD.config.prefixes.roadblock
  for _, zone in ipairs(CTD.dcs.zonesWithPrefix(prefix)) do
    local st = roadblockState(zone.name)
    local rb = { name = zone.name, point = zone.point, radius = zone.radius or 0, groups = {} }
    if not st.cleared then
      local n = math.random(cfg().roadblockMin, cfg().roadblockMax)
      local pool = cfg().roadblockTemplates
      for _ = 1, n do
        local template = pool[math.random(#pool)]
        local name = outposts.spawnOneAt(template, zone.point, zone.radius or 100, "Roadblock " .. zone.name, outposts.bannedRoadblock)
        if name then
          CTD.dcs.holdGroup(name)
          rb.groups[#rb.groups + 1] = name
        end
      end
      st.seeded = #rb.groups > 0
    end
    outposts.roadblocks[#outposts.roadblocks + 1] = rb
  end
  util.log("roadblocks: %d zones", #outposts.roadblocks)
end

function outposts.tickRoadblocks()
  for _, rb in ipairs(outposts.roadblocks) do
    local st = roadblockState(rb.name)
    if st.seeded and not st.cleared then
      local alive = false
      for _, name in ipairs(rb.groups) do
        if CTD.dcs.groupAliveCount(name) > 0 then alive = true end
      end
      if not alive then st.cleared = true end
    end
  end
end

function outposts.start()
  outposts.discover()
  outposts.applySavedState()
  for _, o in ipairs(outposts.list) do
    outposts.ensureStatic(o)
    outposts.seedDefenders(o)
  end
  outposts.seedRoadblocks()
  CTD.events.on("dead", outposts.onDead)
  CTD.events.on("kill", outposts.onLoss)
  CTD.every(cfg().evaluateInterval, outposts.tick, 15)
end

return outposts
