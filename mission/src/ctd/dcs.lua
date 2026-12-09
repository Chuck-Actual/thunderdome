CTD = CTD or {}

local util = CTD.util

-- The only module that talks to the DCS scripting API and MOOSE directly.
-- Game logic calls CTD.dcs.*; the test suite swaps this table for a fake.
local dcs = { spawners = {}, drawIds = {}, nextDrawId = 70000 }
CTD.dcs = dcs

local SIDES = { [0] = "neutral", [1] = "red", [2] = "blue" }
local SIDE_IDS = { neutral = 0, red = 1, blue = 2, all = -1 }

local function vec3(p, alt)
  local v = util.toVec2(p)
  return { x = v.x, y = alt or land.getHeight({ x = v.x, y = v.y }), z = v.y }
end

-- Time, files ------------------------------------------------------------------

function dcs.now() return timer.getTime() end
function dcs.absTime() return timer.getAbsTime() end
function dcs.filesEnabled() return io ~= nil and lfs ~= nil and os ~= nil end
function dcs.wallclock()
  if os then return os.time() end
  return math.floor(timer.getAbsTime())
end
function dcs.theatre() return env.mission and env.mission.theatre or "Unknown" end

function dcs.schedule(fn, delay)
  timer.scheduleFunction(function(_, t)
    local nextAt = fn()
    return nextAt
  end, nil, timer.getTime() + delay)
end

function dcs.saveDir()
  if not dcs.filesEnabled() then return nil end
  local dir = lfs.writedir() .. CTD.config.saveFolder
  lfs.mkdir(dir)
  return dir
end

function dcs.savePath(file)
  local dir = dcs.saveDir()
  if not dir then return nil end
  return dir .. "\\" .. file
end

function dcs.readFile(path)
  if not path or not io then return nil end
  local f = io.open(path, "r")
  if not f then return nil end
  local s = f:read("*a")
  f:close()
  return s
end

function dcs.writeFile(path, contents)
  if not path or not io then return false end
  local tmp = path .. ".tmp"
  local f = io.open(tmp, "w")
  if not f then return false end
  f:write(contents)
  f:close()
  os.remove(path)
  return os.rename(tmp, path) ~= nil
end

function dcs.notify(kind, data)
  local path = dcs.savePath("events.jsonl")
  if not path then return end
  local f = io.open(path, "a")
  if not f then return end
  f:write(util.toJSON({ t = os.time(), kind = kind, data = data }), "\n")
  f:close()
end

-- Events -----------------------------------------------------------------------

local EVENT_NAMES = {
  [world.event.S_EVENT_BIRTH] = "birth",
  [world.event.S_EVENT_DEAD] = "dead",
  [world.event.S_EVENT_UNIT_LOST] = "dead",
  [world.event.S_EVENT_PILOT_DEAD] = "pilotDead",
  [world.event.S_EVENT_EJECTION] = "ejection",
  [world.event.S_EVENT_CRASH] = "crash",
  [world.event.S_EVENT_PLAYER_LEAVE_UNIT] = "playerLeave",
  [world.event.S_EVENT_KILL] = "kill",
  [world.event.S_EVENT_SHOT] = "shot",
  [world.event.S_EVENT_LAND] = "land",
  [world.event.S_EVENT_MARK_ADDED] = "markAdded",
  [world.event.S_EVENT_MARK_CHANGE] = "markChanged",
  [world.event.S_EVENT_MARK_REMOVED] = "markRemoved",
}

local UNIT_CATEGORIES = { [0] = "plane", [1] = "helicopter", [2] = "ground", [3] = "ship", [4] = "structure" }

local function describe(obj)
  if not obj or not obj.isExist or not obj:isExist() then return nil end
  local info = { name = obj:getName(), typeName = obj:getTypeName(), coalition = SIDES[obj:getCoalition()] }
  local cat = Object.getCategory(obj)
  if cat == Object.Category.UNIT then
    info.category = UNIT_CATEGORIES[obj:getDesc().category]
    info.playerName = obj.getPlayerName and obj:getPlayerName() or nil
    local g = obj:getGroup()
    info.groupName = g and g:getName()
    info.groupId = g and g:getID()
    info.inAir = obj:inAir()
  elseif cat == Object.Category.STATIC then
    info.category = "static"
  end
  local ok, p = pcall(obj.getPoint, obj)
  if ok and p then info.pos = p end
  return info
end

function dcs.normalize(event)
  local id = EVENT_NAMES[event.id]
  if not id then return nil end
  local e = { id = id, time = event.time }
  local ok, init = pcall(describe, event.initiator)
  init = ok and init or nil
  if init then
    e.initiatorName, e.initiatorType, e.initiatorCoalition = init.name, init.typeName, init.coalition
    e.initiatorCategory, e.playerName, e.groupId, e.groupName = init.category, init.playerName, init.groupId, init.groupName
    e.pos, e.initiatorPos, e.onGround = init.pos, init.pos, init.inAir == false
  elseif event.initiator and event.initiator.getName then
    local okName, name = pcall(event.initiator.getName, event.initiator)
    if okName then e.initiatorName = name end
  end
  if (id == "dead" or id == "crash") and not e.pos and event.initiator and event.initiator.getPoint then
    local okPoint, point = pcall(event.initiator.getPoint, event.initiator)
    if okPoint and point then e.pos = point end
  end
  if id == "kill" then
    local okT, target = pcall(describe, event.target)
    if okT and target then
      e.targetName, e.targetType, e.targetCoalition, e.targetCategory = target.name, target.typeName, target.coalition, target.category
      e.targetPos, e.targetGroupName = target.pos, target.groupName
      e.targetIsCsarPilot = CTD.csar and CTD.csar.isDownedPilot and CTD.csar.isDownedPilot(target.groupName) or false
    end
  elseif id == "shot" then
    e.weapon = event.weapon
  elseif id == "land" and event.place then
    local okP, placeName = pcall(event.place.getName, event.place)
    if okP then e.place = placeName end
    local okD, desc = pcall(event.place.getDesc, event.place)
    if okD and desc then
      e.placeKind = ({ [0] = "airdrome", [1] = "helipad", [2] = "ship" })[desc.category]
    end
  elseif id == "markAdded" or id == "markChanged" or id == "markRemoved" then
    e.text, e.pos, e.markId, e.coalition = event.text, event.pos, event.idx, SIDES[event.coalition] or "all"
  end
  return e
end

function dcs.installEventHandler(dispatch)
  world.addEventHandler({
    onEvent = function(_, event)
      local ok, e = pcall(dcs.normalize, event)
      if ok and e then dispatch(e) end
    end,
  })
end

-- Zones and statics -------------------------------------------------------------

function dcs.zonesWithPrefix(prefix)
  local out = {}
  for _, z in ipairs(env.mission.triggers.zones or {}) do
    if util.startsWith(z.name, prefix) then
      table.insert(out, { name = z.name, point = { x = z.x, y = z.y }, radius = z.radius or 0 })
    end
  end
  table.sort(out, function(a, b) return a.name < b.name end)
  return out
end

function dcs.zoneProperty(zoneName, key)
  for _, z in ipairs(env.mission.triggers.zones or {}) do
    if z.name == zoneName then
      for _, prop in pairs(z.properties or {}) do
        if type(prop) == "table" and prop.key == key then return prop.value end
      end
      return nil
    end
  end
  return nil
end

function dcs.zoneExists(name)
  return trigger.misc.getZone(name) ~= nil or Group.getByName(name) ~= nil
end

function dcs.nearestZone(prefix, point)
  local best, bestDist
  for _, z in ipairs(dcs.zonesWithPrefix(prefix)) do
    local d = util.distance(z.point, point)
    if not bestDist or d < bestDist then best, bestDist = z, d end
  end
  return best
end

function dcs.staticObjects()
  local out = {}
  if not coalition or not coalition.getStaticObjects then return out end
  for _, side in ipairs({ coalition.side.BLUE, coalition.side.NEUTRAL, coalition.side.RED }) do
    local ok, list = pcall(coalition.getStaticObjects, side)
    if ok and list then
      for _, s in ipairs(list) do
        if s and s:isExist() then
          local p = s:getPoint()
          local desc = s.getDesc and s:getDesc() or nil
          table.insert(out, {
            name = s:getName(),
            typeName = s:getTypeName(),
            display = desc and (desc.displayName or desc.typeName) or "",
            side = SIDES[side],
            x = p.x,
            y = p.z,
          })
        end
      end
    end
  end
  return out
end

function dcs.staticsInZone(zone, side)
  local out = {}
  local radius = zone.radius > 0 and zone.radius or 500
  for _, s in ipairs(coalition.getStaticObjects(SIDE_IDS[side])) do
    local p = s:getPoint()
    if util.distance(p, zone.point) <= radius then
      local tpl = _DATABASE and _DATABASE.GetStaticUnitTemplate and _DATABASE:GetStaticUnitTemplate(s:getName())
      table.insert(out, {
        name = s:getName(),
        country = s:getCountry(),
        data = tpl and UTILS.DeepCopy(tpl) or { type = s:getTypeName(), x = p.x, y = p.z, heading = 0 },
      })
    end
  end
  return out
end

function dcs.isStaticAlive(name)
  local s = StaticObject.getByName(name)
  return s ~= nil and s:isExist() and s:getLife() > 0
end

function dcs.respawnStatic(info)
  local data = UTILS.DeepCopy(info.data)
  data.name = info.name
  data.dead = false
  data.unitId = nil
  coalition.addStaticObject(info.country, data)
end

function dcs.destroyStatic(name)
  local s = StaticObject.getByName(name)
  if s and s:isExist() then s:destroy() end
end

-- Units and groups ---------------------------------------------------------------

local function unitInfo(u)
  local p = u:getPoint()
  return {
    name = u:getName(),
    typeName = u:getTypeName(),
    pos = { x = p.x, y = p.z },
    pos3 = { x = p.x, y = p.y + 2, z = p.z },
    isAA = u:hasAttribute("Air Defence"),
  }
end

function dcs.isPrisoner(name)
  return type(name) == "string" and name:sub(1, 13) == "CTD Prisoner "
end

local function collect(side, point, radius, groundOnly)
  local out = {}
  local sideId = SIDE_IDS[side]
  if not point then
    local cats = groundOnly and { Group.Category.GROUND } or { Group.Category.GROUND, Group.Category.HELICOPTER, Group.Category.AIRPLANE }
    for _, cat in ipairs(cats) do
      for _, g in ipairs(coalition.getGroups(sideId, cat)) do
        for _, u in ipairs(g:getUnits()) do
          if u:isExist() and u:getLife() > 0 and not dcs.isPrisoner(u:getName()) then table.insert(out, unitInfo(u)) end
        end
      end
    end
    return out
  end
  local volume = { id = world.VolumeType.SPHERE, params = { point = vec3(point), radius = radius } }
  world.searchObjects(Object.Category.UNIT, volume, function(u)
    if u:getCoalition() == sideId and u:getLife() > 0 and not dcs.isPrisoner(u:getName()) then
      local cat = u:getDesc().category
      if not groundOnly or cat == Unit.Category.GROUND_UNIT then table.insert(out, unitInfo(u)) end
    end
    return true
  end)
  return out
end

function dcs.groundUnitsInRadius(side, point, radius) return collect(side, point, radius, true) end
function dcs.unitsInRadius(side, point, radius) return collect(side, point, radius, false) end

local function spawner(template, alias)
  local key = template .. "|" .. alias
  if not dcs.spawners[key] then
    if not GROUP:FindByName(template) then
      util.log("missing template group %s", template)
      return nil
    end
    dcs.spawners[key] = SPAWN:NewWithAlias(template, alias)
  end
  return dcs.spawners[key]
end

function dcs.spawnGroup(template, point, alias)
  local sp = spawner(template, alias)
  if not sp then return nil end
  local g = sp:SpawnFromVec2(util.toVec2(point))
  return g and g:GetName()
end

-- Template groups often hold two vehicles. A counted spawn keeps the first and removes the rest.
function dcs.trimToOneUnit(groupName)
  local g = Group.getByName(groupName)
  if not g or not g:isExist() then return end
  local units = g:getUnits() or {}
  for i = 2, #units do
    local u = units[i]
    if u and u:isExist() then u:destroy() end
  end
end

function dcs.firstUnitType(groupName)
  local g = Group.getByName(groupName)
  if not g or not g:isExist() then return nil end
  local u = g:getUnit(1)
  if u and u:isExist() then return u:getTypeName() end
  return nil
end

function dcs.spawnOne(template, point, alias)
  local name = dcs.spawnGroup(template, point, alias)
  if name then dcs.trimToOneUnit(name) end
  return name
end

local function airSpawn(template, alias, from, altitude)
  local sp = spawner(template, alias)
  if not sp then return nil end
  return sp:SpawnFromVec3(vec3(from, land.getHeight(util.toVec2(from)) + altitude))
end

function dcs.routeGroup(groupName, point, onRoad)
  local g = GROUP:FindByName(groupName)
  if not g or not g:IsAlive() then return end
  local to = COORDINATE:NewFromVec2(util.toVec2(point))
  if onRoad then g:RouteGroundOnRoad(to, 40, 1, "Off Road") else g:RouteGroundTo(to, 20, "Off Road", 1) end
end

function dcs.holdGroup(groupName)
  local g = GROUP:FindByName(groupName)
  if g and g:IsAlive() then g:SetTask(g:TaskHold(), 1) end
end

function dcs.groupAliveCount(groupName)
  local g = Group.getByName(groupName)
  if not g or not g:isExist() then return 0 end
  local n = 0
  for _, u in ipairs(g:getUnits()) do
    if u:isExist() and u:getLife() > 0 then n = n + 1 end
  end
  return n
end

function dcs.groupPosition(groupName)
  local g = Group.getByName(groupName)
  if not g or not g:isExist() then return nil end
  for _, u in ipairs(g:getUnits()) do
    if u:isExist() then return util.toVec2(u:getPoint()) end
  end
end

function dcs.groupLanded(groupName)
  local g = Group.getByName(groupName)
  if not g or not g:isExist() then return false end
  local u = g:getUnit(1)
  return u ~= nil and u:isExist() and not u:inAir()
end

function dcs.destroyGroup(groupName)
  local g = Group.getByName(groupName)
  if g and g:isExist() then g:destroy() end
end

function dcs.destroyUnit(unitName)
  local u = Unit.getByName(unitName)
  if u and u:isExist() then u:destroy() end
end

function dcs.destroyWeapon(weapon)
  if weapon and weapon.isExist and weapon:isExist() then weapon:destroy() end
end

local function redCountry()
  if country and country.id and country.id.RUSSIA then return country.id.RUSSIA end
  return 0
end

function dcs.spawnRedStatic(name, typeName, category, point)
  if dcs.objectExists(name) then return true end
  local vec = util.toVec2(point)
  local data = {
    name = name,
    type = typeName,
    category = category or "Fortifications",
    x = vec.x,
    y = vec.y,
    heading = 0,
    dead = false,
  }
  local ok = pcall(coalition.addStaticObject, redCountry(), data)
  return ok
end

-- A red pad the repair helicopter can lift from. Not a player dynamic-spawn slot.
function dcs.spawnRedFarp(name, point)
  if dcs.objectExists(name) then return true end
  local pad = COORDINATE:NewFromVec2(util.toVec2(point))
  local helipad = SPAWNSTATIC:NewFromType("FARP", "Heliports", redCountry())
  helipad:InitShape("FARPS")
  helipad:SpawnFromCoordinate(pad, 0, name)
  return true
end

-- On the pad, engines running. First waypoint lifts off hot. Second is a landing beside the factory.
function dcs.spawnHeloLanding(template, from, to, alias)
  local sp = spawner(template, alias)
  if not sp then return nil end
  local ground = land.getHeight(util.toVec2(from))
  local g = sp:SpawnFromVec3(vec3(from, ground))
  if not g then return nil end
  local beside = util.offset(to, math.pi / 2, 150)
  local route = {
    COORDINATE:NewFromVec2(util.toVec2(from)):SetAltitude(ground):WaypointAirTakeOffParkingHot("RADIO", 150),
    COORDINATE:NewFromVec2(beside):SetAltitude(ground):WaypointAirLanding(120, nil, nil, "Land"),
  }
  g:Route(route, 1)
  return g:GetName()
end

function dcs.spawnAttackHelo(template, from, target, alias)
  local g = airSpawn(template, alias, from, 100)
  if not g then return nil end
  local dest = COORDINATE:NewFromVec2(util.toVec2(target)):SetAltitude(100)
  local engage = g:EnRouteTaskEngageTargetsInZone(util.toVec2(target), 6000, { "Helicopters", "Ground Units" })
  g:Route({ dest:WaypointAirTurningPoint("RADIO", 250, { engage }, "Attack") }, 1)
  return g:GetName()
end

function dcs.spawnInterceptor(template, from, targetUnitName, alias)
  local target = Unit.getByName(targetUnitName)
  if not target then return nil end
  local g = airSpawn(template, alias, from, 6000)
  if not g then return nil end
  local dest = COORDINATE:NewFromVec3(target:getPoint()):SetAltitude(6000)
  local engage = g:EnRouteTaskEngageTargets(60000, { "Planes" })
  g:Route({ dest:WaypointAirTurningPoint("BARO", 900, { engage }, "Intercept") }, 1)
  return g:GetName()
end

-- Players, airbases, sensors -------------------------------------------------------

function dcs.players()
  local out = {}
  for _, side in ipairs({ 1, 2 }) do
    for _, u in ipairs(coalition.getPlayers(side)) do
      if u:isExist() then
        local p = u:getPoint()
        local pos = u:getPosition()
        table.insert(out, {
          name = u:getPlayerName(),
          unitName = u:getName(),
          typeName = u:getTypeName(),
          category = UNIT_CATEGORIES[u:getDesc().category],
          coalition = SIDES[side],
          pos = { x = p.x, y = p.z },
          pos3 = p,
          altitude = math.floor(p.y),
          heading = math.floor(math.deg(math.atan2(pos.x.z, pos.x.x)) % 360),
          onGround = not u:inAir(),
        })
      end
    end
  end
  return out
end

function dcs.redAircraft()
  local out = {}
  for _, cat in ipairs({ Group.Category.HELICOPTER, Group.Category.AIRPLANE }) do
    for _, g in ipairs(coalition.getGroups(1, cat)) do
      for _, u in ipairs(g:getUnits()) do
        if u:isExist() and u:inAir() then
          local t = u:getTypeName()
          local kind = cat == Group.Category.AIRPLANE and "fighter" or "helo"
          if t:find("Mi%-28") then kind = "havoc" elseif t:find("Mi%-26") then kind = "halo" end
          local p, pos = u:getPoint(), u:getPosition()
          table.insert(out, {
            kind = kind, typeName = t, pos = { x = p.x, y = p.z },
            heading = math.floor(math.deg(math.atan2(pos.x.z, pos.x.x)) % 360),
          })
        end
      end
    end
  end
  return out
end

local function longestRunway(airbase)
  if not airbase.getRunways then return 0 end
  local ok, runways = pcall(function() return airbase:getRunways() end)
  if not ok or type(runways) ~= "table" then return 0 end
  local longest = 0
  for _, runway in pairs(runways) do
    local len = runway.length or runway.Length or 0
    if type(len) == "number" and len > longest then longest = len end
  end
  return longest
end

function dcs.airbases()
  local out = {}
  for _, ab in ipairs(world.getAirbases()) do
    local p = ab:getPoint()
    local name = ab:getName()
    local kind = ({ [0] = "airdrome", [1] = "helipad", [2] = "ship" })[ab:getDesc().category] or "helipad"
    -- HS02 and the other helicopter pads are stored as airdromes, but they are not logistics airfields.
    local logistics = kind == "airdrome"
    local runway = longestRunway(ab)
    if runway > 0 and runway < 1000 then logistics = false end
    if string.match(name, "^HS%d") then logistics = false end
    table.insert(out, {
      name = name,
      point = { x = p.x, y = p.z },
      kind = kind,
      coalition = SIDES[ab:getCoalition()],
      logistics = logistics,
    })
  end
  return out
end

function dcs.nearBase(pos, radius)
  for _, ab in ipairs(dcs.airbases()) do
    if ab.coalition ~= "red" and util.distance(ab.point, pos) <= (ab.kind == "airdrome" and radius * 4 or radius) then return true end
  end
  for _, farp in pairs(CTD.state.farps) do
    if util.distance(farp, pos) <= radius then return true end
  end
  return false
end

function dcs.lineOfSight(a, b)
  local p = a.z and a or vec3(a, land.getHeight(util.toVec2(a)) + 2)
  local q = b.z and b or vec3(b, land.getHeight(util.toVec2(b)) + 2)
  return land.isVisible(p, q)
end

function dcs.toLatLon(point)
  local lat, lon = coord.LOtoLL(vec3(point, 0))
  return lat, lon
end

function dcs.mgrsGrid(point)
  if not coord or not coord.LOtoLL or not coord.LLtoMGRS or not point then return nil end
  local ok, lat, lon = pcall(coord.LOtoLL, vec3(point, 0))
  if not ok or not lat then return nil end
  local converted, mgrs = pcall(coord.LLtoMGRS, lat, lon)
  if not converted then return nil end
  return util.mgrsSquare(mgrs)
end

function dcs.marks()
  local out = {}
  for _, m in ipairs(world.getMarkPanels() or {}) do
    if m.text and m.text ~= "" and (m.coalition == -1 or m.coalition == 2) then
      table.insert(out, { text = m.text, pos = util.toVec2(m.pos) })
    end
  end
  return out
end

-- Effects, drawings, messages --------------------------------------------------------

function dcs.smoke(point, color)
  trigger.action.smoke(vec3(point), color)
end

function dcs.bigSmoke(point, _kind)
  local name = "rh-smoke-" .. math.random(1, 1e6)
  trigger.action.effectSmokeBig(vec3(point), 7, 0.6, name)
  CTD.after(600, function() trigger.action.effectSmokeStop(name) end)
end

function dcs.illumination(point, altitude)
  local ground = land.getHeight(util.toVec2(point))
  trigger.action.illuminationBomb(vec3(point, ground + altitude), 1000000)
end

function dcs.removeDrawing(id)
  local ids = dcs.drawIds[id]
  if not ids then return end
  for _, n in ipairs(ids) do trigger.action.removeMark(n) end
  dcs.drawIds[id] = nil
end

function dcs.drawLabel(id, side, point, text, fontSize, _markId, color)
  -- DCS will not show a mark id again after removeMark. Update the existing mark,
  -- and only create one with a fresh id.
  local ink = color or { 1, 1, 1, 1 }
  local ids = dcs.drawIds[id]
  local spot = vec3(util.toVec2(point))
  if ids and ids[1] and trigger.action.setMarkupText then
    trigger.action.setMarkupText(ids[1], text)
    if color and trigger.action.setMarkupColor then trigger.action.setMarkupColor(ids[1], ink) end
    if trigger.action.setMarkupPositionStart then trigger.action.setMarkupPositionStart(ids[1], spot) end
    return ids[1]
  end
  local textId = dcs.nextDrawId
  dcs.nextDrawId = dcs.nextDrawId + 1
  local sideId = SIDE_IDS[side] or -1
  trigger.action.textToAll(sideId, textId, spot, ink, { 0, 0, 0, 0.55 }, fontSize or 16, true, text)
  dcs.drawIds[id] = { textId }
  return textId
end

function dcs.drawCircle(id, side, point, radius, lineColor, fillColor, text)
  dcs.removeDrawing(id)
  local sideId = SIDE_IDS[side] or -1
  local circleId, textId = dcs.nextDrawId, dcs.nextDrawId + 1
  dcs.nextDrawId = dcs.nextDrawId + 2
  trigger.action.circleToAll(sideId, circleId, vec3(point), radius, lineColor, fillColor, 1, true, "")
  local ids = { circleId }
  if text then
    local labelPoint = { x = util.toVec2(point).x + radius * 0.7, y = util.toVec2(point).y }
    trigger.action.textToAll(sideId, textId, vec3(labelPoint), { 1, 1, 1, 1 }, { 0, 0, 0, 0.4 }, 12, true, text)
    table.insert(ids, textId)
  end
  dcs.drawIds[id] = ids
end

function dcs.message(side, text, duration)
  if side == "all" then
    trigger.action.outText(text, duration or 10)
  else
    trigger.action.outTextForCoalition(SIDE_IDS[side], text, duration or 10)
  end
end

function dcs.messageToUnit(unitName, text, duration)
  local u = Unit.getByName(unitName)
  if u and u:isExist() then
    trigger.action.outTextForUnit(u:getID(), text, duration or 10)
  end
end

-- Construction -------------------------------------------------------------------

function dcs.objectExists(name)
  if type(name) ~= "string" or name == "" then return false end
  local okG, g = pcall(Group.getByName, name)
  if okG and g and g.isExist and g:isExist() then return true end
  local okS, s = pcall(StaticObject.getByName, name)
  if okS and s and s.isExist and s:isExist() then return true end
  return false
end

local function headingOf(obj)
  local ok, pos = pcall(function() return obj:getPosition() end)
  if not ok or type(pos) ~= "table" or type(pos.x) ~= "table" then return 0 end
  local h = math.atan2(pos.x.z or 0, pos.x.x or 1)
  if h < 0 then h = h + math.pi * 2 end
  return h
end

local STATIC_KIND = {
  ["FARP"] = { category = "Heliports", shape = "FARPS", farp = true },
  ["FARP Tent"] = { category = "Fortifications", shape = "PalatkaB" },
  ["FARP Fuel Depot"] = { category = "Fortifications", shape = "GSM Rus" },
  ["FARP Ammo Dump Coating"] = { category = "Fortifications", shape = "SetkaKP" },
  ["Windsock"] = { category = "Fortifications", shape = "H-Windsock_RW" },
}

local function staticDetails(obj)
  local typeName = obj:getTypeName()
  local known = STATIC_KIND[typeName] or {}
  local category, shape = known.category, known.shape
  local tpl = _DATABASE and _DATABASE.GetStaticUnitTemplate and _DATABASE:GetStaticUnitTemplate(obj:getName())
  if type(tpl) == "table" then
    category = category or tpl.category
    shape = shape or tpl.shape_name
  end
  if not category then
    local lower = string.lower(typeName or "")
    if string.find(lower, "crate", 1, true) or string.find(lower, "cargo", 1, true) then category = "Cargos"
    else category = "Fortifications" end
  end
  return typeName, category, shape, known.farp == true
end

-- Ground groups, ships, and statics that are actually in the world right now.
function dcs.snapshotGround()
  if not coalition or not coalition.getGroups then return {} end
  local out = {}
  local function pushGroup(g, kind)
    if not g or not g:isExist() then return end
    local units = {}
    for _, u in ipairs(g:getUnits() or {}) do
      if u:isExist() and u:getLife() > 0 then
        if u.getPlayerName and u:getPlayerName() then return end
        local p = u:getPoint()
        units[#units + 1] = {
          name = u:getName(),
          type = u:getTypeName(),
          x = p.x,
          y = p.z,
          heading = headingOf(u),
          skill = "Average",
        }
      end
    end
    if #units == 0 then return end
    out[#out + 1] = {
      kind = kind,
      name = g:getName(),
      coalition = SIDES[g:getCoalition()] or "blue",
      country = g:getUnit(1) and g:getUnit(1):getCountry() or 2,
      x = units[1].x,
      y = units[1].y,
      heading = units[1].heading,
      units = units,
    }
  end
  for _, sideId in ipairs({ 0, 1, 2 }) do
    for _, g in ipairs(coalition.getGroups(sideId, Group.Category.GROUND) or {}) do
      pushGroup(g, "vehicle")
    end
    if Group.Category.SHIP then
      for _, g in ipairs(coalition.getGroups(sideId, Group.Category.SHIP) or {}) do
        pushGroup(g, "ship")
      end
    end
    for _, s in ipairs(coalition.getStaticObjects(sideId) or {}) do
      if s:isExist() and s:getLife() > 0 then
        local p = s:getPoint()
        local typeName, category, shape, farp = staticDetails(s)
        local entry = {
          kind = "static",
          name = s:getName(),
          coalition = SIDES[s:getCoalition()] or "blue",
          country = s:getCountry(),
          type = typeName,
          category = category,
          shape = shape,
          x = p.x,
          y = p.z,
          heading = headingOf(s),
        }
        if farp then
          entry.farp = true
          local saved = CTD.state and CTD.state.farps and CTD.state.farps[entry.name]
          entry.freq = saved and saved.freq or 127.5
        end
        out[#out + 1] = entry
      end
    end
  end
  return out
end

function dcs.groundRoster()
  local out = {}
  for _, obj in ipairs(dcs.snapshotGround()) do
    out[#out + 1] = { name = obj.name, x = obj.x, y = obj.y }
  end
  return out
end

function dcs.destroyNamed(name)
  local okG, g = pcall(Group.getByName, name)
  if okG and g and g:isExist() then g:destroy() return end
  local okS, s = pcall(StaticObject.getByName, name)
  if okS and s and s:isExist() then s:destroy() end
end

function dcs.spawnSnapshot(obj)
  if type(obj) ~= "table" or type(obj.name) ~= "string" then return false end
  if obj.kind == "static" then
    local data = {
      name = obj.name,
      type = obj.type or "FARP Tent",
      category = obj.category or "Fortifications",
      shape_name = obj.shape,
      x = obj.x or 0,
      y = obj.y or 0,
      heading = obj.heading or 0,
      dead = false,
    }
    if obj.farp then
      data.category = "Heliports"
      data.heliport_frequency = tostring(obj.freq or "127.5")
      data.heliport_modulation = 0
      data.heliport_callsign_id = 1
      data.dynamicSpawn = true
      -- The player picks the aircraft, the pylons, and hot or cold. Omitting this forces a cold start.
      data.allowHotStart = true
    end
    local ok = pcall(coalition.addStaticObject, obj.country or country.id.USA, data)
    return ok
  end
  local units = {}
  for i, unit in ipairs(obj.units or {}) do
    units[i] = {
      type = unit.type or obj.type or "Hummer",
      name = unit.name or obj.name,
      skill = "Average",
      x = unit.x or obj.x or 0,
      y = unit.y or obj.y or 0,
      heading = unit.heading or obj.heading or 0,
      playerCanDrive = false,
      transportable = { randomTransportable = false },
    }
  end
  if #units == 0 then return false end
  local groupData = {
    visible = true,
    task = "Ground Nothing",
    name = obj.name,
    x = obj.x or units[1].x,
    y = obj.y or units[1].y,
    route = { points = { { x = obj.x or units[1].x, y = obj.y or units[1].y, type = "Off Road", action = "Off Road", speed = 0 } } },
    units = units,
  }
  local category = obj.kind == "ship" and Group.Category.SHIP or Group.Category.GROUND
  local ok = pcall(coalition.addGroup, obj.country or country.id.USA, category, groupData)
  return ok
end

function dcs.spawnVehicle(name, typeName, point, headingDeg)
  local vec = util.toVec2(point)
  local heading = math.rad(headingDeg or 0)
  local groupData = {
    visible = false,
    hidden = false,
    task = "Ground Nothing",
    name = name,
    x = vec.x,
    y = vec.y,
    start_time = 0,
    route = { points = { { x = vec.x, y = vec.y, type = "Off Road", action = "Off Road", speed = 0 } } },
    units = {
      {
        type = typeName,
        name = name,
        skill = "Average",
        x = vec.x,
        y = vec.y,
        heading = heading,
        playerCanDrive = false,
        transportable = { randomTransportable = false },
      },
    },
  }
  return coalition.addGroup(country.id.USA, Group.Category.GROUND, groupData)
end

function dcs.spawnFarp(farp)
  local pad = COORDINATE:NewFromVec2(util.toVec2(farp))
  -- A pad restored from the editor copy is already there. Fill its warehouse instead of building a second one.
  if not dcs.objectExists(farp.name) then
    local helipad = SPAWNSTATIC:NewFromType("FARP", "Heliports", country.id.USA)
    helipad:InitShape("FARPS")
    -- Dynamic spawn on, and hot start is a choice in that menu. The warehouse is filled from the save.
    helipad:InitFARP(CALLSIGN.FARP.Berlin, farp.freq or 127.5, radio.modulation.AM, true, true)
    helipad:SpawnFromCoordinate(pad, 0, farp.name) -- heading 0 faces the pad north
  end
  for _, piece in ipairs(CTD.config.farp.services or {}) do
    local spot = pad:Translate(piece.dist or 40, piece.bearing or 0)
    local objectName = farp.name .. " " .. piece.label
    if not dcs.objectExists(objectName) then
      local ok, err = pcall(function()
        if piece.kind == "vehicle" then
          dcs.spawnVehicle(objectName, piece.typeName, spot:GetVec2(), piece.heading or 0)
        else
          local obj = SPAWNSTATIC:NewFromType(piece.typeName, piece.category or "Fortifications", country.id.USA)
          if piece.shape then obj:InitShape(piece.shape) end
          obj:SpawnFromCoordinate(spot, piece.heading or 0, objectName)
        end
      end)
      if not ok then util.log("FARP piece %s failed: %s", objectName, tostring(err)) end
    end
  end
  local function fill()
    if farp.lc then return end
    local warehouse = dcs.farpWarehouse(farp.name)
    if warehouse then dcs.applyWarehouse(farp, warehouse) end
  end
  fill()
  -- The airbase sometimes appears a moment after the pad is created.
  if CTD.after then CTD.after(2, fill) end
end

function dcs.farpPads()
  local pads = {}
  for _, static in ipairs(dcs.staticObjects()) do
    if static.typeName == "FARP" then pads[#pads + 1] = static.name end
  end
  return pads
end

function dcs.writePadStock(name, stock)
  local wh = dcs.farpWarehouse(name)
  if not wh or type(stock) ~= "table" then return false end
  -- A missing fuel figure stays untouched. Zero is a real empty tank and is written.
  if wh.setLiquidAmount and type(stock.fuelKg) == "number" and stock.fuelKg >= 0 and stock.fuelKg < 1000000 then
    pcall(function() wh:setLiquidAmount(0, stock.fuelKg) end)
  end
  if wh.setItem then
    for item, amount in pairs(stock.missiles or {}) do
      if CTD.logistics and CTD.logistics.keepHauledWeapon(item) and type(amount) == "number" and amount >= 0 and amount < 1000000 then
        pcall(function() wh:setItem(item, amount) end)
      end
    end
  end
  return true
end

function dcs.restockPad(name, stock)
  local wh = dcs.farpWarehouse(name)
  if not wh then return false end
  dcs.topUpAirframes(wh)
  dcs.seedFarpSupplies(wh, stock)
  return true
end

-- Jet fuel is liquid 0. Counts at or above one million are the unlimited flag, not a delivery.
function dcs.readPadStock(name, tracked)
  local wh = dcs.farpWarehouse(name)
  if not wh then return nil end
  local inv
  if wh.getInventory then
    local okInv, got = pcall(function() return wh:getInventory() end)
    if okInv and type(got) == "table" then inv = got end
  end
  local fuel
  if wh.getLiquidAmount then
    local ok, n = pcall(function() return wh:getLiquidAmount(0) end)
    if ok and type(n) == "number" then fuel = n end
  end
  if fuel == nil and inv and type(inv.liquids) == "table" then
    local n = inv.liquids[0] or inv.liquids["0"]
    if type(n) == "number" then fuel = n end
  end
  if type(fuel) ~= "number" or fuel < 0 or fuel >= 1000000 then return nil end
  local missiles = {}
  local function keep(item, amount)
    if CTD.logistics and CTD.logistics.keepHauledWeapon(item) and type(amount) == "number" and amount > 0 and amount < 1000000 then
      missiles[item] = amount
    end
  end
  if inv then
    for item, amount in pairs(inv.weapon or inv.weapons or {}) do keep(item, amount) end
  end
  if wh.getItemCount then
    for item in pairs(tracked or {}) do
      if missiles[item] == nil then
        local okN, n = pcall(function() return wh:getItemCount(item) end)
        if okN then keep(item, n) end
      end
    end
  end
  return { fuelKg = fuel, missiles = missiles }
end

function dcs.farpWarehouse(name)
  if not Airbase or not Airbase.getByName then return nil end
  local ok, ab = pcall(Airbase.getByName, name)
  if not ok or not ab or not ab.getWarehouse then return nil end
  local okWh, wh = pcall(function() return ab:getWarehouse() end)
  if not okWh then return nil end
  return wh
end

function dcs.applyWarehouse(farp, wh)
  for key, amount in pairs(farp.liquids or {}) do
    if type(amount) == "number" and amount > 0 then
      local id = type(key) == "number" and key or tonumber(key)
      if id == nil and STORAGE and STORAGE.Liquid then id = STORAGE.Liquid[key] end
      if id ~= nil then pcall(function() wh:setLiquidAmount(id, amount) end) end
    end
  end
  for item, amount in pairs(farp.ammoItems or {}) do
    if type(item) == "string" and type(amount) == "number" and amount > 0 then
      pcall(function() wh:setItem(item, amount) end)
    end
  end
  dcs.topUpAirframes(wh)
  dcs.seedFarpSupplies(wh, { missiles = farp.ammoItems })
end

-- A limited warehouse with no weapon list gives every weapon the editor default of 100.
-- Shelf items get their supply count. Air-to-ground missiles, bombs, and torpedoes get the saved amount, or 0.
function dcs.seedFarpSupplies(wh, stock)
  local weapons = ENUMS and ENUMS.Storage and ENUMS.Storage.weapons
  if not weapons or not CTD.logistics or not CTD.logistics.farpSupplyCount or not wh or not wh.setItem then return end
  local saved = stock and stock.missiles or {}
  local function visit(category, group)
    if type(group) ~= "table" then return end
    for _, item in pairs(group) do
      if type(item) == "table" then
        visit(category, item)
      elseif type(item) == "string" then
        local count
        if CTD.logistics.keepHauledWeapon(item) then
          count = type(saved[item]) == "number" and saved[item] or 0
        else
          count = CTD.logistics.farpSupplyCount(category, item)
        end
        if type(count) == "number" then pcall(function() wh:setItem(item, count) end) end
      end
    end
  end
  for category, group in pairs(weapons) do visit(category, group) end
end

function dcs.topUpAirframes(wh)
  if not wh or not wh.setItem then return end
  for typeName in pairs(CTD.config.airframes or {}) do
    local count = CTD.logistics.farpAirframeCount(typeName)
    -- Fixed wing stays off the shelf. Writing 0 does not remove it from an unlimited warehouse.
    if type(count) == "number" and count > 0 then
      pcall(function() wh:setItem(typeName, count) end)
    end
  end
end

-- Read the live warehouse. A failed read leaves the last saved fuel and ammo alone.
function dcs.captureFarpStock(farp)
  if not farp or farp.lc then return false end
  local live = dcs.readPadStock(farp.name, farp.ammoItems)
  if not live then return false end
  farp.liquids = { [0] = live.fuelKg }
  farp.ammoItems = live.missiles
  return true
end

function dcs.spawnGround(name, typeName, point, side, headingDeg)
  if type(name) ~= "string" or name == "" or not coalition or not coalition.addGroup then return nil end
  if dcs.unitExists(name) then return name end
  if dcs.groupAliveCount and dcs.groupAliveCount(name) > 0 then return name end
  local vec = util.toVec2(point)
  local countryId = country and country.id and (side == "blue" and country.id.USA or country.id.RUSSIA) or 0
  local groupData = {
    visible = true, hidden = false, task = "Ground Nothing", name = name,
    x = vec.x, y = vec.y, start_time = 0,
    route = { points = { { x = vec.x, y = vec.y, type = "Off Road", action = "Off Road", speed = 0 } } },
    units = {
      {
        type = typeName, name = name, skill = "Average", x = vec.x, y = vec.y,
        heading = math.rad(headingDeg or 0), playerCanDrive = false,
        transportable = { randomTransportable = false },
      },
    },
  }
  local ok, err = pcall(coalition.addGroup, countryId, Group.Category.GROUND, groupData)
  if not ok then util.log("ground %s failed: %s", name, tostring(err)); return nil end
  if dcs.unitExists(name) or (dcs.groupAliveCount and dcs.groupAliveCount(name) > 0) then return name end
  return nil
end

function dcs.unitAttributes(typeName)
  if type(typeName) ~= "string" or not Unit or not Unit.getDescByName then return nil end
  local ok, desc = pcall(Unit.getDescByName, typeName)
  if ok and type(desc) == "table" and type(desc.attributes) == "table" then return desc.attributes end
  return nil
end

function dcs.spawnPrisoners(name, typeName, point, count, headingDeg)
  if type(name) ~= "string" or name == "" or not coalition or not coalition.addGroup then return nil end
  local vec = util.toVec2(point)
  local heading = math.rad(headingDeg or 0)
  local units = {}
  for i = 1, count do
    local a = heading + (i - 1) * 2 * math.pi / count
    units[i] = {
      type = typeName, name = string.format("%s-%d", name, i), skill = "Average",
      x = vec.x + math.cos(a) * 2, y = vec.y + math.sin(a) * 2, heading = heading, playerCanDrive = false,
    }
  end
  local groupData = {
    visible = false, hidden = false, task = "Ground Nothing", name = name,
    x = vec.x, y = vec.y, start_time = 0,
    route = { points = { { x = vec.x, y = vec.y, type = "Off Road", action = "Off Road", speed = 0 } } },
    units = units,
  }
  local countryId = country and country.id and country.id.RUSSIA or 0
  local ok, err = pcall(coalition.addGroup, countryId, Group.Category.GROUND, groupData)
  if not ok then util.log("prisoners %s failed: %s", name, tostring(err)); return nil end
  local function calm()
    local g = Group.getByName(name)
    if not g or not g:isExist() then return end
    local c = g:getController()
    if not c then return end
    if AI and AI.Option and AI.Option.Ground then
      pcall(c.setOption, c, AI.Option.Ground.id.ROE, AI.Option.Ground.val.ROE.WEAPON_HOLD)
      pcall(c.setOption, c, AI.Option.Ground.id.ALARM_STATE, AI.Option.Ground.val.ALARM_STATE.GREEN)
    end
    pcall(c.setCommand, c, { id = "SetInvisible", params = { value = true } })
    pcall(c.setCommand, c, { id = "SetImmortal", params = { value = true } })
  end
  calm()
  CTD.after(1, calm)
  return name
end

function dcs.spawnDocuments(name, point)
  if not coalition or not coalition.addStaticObject then return nil end
  local vec = util.toVec2(point)
  local countryId = country and country.id and country.id.RUSSIA or 0
  local data = {
    name = name, type = "ammo_cargo", category = "Cargos", shape_name = "ammo_box_cargo",
    canCargo = false, mass = 50, x = vec.x, y = vec.y, heading = 0, dead = false,
  }
  local ok, err = pcall(coalition.addStaticObject, countryId, data)
  if not ok then util.log("documents %s failed: %s", name, tostring(err)); return nil end
  return name
end

function dcs.terrainHeight(point)
  if not land or not land.getHeight then return 0 end
  local v = util.toVec2(point)
  local h = land.getHeight({ x = v.x, y = v.y, z = v.y })
  if type(h) ~= "number" or h < 0 then return 0 end
  return h
end

function dcs.groupNamesWithPrefix(prefix)
  local out = {}
  if type(prefix) ~= "string" or prefix == "" or not coalition or not coalition.getGroups then return out end
  for _, sideId in ipairs({ 0, 1, 2 }) do
    for _, g in ipairs(coalition.getGroups(sideId, Group.Category.GROUND) or {}) do
      local ok, name = pcall(function()
        if not g:isExist() then return nil end
        return g:getName()
      end)
      if ok and type(name) == "string" and name:sub(1, #prefix) == prefix then out[#out + 1] = name end
    end
  end
  return out
end

function dcs.unitExists(unitName)
  if type(unitName) ~= "string" or unitName == "" or not Unit or not Unit.getByName then return false end
  local ok, u = pcall(Unit.getByName, unitName)
  return ok and u ~= nil and u.isExist ~= nil and u:isExist()
end

function dcs.isPaved(point)
  if not land or not land.getSurfaceType or not land.SurfaceType or not point then return false end
  local p = util.toVec2(point)
  local ok, kind = pcall(land.getSurfaceType, { x = p.x, y = p.y })
  return ok and kind == land.SurfaceType.RUNWAY
end

local function runwayAxis(cx, cy, course, length)
  local best, bestHits
  for _, h in ipairs({ -course, course }) do
    local ux, uy = math.cos(h), math.sin(h)
    local hits = 0
    for _, f in ipairs({ -0.4, -0.25, 0.25, 0.4 }) do
      if dcs.isPaved({ x = cx + ux * length * f, y = cy + uy * length * f }) then hits = hits + 1 end
    end
    if not bestHits or hits > bestHits then best, bestHits = { ux, uy }, hits end
  end
  return best
end

function dcs.airfieldLayout(point, reach)
  local out = { bases = {}, runways = {}, parking = {} }
  if not world or not world.getAirbases or not point then return out end
  local origin = util.toVec2(point)
  local okList, list = pcall(world.getAirbases)
  if not okList or type(list) ~= "table" then return out end
  for _, ab in ipairs(list) do
    pcall(function()
      local desc = ab:getDesc()
      if type(desc) ~= "table" or desc.category ~= 0 then return end
      local p = ab:getPoint()
      local center = { x = p.x, y = p.z }
      if util.distance(center, origin) > reach then return end
      out.bases[#out.bases + 1] = { name = ab:getName(), point = center, side = SIDES[ab:getCoalition()] or "neutral" }
      local okR, runways = pcall(function() return ab:getRunways() end)
      for _, rw in ipairs(okR and type(runways) == "table" and runways or {}) do
        local pos = rw.position or {}
        local length = rw.length or rw.Length or 0
        if type(pos.x) == "number" and type(pos.z) == "number" and type(rw.course) == "number" and length > 0 then
          local axis = runwayAxis(pos.x, pos.z, rw.course, length)
          out.runways[#out.runways + 1] = {
            x = pos.x, y = pos.z, ux = axis[1], uy = axis[2],
            length = length, width = rw.width or rw.Width or 60, base = ab:getName(),
          }
        end
      end
      local okP, spots = pcall(function() return ab:getParking() end)
      for _, spot in ipairs(okP and type(spots) == "table" and spots or {}) do
        local v = spot.vTerminalPos
        if v and type(v.x) == "number" and type(v.z) == "number" then out.parking[#out.parking + 1] = { x = v.x, y = v.z } end
      end
    end)
  end
  return out
end

function dcs.objectNear(point, radius)
  if not world or not world.searchObjects or not Object or not Object.Category then return false end
  local found = false
  local volume = { id = world.VolumeType.SPHERE, params = { point = vec3(point), radius = radius } }
  pcall(world.searchObjects, { Object.Category.SCENERY, Object.Category.STATIC, Object.Category.UNIT }, volume, function()
    found = true
    return false
  end)
  return found
end

function dcs.groundRise(point, step)
  if not land or not land.getHeight or not point then return 0 end
  local p = util.toVec2(point)
  local ok, h0 = pcall(land.getHeight, { x = p.x, y = p.y })
  if not ok then return 0 end
  local rise = 0
  for _, d in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
    local okH, h = pcall(land.getHeight, { x = p.x + d[1] * step, y = p.y + d[2] * step })
    if okH and math.abs(h - h0) > rise then rise = math.abs(h - h0) end
  end
  return rise
end

function dcs.helipads()
  local out = {}
  if not world or not world.getAirbases then return out end
  local ok, list = pcall(world.getAirbases)
  if not ok or type(list) ~= "table" then return out end
  for _, ab in ipairs(list) do
    local okRow, row = pcall(function()
      local desc = ab:getDesc()
      if not desc or desc.category ~= 1 then return nil end
      local p = ab:getPoint()
      return { name = ab:getName(), x = p.x, y = p.z, side = SIDES[ab:getCoalition()] or "neutral", typeName = "FARP" }
    end)
    if okRow and row and type(row.name) == "string" then out[#out + 1] = row end
  end
  return out
end

function dcs.mgrsFull(point)
  if not coord or not coord.LOtoLL or not coord.LLtoMGRS or not point then return nil end
  local ok, lat, lon = pcall(coord.LOtoLL, vec3(point, 0))
  if not ok or not lat then return nil end
  local converted, m = pcall(coord.LLtoMGRS, lat, lon)
  if not converted or type(m) ~= "table" then return nil end
  return util.mgrsText(m)
end

function dcs.drawIntelRing(id, side, point, radius, text)
  dcs.removeDrawing(id)
  local sideId = SIDE_IDS[side] or -1
  local circleId, textId = dcs.nextDrawId, dcs.nextDrawId + 1
  dcs.nextDrawId = dcs.nextDrawId + 2
  trigger.action.circleToAll(sideId, circleId, vec3(point), radius, { 0, 0, 0, 1 }, { 0, 0, 0, 0 }, 3, true, "")
  trigger.action.textToAll(sideId, textId, vec3(point), { 0, 0, 0, 1 }, { 0, 0, 0, 0 }, 14, true, text)
  dcs.drawIds[id] = { circleId, textId }
end

function dcs.drawIntelSquare(id, side, point, half, text)
  dcs.removeDrawing(id)
  local sideId = SIDE_IDS[side] or -1
  local p = util.toVec2(point)
  local rectId, textId = dcs.nextDrawId, dcs.nextDrawId + 1
  dcs.nextDrawId = dcs.nextDrawId + 2
  trigger.action.rectToAll(sideId, rectId, vec3({ x = p.x - half, y = p.y - half }), vec3({ x = p.x + half, y = p.y + half }),
    { 0, 0, 0, 1 }, { 0, 0, 0, 0 }, 1, true, "")
  trigger.action.textToAll(sideId, textId, vec3({ x = p.x, y = p.y + half * 1.5 }), { 0, 0, 0, 1 }, { 0, 0, 0, 0 }, 12, true, text)
  dcs.drawIds[id] = { rectId, textId }
end

function dcs.inWater(point)
  if not land or not land.getSurfaceType or not land.SurfaceType or not point then return false end
  local p = util.toVec2(point)
  local ok, kind = pcall(land.getSurfaceType, { x = p.x, y = p.y })
  if not ok or type(kind) ~= "number" then return false end
  return kind == land.SurfaceType.WATER or kind == land.SurfaceType.SHALLOW_WATER
end

function dcs.spawnMash(name, point)
  local c = COORDINATE:NewFromVec2(util.toVec2(point))
  local tent = SPAWNSTATIC:NewFromType("Tent04", "Fortifications", country.id.USA)
  tent:InitShape("M92_Tent04")
  tent:SpawnFromCoordinate(c, 0, name .. " tent")
end

return dcs
