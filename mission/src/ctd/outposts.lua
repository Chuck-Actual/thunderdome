CTD = CTD or {}

local util = CTD.util

-- REDFOR outposts (three stacked red containers). Destroying one opens a contested zone (yellow circle).
-- Blue-only presence turns it blue, red-only presence turns it red. After a hidden timer the zone resolves:
-- blue -> outpost captured and its area of operations stops being reinforced; red -> outpost repaired.
local outposts = { list = {}, staticOwner = {}, areaOwner = {} }
CTD.outposts = outposts

local COLORS = {
  yellow = { line = { 1, 0.85, 0, 1 }, fill = { 1, 0.85, 0, 0.15 } },
  neutral = { line = { 0.85, 0.85, 0.85, 1 }, fill = { 0.85, 0.85, 0.85, 0.12 } },
  blue = { line = { 0, 0.4, 1, 1 }, fill = { 0, 0.4, 1, 0.15 } },
  red = { line = { 1, 0, 0, 1 }, fill = { 1, 0, 0, 0.15 } },
}

local function cfg() return CTD.config.outpost end

local function outpostState(name)
  CTD.state.outposts[name] = CTD.state.outposts[name] or { status = "intact" }
  return CTD.state.outposts[name]
end

function outposts.discover()
  local prefix = CTD.config.prefixes.outpost
  outposts.list, outposts.staticOwner, outposts.areaOwner = {}, {}, {}
  for _, zone in ipairs(CTD.dcs.zonesWithPrefix(prefix)) do
    local o = {
      name = zone.name,
      label = zone.name:sub(#prefix + 1),
      point = zone.point,
      radius = zone.radius or 0,
      statics = {},
      color = nil,
      timerEndsAt = nil,
    }
    for _, s in ipairs(CTD.dcs.staticsInZone(zone, "red")) do
      if outposts.ownStatic(s.name) then
        o.statics[#o.statics + 1] = s
        outposts.staticOwner[s.name] = o
      end
    end
    table.insert(outposts.list, o)
    outposts.noteBuilt(o)
    outposts.trackBuilding(o)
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
      if CTD.dcs.destroyGroup then CTD.dcs.destroyGroup("Red outpost " .. o.label) end
      outposts.markLost(o)
    else
      st.status = "intact"
    end
  end
end

function outposts.grid(o)
  local grid = CTD.dcs.mgrsGrid and CTD.dcs.mgrsGrid(o.point) or nil
  if type(grid) == "string" and grid ~= "" then return grid end
  return o.label
end

function outposts.markLost(o)
  if CTD.dcs.removeDrawing then CTD.dcs.removeDrawing("outpost-" .. o.name) end
  if CTD.dcs.drawLabel then
    CTD.dcs.drawLabel("outpost-lost-" .. o.name, "all", o.point, "Outpost destroyed", 10, nil, { 0.75, 0.75, 0.75, 0.65 })
  end
end

function outposts.drawCaptured(o)
  outposts.markLost(o)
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

-- The factory hall can sit inside a 3 km outpost circle. It is not the outpost building.
function outposts.ownStatic(name)
  return type(name) == "string" and name:sub(1, 12) ~= "Red factory "
end

function outposts.buildingAlive(name)
  if type(name) ~= "string" or name == "" then return false end
  if CTD.dcs.groupAliveCount then return CTD.dcs.groupAliveCount(name) > 0 end
  return CTD.dcs.unitExists and CTD.dcs.unitExists(name) or false
end

function outposts.structureAlive(s)
  if not s then return false end
  if s.kind == "unit" then return outposts.buildingAlive(s.name) end
  return CTD.dcs.isStaticAlive(s.name)
end

function outposts.noteBuilt(o)
  for _, s in ipairs(o.statics or {}) do
    if outposts.structureAlive(s) then
      outpostState(o.name).built = true
      return true
    end
  end
  if outposts.buildingAlive("Red outpost " .. o.label) or outposts.buildingAlive("Red outpost " .. o.label .. " b") then
    outpostState(o.name).built = true
    return true
  end
  return false
end

-- A building that never appeared does not start the capture clock.
-- The road outpost is a unit, so a restart can have an empty static list and a living building.
function outposts.allStaticsDead(o)
  if outposts.noteBuilt(o) then return false end
  return outpostState(o.name).built == true
end

function outposts.trackBuilding(o)
  for _, name in ipairs({ "Red outpost " .. o.label, "Red outpost " .. o.label .. " b" }) do
    if outposts.buildingAlive(name) then
      local known = false
      for _, s in ipairs(o.statics or {}) do
        if s.name == name then known = true end
      end
      if not known then
        o.statics[#o.statics + 1] = { name = name, kind = "unit", typeName = cfg().structureType or "outpost", point = o.point }
      end
      outposts.staticOwner[name] = o
      outposts.staticOwner[name .. "-01"] = o
      outpostState(o.name).built = true
      return
    end
  end
end

function outposts.outpostForBuilding(event)
  local function match(name)
    if type(name) ~= "string" then return nil end
    if outposts.staticOwner[name] and (name:find("Red outpost ", 1, true) and not name:find(" #", 1, true)) then
      return outposts.staticOwner[name]
    end
    local base = name:gsub("%-%d%d$", "")
    for _, o in ipairs(outposts.list) do
      local exact = "Red outpost " .. o.label
      if name == exact or base == exact or name == exact .. " b" or base == exact .. " b" then return o end
    end
    return nil
  end
  local o = match(event.initiatorName) or match(event.groupName)
  if o then return o end
  if event.initiatorType == "outpost" and event.pos then
    local point = util.toVec2(event.pos)
    local best, bestD
    for _, candidate in ipairs(outposts.list) do
      local radius = candidate.radius or candidate.zoneRadius or 0
      local d = util.distance(point, candidate.point)
      if radius > 0 and d <= radius and (not bestD or d < bestD) then best, bestD = candidate, d end
    end
    return best
  end
end

function outposts.setColor(o, color)
  if o.color == color then return end
  o.color = color
  local c = COLORS[color] or COLORS.neutral
  local title = color == "blue" and "Blue" or (color == "red" and "Red" or "Neutral")
  CTD.dcs.drawCircle("outpost-" .. o.name, "all", o.point, cfg().contestedRadius, c.line, c.fill,
    title .. " outpost " .. o.label)
end

function outposts.markDestroyed(o)
  local st = outpostState(o.name)
  if st.status ~= "intact" then return end
  st.status = "contested"
  o.color = nil
  o.timerEndsAt = CTD.dcs.now() + (cfg().holdSeconds or 120)
  o.flashMinute = nil
  outposts.setColor(o, outposts.evaluateColor(o))
  if CTD.redair then CTD.redair.respondToOutpostLoss(o.point) end
  CTD.dcs.notify("outpost_destroyed", { outpost = o.label })
  outposts.requestColumn(o)
end

function outposts.evaluateColor(o)
  local radius = cfg().contestedRadius
  local red = #CTD.dcs.groundUnitsInRadius("red", o.point, radius)
  local blue = #CTD.dcs.groundUnitsInRadius("blue", o.point, radius)
  if blue > red then return "blue" end
  if red > blue then return "red" end
  return "neutral"
end

function outposts.rebuild(o)
  local st = outpostState(o.name)
  st.status = "intact"
  o.color = nil
  o.timerEndsAt = nil
  for _, s in ipairs(o.statics) do
    if s.kind == "unit" and CTD.dcs.spawnGround then
      CTD.dcs.spawnGround(s.name, s.typeName or "outpost", s.point or o.point, "red")
    else
      CTD.dcs.respawnStatic(s)
    end
  end
  CTD.dcs.removeDrawing("outpost-" .. o.name)
  CTD.dcs.message("all", string.format("Outpost in %s was recaptured", outposts.grid(o)), 20)
end

function outposts.resolve(o)
  local st = outpostState(o.name)
  if o.color == "blue" then
    st.status = "captured"
    o.timerEndsAt = nil
    outposts.drawCaptured(o)
    CTD.dcs.message("all", string.format("Outpost in %s was destroyed", outposts.grid(o)), 20)
    CTD.dcs.notify("outpost_captured", { outpost = o.label })
  else
    outposts.rebuild(o)
  end
end

function outposts.tick()
  outposts.remember()
  local now = CTD.dcs.now()
  for _, o in ipairs(outposts.list) do
    local status = outposts.status(o)
    if status == "intact" and outposts.allStaticsDead(o) then
      outposts.markDestroyed(o)
    elseif status == "contested" then
      outposts.setColor(o, outposts.evaluateColor(o))
      if o.timerEndsAt and now >= o.timerEndsAt then outposts.resolve(o) end
    end
  end
end

function outposts.countdown()
  local now = CTD.dcs.now()
  local lines = {}
  for _, o in ipairs(outposts.list) do
    if outposts.status(o) == "contested" and o.timerEndsAt and o.timerEndsAt > now then
      local mins = math.ceil((o.timerEndsAt - now) / 60)
      if mins >= 1 and o.flashMinute ~= mins then
        o.flashMinute = mins
        local word = mins == 1 and "minute" or "minutes"
        lines[#lines + 1] = string.format("Outpost %s  %d %s", outposts.grid(o), mins, word)
      end
    end
  end
  if #lines > 0 and CTD.dcs.message then
    CTD.dcs.message("all", table.concat(lines, "\n"), 15)
  end
end

-- Dead units often have no position left. The spawn name still says which outpost they belonged to.
function outposts.namedOutpost(name)
  if type(name) ~= "string" then return nil end
  local best
  for _, o in ipairs(outposts.list) do
    local exact = "Red outpost " .. o.label
    local owned = name == exact or name:sub(1, #exact + 1) == exact .. " " or name:sub(1, #exact + 1) == exact .. "#"
    if owned and (not best or #o.label > #best.label) then best = o end
  end
  return best
end

function outposts.suppress(name)
  if type(name) ~= "string" or name == "" then return end
  outposts.suppressed = outposts.suppressed or {}
  outposts.suppressed[name] = true
end

function outposts.suppressedLoss(name)
  if type(name) ~= "string" or not outposts.suppressed then return false end
  if outposts.suppressed[name] then return true end
  for kept, _ in pairs(outposts.suppressed) do
    if name:sub(1, #kept + 1) == kept .. "-" then return true end
  end
  return false
end

local function living(name)
  if CTD.dcs.unitExists and CTD.dcs.unitExists(name) then return true end
  return CTD.dcs.groupAliveCount and CTD.dcs.groupAliveCount(name) > 0
end

function outposts.zoneAt(point)
  if not point then return nil end
  local best, bestD
  for _, o in ipairs(outposts.list) do
    local radius = o.radius or o.zoneRadius or 0
    if radius > 0 then
      local d = util.distance(point, o.point)
      if d <= radius and (not bestD or d < bestD) then best, bestD = o, d end
    end
  end
  return best
end

-- One convoy per outpost for the life of the campaign. Recapture and a restart do not reset it.
function outposts.requestColumn(o)
  if not o or outposts.status(o) == "captured" then return end
  local st = outpostState(o.name)
  if st.columnSent or not CTD.factories or not CTD.factories.reliefColumn then return end
  if CTD.factories.reliefColumn(o) > 0 then st.columnSent = true end
end

local function factoryUnit(name)
  return type(name) == "string" and name:sub(1, 12) == "Red factory "
end

local function reliefUnit(name)
  if type(name) ~= "string" then return false end
  return name:sub(1, 7) == "Relief " or name:sub(1, 7) == "Column "
end

-- Dead units in DCS usually cannot be asked where they were. Remember who was standing
-- inside each outpost while they were still alive. A reroll also marks old groups as removed,
-- then addGroup can hand those same groups back, so a later player kill must still count.
function outposts.remember()
  if not CTD.dcs.groundUnitsInRadius then return end
  outposts.unitZone = outposts.unitZone or {}
  for _, o in ipairs(outposts.list) do
    local radius = o.radius or o.zoneRadius or 0
    if radius > 0 then
      for _, unit in ipairs(CTD.dcs.groundUnitsInRadius("red", o.point, radius) or {}) do
        local name = unit.name
        if type(name) == "string" and name ~= "" and not factoryUnit(name) and not reliefUnit(name) then
          outposts.unitZone[name] = o.name
        end
      end
    end
  end
end

function outposts.remembered(name)
  if type(name) ~= "string" or not outposts.unitZone then return nil end
  local zone = outposts.unitZone[name]
  if not zone then return nil end
  for _, o in ipairs(outposts.list) do
    if o.name == zone then return o end
  end
end

function outposts.respondToLoss(event)
  if outposts.quiet then return end
  local name, side, category, pos, groupName
  if event.id == "kill" then
    name, side, category, pos, groupName = event.targetName, event.targetCoalition, event.targetCategory, event.targetPos, event.targetGroupName
  elseif event.id == "dead" then
    name, side, category, pos, groupName = event.initiatorName, event.initiatorCoalition, event.initiatorCategory, event.pos, event.groupName
  else
    return
  end
  local remembered = outposts.remembered(name) or outposts.remembered(groupName)
  if not remembered and (outposts.suppressedLoss(name) or outposts.suppressedLoss(groupName)) then return end
  if factoryUnit(name) or factoryUnit(groupName) or reliefUnit(name) or reliefUnit(groupName) then return end
  if side and side ~= "red" then return end
  if category and category ~= "ground" and category ~= "structure" and category ~= "static" then return end
  local named = outposts.namedOutpost(name) or outposts.namedOutpost(groupName)
  local o = remembered or named or outposts.zoneAt(pos)
  if not o and not side then return end
  outposts.requestColumn(o)
end

function outposts.onDead(event)
  if not outposts.suppressedLoss(event.initiatorName) then
    local listed = event.initiatorName and outposts.staticOwner[event.initiatorName]
    local building = outposts.outpostForBuilding(event)
    local o = building or listed
    if o and outposts.status(o) == "intact" then
      if event.initiatorType == "outpost" and building then
        outpostState(o.name).built = true
        outposts.markDestroyed(o)
      elseif outposts.allStaticsDead(o) then
        outposts.markDestroyed(o)
      end
    end
  end
  if type(event.initiatorName) == "string" and event.initiatorName:sub(1, 10) == "Roadblock " then
    outposts.tickRoadblocks()
  end
end

local function roadblockState(name)
  CTD.state.roadblocks = CTD.state.roadblocks or {}
  CTD.state.roadblocks[name] = CTD.state.roadblocks[name] or {}
  return CTD.state.roadblocks[name]
end

-- Face the nearest blue FARP. That is the direction blue ground is driving from. 0 is north.
local function approachDegrees(point)
  local prefix = CTD.config.prefixes.farp
  local best, bestDist
  if prefix then
    for _, zone in ipairs(CTD.dcs.zonesWithPrefix(prefix)) do
      local d = util.distance(point, zone.point)
      if not bestDist or d < bestDist then best, bestDist = zone, d end
    end
  end
  local bearing
  if best then
    local from, to = util.toVec2(point), util.toVec2(best.point)
    bearing = math.atan2(to.y - from.y, to.x - from.x)
  else
    bearing = -math.pi / 2
  end
  return math.floor((math.deg(bearing) % 360) + 0.5) % 360
end

local function mixedTemplates(pool, n)
  return util.mixTemplates(pool, n)
end

-- Points spread across the circle the editor drew. A larger zone puts the vehicles farther apart.
local function roadblockPoints(center, radius, n)
  radius = math.max(tonumber(radius) or 0, 40)
  local reach = radius * 0.92
  local spacing = math.max(25, radius * math.sqrt(math.pi / math.max(n, 1)) * 0.75)
  local points = {}
  local function farEnough(spot, gap)
    for _, p in ipairs(points) do
      if util.distance(spot, p) < gap then return false end
    end
    return true
  end
  local gap = spacing
  local guard = 0
  while #points < n and guard < 8 do
    guard = guard + 1
    local tries = 0
    while #points < n and tries < n * 50 do
      tries = tries + 1
      local spot = util.randomPointInCircle(center, reach)
      if farEnough(spot, gap) then points[#points + 1] = spot end
    end
    gap = gap * 0.65
  end
  while #points < n do
    points[#points + 1] = util.randomPointInCircle(center, reach)
  end
  return points
end

-- The area of operation does not spawn units by itself. Any CTD_ROADBLOCK_ zone, including one pasted in the editor, is a block.
function outposts.seedRoadblocks()
  outposts.roadblocks = {}
  local prefix = CTD.config.prefixes.roadblock
  if not prefix then return end
  local pool = cfg().roadblockTemplates
  if not pool or #pool == 0 then return end
  for _, zone in ipairs(CTD.dcs.zonesWithPrefix(prefix)) do
    local st = roadblockState(zone.name)
    local label = zone.name:sub(#prefix + 1)
    local rb = { name = zone.name, point = zone.point, radius = zone.radius or 0, groups = {} }
    local existing = CTD.dcs.groupNamesWithPrefix and CTD.dcs.groupNamesWithPrefix("Roadblock " .. label .. " ") or {}
    local roll = cfg().roadblockRoll or 0
    if (st.roll or 0) ~= roll then
      for _, name in ipairs(existing) do
        outposts.suppress(name)
        if CTD.dcs.destroyGroup then CTD.dcs.destroyGroup(name) end
        if CTD.dcs.removeDrawing then CTD.dcs.removeDrawing("rb-unit-" .. name) end
      end
      existing = {}
      st.cleared = nil
      st.persistent = nil
      st.seeded = nil
      st.roll = roll
      util.log("roadblock %s rerolled", label)
    end
    -- The first roll is the block. After that the hook's unit snapshot is the list, including which vehicles are gone.
    if st.cleared or st.persistent or #existing > 0 then
      st.persistent = true
      st.seeded = true
      for _, name in ipairs(existing) do rb.groups[#rb.groups + 1] = name end
    elseif not st.cleared then
      local lo = cfg().roadblockMin or 4
      local hi = cfg().roadblockMax or 12
      if lo > hi then lo, hi = hi, lo end
      local n = lo == hi and lo or math.random(lo, hi)
      local templates = mixedTemplates(pool, n)
      local facing = approachDegrees(zone.point)
      local spots = roadblockPoints(zone.point, zone.radius, n)
      for i, template in ipairs(templates) do
        local spot = spots[i]
        -- A unique name. Reusing one alias made MOOSE hold a group that was already gone.
        local name = CTD.dcs.spawnGroup(template, spot, string.format("Roadblock %s %d", label, i), facing)
        if name then
          rb.groups[#rb.groups + 1] = name
          if CTD.dcs.drawLabel then
            CTD.dcs.drawLabel("rb-unit-" .. name, "all", spot, label .. " " .. template:gsub("^CTD_TPL_RED_", ""), 14, nil, { 1, 0.45, 0.35, 1 })
          end
        end
      end
      st.seeded = #rb.groups > 0
      st.persistent = st.seeded
    end
    if CTD.dcs.drawCircle then
      CTD.dcs.drawCircle("rb-zone-" .. zone.name, "all", zone.point, zone.radius or 200,
        { 1, 0, 0, 1 }, { 1, 0, 0, 0.25 }, "Roadblock " .. label)
    end
    outposts.roadblocks[#outposts.roadblocks + 1] = rb
  end
  util.log("roadblocks: %d zones", #outposts.roadblocks)
end

local function roadblockGrid(rb)
  local grid = CTD.dcs.mgrsGrid and CTD.dcs.mgrsGrid(rb.point) or nil
  if type(grid) == "string" and grid ~= "" then return grid end
  local prefix = CTD.config.prefixes.roadblock or ""
  return rb.name:sub(#prefix + 1)
end

function outposts.tickRoadblocks()
  for _, rb in ipairs(outposts.roadblocks or {}) do
    local st = roadblockState(rb.name)
    if st.seeded and not st.cleared and #rb.groups > 0 then
      local alive = false
      for _, name in ipairs(rb.groups) do
        if CTD.dcs.groupAliveCount(name) > 0 then alive = true end
      end
      if not alive then
        st.cleared = true
        if CTD.dcs.message then
          CTD.dcs.message("all", string.format("Roadblock in %s was destroyed", roadblockGrid(rb)), 20)
        end
      end
    end
  end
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

function outposts.seed()
  local pool = cfg().roadblockTemplates
  if not pool or #pool == 0 or not CTD.dcs.spawnGround or not CTD.dcs.spawnGroup then return end
  local n = cfg().seedVehicles or 8
  local reach = cfg().seedRadius or 500
  local keepout = cfg().seedKeepout or 130
  for _, o in ipairs(outposts.list) do
    local st = outpostState(o.name)
    if outposts.status(o) == "intact" and (st.forceFill or not outposts.noteBuilt(o)) then
      local prefix = "Red outpost " .. o.label .. " #"
      local existing = CTD.dcs.groupNamesWithPrefix and CTD.dcs.groupNamesWithPrefix(prefix) or {}
      local uname = "Red outpost " .. o.label
      local buildingAlive = living(uname)
      if (st.forceFill or not buildingAlive) and CTD.dcs.destroyGroup then
        for _, name in ipairs(existing) do
          if name ~= uname then
            outposts.suppress(name)
            CTD.dcs.destroyGroup(name)
          end
        end
        existing = {}
      end
      st.forceFill = nil
      local info = uname
      if not buildingAlive then
        info = CTD.dcs.spawnGround and CTD.dcs.spawnGround(uname, cfg().structureType or "outpost", o.point, "red")
        if not info or not living(info) then
          info = CTD.dcs.spawnGround and CTD.dcs.spawnGround(uname .. " b", cfg().structureType or "outpost", o.point, "red")
        end
        if not info or not living(info) then info = nil end
      end
      if not info then util.log("outpost %s road outpost did not spawn", o.label) end
      o.statics = info and { { name = info, kind = "unit", typeName = cfg().structureType or "outpost", point = o.point } } or {}
      if info then outposts.staticOwner[info] = o end
      st.built = info and true or nil
      local alive = 0
      for _, name in ipairs(existing) do
        if not CTD.dcs.groupAliveCount or CTD.dcs.groupAliveCount(name) > 0 then alive = alive + 1 end
      end
      local spawned = alive
      if alive < n then
        local facing = approachDegrees(o.point)
        local zoneReach = math.min(reach, math.max(o.radius or reach, keepout + 40))
        local spots = clusterPoints(o.point, zoneReach, n, keepout)
        local placed = { util.toVec2(o.point) }
        local picks = util.mixTemplates(pool, n)
        spawned = 0
        for i = 1, n do
          local template = picks[i]
          local spot = spots[i]
          if spot and CTD.dcs.inWater and CTD.dcs.inWater(spot) and CTD.factories and CTD.factories.drySpot then
            spot = CTD.factories.drySpot(spot, o.point, o.point, placed)
          elseif spot then
            placed[#placed + 1] = util.toVec2(spot)
          end
          if spot then
            local name = CTD.dcs.spawnGroup(template, spot, string.format("Red outpost %s #%d", o.label, i), facing, nil, false, "Ground Nothing")
            if name then spawned = spawned + 1 end
          end
        end
      end
      if info or spawned > 0 then
        st.seeded = true
        st.layout = (CTD.config.factory and CTD.config.factory.layout) or 4
      end
      util.log("outpost %s seeded %d vehicles and the road outpost", o.label, spawned)
    end
  end
end

-- "Relief 1 1#004" belongs to outpost 1. "Relief 1-1 1#004" does not.
local function columnFor(name, label)
  if type(name) ~= "string" or type(label) ~= "string" then return false end
  for _, prefix in ipairs({ "Column ", "Relief " }) do
    local stem = prefix .. label
    if name == stem or name:sub(1, #stem + 1) == stem .. "#" or name:sub(1, #stem + 1) == stem .. " " then
      return true
    end
  end
  return false
end

local function outpostOwned(name, label)
  local exact = "Red outpost " .. label
  if name == exact then return true end
  if name:sub(1, #exact + 2) == exact .. " #" then return true end
  if name:sub(1, #exact + 1) == exact .. "#" then return true end
  return false
end

function outposts.needsReroll(o)
  local st = outpostState(o.name)
  local layout = (CTD.config.factory and CTD.config.factory.layout) or 4
  if st.layout == layout then return false end
  if st.seeded then return true end
  if not CTD.dcs.groupNamesWithPrefix then return false end
  for _, name in ipairs(CTD.dcs.groupNamesWithPrefix("Red outpost " .. o.label)) do
    if outpostOwned(name, o.label) then return true end
  end
  return false
end

-- One launch replaces an older script fill, including an outpost that was already captured.
function outposts.reroll()
  if not CTD.dcs.destroyGroup then return end
  for _, o in ipairs(outposts.list) do
    local st = outpostState(o.name)
    if outposts.needsReroll(o) then
      if CTD.dcs.groupNamesWithPrefix then
        local building = "Red outpost " .. o.label
        for _, name in ipairs(CTD.dcs.groupNamesWithPrefix("Red outpost " .. o.label)) do
          if name ~= building and outpostOwned(name, o.label) then
            outposts.suppress(name)
            CTD.dcs.destroyGroup(name)
          end
        end
      end
      if CTD.dcs.removeDrawing then
        CTD.dcs.removeDrawing("outpost-" .. o.name)
        CTD.dcs.removeDrawing("outpost-lost-" .. o.name)
      end
      o.statics = {}
      st.seeded = nil
      st.built = nil
      st.columnSent = nil
      if CTD.dcs.groupNamesWithPrefix and CTD.dcs.destroyGroup then
        for _, prefix in ipairs({ "Column ", "Relief " }) do
          for _, name in ipairs(CTD.dcs.groupNamesWithPrefix(prefix)) do
            if columnFor(name, o.label) then
              CTD.dcs.destroyGroup(name)
              if CTD.state.routes then CTD.state.routes[name] = nil end
            end
          end
        end
      end
      st.forceFill = true
      st.status = "intact"
      o.color = nil
      o.timerEndsAt = nil
      util.log("outpost %s rerolled", o.label)
    end
  end
end

function outposts.start()
  outposts.quiet = true
  outposts.discover()
  outposts.reroll()
  outposts.applySavedState()
  outposts.seed()
  outposts.seedRoadblocks()
  CTD.events.on("dead", outposts.onDead)
  CTD.events.on("dead", outposts.respondToLoss)
  CTD.events.on("kill", outposts.respondToLoss)
  CTD.every(cfg().evaluateInterval, outposts.tick, 15)
  CTD.every(5, outposts.remember, 5)
  CTD.every(1, outposts.countdown, 1)
  CTD.every(cfg().evaluateInterval, outposts.tickRoadblocks, 20)
  outposts.quiet = false
end

return outposts
