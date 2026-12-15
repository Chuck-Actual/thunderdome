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
if world.event.S_EVENT_HIT then EVENT_NAMES[world.event.S_EVENT_HIT] = "hit" end

local UNIT_CATEGORIES = { [0] = "plane", [1] = "helicopter", [2] = "ground", [3] = "ship", [4] = "structure" }

local function call(obj, method)
  if not obj or type(obj[method]) ~= "function" then return nil end
  local ok, value = pcall(obj[method], obj)
  if ok then return value end
end

-- A unit in S_EVENT_DEAD has usually already failed isExist. The name, side, and last point
-- are still readable, and the convoy needs them.
local function describe(obj)
  if not obj then return nil end
  local name = call(obj, "getName")
  if type(name) ~= "string" or name == "" then return nil end
  local info = { name = name, typeName = call(obj, "getTypeName") }
  info.coalition = SIDES[call(obj, "getCoalition")]
  local okCat, cat = pcall(Object.getCategory, obj)
  if okCat and cat == Object.Category.UNIT then
    local desc = call(obj, "getDesc")
    if desc then info.category = UNIT_CATEGORIES[desc.category] end
    info.playerName = call(obj, "getPlayerName")
    local g = call(obj, "getGroup")
    if g then
      info.groupName = call(g, "getName")
      info.groupId = call(g, "getID")
    end
    local inAir = call(obj, "inAir")
    if inAir ~= nil then info.inAir = inAir end
  elseif okCat and cat == Object.Category.STATIC then
    info.category = "static"
  end
  local p = call(obj, "getPoint")
  if type(p) == "table" then info.pos = p end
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
  if id == "kill" then
    local okT, target = pcall(describe, event.target)
    if okT and target then
      e.targetName, e.targetType, e.targetCoalition, e.targetCategory = target.name, target.typeName, target.coalition, target.category
      e.targetPos, e.targetGroupName = target.pos, target.groupName
      e.targetIsCsarPilot = CTD.csar and CTD.csar.isDownedPilot and CTD.csar.isDownedPilot(target.groupName) or false
    end
  elseif id == "hit" then
    local okT, target = pcall(describe, event.target)
    if okT and target then
      e.targetName, e.targetType, e.targetCoalition, e.targetCategory = target.name, target.typeName, target.coalition, target.category
      e.targetPos, e.targetGroupName = target.pos, target.groupName
    end
    if type(event.weapon_name) == "string" and event.weapon_name ~= "" then
      e.weaponName = event.weapon_name
    else
      e.weaponName = call(event.weapon, "getTypeName")
    end
  elseif id == "shot" then
    e.weapon = event.weapon
    e.weaponType = call(event.weapon, "getTypeName")
    local wdesc = call(event.weapon, "getDesc")
    if type(wdesc) == "table" then e.weaponDisplay = wdesc.displayName end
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

function dcs.allZones()
  local out = {}
  local zones = env and env.mission and env.mission.triggers and env.mission.triggers.zones
  if type(zones) ~= "table" then return out end
  for _, z in ipairs(zones) do
    if z.name then out[#out + 1] = { name = z.name, point = { x = z.x, y = z.y }, radius = z.radius or 0 } end
  end
  return out
end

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

-- A red building the factory or outpost seeder places. The descriptor is what respawnStatic uses later.
function dcs.spawnStatic(name, typeName, point, headingDeg, shapeName)
  if not coalition or not coalition.addStaticObject or type(name) ~= "string" or name == "" then return nil end
  local vec = util.toVec2(point)
  local countryId = country and country.id and country.id.RUSSIA or 0
  local data = {
    name = name,
    type = typeName,
    category = "Fortifications",
    x = vec.x,
    y = vec.y,
    heading = math.rad(headingDeg or 0),
    dead = false,
  }
  if shapeName then data.shape_name = shapeName end
  local ok, result = pcall(coalition.addStaticObject, countryId, data)
  if not ok then
    util.log("static %s failed: %s", name, tostring(result))
    return nil
  end
  local function appeared(obj)
    return obj and obj.isExist and obj:isExist()
  end
  if StaticObject and StaticObject.getByName then
    local okS, obj = pcall(StaticObject.getByName, name)
    if okS and appeared(obj) then return { name = name, country = countryId, data = data } end
  end
  if appeared(result) then return { name = name, country = countryId, data = data } end
  if not StaticObject or not StaticObject.getByName then return { name = name, country = countryId, data = data } end
  util.log("static %s did not appear", name)
  return nil
end

-- A red or blue ground object. Red stays off the map until DCS spots it. Blue is visible.
-- The road outpost is a unit of type "outpost".
function dcs.spawnGround(name, typeName, point, side, headingDeg)
  if type(name) ~= "string" or name == "" or not coalition or not coalition.addGroup then return nil end
  if dcs.unitExists(name) then return name end
  if dcs.groupAliveCount and dcs.groupAliveCount(name) > 0 then return name end
  local vec = util.toVec2(point)
  local countryId = country and country.id and (side == "blue" and country.id.USA or country.id.RUSSIA) or 0
  local red = side == "red"
  local groupData = {
    visible = not red,
    hidden = red,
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
        heading = math.rad(headingDeg or 0),
        playerCanDrive = false,
        transportable = { randomTransportable = false },
      },
    },
  }
  local ok, err = pcall(coalition.addGroup, countryId, Group.Category.GROUND, groupData)
  if not ok then
    util.log("ground %s failed: %s", name, tostring(err))
    return nil
  end
  if dcs.unitExists(name) or (dcs.groupAliveCount and dcs.groupAliveCount(name) > 0) then return name end
  util.log("ground %s did not appear", name)
  return nil
end

function dcs.unitAttributes(typeName)
  if type(typeName) ~= "string" or not Unit or not Unit.getDescByName then return nil end
  local ok, desc = pcall(Unit.getDescByName, typeName)
  if ok and type(desc) == "table" and type(desc.attributes) == "table" then return desc.attributes end
  return nil
end

-- Survivors of a destroyed red vehicle. Red so they have a country, holding fire, and invisible
-- to AI so nobody shoots them before a helicopter lands.
function dcs.spawnPrisoners(name, typeName, point, count, headingDeg)
  if type(name) ~= "string" or name == "" or not coalition or not coalition.addGroup then return nil end
  local vec = util.toVec2(point)
  local heading = math.rad(headingDeg or 0)
  local units = {}
  for i = 1, count do
    local a = heading + (i - 1) * 2 * math.pi / count
    units[i] = {
      type = typeName,
      name = string.format("%s-%d", name, i),
      skill = "Average",
      x = vec.x + math.cos(a) * 2,
      y = vec.y + math.sin(a) * 2,
      heading = heading,
      playerCanDrive = false,
    }
  end
  local groupData = {
    visible = false,
    hidden = true,
    task = "Ground Nothing",
    name = name,
    x = vec.x,
    y = vec.y,
    start_time = 0,
    route = { points = { { x = vec.x, y = vec.y, type = "Off Road", action = "Off Road", speed = 0 } } },
    units = units,
  }
  local countryId = country and country.id and country.id.RUSSIA or 0
  local ok, err = pcall(coalition.addGroup, countryId, Group.Category.GROUND, groupData)
  if not ok then
    util.log("prisoners %s failed: %s", name, tostring(err))
    return nil
  end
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

-- A document case: a small cargo box that cannot be slung. Red, because every campaign file has a red country.
function dcs.spawnDocuments(name, point)
  if not coalition or not coalition.addStaticObject then return nil end
  local vec = util.toVec2(point)
  local countryId = country and country.id and country.id.RUSSIA or 0
  local data = {
    name = name, type = "ammo_cargo", category = "Cargos", shape_name = "ammo_box_cargo",
    canCargo = false, mass = 50, x = vec.x, y = vec.y, heading = 0, dead = false,
  }
  local ok, err = pcall(coalition.addStaticObject, countryId, data)
  if not ok then
    util.log("documents %s failed: %s", name, tostring(err))
    return nil
  end
  return name
end

-- DCS does not remove a FARP model or its airbase when the static is destroyed. The call still
-- drops dynamic slots on some builds. Neutral keeps it from being used as a blue spawn until
-- the next mission file, which is what actually leaves the pad out.
function dcs.silenceFarp(name)
  if type(name) ~= "string" or name == "" or not Airbase or not Airbase.getByName then return end
  local ok, base = pcall(Airbase.getByName, name)
  if not ok or not base then return end
  pcall(function()
    if base.autoCapture then base:autoCapture(false) end
    if base.setCoalition and coalition and coalition.side then base:setCoalition(coalition.side.NEUTRAL) end
  end)
  dcs.destroyStatic(name)
end

-- Units and groups ---------------------------------------------------------------

-- Prisoners are red units only so DCS has a country for them. Nothing counts them as red.
function dcs.isPrisoner(name)
  return type(name) == "string" and name:sub(1, 13) == "CTD Prisoner "
end

function dcs.notCombatant(name)
  return dcs.isPrisoner(name)
end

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

local function collect(side, point, radius, groundOnly)
  local out = {}
  local sideId = SIDE_IDS[side]
  if not point then
    local cats = groundOnly and { Group.Category.GROUND } or { Group.Category.GROUND, Group.Category.HELICOPTER, Group.Category.AIRPLANE }
    for _, cat in ipairs(cats) do
      for _, g in ipairs(coalition.getGroups(sideId, cat)) do
        -- getGroups can return a group whose getUnits throws "Group doesn't exist".
        local ok, units = pcall(g.getUnits, g)
        for _, u in ipairs(ok and units or {}) do
          if u:isExist() and u:getLife() > 0 and not dcs.notCombatant(u:getName()) then table.insert(out, unitInfo(u)) end
        end
      end
    end
    return out
  end
  -- A sphere search returns the square around the circle. The corners sit outside the
  -- circle drawn on the map, far enough that a unit still short of the line is counted.
  local volume = { id = world.VolumeType.SPHERE, params = { point = vec3(point), radius = radius } }
  world.searchObjects(Object.Category.UNIT, volume, function(u)
    if u:getCoalition() == sideId and u:getLife() > 0 and not dcs.notCombatant(u:getName()) then
      local cat = u:getDesc().category
      if not groundOnly or cat == Unit.Category.GROUND_UNIT then
        local info = unitInfo(u)
        if util.distance(info.pos, point) <= radius then table.insert(out, info) end
      end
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

-- Ground groups are placed here, not through SPAWN:SpawnFromVec2. MOOSE then randomizes the
-- template route with math.random(radius, radius) when that radius is 0, and DCS rejects the
-- empty interval. That error stops every zone after the one that threw.
function dcs.roadPoint(point)
  if not land or not land.getClosestPointOnRoads or not point then return nil end
  local p = util.toVec2(point)
  local ok, x, y = pcall(land.getClosestPointOnRoads, "roads", p.x, p.y)
  if ok and type(x) == "number" and type(y) == "number" then return { x = x, y = y } end
  return nil
end

local function routeSpeed(speedKmh)
  local kmh = speedKmh or 80
  if kmh > 80 then kmh = 80 end
  if kmh < 10 then kmh = 10 end
  return kmh / 3.6
end

function dcs.spawnGroup(template, point, alias, headingDeg, routeTo, onRoad, taskName)
  local record = _DATABASE and _DATABASE.Templates and _DATABASE.Templates.Groups and _DATABASE.Templates.Groups[template]
  local tpl = record and record.Template
  local srcUnits = tpl and tpl.units
  if not srcUnits or #srcUnits == 0 then
    util.log("missing template group %s", tostring(template))
    return nil
  end
  local vec = util.toVec2(point)
  local origin = srcUnits[1]
  local ox, oy = origin.x or 0, origin.y or 0
  local want = nil
  if headingDeg then want = math.rad(math.floor(headingDeg) % 360) end
  local delta = want and (want - (origin.heading or 0)) or 0
  local c, s = math.cos(delta), math.sin(delta)
  -- A saved mission already holds Red outpost 1 #1#001. Reusing that name makes addGroup
  -- hand back the old group, and the removal list then ignores every shot on it.
  local groupName
  for _ = 1, 40 do
    dcs.spawnSerial = (dcs.spawnSerial or 0) + 1
    groupName = string.format("%s#%03d", alias, dcs.spawnSerial)
    local taken = false
    if Group and Group.getByName then
      local ok, existing = pcall(Group.getByName, groupName)
      taken = ok and existing ~= nil
    end
    if not taken then break end
  end
  local placed = {}
  for i, src in ipairs(srcUnits) do
    local dx, dy = (src.x or 0) - ox, (src.y or 0) - oy
    local rx = dx * c - dy * s
    local ry = dx * s + dy * c
    placed[i] = {
      type = src.type,
      name = string.format("%s-%02d", groupName, i),
      skill = src.skill or "Average",
      x = vec.x + rx,
      y = vec.y + ry,
      heading = (src.heading or 0) + delta,
      playerCanDrive = false,
      transportable = src.transportable or { randomTransportable = false },
      payload = src.payload,
      livery_id = src.livery_id,
      AddPropVehicle = src.AddPropVehicle,
    }
  end
  for _, u in ipairs(placed) do dcs.skills[u.name] = u.skill end
  local action = onRoad and "On Road" or "Off Road"
  local speed = onRoad and routeSpeed(80) or 0
  local dest = routeTo and util.toVec2(routeTo) or nil
  if dest and onRoad then
    local road = dcs.roadPoint(dest)
    if road and util.distance(road, dest) < 2000 then dest = road end
  end
  local points = { { x = vec.x, y = vec.y, type = action, action = action, speed = speed, speed_locked = false } }
  if dest then
    points[#points + 1] = { x = dest.x, y = dest.y, type = action, action = action, speed = onRoad and routeSpeed(80) or 8, speed_locked = false }
  end
  local groupData = {
    visible = false,
    lateActivation = false,
    hidden = true,
    task = taskName or (onRoad and "Ground Nothing") or tpl.task or "Ground Nothing",
    name = groupName,
    x = vec.x,
    y = vec.y,
    start_time = 0,
    route = { points = points },
    units = placed,
  }
  local countryId = record.CountryID or (country and country.id and country.id.RUSSIA)
  local category = record.CategoryID or (Group and Group.Category and Group.Category.GROUND)
  local ok, g = pcall(coalition.addGroup, countryId, category, groupData)
  if not ok then
    util.log("spawn %s failed: %s", tostring(alias), tostring(g))
    return nil
  end
  local spawned = (g and g.getName and g:getName()) or (Group and Group.getByName and Group.getByName(groupName) and groupName)
  if spawned and dest and CTD.world and CTD.world.rememberRoute then
    CTD.world.rememberRoute(spawned, dest, onRoad == true, onRoad and 80 or 20)
  end
  if spawned then return spawned end
  util.log("spawn %s failed", tostring(alias))
  return nil
end

-- One ground group made of the given unit types. DCS connects a SAM battery only when the
-- radars and the launchers share a group, so a template copy of one vehicle cannot be a site.
function dcs.spawnBattery(alias, units)
  if type(alias) ~= "string" or alias == "" or type(units) ~= "table" or #units == 0 then return nil end
  if not coalition or not coalition.addGroup or not Group or not Group.Category then return nil end
  local first = util.toVec2(units[1].point)
  local groupName
  for _ = 1, 40 do
    dcs.spawnSerial = (dcs.spawnSerial or 0) + 1
    groupName = string.format("%s#%03d", alias, dcs.spawnSerial)
    local taken = false
    if Group.getByName then
      local ok, existing = pcall(Group.getByName, groupName)
      taken = ok and existing ~= nil
    end
    if not taken then break end
  end
  local placed = {}
  for i, src in ipairs(units) do
    local p = util.toVec2(src.point)
    placed[i] = {
      type = src.type,
      name = string.format("%s-%02d", groupName, i),
      skill = src.skill or "Excellent",
      x = p.x,
      y = p.y,
      heading = math.rad(math.floor(src.heading or 0) % 360),
      playerCanDrive = false,
      transportable = { randomTransportable = false },
    }
  end
  for _, u in ipairs(placed) do dcs.skills[u.name] = u.skill end
  local groupData = {
    visible = false,
    lateActivation = false,
    hidden = true,
    task = "Ground Nothing",
    name = groupName,
    x = first.x,
    y = first.y,
    start_time = 0,
    route = { points = { { x = first.x, y = first.y, type = "Off Road", action = "Off Road", speed = 0 } } },
    units = placed,
  }
  local countryId = country and country.id and country.id.RUSSIA or 0
  local ok, g = pcall(coalition.addGroup, countryId, Group.Category.GROUND, groupData)
  if not ok then
    util.log("battery %s failed: %s", alias, tostring(g))
    return nil
  end
  local spawned = (g and g.getName and g:getName()) or (Group.getByName and Group.getByName(groupName) and groupName)
  if spawned then return spawned end
  util.log("battery %s did not appear", alias)
  return nil
end

function dcs.groupUnits(groupName)
  if not Group or not Group.getByName then return {} end
  local ok, g = pcall(Group.getByName, groupName)
  if not ok or not g or not g.isExist or not g:isExist() then return {} end
  local okU, units = pcall(function() return g:getUnits() end)
  if not okU or type(units) ~= "table" then return {} end
  local out = {}
  for _, u in ipairs(units) do
    local okI, info = pcall(function()
      if not u:isExist() or u:getLife() <= 0 then return nil end
      local p = u:getPoint()
      local heading = 0
      if u.getPosition then
        local pos = u:getPosition()
        if type(pos) == "table" and type(pos.x) == "table" then
          heading = math.deg(math.atan2(pos.x.z or 0, pos.x.x or 1))
          if heading < 0 then heading = heading + 360 end
        end
      end
      local ammo = nil
      if u.getAmmo then
        local rounds = u:getAmmo()
        if type(rounds) == "table" then
          ammo = 0
          for _, w in pairs(rounds) do
            if type(w) == "table" and type(w.count) == "number" then ammo = ammo + w.count end
          end
        end
      end
      return {
        name = u:getName(),
        type = u:getTypeName(),
        point = { x = p.x, y = p.z },
        heading = heading,
        ammo = ammo,
      }
    end)
    if okI and type(info) == "table" then out[#out + 1] = info end
  end
  return out
end

-- Living red ground units. rounds is the count of each weapon getAmmo lists. DCS drops a
-- weapon from that list when it is spent. rounds is nil when getAmmo returns nothing.
function dcs.redGround()
  local out = {}
  if not coalition or not coalition.getGroups or not Group or not Group.Category then return out end
  local okG, groups = pcall(coalition.getGroups, 1, Group.Category.GROUND)
  if not okG or type(groups) ~= "table" then return out end
  for _, g in ipairs(groups) do
    local ok, rows = pcall(function()
      if not g:isExist() then return nil end
      local gname = g:getName()
      local living = {}
      if dcs.notCombatant(gname) then return nil end
      for _, u in ipairs(g:getUnits() or {}) do
        if u:isExist() and u:getLife() > 0 and not (u.getPlayerName and u:getPlayerName()) then
          living[#living + 1] = u
        end
      end
      local found = {}
      for _, u in ipairs(living) do
        local p = u:getPoint()
        local heading = 0
        if u.getPosition then
          local pos = u:getPosition()
          if type(pos) == "table" and type(pos.x) == "table" then
            heading = math.deg(math.atan2(pos.x.z or 0, pos.x.x or 1))
            if heading < 0 then heading = heading + 360 end
          end
        end
        local rounds, display = nil, {}
        if u.getAmmo then
          local list = u:getAmmo()
          if type(list) == "table" then
            rounds = {}
            for i, w in pairs(list) do
              if type(w) == "table" and type(w.count) == "number" then
                local desc = type(w.desc) == "table" and w.desc or {}
                local key = desc.typeName or desc.displayName or tostring(i)
                rounds[key] = (rounds[key] or 0) + w.count
                if desc.displayName then display[desc.displayName] = key end
              end
            end
          end
        end
        found[#found + 1] = {
          name = u:getName(),
          group = gname,
          type = u:getTypeName(),
          point = { x = p.x, y = p.z },
          heading = heading,
          rounds = rounds,
          display = display,
        }
      end
      return found
    end)
    if ok and type(rows) == "table" then
      for _, row in ipairs(rows) do out[#out + 1] = row end
    end
  end
  return out
end

-- land.getHeight reads x and the map's other horizontal. That horizontal is y on a Vec2 and z on a Vec3.
function dcs.terrainHeight(point)
  if not land or not land.getHeight then return 0 end
  local v = util.toVec2(point)
  local h = land.getHeight({ x = v.x, y = v.y, z = v.y })
  if type(h) ~= "number" or h < 0 then return 0 end
  return h
end

-- The Mi-26 template is TakeOffGround at altitude 0. Spawning that on a slope births the aircraft in the hill.
function dcs.prepareAirTemplate(tpl, alt)
  if type(tpl) ~= "table" then return tpl end
  local point = tpl.route and tpl.route.points and tpl.route.points[1]
  if type(point) == "table" then
    if point.type == "TakeOffGround" or point.type == "TakeOffParking" or point.action == "From Ground Area" or point.action == "From Parking Area" then
      point.type = "Turning Point"
      point.action = "Turning Point"
    end
    point.alt_type = "BARO"
    if (tonumber(point.speed) or 0) < 40 then point.speed = 60 end
    if alt then point.alt = alt end
  end
  for _, u in pairs(tpl.units or {}) do
    if type(u) == "table" then
      u.alt_type = "BARO"
      if (tonumber(u.speed) or 0) < 40 then u.speed = 60 end
      if alt then u.alt = alt end
    end
  end
  return tpl
end

local function airSpawn(template, alias, from, altitude)
  local sp = spawner(template, alias)
  if not sp then return nil end
  local ground = dcs.terrainHeight(from)
  local msl = ground + altitude
  if sp.SpawnTemplate then dcs.prepareAirTemplate(sp.SpawnTemplate, msl) end
  return sp:SpawnFromVec3(vec3(from, msl))
end

function dcs.routeGroup(groupName, point, onRoad, speedKmh)
  local dest = util.toVec2(point)
  if onRoad then
    local road = dcs.roadPoint(dest)
    if road and util.distance(road, dest) < 2000 then dest = road end
  end
  local action = onRoad and "On Road" or "Off Road"
  local speed = routeSpeed(speedKmh or (onRoad and 80 or 20))
  if CTD.world and CTD.world.rememberRoute then
    CTD.world.rememberRoute(groupName, dest, onRoad == true, speedKmh or (onRoad and 80 or 20))
  end
  local from = dcs.groupPosition(groupName) or dest
  local task = {
    id = "Mission",
    params = {
      route = {
        points = {
          { x = from.x, y = from.y, type = action, action = action, speed = speed, speed_locked = false },
          { x = dest.x, y = dest.y, type = action, action = action, speed = speed, speed_locked = false },
        },
      },
    },
  }
  local g = Group and Group.getByName and Group.getByName(groupName)
  if g and g.isExist and g:isExist() and g.getController then
    local controller = g:getController()
    if controller and controller.setTask and pcall(controller.setTask, controller, task) then return end
  end
  if not GROUP or not COORDINATE then return end
  local moose = GROUP:FindByName(groupName)
  if not moose or not moose:IsAlive() then return end
  local to = COORDINATE:NewFromVec2(dest)
  local kmh = math.floor(speed * 3.6)
  if onRoad then moose:RouteGroundOnRoad(to, kmh, 0, "On Road") else moose:RouteGroundTo(to, kmh, "Off Road", 0) end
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

function dcs.groupNamesWithPrefix(prefix)
  local out = {}
  if type(prefix) ~= "string" or prefix == "" or not coalition or not coalition.getGroups then return out end
  for _, sideId in ipairs({ 0, 1, 2 }) do
    for _, g in ipairs(coalition.getGroups(sideId, Group.Category.GROUND) or {}) do
      -- getGroups can return a group DCS has already removed. getName then throws
      -- "Group doesn't exist" and that abort stops the rest of startup.
      local ok, name = pcall(function()
        if not g:isExist() then return nil end
        return g:getName()
      end)
      if ok and type(name) == "string" and name:sub(1, #prefix) == prefix then
        out[#out + 1] = name
      end
    end
  end
  return out
end

-- A built outpost is the CTLD group (unit type "outpost"), not a static tent.
-- The unit name often ends in #001 while the group name is the part before that.
function dcs.removeObject(name)
  if type(name) ~= "string" or name == "" then return end
  dcs.destroyStatic(name)
  dcs.destroyGroup(name)
  dcs.destroyUnit(name)
  if Unit and Unit.getByName then
    local ok, u = pcall(Unit.getByName, name)
    if ok and u and u.getGroup then
      local g = u:getGroup()
      if g and g.destroy then pcall(function() g:destroy() end) end
    end
  end
  local hash = string.find(name, "#", 1, true)
  if hash and hash > 1 then dcs.destroyGroup(name:sub(1, hash - 1)) end
end

function dcs.destroyUnit(unitName)
  local u = Unit.getByName(unitName)
  if u and u:isExist() then u:destroy() end
end

function dcs.unitExists(unitName)
  if type(unitName) ~= "string" or unitName == "" or not Unit or not Unit.getByName then return false end
  local ok, u = pcall(Unit.getByName, unitName)
  return ok and u ~= nil and u.isExist ~= nil and u:isExist()
end

-- MOOSE keeps its own index of group radio items by group name. When the aircraft is replaced,
-- the index can still hold "CTLD" or "CSAR" while DCS no longer shows it, and MENU_GROUP:New then
-- returns the cached item without adding it. Both sides are cleared so the next build adds it again.
function dcs.resetGroupMenu(group, rootText)
  if not group or not group.GetName or type(rootText) ~= "string" then return false end
  local name = group:GetName()
  local index = MENU_INDEX and MENU_INDEX.Group and MENU_INDEX.Group[name]
  if index and index.Menus then
    local root = "@" .. rootText
    for path in pairs(index.Menus) do
      if path == root or path:sub(1, #root + 1) == root .. "@" then index.Menus[path] = nil end
    end
  end
  local okId, id = pcall(function() return group:GetID() end)
  if okId and id and missionCommands and missionCommands.removeItemForGroup then
    local ok, err = pcall(missionCommands.removeItemForGroup, id, { rootText })
    if not ok then util.log("menu reset %s for %s: %s", rootText, tostring(name), tostring(err)) end
  end
  return true
end

function dcs.destroyWeapon(weapon)
  if weapon and weapon.isExist and weapon:isExist() then weapon:destroy() end
end

function dcs.weaponInFlight(weapon)
  if not weapon or not weapon.isExist then return false end
  local ok, alive = pcall(weapon.isExist, weapon)
  return ok and alive == true
end

local HELO_AGL = 304.8 -- 1000 ft above the ground, not above the sea
local HELO_CRUISE = 60
local HELO_FINAL = 25
-- Mi-26 top speed is about 295 km/h (82 m/s, 159 kt).
local HELO_FULL = 80
local HELO_APPROACH = 35

-- The highest ground within radius. A single sample in a valley is how an aircraft ends up in the next hill.
local function highGround(center, radius)
  local c = util.toVec2(center)
  local top = dcs.terrainHeight(c)
  for i = 0, 7 do
    local a = i * math.pi / 4
    local h = dcs.terrainHeight({ x = c.x + math.cos(a) * radius, y = c.y + math.sin(a) * radius })
    if h > top then top = h end
  end
  return top
end

-- Radio altitude is height above the ground. A barometric 1000 ft is 1000 ft above the sea, which is inside these hills.
function dcs.altitudeAboveGround(point, meters)
  local agl = tonumber(meters) or HELO_AGL
  if agl < 50 then agl = 50 end
  return { agl = agl, alt_type = "RADIO", ground = highGround(point, 300) }
end

local function freshGroupName(alias)
  local name
  for _ = 1, 99 do
    dcs.spawnSerial = (dcs.spawnSerial or 0) + 1
    name = string.format("%s#%03d", alias, dcs.spawnSerial)
    if not Group or not Group.getByName then return name end
    local ok, existing = pcall(Group.getByName, name)
    if not (ok and existing) then return name end
  end
  return name
end

local function heloTemplate(template)
  local info = {
    type = "Mi-26",
    skill = "High",
    country = country and country.id and country.id.RUSSIA or 0,
    payload = { pylons = {}, fuel = 9600, flare = 192, chaff = 192, gun = 100 },
    livery = "Russia",
    onboard = "020",
    callsign = 101,
  }
  local record = _DATABASE and _DATABASE.Templates and _DATABASE.Templates.Groups and _DATABASE.Templates.Groups[template]
  local src = record and record.Template and record.Template.units and record.Template.units[1]
  if type(src) == "table" then
    if type(src.type) == "string" and src.type ~= "" then info.type = src.type end
    if type(src.skill) == "string" then info.skill = src.skill end
    if src.livery_id then info.livery = src.livery_id end
    if src.onboard_num then info.onboard = src.onboard_num end
    if src.callsign then info.callsign = src.callsign end
    if type(src.payload) == "table" then info.payload = src.payload end
  end
  if record and type(record.CountryID) == "number" then info.country = record.CountryID end
  if Group and Group.getByName then
    local okG, g = pcall(Group.getByName, template)
    if okG and g and g.getUnit then
      local okU, u = pcall(g.getUnit, g, 1)
      if okU and u then
        local okT, t = pcall(u.getTypeName, u)
        if okT and type(t) == "string" and t ~= "" then info.type = t end
        local okC, c = pcall(u.getCountry, u)
        if okC and type(c) == "number" then info.country = c end
      end
    end
  end
  return info
end

local function airPoint(p, alt, altType, speed)
  return {
    type = "Turning Point",
    action = "Turning Point",
    x = p.x,
    y = p.y,
    alt = alt,
    alt_type = altType,
    speed = speed,
    speed_locked = true,
    ETA = 0,
    ETA_locked = false,
    formation_template = "",
    task = { id = "ComboTask", params = { tasks = {} } },
  }
end

-- The Mi-26 template is TakeOffGround. MOOSE copies that template again on every spawn and DCS
-- starts it on the surface, so the altitude never matters. This writes an airborne group directly.
function dcs.spawnHeloLanding(template, from, to, alias)
  if not coalition or not coalition.addGroup or not Group or not Group.Category then return nil end
  local fromV, toV = util.toVec2(from), util.toVec2(to)
  local info = heloTemplate(template)
  local spawnAlt = dcs.altitudeAboveGround(fromV, HELO_AGL)
  local dx, dy = toV.x - fromV.x, toV.y - fromV.y
  local dist = math.sqrt(dx * dx + dy * dy)
  local heading = math.atan2(dx, dy)
  if heading < 0 then heading = heading + 2 * math.pi end
  local function leg(p, speed)
    local alt = dcs.altitudeAboveGround(p, HELO_AGL)
    return airPoint(p, alt.agl, alt.alt_type, speed), alt
  end
  local first, _ = leg(fromV, HELO_CRUISE)
  first.ETA_locked = true
  local points = { first }
  if dist > 3000 then
    local t = (dist - 2000) / dist
    local mid = leg({ x = fromV.x + dx * t, y = fromV.y + dy * t }, HELO_CRUISE)
    points[#points + 1] = mid
  end
  local last = leg(toV, HELO_FINAL)
  points[#points + 1] = last
  local name = freshGroupName(alias)
  local groupData = {
    name = name,
    task = "Transport",
    tasks = {},
    uncontrolled = false,
    lateActivation = false,
    visible = false,
    hidden = false,
    communication = true,
    start_time = 0,
    modulation = 0,
    frequency = 251,
    x = fromV.x,
    y = fromV.y,
    route = { points = points },
    units = {
      {
        name = name .. "-01",
        type = info.type,
        skill = info.skill,
        x = fromV.x,
        y = fromV.y,
        alt = spawnAlt.agl,
        alt_type = spawnAlt.alt_type,
        speed = HELO_CRUISE,
        heading = heading,
        psi = -heading,
        livery_id = info.livery,
        onboard_num = info.onboard,
        callsign = info.callsign,
        payload = info.payload,
      },
    },
  }
  local function add(data)
    local okAdd, spawned = pcall(coalition.addGroup, info.country, Group.Category.HELICOPTER, data)
    if not okAdd then
      util.log("%s spawn failed: %s", data.name, tostring(spawned))
      return nil
    end
    if not spawned and Group.getByName then
      local okG, found = pcall(Group.getByName, data.name)
      spawned = okG and found or nil
    end
    return spawned
  end
  local g = add(groupData)
  if g and g.getUnit then
    local okU, u = pcall(g.getUnit, g, 1)
    local okP, p
    if okU and u and u.getPoint then okP, p = pcall(u.getPoint, u) end
    if okP and type(p) == "table" and type(p.y) == "number" then
      local ground = dcs.terrainHeight(p)
      local aglNow = p.y - ground
      -- Radio was ignored and the aircraft is at a sea-level height, inside the hill. Place it again
      -- at the ground we just measured plus 1000 ft.
      if aglNow < spawnAlt.agl - 30 then
        if g.destroy then pcall(g.destroy, g) end
        local raised = ground + spawnAlt.agl
        name = freshGroupName(alias)
        groupData.name = name
        groupData.units[1].name = name .. "-01"
        groupData.units[1].alt = raised
        groupData.units[1].alt_type = "BARO"
        groupData.route.points[1].alt = raised
        groupData.route.points[1].alt_type = "BARO"
        util.log("%s was %.0f m above ground %.0f, raising to %.0f", groupData.units[1].type, aglNow, ground, raised)
        g = add(groupData)
      end
    end
  end
  if g and g.getController and AI and AI.Option and AI.Option.Air and AI.Option.Air.id then
    local okC, controller = pcall(g.getController, g)
    if okC and controller and controller.setOption and AI.Option.Air.val and AI.Option.Air.val.REACTION_ON_THREAT then
      pcall(controller.setOption, controller, AI.Option.Air.id.REACTION_ON_THREAT, AI.Option.Air.val.REACTION_ON_THREAT.NO_REACTION)
    end
  end
  if not g then
    util.log("%s did not appear", name)
    return nil
  end
  util.log("%s spawn x=%.0f z=%.0f ground=%.0f agl=%.0f type=%s alt_type=%s", name, fromV.x, fromV.y, spawnAlt.ground, groupData.units[1].alt, info.type, groupData.units[1].alt_type)
  return name
end

-- The Mi-26 sits on the red FARP pad with the engines running and lifts off toward the factory.
-- Nothing is spawned here until a factory is destroyed. The cruise after takeoff is 1000 ft above the ground.
function dcs.spawnHeloHot(template, pad, dest, alias)
  if not coalition or not coalition.addGroup or not Group or not Group.Category then return nil end
  local fromV, toV = util.toVec2(pad), util.toVec2(dest)
  local info = heloTemplate(template)
  local dx, dy = toV.x - fromV.x, toV.y - fromV.y
  local dist = math.sqrt(dx * dx + dy * dy)
  local heading = math.atan2(dx, dy)
  if heading < 0 then heading = heading + 2 * math.pi end
  local function leg(p, speed)
    local alt = dcs.altitudeAboveGround(p, HELO_AGL)
    return airPoint(p, alt.agl, alt.alt_type, speed)
  end
  local depart = {
    type = "TakeOffGroundHot",
    action = "From Ground Area Hot",
    x = fromV.x,
    y = fromV.y,
    alt = 0,
    alt_type = "RADIO",
    speed = 0,
    speed_locked = true,
    ETA = 0,
    ETA_locked = true,
    formation_template = "",
    task = { id = "ComboTask", params = { tasks = {} } },
  }
  -- A waypoint's speed is the speed flown to reach it. Full speed to 2 km short, then slow for the landing.
  local fcfg = CTD.config.factory or {}
  local full = fcfg.repairSpeed or HELO_FULL
  local approach = fcfg.repairApproachSpeed or HELO_APPROACH
  local slowFrom = fcfg.repairSlowdownMeters or 2000
  local points = { depart }
  if dist > 2500 then
    local t = 1500 / dist
    points[#points + 1] = leg({ x = fromV.x + dx * t, y = fromV.y + dy * t }, full)
  end
  if dist > 1500 + slowFrom + 500 then
    local t = (dist - slowFrom) / dist
    points[#points + 1] = leg({ x = fromV.x + dx * t, y = fromV.y + dy * t }, full)
  end
  points[#points + 1] = leg(toV, approach)
  local name = freshGroupName(alias)
  local groupData = {
    name = name,
    task = "Transport",
    tasks = {},
    uncontrolled = false,
    lateActivation = false,
    visible = false,
    hidden = false,
    communication = true,
    start_time = 0,
    modulation = 0,
    frequency = 251,
    x = fromV.x,
    y = fromV.y,
    route = { points = points },
    units = {
      {
        name = name .. "-01",
        type = info.type,
        skill = info.skill,
        x = fromV.x,
        y = fromV.y,
        alt = 0,
        alt_type = "RADIO",
        speed = 0,
        heading = heading,
        psi = -heading,
        livery_id = info.livery,
        onboard_num = info.onboard,
        callsign = info.callsign,
        payload = info.payload,
      },
    },
  }
  local ok, g = pcall(coalition.addGroup, info.country, Group.Category.HELICOPTER, groupData)
  if not ok then
    util.log("%s hot spawn failed: %s", name, tostring(g))
    return nil
  end
  if not g and Group.getByName then
    local okG, found = pcall(Group.getByName, name)
    g = okG and found or nil
  end
  if not g then
    util.log("%s did not appear", name)
    return nil
  end
  util.log("%s hot pad x=%.0f z=%.0f heading toward factory", name, fromV.x, fromV.y)
  return name
end

-- The blue FARP layout, placed for red. The pad is the zone center. The truck is a UAZ.
function dcs.spawnRedFarp(site)
  if type(site) ~= "table" or not site.point or type(site.name) ~= "string" or site.name == "" then return nil end
  local origin = util.toVec2(site.point)
  local function missing(name)
    if dcs.objectExists and dcs.objectExists(name) then return false end
    if dcs.isStaticAlive and dcs.isStaticAlive(name) then return false end
    if dcs.unitExists and dcs.unitExists(name) then return false end
    return true
  end
  if missing(site.name) then
    local countryId = country and country.id and country.id.RUSSIA or 0
    local data = {
      name = site.name,
      type = "FARP",
      category = "Heliports",
      shape_name = "FARPS",
      x = origin.x,
      y = origin.y,
      heading = 0,
      dead = false,
    }
    if coalition and coalition.addStaticObject then
      local ok, err = pcall(coalition.addStaticObject, countryId, data)
      if not ok then util.log("red FARP pad %s failed: %s", site.name, tostring(err)) end
    end
  end
  local utility = CTD.config.redFarp and CTD.config.redFarp.utility or "UAZ-469"
  for _, piece in ipairs((CTD.config.farp and CTD.config.farp.services) or {}) do
    local spot = util.offset(origin, math.rad(piece.bearing or 0), piece.dist or 40)
    -- "<name> Humvee" is a blue service vehicle to logistics. The red one is the Truck.
    local objectName = site.name .. " " .. (piece.kind == "vehicle" and "Truck" or piece.label)
    if piece.kind == "vehicle" and dcs.destroyGroup then
      for _, stale in ipairs({ site.name .. " Humvee", site.name .. " Tent Humvee" }) do
        if (dcs.unitExists and dcs.unitExists(stale)) or (dcs.groupAliveCount and dcs.groupAliveCount(stale) > 0) then
          dcs.destroyGroup(stale)
        end
      end
    end
    if missing(objectName) then
      if piece.kind == "vehicle" then
        if dcs.spawnGround then dcs.spawnGround(objectName, utility, spot, "red", piece.heading or 90) end
      elseif dcs.spawnStatic then
        dcs.spawnStatic(objectName, piece.typeName, spot, piece.heading or 0, piece.shape)
      end
    end
  end
  return site.name
end

-- A Land waypoint is for an airfield or a pad. The field landing is the Land task, sent only overhead.
function dcs.orderLanding(groupName, point)
  if not Group or not Group.getByName then return false end
  local ok, g = pcall(Group.getByName, groupName)
  if not ok or not g or not g.isExist or not g:isExist() then return false end
  local controller = g:getController()
  if not controller or not controller.setTask then return false end
  local dest = util.toVec2(point)
  local landTask = {
    id = "Land",
    params = {
      point = { x = dest.x, y = dest.y },
      durationFlag = true,
      duration = 3600,
    },
  }
  local okSet, err = pcall(controller.setTask, controller, landTask)
  if not okSet then util.log("%s land order failed: %s", groupName, tostring(err)) end
  return okSet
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
  if not world or not world.getAirbases then return out end
  local okList, list = pcall(world.getAirbases)
  if not okList or type(list) ~= "table" then return out end
  for _, ab in ipairs(list) do
    -- A decommissioned FARP pad stays in the airbase list after its static is destroyed, with no desc.
    local ok, row = pcall(function()
      local desc = ab:getDesc()
      if type(desc) ~= "table" then return nil end
      local p = ab:getPoint()
      local name = ab:getName()
      local kind = ({ [0] = "airdrome", [1] = "helipad", [2] = "ship" })[desc.category] or "helipad"
      -- HS02 and the other helicopter pads are stored as airdromes, but they are not logistics airfields.
      local logistics = kind == "airdrome"
      local runway = longestRunway(ab)
      if runway > 0 and runway < 1000 then logistics = false end
      if string.match(name, "^HS%d") then logistics = false end
      local okId, id = pcall(function() return ab:getID() end)
      return {
        name = name,
        id = okId and tonumber(id) or nil,
        point = { x = p.x, y = p.z },
        kind = kind,
        coalition = SIDES[ab:getCoalition()],
        logistics = logistics,
      }
    end)
    if ok and row then table.insert(out, row) end
  end
  return out
end

-- DCS reports runways, taxiways, aprons, and ramps all as the RUNWAY surface.
function dcs.isPaved(point)
  if not land or not land.getSurfaceType or not land.SurfaceType or not point then return false end
  local p = util.toVec2(point)
  local ok, kind = pcall(land.getSurfaceType, { x = p.x, y = p.y })
  return ok and kind == land.SurfaceType.RUNWAY
end

-- getRunways gives a course whose sign differs between maps. The direction that lies on paved
-- surface is the runway axis.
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

-- Every airdrome within reach of a point: its center, coalition, runways as rectangles, and parking spots.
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

-- True when a building, static, or unit is within radius of the point.
function dcs.objectNear(point, radius)
  if not world or not world.searchObjects or not Object or not Object.Category then return false end
  local found = false
  local volume = { id = world.VolumeType.SPHERE, params = { point = vec3(point), radius = radius } }
  local cats = { Object.Category.SCENERY, Object.Category.STATIC, Object.Category.UNIT }
  pcall(world.searchObjects, cats, volume, function()
    found = true
    return false
  end)
  return found
end

-- Highest height difference between the point and four spots around it, in meters.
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

-- FARP pads. DCS returns a pad from world.getAirbases with the helipad category; the static
-- object list may not include it.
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

function dcs.padExists(name)
  if dcs.objectExists(name) then return true end
  if not Airbase or not Airbase.getByName then return false end
  local ok, ab = pcall(Airbase.getByName, name)
  if not ok or not ab then return false end
  local okDesc, desc = pcall(function() return ab:getDesc() end)
  return okDesc and desc ~= nil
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

-- A numeric surface type means the point is inside the loaded map. A failed call is off the map.
function dcs.onMap(point)
  if type(point) ~= "table" or type(point.x) ~= "number" then return false end
  if not land or not land.getSurfaceType then return true end
  local p = util.toVec2(point)
  local ok, surface = pcall(land.getSurfaceType, { x = p.x, y = p.y })
  return ok and type(surface) == "number"
end

-- coord.LLtoLO(latitude, longitude, altitude) returns the vec3. y on that vec3 is up, so the
-- ground point keeps x and z.
function dcs.pointFromLatLon(lat, lon)
  if not coord or not coord.LLtoLO or type(lat) ~= "number" or type(lon) ~= "number" then return nil end
  if lat < -90 or lat > 90 or lon < -180 or lon > 180 then return nil end
  local ok, point = pcall(coord.LLtoLO, lat, lon, 0)
  if not ok or type(point) ~= "table" or type(point.x) ~= "number" then return nil end
  local vec = { x = point.x, y = point.z }
  if type(vec.y) ~= "number" or not dcs.onMap(vec) then return nil end
  return vec
end

-- coord.MGRStoLL takes { UTMZone, MGRSDigraph, Easting, Northing } and returns latitude, longitude.
-- Easting and Northing are meters inside the 100 km square.
function dcs.pointFromMGRS(utmZone, digraph, easting, northing)
  if not coord or not coord.MGRStoLL then return nil end
  if type(utmZone) ~= "string" or type(digraph) ~= "string" then return nil end
  if type(easting) ~= "number" or type(northing) ~= "number" then return nil end
  local ok, lat, lon = pcall(coord.MGRStoLL, {
    UTMZone = utmZone, MGRSDigraph = digraph, Easting = easting, Northing = northing,
  })
  if not ok or type(lat) ~= "number" or type(lon) ~= "number" then return nil end
  return dcs.pointFromLatLon(lat, lon)
end

-- 37S BV 12345 67890, the 1 m grid.
function dcs.mgrsFull(point)
  if not coord or not coord.LOtoLL or not coord.LLtoMGRS or not point then return nil end
  local ok, lat, lon = pcall(coord.LOtoLL, vec3(point, 0))
  if not ok or not lat then return nil end
  local converted, m = pcall(coord.LLtoMGRS, lat, lon)
  if not converted or type(m) ~= "table" then return nil end
  return util.mgrsText(m)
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

function dcs.drawCircle(id, side, point, radius, lineColor, fillColor, text, lineType)
  dcs.removeDrawing(id)
  local sideId = SIDE_IDS[side] or -1
  local circleId, textId = dcs.nextDrawId, dcs.nextDrawId + 1
  dcs.nextDrawId = dcs.nextDrawId + 2
  -- lineType 1 is solid. 2 is dashed (Hoggit DCS_func_lineToAll line types, same enumerator).
  trigger.action.circleToAll(sideId, circleId, vec3(point), radius, lineColor, fillColor, lineType or 1, true, "")
  local ids = { circleId }
  if text then
    local labelPoint = { x = util.toVec2(point).x + radius * 0.7, y = util.toVec2(point).y }
    trigger.action.textToAll(sideId, textId, vec3(labelPoint), { 1, 1, 1, 1 }, { 0, 0, 0, 0.4 }, 12, true, text)
    table.insert(ids, textId)
  end
  dcs.drawIds[id] = ids
end

-- Intel ring: a dotted circle with black text and no box. circleToAll lineType 3 is dotted.
function dcs.drawIntelRing(id, side, point, radius, text)
  dcs.removeDrawing(id)
  local sideId = SIDE_IDS[side] or -1
  local circleId, textId = dcs.nextDrawId, dcs.nextDrawId + 1
  dcs.nextDrawId = dcs.nextDrawId + 2
  trigger.action.circleToAll(sideId, circleId, vec3(point), radius, { 0, 0, 0, 1 }, { 0, 0, 0, 0 }, 3, true, "")
  trigger.action.textToAll(sideId, textId, vec3(point), { 0, 0, 0, 1 }, { 0, 0, 0, 0 }, 14, true, text)
  dcs.drawIds[id] = { circleId, textId }
end

-- Exact intel: a 10 m black square centered on the object, a zooming black square, and one label.
-- rectToAll is a fixed size on the ground. textToAll scales with the F10 zoom (Hoggit
-- DCS_func_textToAll), the same way the label does, so that square covers less ground up
-- close and more when the map is pulled back. textToAll has a font size and no bold.
function dcs.drawIntelSquare(id, side, point, half, text)
  dcs.removeDrawing(id)
  local sideId = SIDE_IDS[side] or -1
  local p = util.toVec2(point)
  local rectId, scaleId, textId = dcs.nextDrawId, dcs.nextDrawId + 1, dcs.nextDrawId + 2
  dcs.nextDrawId = dcs.nextDrawId + 3
  local ink = { 0, 0, 0, 1 }
  trigger.action.rectToAll(sideId, rectId, vec3({ x = p.x - half, y = p.y - half }), vec3({ x = p.x + half, y = p.y + half }),
    ink, ink, 1, true, "")
  trigger.action.textToAll(sideId, scaleId, vec3(p), ink, ink, 8, true, "#")
  trigger.action.textToAll(sideId, textId, vec3({ x = p.x, y = p.y + half + 20 }),
    ink, { 0, 0, 0, 0 }, 16, true, text)
  dcs.drawIds[id] = { rectId, scaleId, textId }
end

-- Closed or open chain. Hoggit DCS_func_lineToAll: one mark per segment, lineType 2 dashed.
function dcs.drawPolyline(id, side, points, color, closed)
  dcs.removeDrawing(id)
  if not points or #points < 2 or not trigger.action.lineToAll then return end
  local sideId = SIDE_IDS[side] or -1
  local ids = {}
  local n = #points
  local count = closed and n or (n - 1)
  for i = 1, count do
    local a = points[i]
    local b = points[(i % n) + 1]
    local dx, dy = b.x - a.x, b.y - a.y
    if dx * dx + dy * dy > 0.25 then
      local lineId = dcs.nextDrawId
      dcs.nextDrawId = dcs.nextDrawId + 1
      trigger.action.lineToAll(sideId, lineId, vec3(a), vec3(b), color, 2, true, "")
      ids[#ids + 1] = lineId
    end
  end
  dcs.drawIds[id] = ids
end

-- Axis-aligned rectangle. Hoggit DCS_func_rectToAll: the mark runs from startPoint
-- in one corner to endPoint in the opposite corner.
function dcs.drawRect(id, side, corner, opposite, lineColor, fillColor, text)
  dcs.removeDrawing(id)
  local sideId = SIDE_IDS[side] or -1
  local rectId, textId = dcs.nextDrawId, dcs.nextDrawId + 1
  dcs.nextDrawId = dcs.nextDrawId + 2
  trigger.action.rectToAll(sideId, rectId, vec3(corner), vec3(opposite), lineColor, fillColor, 1, true, "")
  local ids = { rectId }
  if text then
    local a, b = util.toVec2(corner), util.toVec2(opposite)
    local labelPoint = { x = (a.x + b.x) / 2, y = (a.y + b.y) / 2 }
    trigger.action.textToAll(sideId, textId, vec3(labelPoint), { 1, 1, 1, 1 }, { 0, 0, 0, 0.4 }, 12, true, text)
    table.insert(ids, textId)
  end
  dcs.drawIds[id] = ids
end

function dcs.message(side, text, duration, clear)
  duration = duration or 10
  if side == "all" then
    if clear then
      local ok = pcall(trigger.action.outText, text, duration, true)
      if ok then return end
    end
    trigger.action.outText(text, duration)
  else
    trigger.action.outTextForCoalition(SIDE_IDS[side], text, duration)
  end
end

function dcs.inWater(point)
  if not land or not land.getSurfaceType or not land.SurfaceType or not point then return false end
  local p = util.toVec2(point)
  local ok, kind = pcall(land.getSurfaceType, { x = p.x, y = p.y })
  if not ok or type(kind) ~= "number" then return false end
  return kind == land.SurfaceType.WATER or kind == land.SurfaceType.SHALLOW_WATER
end

function dcs.messageToUnit(unitName, text, duration, clearView)
  local u = Unit.getByName(unitName)
  if u and u:isExist() then
    -- clearView replaces the previous line. The Fat Cow countdown uses that so the minutes do not stack.
    -- outTextForUnit draws in the top-right message area.
    -- https://wiki.hoggitworld.com/view/DCS_func_outTextForUnit
    trigger.action.outTextForUnit(u:getID(), text, duration or 10, clearView == true)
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

-- The skill the editor or a SPAWN template gave a unit. DCS has no getter on a live unit.
-- Script spawns note theirs in dcs.skills.
dcs.skills = dcs.skills or {}
local function unitSkill(name, typeName)
  if dcs.skills[name] then return dcs.skills[name] end
  local db = _DATABASE and _DATABASE.Templates and _DATABASE.Templates.Units
  local rec = db and db[name]
  local skill = rec and rec.Template and rec.Template.skill
  if type(skill) == "string" and skill ~= "Random" then return skill end
  return (typeName or ""):sub(1, 7) == "NASAMS_" and "Excellent" or "Average"
end

local function snapshotGroup(g, kind)
  if not g or not g:isExist() then return nil end
  local units = {}
  for _, u in ipairs(g:getUnits() or {}) do
    if u:isExist() and u:getLife() > 0 then
      if u.getPlayerName and u:getPlayerName() then return nil end
      local p = u:getPoint()
      units[#units + 1] = {
        name = u:getName(),
        type = u:getTypeName(),
        x = p.x,
        y = p.z,
        heading = headingOf(u),
        skill = unitSkill(u:getName(), u:getTypeName()),
      }
    end
  end
  if #units == 0 then return nil end
  return {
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

-- Ground groups, ships, and statics that are actually in the world right now.
function dcs.snapshotGround()
  if not coalition or not coalition.getGroups then return {} end
  local out = {}
  local function pushGroup(g, kind)
    local obj = snapshotGroup(g, kind)
    if obj then out[#out + 1] = obj end
  end
  for _, sideId in ipairs({ 0, 1, 2 }) do
    for _, g in ipairs(coalition.getGroups(sideId, Group.Category.GROUND) or {}) do
      pcall(pushGroup, g, "vehicle")
    end
    if Group.Category.SHIP then
      for _, g in ipairs(coalition.getGroups(sideId, Group.Category.SHIP) or {}) do
        pcall(pushGroup, g, "ship")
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
      skill = unit.skill or "Average",
      x = unit.x or obj.x or 0,
      y = unit.y or obj.y or 0,
      heading = unit.heading or obj.heading or 0,
      playerCanDrive = false,
      transportable = { randomTransportable = false },
    }
  end
  if #units == 0 then return false end
  local x, y = obj.x or units[1].x, obj.y or units[1].y
  local dest = obj.route
  local points
  if type(dest) == "table" and dest.x and dest.y and not dest.hold then
    local action = dest.onRoad and "On Road" or "Off Road"
    local speed = routeSpeed(dest.speed or (dest.onRoad and 80 or 20))
    points = {
      { x = x, y = y, type = action, action = action, speed = speed, speed_locked = false },
      { x = dest.x, y = dest.y, type = action, action = action, speed = speed, speed_locked = false },
    }
  else
    points = { { x = x, y = y, type = "Off Road", action = "Off Road", speed = 0 } }
  end
  local hide = obj.coalition == "red" and obj.kind ~= "ship"
  local groupData = {
    visible = not hide,
    hidden = hide,
    task = "Ground Nothing",
    name = obj.name,
    x = x,
    y = y,
    route = { points = points },
    units = units,
  }
  local category = obj.kind == "ship" and Group.Category.SHIP or Group.Category.GROUND
  local ok = pcall(coalition.addGroup, obj.country or country.id.USA, category, groupData)
  return ok
end

-- DCS cannot reload a live ground unit from Lua. This puts the group back with only its living
-- units, under the same names, where they stand now, so every one of them is full again.
-- Dead units stay dead. A remembered destination is driven to again.
function dcs.respawnInPlace(groupName)
  if not Group or not Group.getByName or not coalition or not coalition.addGroup then return false end
  local ok, g = pcall(Group.getByName, groupName)
  if not ok or not g then return false end
  local okS, obj = pcall(snapshotGroup, g, "vehicle")
  if not okS or not obj then return false end
  local route = CTD.state and CTD.state.routes and CTD.state.routes[groupName]
  if type(route) == "table" and route.x and route.y then
    obj.route = { x = route.x, y = route.y, onRoad = route.onRoad == true, speed = route.speed or 80 }
  end
  return dcs.spawnSnapshot(obj)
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

-- The logistics tent sits on the zone center. A FARP tent sits 70 m off its pad, so this is separate.
function dcs.spawnFarpTent(name, point)
  if type(name) ~= "string" or name == "" or dcs.objectExists(name) then return false end
  local spot = COORDINATE:NewFromVec2(util.toVec2(point))
  local obj = SPAWNSTATIC:NewFromType("FARP Tent", "Fortifications", country.id.USA)
  obj:InitShape("PalatkaB")
  obj:SpawnFromCoordinate(spot, 90, name)
  return true
end

-- `point` is the building aircraft. The tent, fuel, ammo, and windsock are placed from that point.
-- The invisible pad is 10 m to the right so its F10 icon is not under the player. Rearm reaches about 100 m.
-- Type and shape: ENUMS.FARPObjectTypeNamesAndShape[INVISIBLE] is "Invisible FARP" / "invisiblefarp".
-- InitFARP registers the ATC frequency the rearm radio calls. Dynamic spawn stays off.
-- A script-spawned FARP warehouse starts empty. This pad is not given the normal FARP shelf.
function dcs.spawnFatcow(name, point, headingDeg, freq)
  if type(name) ~= "string" or name == "" or not SPAWNSTATIC or not COORDINATE then return nil end
  local vec = util.toVec2(point)
  local heading = headingDeg or 0
  local ahead = (CTD.config.kits and CTD.config.kits.uhRepair and CTD.config.kits.uhRepair.ahead) or 25
  local padSide = (CTD.config.kits and CTD.config.kits.uhRepair and CTD.config.kits.uhRepair.padSide) or 10
  local padVec = util.offset(vec, math.rad(heading + 90), padSide)
  local pad = COORDINATE:NewFromVec2(padVec)
  local helipad = SPAWNSTATIC:NewFromType("Invisible FARP", "Heliports", country.id.USA)
  helipad:InitShape("invisiblefarp")
  if CALLSIGN and CALLSIGN.FARP and radio and radio.modulation then
    helipad:InitFARP(CALLSIGN.FARP.Berlin, freq or 132.5, radio.modulation.AM, false, false)
  end
  -- MOOSE registers the new pad by walking every airbase. A leftover FARP makes getID() throw
  -- "Airbase doesn't exist" from inside this spawn. The pad is already in the world by then.
  -- Catch that and still place the tent, fuel, ammo, and windsock.
  local okPad, errPad = pcall(function() helipad:SpawnFromCoordinate(pad, heading, name) end)
  if not okPad then util.log("Fat Cow pad %s spawn reported: %s", name, tostring(errPad)) end
  local pieces = { name }
  local services = {
    { label = "Tent", typeName = "FARP Tent", shape = "PalatkaB", category = "Fortifications", dist = ahead + 5, bearing = 0, face = 90 },
    { label = "Fuel", typeName = "FARP Fuel Depot", shape = "GSM Rus", category = "Fortifications", dist = ahead + 11, bearing = 35, face = 180 },
    { label = "Ammo", typeName = "FARP Ammo Dump Coating", shape = "SetkaKP", category = "Fortifications", dist = ahead + 11, bearing = -35, face = 180 },
    { label = "Windsock", typeName = "Windsock", shape = "H-Windsock_RW", category = "Fortifications", dist = 40, bearing = 180, face = 0 },
  }
  for _, piece in ipairs(services) do
    local spot = util.offset(vec, math.rad(heading + piece.bearing), piece.dist)
    local objectName = name .. " " .. piece.label
    pieces[#pieces + 1] = objectName
    if not dcs.objectExists(objectName) then
      dcs.spawnFatcowPiece(objectName, piece, spot, heading)
    end
  end
  local function clear()
    if dcs.emptyFatcow then dcs.emptyFatcow(name) end
  end
  clear()
  -- The airbase sometimes appears a moment after the pad is created.
  if CTD.after then CTD.after(2, clear) end
  return pieces
end

-- SPAWNSTATIC registers the piece with MOOSE. coalition.addStaticObject is the fallback when that
-- spawn does not leave an object, which is what happened on a later Fat Cow in flight.
function dcs.spawnFatcowPiece(objectName, piece, spot, headingDeg)
  local face = (headingDeg or 0) + (piece.face or 0)
  if SPAWNSTATIC and COORDINATE and country and country.id then
    local ok, err = pcall(function()
      local obj = SPAWNSTATIC:NewFromType(piece.typeName, piece.category, country.id.USA)
      if piece.shape then obj:InitShape(piece.shape) end
      obj:SpawnFromCoordinate(COORDINATE:NewFromVec2(spot), face, objectName)
    end)
    if ok and dcs.objectExists(objectName) then return true end
    if not ok then util.log("Fat Cow piece %s failed: %s", objectName, tostring(err)) end
  end
  if not (coalition and coalition.addStaticObject and country and country.id) then return false end
  local data = {
    name = objectName,
    type = piece.typeName,
    category = piece.category or "Fortifications",
    shape_name = piece.shape,
    x = spot.x,
    y = spot.y,
    heading = math.rad(face),
    dead = false,
  }
  local ok, result = pcall(coalition.addStaticObject, country.id.USA, data)
  if ok and (result or dcs.objectExists(objectName)) then return true end
  util.log("Fat Cow piece %s was not created: %s", objectName, tostring(result))
  return false
end

-- Jet fuel, gasoline, MW50, and diesel, plus any weapons already delivered.
function dcs.emptyFatcow(name)
  local wh = dcs.farpWarehouse(name)
  if not wh then return false end
  if wh.setLiquidAmount then
    for liquid = 0, 3 do
      pcall(function() wh:setLiquidAmount(liquid, 0) end)
    end
  end
  if wh.getInventory and wh.setItem then
    local ok, inv = pcall(function() return wh:getInventory() end)
    if ok and type(inv) == "table" then
      local function zero(item)
        if type(item) == "string" then pcall(function() wh:setItem(item, 0) end) end
      end
      for item, amount in pairs(inv.weapon or inv.weapons or {}) do
        zero(item)
        if type(amount) == "table" then
          for nested in pairs(amount) do zero(nested) end
        end
      end
    end
  end
  return true
end

-- DCS does not remove a FARP from the F10 map. StaticObject:destroy() leaves the icon, then
-- getDesc() is nil and getID() throws "Airbase doesn't exist".
-- https://forum.dcs.world/topic/376502-farps-cannot-be-destroyed-by-any-means-neither-explosionany-bombs-nor-scriptsobjectdestroy/
-- Do not set the coalition to neutral. That is what turned the leftover icon white on the last flight.
-- Empty the warehouse so the leftover icon cannot rearm, then try the destroy calls anyway.
function dcs.destroyFatcowPad(name)
  dcs.emptyFatcow(name)
  if Airbase and Airbase.getByName then
    local ok, ab = pcall(Airbase.getByName, name)
    if ok and ab and ab.destroy then pcall(function() ab:destroy() end) end
  end
  if Object and Object.destroy then
    local okS, static = pcall(StaticObject.getByName, name)
    if okS and static then pcall(Object.destroy, static) end
  end
  dcs.destroyNamed(name)
  dcs.destroyStatic(name)
  local still = dcs.objectExists(name)
  if still then util.log("Fat Cow pad %s is still on the map. DCS did not remove the FARP. Its warehouse is empty.", name) end
  return not still
end

function dcs.spawnFarp(farp)
  if farp.lc then return end
  local pad = COORDINATE:NewFromVec2(util.toVec2(farp))
  -- A pad restored from the editor copy is already there. Fill its warehouse instead of building a second one.
  if not dcs.objectExists(farp.name) then
    dcs.createdPads[farp.name] = true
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

-- Pads spawned by script this session. Their warehouse is not from a mission file, so the shelf
-- and the helicopters are written here. A pad from the file gets those from its warehouse entry.
dcs.createdPads = dcs.createdPads or {}

function dcs.restockPad(name, stock)
  local wh = dcs.farpWarehouse(name)
  if not wh then return false end
  local created = dcs.createdPads[name] == true
  if created then dcs.topUpAirframes(wh) end
  dcs.seedFarpSupplies(wh, stock, created)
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
  local created = dcs.createdPads[farp.name] == true
  if created then dcs.topUpAirframes(wh) end
  dcs.seedFarpSupplies(wh, { missiles = farp.ammoItems }, created)
end

-- Air-to-ground missiles get the saved amount, or 0. That also covers a file the editor saved since
-- the last export, which still says 100. With shelf set, every other weapon gets its supply count:
-- a pad spawned by script has no weapon list, and a limited warehouse then gives every weapon 100.
function dcs.seedFarpSupplies(wh, stock, shelf)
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
        elseif shelf then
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

function dcs.spawnMash(name, point)
  local c = COORDINATE:NewFromVec2(util.toVec2(point))
  local tent = SPAWNSTATIC:NewFromType("Tent04", "Fortifications", country.id.USA)
  tent:InitShape("M92_Tent04")
  tent:SpawnFromCoordinate(c, 0, name .. " tent")
end

function dcs.spawnOutpost(name, point)
  -- Same object the OUTPOST kit places: a ground unit of type "outpost".
  -- The MASH stays on Tent04 in spawnMash.
  if dcs.objectExists(name) then return end
  dcs.spawnVehicle(name, "outpost", point, 0)
end

-- JTAC laser -------------------------------------------------------------------
-- A JTAC looks for red ground inside config.jtac.seeDistance and terrain line of sight,
-- then holds one laser with Spot.createLaser. That search is not the unit's DCS sensor
-- range, so a squad can mark a vehicle out to the configured distance. Nothing here
-- sends a message. Check-in is F10 > JTAC. Ciribob's CTLD is not loaded.

local jtacRuntime = { spots = {}, current = {} }

function dcs.jtacGroups()
  local out = {}
  if not coalition or not coalition.getGroups or not Group or not Group.Category or not GROUP or not GROUP.FindByName then
    return out
  end
  if not CTD.jtac or not CTD.jtac.qualifies then return out end
  -- Blue only. A red group is a target, including one whose name happens to contain JTAC.
  for _, sideId in ipairs({ 2 }) do
    local okG, groups = pcall(coalition.getGroups, sideId, Group.Category.GROUND)
    if okG and type(groups) == "table" then
      for _, g in ipairs(groups) do
        local ok, name = pcall(function()
          if not g:isExist() then return nil end
          return g:getName()
        end)
        if ok and CTD.jtac.qualifies(name) then
          local found, moose = pcall(GROUP.FindByName, GROUP, name)
          if found and moose then out[#out + 1] = moose end
        end
      end
    end
  end
  return out
end

function dcs.ensureJtac(cfg)
  cfg = cfg or {}
  jtacRuntime.cfg = cfg
  jtacRuntime.see = tonumber(cfg.seeDistance) or (10 * 1609.344)
  jtacRuntime.smokeName = cfg.smokeColor or "green"
  util.log("jtac: laser ready, code %d, see %d m, smoke %s",
    (cfg.laserCodes and cfg.laserCodes[1]) or 1688, jtacRuntime.see, jtacRuntime.smokeName)
  return jtacRuntime
end

function dcs.addJtac(group, name)
  if not name then return false end
  return true
end

function dcs.airbasePoint(name)
  for _, ab in ipairs(dcs.airbases()) do
    if ab.name == name and ab.kind == "airdrome" and ab.point then return ab.point end
  end
  local zoneName = "CTD_FARP_" .. tostring(name or "")
  for _, zone in ipairs(dcs.zonesWithPrefix("CTD_FARP_")) do
    if zone.name == zoneName then return zone.point end
  end
end

function dcs.groundShape(point)
  local h = dcs.terrainHeight(point)
  local rise = 0
  for step = 0, 7 do
    local extra = dcs.terrainHeight(util.offset(point, step * math.pi / 4, 400)) - h
    if extra > rise then rise = extra end
  end
  return h, rise
end

-- The mission template is the armed M1043. CTLD copies that template, so the copy is changed
-- before the first build. An armed one already on the ground is replaced with a Hummer.
function dcs.patchJtacHumveeTemplate()
  local groups = _DATABASE and _DATABASE.Templates and _DATABASE.Templates.Groups
  local record = groups and groups["CTD_TPL_BLUE_HMMWV_JTAC"]
  local units = record and record.Template and record.Template.units
  if type(units) ~= "table" then return end
  for _, unit in pairs(units) do
    if type(unit) == "table" and unit.type ~= "Hummer" then
      unit.type = "Hummer"
      util.log("jtac: Humvee template is the unarmed Hummer")
    end
  end
end

function dcs.asUnarmedHumvee(name)
  dcs.patchJtacHumveeTemplate()
  local prefix = "CTD_TPL_BLUE_HMMWV_JTAC"
  if type(name) ~= "string" or name:sub(1, #prefix) ~= prefix then return end
  if not Group or not Group.getByName then return end
  local ok, g = pcall(Group.getByName, name)
  if not ok or not g or not g.isExist or not g:isExist() then return end
  local listed = g.getUnits and g:getUnits() or {}
  local unit = listed[1]
  if not unit or not unit.isExist or not unit:isExist() then return end
  local typeName = unit.getTypeName and unit:getTypeName()
  if typeName == "Hummer" then return end
  local p = unit:getPoint()
  local heading = 0
  if unit.getPosition then
    local pos = unit:getPosition()
    if type(pos) == "table" and type(pos.x) == "table" then
      heading = math.deg(math.atan2(pos.x.z or 0, pos.x.x or 1))
    end
  end
  local spot = { x = p.x, y = p.z }
  dcs.destroyGroup(name)
  local function place()
    if dcs.groupAliveCount and dcs.groupAliveCount(name) > 0 then
      if CTD.after then CTD.after(1, place) end
      return
    end
    if dcs.spawnGround(name, "Hummer", spot, "blue", heading) then
      dcs.calmGround(name)
      util.log("jtac: %s replaced with an unarmed Humvee", name)
    end
  end
  if CTD.after then CTD.after(1, place) else place() end
end

function dcs.calmGround(name)
  if not Group or not Group.getByName or type(name) ~= "string" then return end
  local function calm()
    local ok, g = pcall(Group.getByName, name)
    if not ok or not g or not g.isExist or not g:isExist() then return end
    local c = g.getController and g:getController()
    if not c or not AI or not AI.Option or not AI.Option.Ground then return end
    pcall(c.setOption, c, AI.Option.Ground.id.ROE, AI.Option.Ground.val.ROE.WEAPON_HOLD)
    pcall(c.setOption, c, AI.Option.Ground.id.ALARM_STATE, AI.Option.Ground.val.ALARM_STATE.GREEN)
  end
  calm()
  if CTD.after then CTD.after(1, calm) end
end

-- Hold-fire red vehicles for a JTAC practice drop. They are not saved.
function dcs.spawnJtacRange(spec)
  if type(spec) ~= "table" or not CTD.jtac or not CTD.jtac.rangePoint then return end
  local airfield = spec.airfield or "Paphos"
  local origin = dcs.airbasePoint(airfield)
  if not origin then
    util.log("jtac range: %s was not found", airfield)
    return
  end
  local site = CTD.jtac.rangePoint(origin, spec.miles, dcs.allZones(), function(point)
    return dcs.inWater(point)
  end, function(point)
    return dcs.groundShape(point)
  end)
  if not site then
    util.log("jtac range: no open ground near %s", airfield)
    return
  end
  local vehicles = spec.vehicles or {}
  local spacing = tonumber(spec.spacing) or 80
  local count = #vehicles
  local placed = 0
  for i, item in ipairs(vehicles) do
    if type(item) == "table" and item.label and item.type then
      local shift = (i - (count + 1) / 2) * spacing
      local point = util.offset(site, math.pi / 2, shift)
      local name = "JTAC Target " .. item.label
      local heading = math.floor((math.deg(math.atan2(origin.y - point.y, origin.x - point.x)) % 360) + 0.5) % 360
      if dcs.spawnGround(name, item.type, point, "red", heading) then
        dcs.calmGround(name)
        placed = placed + 1
      end
    end
  end
  dcs.drawLabel("jtac-range", "blue", site, "JTAC targets", 16)
  local miles = util.distance(origin, site) / 1609.344
  dcs.message("blue", string.format("JTAC targets are %.0f miles from %s on the F10 mark. They hold fire. Put the JTAC on a hill within 10 miles. F10 > JTAC > Check in. Each team is marked with its name.", miles, airfield), 45)
  util.log("jtac range: %d vehicles %.1f miles from %s", placed, miles, airfield)
end

local function jtacMenuSign(items)
  local parts = {}
  for _, item in ipairs(items or {}) do
    parts[#parts + 1] = item.label or ""
    if item.items then parts[#parts + 1] = "{" .. jtacMenuSign(item.items) .. "}" end
  end
  return table.concat(parts, "|")
end

local function tellJtacGroup(groupName, text, seconds)
  if type(text) ~= "string" or text == "" then return end
  seconds = tonumber(seconds) or 25
  local okG, g = pcall(Group.getByName, groupName)
  if okG and g and g.isExist and g:isExist() and g.getUnits then
    local okU, units = pcall(function() return g:getUnits() end)
    for _, u in ipairs(okU and units or {}) do
      local named = u.getPlayerName and u:getPlayerName()
      if u.isExist and u:isExist() and named and named ~= "" then
        dcs.messageToUnit(u:getName(), text, seconds)
        return
      end
    end
  end
  dcs.message("blue", text, seconds)
end

local function addJtacItems(moose, parent, items, playerGroup)
  for _, item in ipairs(items or {}) do
    local label = item.label
    local action = item.action
    local children = item.items
    if type(children) == "table" then
      local sub = MENU_GROUP:New(moose, label, parent)
      addJtacItems(moose, sub, children, playerGroup)
    else
      MENU_GROUP_COMMAND:New(moose, label, parent, function()
        local text, seconds = CTD.jtac.perform(playerGroup, action)
        tellJtacGroup(playerGroup, text, seconds)
        if jtacRuntime.menus then jtacRuntime.menus[playerGroup] = nil end
        dcs.refreshJtacMenu()
      end)
    end
  end
end

function dcs.refreshJtacMenu()
  if not MENU_GROUP or not MENU_GROUP_COMMAND or not GROUP or not GROUP.FindByName then return end
  if not CTD.jtac or not CTD.jtac.radioMenu then return end
  jtacRuntime.menus = jtacRuntime.menus or {}
  local seen = {}
  for _, player in ipairs(dcs.players()) do
    if player.coalition == "blue" and (player.category == "plane" or player.category == "helicopter") and player.unitName then
      local okU, unit = pcall(Unit.getByName, player.unitName)
      local group = okU and unit and unit.isExist and unit:isExist() and unit.getGroup and unit:getGroup()
      local okN, name = false, nil
      if group and group.getName then okN, name = pcall(function() return group:getName() end) end
      if okN and type(name) == "string" and name ~= "" then
        seen[name] = true
        local tree = CTD.jtac.radioMenu(name)
        local signature = jtacMenuSign(tree)
        if jtacRuntime.menus[name] ~= signature then
          local found, moose = pcall(GROUP.FindByName, GROUP, name)
          if found and moose then
            if dcs.resetGroupMenu then dcs.resetGroupMenu(moose, "JTAC") end
            local root = MENU_GROUP:New(moose, "JTAC")
            addJtacItems(moose, root, tree, name)
            jtacRuntime.menus[name] = signature
          end
        end
      end
    end
  end
  for name in pairs(jtacRuntime.menus) do
    if not seen[name] then
      jtacRuntime.menus[name] = nil
      if CTD.jtac.sessions then CTD.jtac.sessions[name] = nil end
    end
  end
end

function dcs.jtacContacts()
  local out = {}
  for name, row in pairs(jtacRuntime.current) do out[name] = row end
  return out
end

function dcs.stopJtacLaser(name)
  local held = jtacRuntime.spots[name]
  if held and held.spot and held.spot.destroy then pcall(held.spot.destroy, held.spot) end
  jtacRuntime.spots[name] = nil
  jtacRuntime.current[name] = nil
end

function dcs.removeJtac(group, name)
  dcs.stopJtacLaser(name)
  jtacRuntime.current[name] = nil
end

local function jtacSee()
  if jtacRuntime.see then return jtacRuntime.see end
  local cfg = CTD.config and CTD.config.jtac or {}
  return tonumber(cfg.seeDistance) or (10 * 1609.344)
end

-- The first living unit in the group holds the laser. point is a map Vec2.
function dcs.jtacEye(groupName)
  if not Group or not Group.getByName or type(groupName) ~= "string" then return nil end
  local okG, g = pcall(Group.getByName, groupName)
  if not okG or not g or not g.isExist or not g:isExist() then return nil end
  local okU, units = pcall(function() return g:getUnits() end)
  if not okU or type(units) ~= "table" then return nil end
  for _, u in ipairs(units) do
    local ok, point = pcall(function()
      if not u:isExist() or u:getLife() <= 0 then return nil end
      local p = u:getPoint()
      return { x = p.x, y = p.z }
    end)
    if ok and point then return u, point end
  end
  return nil
end

function dcs.laserPoint(point)
  local v = util.toVec2(point)
  return { x = v.x, y = dcs.terrainHeight(v) + 2, z = v.y }
end

function dcs.holdLaser(groupName, source, target, code)
  code = math.floor(tonumber(code) or 1688)
  local aim = dcs.laserPoint(target.point)
  local held = jtacRuntime.spots[groupName]
  if held and held.code == code and held.spot and held.spot.setPoint then
    local moved = pcall(held.spot.setPoint, held.spot, aim)
    if moved then return true end
  end
  dcs.stopJtacLaser(groupName)
  if not Spot or not Spot.createLaser then return false end
  local created, spot = pcall(Spot.createLaser, source, { x = 0, y = 2, z = 0 }, aim, code)
  if not created or not spot then
    util.log("jtac: laser failed for %s code %d: %s", groupName, code, tostring(spot))
    return false
  end
  jtacRuntime.spots[groupName] = { spot = spot, code = code }
  util.log("jtac: %s laser %d on %s", groupName, code, target.type or target.name or "target")
  return true
end

function dcs.jtacCandidates(origin)
  local out = {}
  if not origin then return out end
  local see = jtacSee()
  for _, row in ipairs(dcs.redGround()) do
    local reject = CTD.jtac and CTD.jtac.rejectedTarget and CTD.jtac.rejectedTarget(row.name, row.group, "red", "ground")
    if not reject and row.point then
      local dist = util.distance(origin, row.point)
      if dist >= 50 and dist <= see then
        local ok, seen = pcall(dcs.lineOfSight, origin, row.point)
        if ok and seen then
          out[#out + 1] = {
            name = row.name, group = row.group, type = row.type, point = row.point, distance = dist,
          }
        end
      end
    end
  end
  return out
end

function dcs.jtacSeen(groupName)
  local _, point = dcs.jtacEye(groupName)
  return dcs.jtacCandidates(point)
end

function dcs.refreshJtacLasers(entries)
  local ok = true
  for _, entry in ipairs(entries or {}) do
    local task = entry.task
    local unit, point = dcs.jtacEye(entry.name)
    local picked
    if task and task.unitName and unit then
      for _, row in ipairs(dcs.jtacCandidates(point)) do
        if row.name == task.unitName then
          picked = row
          break
        end
      end
    end
    local code = math.floor(tonumber(task and task.code) or 1688)
    if not task or not task.unitName then
      dcs.stopJtacLaser(entry.name)
    elseif not picked or not unit or not dcs.holdLaser(entry.name, unit, picked, code) then
      dcs.stopJtacLaser(entry.name)
      ok = false
      local why = (not unit and "no living unit to lase from")
        or (not picked and "lost sight of the target")
        or "Spot.createLaser failed"
      local key = entry.name .. ":" .. why
      if jtacRuntime.laserWhy ~= key then
        jtacRuntime.laserWhy = key
        util.log("jtac: %s did not lase (%s)", entry.name, why)
      end
    else
      jtacRuntime.current[entry.name] = {
        typeName = picked.type,
        code = code,
        distance = picked.distance,
        unitName = picked.name,
        point = picked.point,
      }
    end
  end
  return ok
end

return dcs
