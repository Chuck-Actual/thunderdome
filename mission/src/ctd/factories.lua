CTD = CTD or {}

local util = CTD.util

-- An empty CTD_FACTORY_ zone is filled once: one hall at the center, and vehicles around it.
-- Destroying the hall starts the Mi-26 repair. Blue captures it only with the Mi-26 dead and at least
-- four blue ground units in the zone, outnumbering red.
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
      radius = zone.radius or 0,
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
    factories.noteHall(f)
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

local function bearingDeg(fromPoint, toPoint)
  local from, to = util.toVec2(fromPoint), util.toVec2(toPoint)
  return math.floor((math.deg(math.atan2(to.y - from.y, to.x - from.x)) % 360) + 0.5) % 360
end

-- One column from the named factory. 10 to 20 vehicles, the last of them a Strela.
-- Each one is on land, 120 m from the next, with its own road route. A single shared point
-- leaves them inside each other and DCS only drives the top vehicle.
function factories.reliefColumn(outpost)
  if not outpost then return 0 end
  local f = factories.forOutpost(outpost.name)
  if not f or factories.status(f) == "captured" then return 0 end
  local pool = {}
  for _, name in ipairs(CTD.config.outpost.columnPool or CTD.config.outpost.roadblockTemplates or {}) do
    if type(name) == "string" and not name:find("INF", 1, true) then pool[#pool + 1] = name end
  end
  if #pool == 0 then return 0 end
  local n = math.random(10, 20)
  local spots = factories.columnSpots(f.point, outpost.point, n, outpost.label)
  local dests = factories.columnDestinations(outpost.point, outpost.radius or outpost.zoneRadius, n)
  local heading = bearingDeg(f.point, outpost.point)
  local spawned = 0
  local function send(template, i)
    local spot = spots[i]
    local dest = dests[i]
    if not spot or not dest then return end
    local name = CTD.dcs.spawnGroup(template, spot, string.format("Relief %s %d", outpost.label, i), heading, dest, true)
    if name and CTD.dcs.routeGroup then CTD.dcs.routeGroup(name, dest, true, 80) end
    if name then spawned = spawned + 1 end
  end
  local picks = util.mixTemplates(pool, n - 1)
  for i = 1, n - 1 do send(picks[i], i) end
  send("CTD_TPL_RED_SAM", n)
  util.log("outpost %s column: %d vehicles from factory %s", outpost.label, spawned, f.label)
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
    if st.status == "captured" then factories.markLost(f) end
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

function factories.noteHall(f)
  for _, s in ipairs(f.statics or {}) do
    if CTD.dcs.isStaticAlive(s.name) then
      factoryState(f.name).hallSeen = true
      return true
    end
  end
  return false
end

-- A hall that never appeared does not count as destroyed. The clock starts only after one was alive.
function factories.allStaticsDead(f)
  if #f.statics == 0 then return false end
  if factories.noteHall(f) then return false end
  return factoryState(f.name).hallSeen == true
end

function factories.recoverUnbuilt()
  for _, f in ipairs(factories.list) do
    local st = factoryState(f.name)
    if st.status == "destroyed" and not st.hallSeen and not factories.noteHall(f) then
      st.status = "active"
    end
  end
end

function factories.columnLine(fromPoint, toPoint, label, index)
  local spots = factories.columnSpots(fromPoint, toPoint, index or 1, label)
  return spots[index or 1]
end

-- A column sits on land, 120 m apart, on the way to the outpost. The old line ran back from the
-- factory into the sea, and every wet vehicle then collapsed onto the same shore point.
function factories.columnSpots(fromPoint, toPoint, n, label)
  local from, to = util.toVec2(fromPoint), util.toVec2(toPoint)
  local dx, dy = to.x - from.x, to.y - from.y
  local len = math.sqrt(dx * dx + dy * dy)
  if len < 1 then dx, dy, len = 1, 0, 1 end
  local ux, uy = dx / len, dy / len
  local shift = 0
  label = label or ""
  for i = 1, #label do shift = shift + string.byte(label, i) end
  local start = 180 + (shift % 5) * 40
  local spots = {}
  local function taken(p)
    for _, s in ipairs(spots) do
      if util.distance(p, s) < 100 then return true end
    end
    return false
  end
  local function wet(p)
    return CTD.dcs.inWater and CTD.dcs.inWater(p)
  end
  local function accept(p)
    if not p or taken(p) or wet(p) then return false end
    spots[#spots + 1] = util.toVec2(p)
    return true
  end
  local function consider(raw)
    local road = CTD.dcs.roadPoint and CTD.dcs.roadPoint(raw)
    if road and util.distance(road, raw) <= 500 and accept(road) then return true end
    return accept(raw)
  end
  local headings = { { ux, uy }, { -ux, -uy }, { -uy, ux }, { uy, -ux } }
  for _, h in ipairs(headings) do
    if #spots >= n then break end
    for step = 1, n * 3 do
      if #spots >= n then break end
      local dist = start + (step - 1) * 120
      consider({ x = from.x + h[1] * dist, y = from.y + h[2] * dist })
    end
  end
  local ring = 0
  while #spots < n and ring < n * 8 do
    ring = ring + 1
    local ang = ring * 0.9
    local p = { x = from.x + math.cos(ang) * (start + ring * 40), y = from.y + math.sin(ang) * (start + ring * 40) }
    if not wet(p) then
      accept(p)
    elseif ring > n * 4 and not taken(p) then
      spots[#spots + 1] = p
    end
  end
  return spots
end

-- A fresh random point per vehicle, inside the outpost circle and off the building.
function factories.columnDestinations(center, radius, n)
  local c = util.toVec2(center)
  local limit = math.max(40, (radius or 500) * 0.85)
  local inner = math.min(150, limit * 0.2)
  local pts = {}
  local guard = 0
  while #pts < n and guard < n * 60 do
    guard = guard + 1
    local p = util.randomPointInCircle(c, limit)
    local d = util.distance(p, c)
    if d < inner then
      if d < 1 then
        p = { x = c.x + inner, y = c.y }
      else
        p = { x = c.x + (p.x - c.x) / d * inner, y = c.y + (p.y - c.y) / d * inner }
      end
    end
    if CTD.dcs.inWater and CTD.dcs.inWater(p) then
      p = factories.drySpot(p, c, c, pts)
      d = util.distance(p, c)
      if d > limit and d > 1 then
        p = { x = c.x + (p.x - c.x) / d * limit, y = c.y + (p.y - c.y) / d * limit }
      end
    end
    local clear = true
    for _, other in ipairs(pts) do
      if util.distance(p, other) < 80 then clear = false break end
    end
    if clear then pts[#pts + 1] = util.toVec2(p) end
  end
  while #pts < n do
    local dist = math.min(limit, inner + #pts * 40)
    local ang = #pts * 2.3
    pts[#pts + 1] = { x = c.x + math.cos(ang) * dist, y = c.y + math.sin(ang) * dist }
  end
  return pts
end

-- A spot in the sea moves onto land. `used` keeps the next vehicle off that same point and off the building.
function factories.drySpot(spot, toward, anchor, used)
  used = used or {}
  local function free(p, ignoreWater)
    if not p then return false end
    p = util.toVec2(p)
    if not ignoreWater and CTD.dcs.inWater and CTD.dcs.inWater(p) then return false end
    for _, u in ipairs(used) do
      if util.distance(p, u) < 80 then return false end
    end
    return true
  end
  local function keep(p)
    p = util.toVec2(p)
    used[#used + 1] = p
    return p
  end
  if free(spot) then return keep(spot) end
  local function walk(fromPoint, toPoint)
    if not fromPoint or not toPoint then return nil end
    local a, b = util.toVec2(fromPoint), util.toVec2(toPoint)
    local dx, dy = b.x - a.x, b.y - a.y
    local len = math.sqrt(dx * dx + dy * dy)
    if len < 1 then return free(b) and b or nil end
    for step = 1, 40 do
      local p = { x = a.x + (dx / len) * step * 80, y = a.y + (dy / len) * step * 80 }
      if free(p) then return p end
    end
    return nil
  end
  local found = walk(spot, toward) or walk(spot, anchor)
  if found then return keep(found) end
  local origin = util.toVec2(anchor or toward or spot)
  for ring = 1, 18 do
    for dir = 0, 15 do
      local ang = dir * (math.pi / 8)
      local p = { x = origin.x + math.cos(ang) * ring * 80, y = origin.y + math.sin(ang) * ring * 80 }
      if free(p) then return keep(p) end
    end
  end
  for ring = 1, 18 do
    for dir = 0, 15 do
      local ang = dir * (math.pi / 8) + 0.2
      local p = { x = origin.x + math.cos(ang) * ring * 90, y = origin.y + math.sin(ang) * ring * 90 }
      if free(p, true) then return keep(p) end
    end
  end
  return keep(origin)
end

function factories.grid(f)
  local grid = CTD.dcs.mgrsGrid and CTD.dcs.mgrsGrid(f.point) or nil
  if type(grid) == "string" and grid ~= "" then return grid end
  return f.label
end

function factories.markLost(f)
  if CTD.dcs.removeDrawing then CTD.dcs.removeDrawing("factory-" .. f.name) end
  if CTD.dcs.drawLabel then
    CTD.dcs.drawLabel("factory-lost-" .. f.name, "all", f.point, "Factory destroyed", 10, nil, { 0.75, 0.75, 0.75, 0.65 })
  end
end

local COLORS = {
  neutral = { line = { 0.85, 0.85, 0.85, 1 }, fill = { 0.85, 0.85, 0.85, 0.12 } },
  blue = { line = { 0, 0.4, 1, 1 }, fill = { 0, 0.4, 1, 0.15 } },
  red = { line = { 1, 0, 0, 1 }, fill = { 1, 0, 0, 0.15 } },
}

local COLOR_TEXT = {
  neutral = "open",
  blue = "blue in the circle",
  red = "red holds",
}

-- Blue on the map is the same ground count as a capture: at least four, and more than red.
-- Three blue in an empty circle stays gray. The Mi-26 does not change the color.
function factories.evaluateColor(f)
  local blue, red = factories.headcount(f)
  if blue >= cfg().captureUnitsRequired and blue > red then return "blue" end
  if red > blue then return "red" end
  return "neutral"
end

function factories.drawZone(f)
  if not CTD.dcs.drawCircle or factories.status(f) ~= "destroyed" then return end
  local color = factories.evaluateColor(f)
  if f.zoneShown and f.color == color then return end
  f.color = color
  f.zoneShown = true
  local c = COLORS[color]
  CTD.dcs.drawCircle("factory-" .. f.name, "all", f.point, factories.zoneRadius(f), c.line, c.fill,
    string.format("Factory %s — %s", f.label, COLOR_TEXT[color]))
end

function factories.markDestroyed(f)
  local st = factoryState(f.name)
  if st.status ~= "active" then return end
  st.status = "destroyed"
  st.destroyedFor = 0
  st.capWarned = nil
  f.captureSeenAt = CTD.dcs.now()
  f.nextSmokeAt = 0
  f.nextRepairFlightAt = 0
  f.repairRetries = nil
  f.zoneShown = nil
  f.color = nil
  factories.drawZone(f)
  CTD.dcs.message("all", string.format(
    "Factory %s destroyed. A REDFOR Mi-26 is lifting off with troops. If it lands and stays alive for two minutes, the factory is rebuilt for red. To capture it, kill the Mi-26 and hold the circle with at least %d blue ground units and more blue than red. After 30 minutes the circle decides it: blue holding the circle keeps it, and a red or open circle goes back to red.",
    factories.grid(f), cfg().captureUnitsRequired), 20)
  CTD.dcs.notify("factory_destroyed", { factory = f.label })
  factories.launchRepair(f)
end

function factories.repair(f, reason)
  local st = factoryState(f.name)
  if st.status ~= "destroyed" then return end
  for _, s in ipairs(f.statics) do CTD.dcs.respawnStatic(s) end
  st.status = "active"
  st.captureHeld = nil
  st.destroyedFor = nil
  st.capWarned = nil
  f.captureSeenAt = nil
  f.zoneShown = nil
  f.color = nil
  f.groundSince = nil
  f.flashMinute = nil
  if CTD.dcs.removeDrawing then CTD.dcs.removeDrawing("factory-" .. f.name) end
  local added = factories.topUp and factories.topUp(f) or 0
  if reason == "timeout" or reason == "timeout-red" then
    local line = reason == "timeout-red"
      and "Factory %s is red after 30 minutes. It is rebuilt for red with %d fresh defenders."
      or "Factory %s was not taken in 30 minutes. The circle was open, so it is rebuilt for red with %d fresh defenders. Blue has to destroy it again."
    CTD.dcs.message("all", string.format(line, factories.grid(f), added), 20)
  else
    CTD.dcs.message("all", string.format("REDFOR Mi-26 rebuilt factory %s. The buildings are back with %d fresh defenders.", factories.grid(f), added), 15)
  end
end

-- The circle is whatever radius the editor zone was drawn. A smaller zone is a smaller capture circle.
function factories.zoneRadius(f)
  if f.radius and f.radius > 0 then return f.radius end
  return cfg().captureRadius
end

function factories.headcount(f)
  local radius = factories.zoneRadius(f)
  return #CTD.dcs.groundUnitsInRadius("blue", f.point, radius), #CTD.dcs.groundUnitsInRadius("red", f.point, radius)
end

-- All three at once: the hall is down, no Mi-26 is alive for it, and the zone holds at least
-- four blue ground units with more blue than red.
function factories.canCapture(f)
  if not factories.allStaticsDead(f) then return false end
  if f.repairFlight then return false end
  local blue, red = factories.headcount(f)
  return blue >= cfg().captureUnitsRequired and blue > red
end

function factories.markCaptured(f, reason)
  local st = factoryState(f.name)
  if st.status == "captured" then return end
  local blue, red = factories.headcount(f)
  st.status = "captured"
  st.destroyedFor = nil
  st.capWarned = nil
  f.captureSeenAt = nil
  f.groundSince = nil
  f.flashMinute = nil
  f.repairFlight = nil
  f.zoneShown = nil
  f.color = nil
  factories.markLost(f)
  local line = reason == "timeout"
    and "Factory in %s is blue. The 30 minutes ran out and blue holds the circle, %d blue to %d red."
    or "Factory in %s is blue. The Mi-26 is dead and blue holds the circle, %d blue to %d red."
  CTD.dcs.message("all", string.format(line, factories.grid(f), blue, red), 20)
  CTD.dcs.notify("factory_captured", { factory = f.label })
end

function factories.redFarpLabel(name)
  local prefix = (CTD.config.prefixes and CTD.config.prefixes.redFarp) or "CTD_REDFARP"
  local rest = tostring(name or ""):sub(#prefix + 1):gsub("^[-_]", "")
  if rest == "" then return tostring(name or "") end
  return rest
end

function factories.nearestRedFarp(f)
  local prefix = CTD.config.prefixes and CTD.config.prefixes.redFarp
  if not prefix or not CTD.dcs.nearestZone or not f or not f.point then return nil end
  return CTD.dcs.nearestZone(prefix, f.point)
end

-- The closer of the nearest CTD_REDFARP zone and the nearest red airfield. Helipads are not airfields.
function factories.repairBase(f)
  if not f or not f.point then return nil end
  local best, bestDist
  local pad = factories.nearestRedFarp(f)
  if pad and pad.point then
    best = { point = pad.point, name = "Red FARP " .. factories.redFarpLabel(pad.name), kind = "farp" }
    bestDist = util.distance(pad.point, f.point)
  end
  if CTD.dcs.airbases then
    local ok, list = pcall(CTD.dcs.airbases)
    for _, ab in ipairs(ok and type(list) == "table" and list or {}) do
      if ab.coalition == "red" and ab.kind == "airdrome" and ab.logistics ~= false and ab.point then
        local d = util.distance(ab.point, f.point)
        if not bestDist or d < bestDist then
          best, bestDist = { point = ab.point, name = ab.name, kind = "airfield" }, d
        end
      end
    end
  end
  return best
end

function factories.launchRepair(f)
  if f.repairFlight or factories.status(f) ~= "destroyed" then return end
  if CTD.dcs.now() < (f.nextRepairFlightAt or 0) then return end
  local base = factories.repairBase(f)
  if not base then
    if not f.noFarpWarned then
      f.noFarpWarned = true
      CTD.dcs.message("all", string.format("Factory %s destroyed. No red FARP or red airfield is on the map, so no Mi-26 is coming.", factories.grid(f)), 20)
    end
    return
  end
  if not CTD.dcs.spawnHeloHot then return end
  f.repairFlight = CTD.dcs.spawnHeloHot(CTD.config.templates.repairHelo, base.point, f.point, "Mi-26 " .. f.label)
  if f.repairFlight then
    CTD.dcs.message("all", string.format("REDFOR Mi-26 lifting off from %s for factory %s.", base.name, factories.grid(f)), 15)
  end
  if not f.repairFlight then return end
  f.repairLaunchedAt = CTD.dcs.now()
  f.groundSince = nil
  f.flashMinute = nil
  f.landing = nil
  f.troopsFrom = nil
end

-- One squad per Mi-26, off the rotor disc. CTD_TPL_RED_INF is one soldier, so each is its own group.
-- Named as factory garrison so a reroll clears them.
function factories.deployTroops(f, pos)
  local template = CTD.config.templates.factoryTroops
  if not template or not CTD.dcs.spawnGroup or f.troopsFrom == f.repairFlight then return 0 end
  f.troopsFrom = f.repairFlight
  local st = factoryState(f.name)
  st.troopDrops = (st.troopDrops or 0) + 1
  local n = cfg().repairTroops or 4
  local base = math.random() * 2 * math.pi
  local hold = math.min(150, factories.zoneRadius(f) * 0.5)
  local out = 0
  for i = 1, n do
    local spot = util.offset(pos or f.point, base + i * 2 * math.pi / n, 45)
    local name = CTD.dcs.spawnGroup(template, spot, string.format("Red factory %s #T%d-%d", f.label, st.troopDrops, i), math.random(0, 359))
    if name then
      out = out + 1
      if CTD.dcs.routeGroup then CTD.dcs.routeGroup(name, util.randomPointInCircle(f.point, hold), false) end
    end
  end
  util.log("factory %s Mi-26 unloaded %d troops", f.label, out)
  return out
end

function factories.watchFlight(f, now)
  local g = f.repairFlight
  if not g then return end
  if not CTD.dcs.groupAliveCount or CTD.dcs.groupAliveCount(g) == 0 then
    local age = now - (f.repairLaunchedAt or now)
    f.repairFlight = nil
    f.groundSince = nil
    f.landing = nil
    if age < 20 and (f.repairRetries or 0) < 1 then
      f.repairRetries = (f.repairRetries or 0) + 1
      CTD.dcs.message("all", string.format("REDFOR Mi-26 crashed on spawn at factory %s. Another is inbound.", factories.grid(f)), 15)
      factories.launchRepair(f)
      return
    end
    f.nextRepairFlightAt = now + cfg().repairRelaunchSeconds
    if factories.canCapture(f) then
      factories.markCaptured(f)
      return
    end
    local blue, red = factories.headcount(f)
    CTD.dcs.message("all", string.format(
      "REDFOR Mi-26 is down. Factory %s is still red: blue has %d ground units in the circle to red's %d and needs at least %d and more than red. Another Mi-26 lifts off in %d minutes.",
      factories.grid(f), blue, red, cfg().captureUnitsRequired, math.ceil(cfg().repairRelaunchSeconds / 60)), 20)
    return
  end
  local pos = CTD.dcs.groupPosition(g)
  local down = pos and util.distance(pos, f.point) <= cfg().repairLandingRadius and CTD.dcs.groupLanded(g)
  if not down then
    if f.groundSince then
      CTD.dcs.message("all", string.format("REDFOR Mi-26 lifted off. Factory %s rebuild stopped.", factories.grid(f)), 15)
      f.landing = nil
    end
    f.groundSince = nil
    f.flashMinute = nil
    if pos and util.distance(pos, f.point) <= cfg().repairLandingRadius and not f.landing and CTD.dcs.orderLanding then
      f.landing = true
      CTD.dcs.orderLanding(g, f.point)
    end
    return
  end
  if not f.groundSince then
    f.groundSince = now
    f.flashMinute = math.ceil(cfg().repairGroundSeconds / 60)
    factories.deployTroops(f, pos)
    CTD.dcs.message("all", string.format("REDFOR Mi-26 landed at factory %s and is unloading troops. Two minutes on the ground rebuilds it for red.", factories.grid(f)), 15)
  end
  local left = cfg().repairGroundSeconds - (now - f.groundSince)
  if left <= 0 then
    f.repairFlight = nil
    f.groundSince = nil
    f.flashMinute = nil
    factories.repair(f)
    if CTD.after then CTD.after(120, function() if CTD.dcs.destroyGroup then CTD.dcs.destroyGroup(g) end end) end
    return
  end
  local mins = math.ceil(left / 60)
  if mins >= 1 and f.flashMinute ~= mins then
    f.flashMinute = mins
    local word = mins == 1 and "minute" or "minutes"
    CTD.dcs.message("all", string.format("Factory %s  Mi-26  %d %s", factories.grid(f), mins, word), 15)
  end
end

-- Mission seconds the factory has been destroyed. Saved on the factory, so a restart keeps the remainder.
-- The first look after a launch only marks the time; it does not add the gap since the last session.
function factories.captureClock(f, now)
  local st = factoryState(f.name)
  now = now or CTD.dcs.now()
  if f.captureSeenAt then
    local dt = now - f.captureSeenAt
    if dt > 0 then st.destroyedFor = (st.destroyedFor or 0) + dt end
  end
  f.captureSeenAt = now
  return st.destroyedFor or 0
end

function factories.captureExpired(f, now)
  return factories.captureClock(f, now) >= (cfg().captureTimeoutSeconds or 1800)
end

function factories.warnCap(f)
  local st = factoryState(f.name)
  local left = (cfg().captureTimeoutSeconds or 1800) - (st.destroyedFor or 0)
  if left <= 0 or left > 300 or st.capWarned then return end
  st.capWarned = true
  local mins = math.max(1, math.ceil(left / 60))
  local word = mins == 1 and "minute" or "minutes"
  CTD.dcs.message("all", string.format(
    "Factory %s has %d %s left. When the time runs out, blue holding the circle keeps it. A red or open circle goes back to red.", factories.grid(f), mins, word), 15)
end

-- The 30 minutes are up. Blue holding the circle keeps the factory. A red circle or an open one goes back to red.
-- The Mi-26 does not count here: a blue circle wins even if the helicopter is still flying.
function factories.rebuildOnTimeout(f)
  if factories.status(f) ~= "destroyed" then return end
  if factories.canCapture(f) then
    factories.markCaptured(f)
    return
  end
  local g = f.repairFlight
  f.repairFlight = nil
  f.groundSince = nil
  f.landing = nil
  f.flashMinute = nil
  if g and CTD.dcs.destroyGroup then CTD.dcs.destroyGroup(g) end
  if factories.evaluateColor(f) == "blue" then
    factories.markCaptured(f, "timeout")
    return
  end
  factories.repair(f, factories.evaluateColor(f) == "red" and "timeout-red" or "timeout")
end

function factories.watchFlights()
  local now = CTD.dcs.now()
  for _, f in ipairs(factories.list) do
    if factories.status(f) == "destroyed" then
      factories.watchFlight(f, now)
      if factories.status(f) == "destroyed" and factories.captureExpired(f, now) then
        factories.rebuildOnTimeout(f)
      elseif factories.status(f) == "destroyed" then
        factories.warnCap(f)
      end
    end
  end
end

function factories.updateDestroyed(f, now)
  if factories.canCapture(f) then
    factories.markCaptured(f)
    return
  end
  if factories.captureExpired(f, now) then
    factories.rebuildOnTimeout(f)
    return
  end
  factories.warnCap(f)
  factories.drawZone(f)
  if now >= f.nextSmokeAt then
    CTD.dcs.smoke(f.point, CTD.config.markers.smokeColors.red)
    f.nextSmokeAt = now + cfg().smokeInterval
  end
  if not f.repairFlight then factories.launchRepair(f) end
end

function factories.tick()
  local now = CTD.dcs.now()
  for _, f in ipairs(factories.list) do
    local status = factories.status(f)
    if status ~= "captured" then
      if status == "active" and factories.allStaticsDead(f) then factories.markDestroyed(f) end
      if factories.status(f) == "destroyed" then factories.updateDestroyed(f, now) end
    end
  end
end

-- DCS scores a GBU-31 on the Shelter and leaves the building standing. A 2000 lb hit removes the hall.
function factories.heavyBomb(name)
  if type(name) ~= "string" then return false end
  local n = name:upper():gsub("_", "-")
  if n:find("GBU-31", 1, true) or n:find("GBU-10", 1, true) or n:find("GBU-24", 1, true) then return true end
  if n:find("MK-84", 1, true) or n:find("BLU-109", 1, true) then return true end
  return false
end

function factories.onHit(event)
  if not factories.heavyBomb(event.weaponName) then return end
  local name = event.targetName
  if not name then return end
  local f = factories.staticOwner[name]
  if not f or factories.status(f) ~= "active" then return end
  if CTD.dcs.destroyStatic then CTD.dcs.destroyStatic(name) end
  if factories.allStaticsDead(f) then factories.markDestroyed(f) end
end

function factories.onDead(event)
  local name = event.initiatorName
  if not name then return end
  local f = factories.staticOwner[name]
  if f and factories.status(f) == "active" and factories.allStaticsDead(f) then
    factories.markDestroyed(f)
  end
end

local function facingDegrees(point)
  local prefix = CTD.config.prefixes.farp
  local best, bestDist
  if prefix and CTD.dcs.nearestZone then
    local zone = CTD.dcs.nearestZone(prefix, point)
    if zone and zone.point then best, bestDist = zone, util.distance(point, zone.point) end
  end
  if not best or not bestDist then return 0 end
  local from, to = util.toVec2(point), util.toVec2(best.point)
  local bearing = math.atan2(to.y - from.y, to.x - from.x)
  return math.floor((math.deg(bearing) % 360) + 0.5) % 360
end

local function clusterPoints(center, reach, n, keepout)
  local points = {}
  local function clear(spot)
    if util.distance(spot, center) < keepout then return false end
    for _, p in ipairs(points) do
      if util.distance(spot, p) < 120 then return false end
    end
    return true
  end
  local guard = 0
  while #points < n and guard < n * 80 do
    guard = guard + 1
    local spot = util.randomPointInCircle(center, reach)
    if clear(spot) then points[#points + 1] = spot end
  end
  while #points < n do
    points[#points + 1] = util.offset(center, #points * 2.4, keepout + 20 + #points * 12)
  end
  return points
end

-- The full factory mix for n vehicles: roadblock types, two Strelas, and two to four Tors, shuffled.
function factories.garrisonBag(n)
  local pool = CTD.config.outpost and CTD.config.outpost.roadblockTemplates or {}
  local tors = math.random(cfg().seedTorMin or 2, cfg().seedTorMax or 4)
  local body = n - tors - 2
  if body < 0 then body = 0 end
  local bag = util.mixTemplates(pool, body)
  local sam = cfg().seedSam or "CTD_TPL_RED_SAM"
  local tor = cfg().seedTor or "CTD_TPL_RED_TOR"
  bag[#bag + 1] = sam
  bag[#bag + 1] = sam
  for _ = 1, tors do bag[#bag + 1] = tor end
  return util.spreadCopies(bag)
end

local function placeGarrison(f, templates, firstIndex)
  local reach = cfg().seedRadius or 600
  local keepout = cfg().seedKeepout or 80
  local facing = facingDegrees(f.point)
  local spread = reach
  if f.radius and f.radius > 0 then spread = math.min(reach, f.radius) end
  local keep = keepout
  if spread < keepout * 2 then keep = math.max(15, spread * 0.2) end
  local spots = clusterPoints(f.point, spread, #templates, keep)
  local placed = { util.toVec2(f.point) }
  local spawned = 0
  for i, template in ipairs(templates) do
    local spot = spots[i]
    if spot and CTD.dcs.inWater and CTD.dcs.inWater(spot) then
      spot = factories.drySpot(spot, f.point, f.point, placed)
    elseif spot then
      placed[#placed + 1] = util.toVec2(spot)
    end
    if spot then
      local name = CTD.dcs.spawnGroup(template, spot, string.format("Red factory %s #%d", f.label, firstIndex + i - 1), facing)
      if name then spawned = spawned + 1 end
    end
  end
  return spawned
end

-- A rebuilt factory gets new defenders up to seedVehicles, counting every red ground unit still in the zone.
function factories.topUp(f)
  if not CTD.dcs.spawnGroup or not f or not f.point then return 0 end
  local n = cfg().seedVehicles or 16
  local present = CTD.dcs.groundUnitsInRadius and #CTD.dcs.groundUnitsInRadius("red", f.point, factories.zoneRadius(f)) or 0
  local need = n - present
  if need <= 0 then return 0 end
  local bag = factories.garrisonBag(n)
  local templates = {}
  for i = 1, need do templates[i] = bag[i] end
  local st = factoryState(f.name)
  st.rebuilds = (st.rebuilds or 0) + 1
  local added = placeGarrison(f, templates, st.rebuilds * 100 + 1)
  util.log("factory %s rebuilt with %d new vehicles, %d were still there", f.label, added, present)
  return added
end

function factories.seed()
  local pool = CTD.config.outpost and CTD.config.outpost.roadblockTemplates
  if not pool or #pool == 0 or not CTD.dcs.spawnStatic or not CTD.dcs.spawnGroup then return end
  local n = cfg().seedVehicles or 16
  for _, f in ipairs(factories.list) do
    local st = factoryState(f.name)
    if factories.status(f) == "active" and (st.forceFill or not factories.noteHall(f)) then
      local prefix = "Red factory " .. f.label .. " #"
      local existing = {}
      if CTD.dcs.groupNamesWithPrefix then
        for _, name in ipairs(CTD.dcs.groupNamesWithPrefix(prefix)) do
          if not CTD.dcs.groupAliveCount or CTD.dcs.groupAliveCount(name) > 0 then existing[#existing + 1] = name end
        end
      end
      if st.forceFill and CTD.dcs.destroyGroup then
        for _, name in ipairs(existing) do CTD.dcs.destroyGroup(name) end
        existing = {}
      end
      st.forceFill = nil
      local spawned = #existing
      if #existing == 0 then
        spawned = placeGarrison(f, factories.garrisonBag(n), 1)
      end
      local hallName = "Red factory " .. f.label .. " hall"
      if CTD.dcs.destroyStatic then CTD.dcs.destroyStatic(hallName) end
      local hall = CTD.dcs.spawnStatic(hallName, cfg().hallType or "Shelter", f.point, 0)
      if not hall then
        util.log("factory %s hall did not spawn", f.label)
      else
        f.statics = { hall }
        factories.staticOwner[hall.name] = f
        st.seeded = true
        st.hallSeen = true
        st.layout = cfg().layout or 4
        st.fill = cfg().fill or st.layout
        util.log("factory %s seeded %d vehicles and the hall", f.label, spawned)
      end
    end
  end
end

local function factoryOwned(name, label)
  local exact = "Red factory " .. label
  if name == exact .. " hall" then return true end
  if name:sub(1, #exact + 2) == exact .. " #" then return true end
  if name:sub(1, #exact + 1) == exact .. "#" then return true end
  return false
end

function factories.needsReroll(f)
  local st = factoryState(f.name)
  local layout = cfg().fill or cfg().layout or 4
  if st.fill == layout then return false end
  if st.seeded then return true end
  local hall = "Red factory " .. f.label .. " hall"
  if CTD.dcs.isStaticAlive and CTD.dcs.isStaticAlive(hall) then return true end
  if not CTD.dcs.groupNamesWithPrefix then return false end
  for _, name in ipairs(CTD.dcs.groupNamesWithPrefix("Red factory " .. f.label)) do
    if factoryOwned(name, f.label) then return true end
  end
  return false
end

-- One launch replaces an older script fill, including a site that was captured or whose hall is already dead.
function factories.reroll()
  if not CTD.dcs.destroyGroup then return end
  for _, f in ipairs(factories.list) do
    local st = factoryState(f.name)
    if factories.needsReroll(f) then
      if CTD.dcs.groupNamesWithPrefix then
        for _, name in ipairs(CTD.dcs.groupNamesWithPrefix("Red factory " .. f.label)) do
          if factoryOwned(name, f.label) then CTD.dcs.destroyGroup(name) end
        end
      end
      local hall = "Red factory " .. f.label .. " hall"
      if CTD.dcs.destroyStatic then CTD.dcs.destroyStatic(hall) end
      if CTD.dcs.removeDrawing then
        CTD.dcs.removeDrawing("factory-lost-" .. f.name)
        CTD.dcs.removeDrawing("factory-" .. f.name)
      end
      f.statics = {}
      factories.staticOwner[hall] = nil
      st.seeded = nil
      st.hallSeen = nil
      st.captureHeld = nil
      st.forceFill = true
      st.status = "active"
      st.destroyedFor = nil
      st.capWarned = nil
      f.groundSince = nil
      f.captureSeenAt = nil
      util.log("factory %s rerolled", f.label)
    end
  end
end

local function ringPoint(center, inner, outer)
  local reach = math.max(outer, inner + 20)
  for _ = 1, 24 do
    local spot = util.randomPointInCircle(center, reach)
    if util.distance(spot, center) >= inner then return spot end
  end
  return util.offset(center, math.random() * 2 * math.pi, inner + 15)
end

-- Garrison groups are Red FARP 1 1#004 and so on. Red FARP 1 Truck is the service vehicle, not a guard.
function factories.redFarpGuards(padName)
  local out = {}
  local prefix = padName .. " "
  for _, name in ipairs(CTD.dcs.groupNamesWithPrefix and CTD.dcs.groupNamesWithPrefix(prefix) or {}) do
    if name:sub(#prefix + 1):match("^%d") then out[#out + 1] = name end
  end
  return out
end

-- Pieces left by a CTD_REDFARP zone that was deleted in the editor: its guards, truck, and depots.
function factories.dropOrphanRedFarps(labels)
  if not CTD.dcs.groupNamesWithPrefix then return end
  local orphans = {}
  for _, name in ipairs(CTD.dcs.groupNamesWithPrefix("Red FARP ")) do
    local label = name:sub(#"Red FARP " + 1):match("^(%S+)")
    if label and not labels[label] then orphans[label] = true end
  end
  for label in pairs(orphans) do
    local padName = "Red FARP " .. label
    for _, name in ipairs(CTD.dcs.groupNamesWithPrefix(padName .. " ")) do
      if CTD.dcs.destroyGroup then CTD.dcs.destroyGroup(name) end
    end
    if CTD.dcs.destroyStatic then
      CTD.dcs.destroyStatic(padName)
      for _, piece in ipairs((CTD.config.farp and CTD.config.farp.services) or {}) do
        if piece.kind ~= "vehicle" then CTD.dcs.destroyStatic(padName .. " " .. piece.label) end
      end
    end
    util.log("red FARP %s has no zone any more, removed", label)
  end
end

-- The pad, tent, and depots go down with the zone. The Mi-26 is not among them.
function factories.seedRedFarps()
  local prefix = CTD.config.prefixes and CTD.config.prefixes.redFarp
  if not prefix or not CTD.dcs.zonesWithPrefix then return 0 end
  CTD.state.redFarps = CTD.state.redFarps or {}
  local spec = CTD.config.redFarp or {}
  local pool = spec.garrisonTemplates or {}
  local gun = spec.gunTemplate or "CTD_TPL_RED_AAA"
  local n = 0
  local labels = {}
  for _, zone in ipairs(CTD.dcs.zonesWithPrefix(prefix)) do labels[factories.redFarpLabel(zone.name)] = true end
  factories.dropOrphanRedFarps(labels)
  for _, zone in ipairs(CTD.dcs.zonesWithPrefix(prefix)) do
    n = n + 1
    local label = factories.redFarpLabel(zone.name)
    local st = CTD.state.redFarps[zone.name] or {}
    CTD.state.redFarps[zone.name] = st
    local padName = "Red FARP " .. label
    if CTD.dcs.spawnRedFarp then CTD.dcs.spawnRedFarp({ name = padName, point = zone.point, label = label }) end
    local existing = factories.redFarpGuards(padName)
    if st.roll ~= (spec.roll or 0) then
      for _, name in ipairs(existing) do
        if CTD.dcs.destroyGroup then CTD.dcs.destroyGroup(name) end
      end
      existing = {}
      st.seeded = nil
      st.roll = spec.roll or 0
    end
    if not st.seeded and #existing == 0 and CTD.dcs.spawnGroup and #pool > 0 then
      local guns = math.random(spec.gunsMin or 1, spec.gunsMax or 2)
      local total = math.random(spec.garrisonMin or 4, spec.garrisonMax or 8)
      if total < guns then total = guns end
      local templates = {}
      for _ = 1, guns do templates[#templates + 1] = gun end
      for _ = 1, total - guns do templates[#templates + 1] = pool[math.random(#pool)] end
      local inner = spec.padKeepout or 70
      local outer = (zone.radius and zone.radius > inner + 30) and (zone.radius * 0.9) or (inner + 90)
      local spawned = 0
      for i, template in ipairs(templates) do
        local spot = ringPoint(zone.point, inner, outer)
        local heading = math.random(0, 359)
        if CTD.dcs.spawnGroup(template, spot, string.format("%s %d", padName, i), heading) then spawned = spawned + 1 end
      end
      util.log("red FARP %s: %d guards", label, spawned)
      st.seeded = true
    elseif #existing > 0 then
      st.seeded = true
    end
    if CTD.dcs.drawCircle then
      local radius = (zone.radius and zone.radius > 0) and zone.radius or 150
      CTD.dcs.drawCircle("redfarp-" .. zone.name, "red", zone.point, radius, { 1, 0.3, 0.2, 1 }, { 1, 0.2, 0.1, 0.12 }, "Red FARP " .. label)
    end
  end
  util.log("red FARPs: %d zones", n)
  return n
end

function factories.start()
  if CTD.outposts then CTD.outposts.quiet = true end
  factories.discover()
  factories.reroll()
  factories.applySavedState()
  factories.recoverUnbuilt()
  factories.seed()
  factories.seedRedFarps()
  if CTD.outposts then CTD.outposts.quiet = false end
  for _, f in ipairs(factories.list) do
    if factories.status(f) == "destroyed" then
      if factories.captureExpired(f) then
        factories.rebuildOnTimeout(f)
      else
        factories.drawZone(f)
        factories.launchRepair(f)
      end
    end
  end
  CTD.events.on("dead", factories.onDead)
  CTD.events.on("hit", factories.onHit)
  CTD.every(30, factories.tick, 10)
  CTD.every(1, factories.watchFlights, 1)
end

return factories
