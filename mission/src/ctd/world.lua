CTD = CTD or {}

local util = CTD.util

-- Snapshot of every ground group, ship, and static. The server hook writes it into
-- td_syria_a.miz or td_syria_b.miz, the file the next launch hosts and the Mission Editor opens.
local world = {}
CTD.world = world

-- Recreated by other campaign systems. Saving them here would spawn a second copy.
-- A relief column is not in this list. It is saved where it stands, with the waypoint it is still driving to.
local EXCLUDE_PREFIXES = {
  "Garrison ",
  "Convoy ",
  "Factory troops ",
  "Insurgents",
  "Havoc",
  "Red CAP",
  "Paratroopers",
  "Supply convoy",
  "Convoy escort",
  "Mi-26 ",
  "CTD Pilot ",
  "Downed Pilot",
  "CTD Prisoner ",
  "CTD Documents ",
  "JTAC Target ",
}

function world.excluded(name)
  if type(name) ~= "string" or name == "" then return true end
  for _, prefix in ipairs(EXCLUDE_PREFIXES) do
    if name:sub(1, #prefix) == prefix then return true end
  end
  -- The template itself stays in the mission file. A built copy is named with # or -1.
  if name:sub(1, 8) == "CTD_TPL_" and not string.find(name, "#", 1, true) and not string.find(name, "%-%d+$") then
    return true
  end
  -- The repair-kit tent is a static, so its unit name ends in -1 and used to be saved as a FARP.
  if CTD.logistics and CTD.logistics.isRepairKit and CTD.logistics.isRepairKit(name) then return true end
  if CTD.logistics and CTD.logistics.isFatCow and CTD.logistics.isFatCow(name) then return true end
  -- Chinook and C-130 warehouse packs are named callsign|time|PKGn. A delivered one is an empty shell.
  if string.match(name, "|PKG%d+$") then return true end
  -- The hospital tent is spawned from CTD.state.mashes. Saving it here put a second tent on the airfield.
  if CTD.logistics and CTD.logistics.isMashTent and CTD.logistics.isMashTent({ name = name }) then return true end
  -- Player outposts are spawned from CTD.state.blueOutposts. The MASH tent is handled above.
  if CTD.logistics and CTD.logistics.isBlueOutpostObject and CTD.logistics.isBlueOutpostObject(name) then return true end
  return false
end

function world.farpOwned(name)
  if type(name) ~= "string" or not CTD.state or not CTD.state.farps then return false end
  for farpName, farp in pairs(CTD.state.farps) do
    local labels = { farpName }
    if type(farp) == "table" then
      labels[#labels + 1] = farp.label
      labels[#labels + 1] = farp.name
    end
    for _, label in ipairs(labels) do
      if type(label) == "string" and label ~= "" then
        if name == label or name:sub(1, #label + 1) == label .. " " then return true end
      end
    end
  end
  -- A rename leaves the old service Humvee in the save. The FARP spawner places the current one.
  if name:sub(1, 5) == "FARP " and name:sub(-7) == " Humvee" then return true end
  return false
end

-- alive is a list of { name, x, y } already in the mission when it starts.
function world.plan(saved, alive)
  saved = saved or {}
  local desired = {}
  for _, obj in ipairs(saved.objects or {}) do
    if obj.name and not world.excluded(obj.name) then desired[obj.name] = obj end
  end
  local baseline = saved.baseline or {}
  local here = {}
  for _, obj in ipairs(alive or {}) do
    if obj.name and not world.excluded(obj.name) then here[obj.name] = obj end
  end
  local spawn, destroy, adopt, refresh = {}, {}, {}, {}
  for name, obj in pairs(desired) do
    if world.farpOwned(name) then
      -- The FARP spawner places the pad and its tent, depots, and Humvee.
    elseif not here[name] then
      spawn[#spawn + 1] = obj
    elseif obj.x and here[name].x and util.distance(obj, here[name]) > 25 then
      refresh[#refresh + 1] = obj
    end
  end
  for name in pairs(here) do
    if not desired[name] and not world.farpOwned(name) then
      if baseline[name] then destroy[#destroy + 1] = name else adopt[#adopt + 1] = name end
    end
  end
  local function byName(a, b)
    local an = type(a) == "table" and a.name or a
    local bn = type(b) == "table" and b.name or b
    return tostring(an) < tostring(bn)
  end
  table.sort(spawn, byName)
  table.sort(refresh, byName)
  table.sort(destroy)
  table.sort(adopt)
  return { spawn = spawn, destroy = destroy, adopt = adopt, refresh = refresh }
end

function world.isNasamsTemplate(name)
  for _, tpl in ipairs((CTD.config.nasams or {}).templates or {}) do
    if name == tpl then return true end
  end
  return false
end

function world.isNasamsUnit(unit)
  local kind = unit and unit.type or ""
  return type(kind) == "string" and kind:sub(1, 7) == "NASAMS_"
end

function world.isNasamsGroup(group)
  if type(group) ~= "table" then return false end
  if world.isNasamsTemplate(group.name) then return true end
  if type(group.name) == "string" and group.name:find("NASAMS", 1, true) then return true end
  for _, unit in ipairs(group.units or {}) do
    if world.isNasamsUnit(unit) then return true end
  end
  return false
end

-- One of each type stays when copies sit on the same spot. A second launcher farther out stays.
function world.collapseNasamsUnits(units, stack)
  local kept = {}
  for _, unit in ipairs(units or {}) do
    local dup = false
    if world.isNasamsUnit(unit) then
      for _, have in ipairs(kept) do
        if have.type == unit.type and util.distance(have, unit) <= stack then dup = true break end
      end
    end
    if not dup then kept[#kept + 1] = unit end
  end
  return kept
end

-- Player-built NASAMS pieces within the site radius become one group. Templates are only thinned.
function world.planNasamsSites(groups)
  local cfg = CTD.config.nasams or {}
  local radius = cfg.radius or 500
  local stack = cfg.stack or 20
  local destroyUnits, destroyGroups, spawn = {}, {}, {}
  local player = {}
  for _, group in ipairs(groups or {}) do
    if world.isNasamsGroup(group) then
      local collapsed = world.collapseNasamsUnits(group.units or {}, stack)
      local keep = {}
      for _, unit in ipairs(collapsed) do if unit.name then keep[unit.name] = true end end
      if world.isNasamsTemplate(group.name) then
        for _, unit in ipairs(group.units or {}) do
          if unit.name and not keep[unit.name] then destroyUnits[#destroyUnits + 1] = unit.name end
        end
      else
        player[#player + 1] = { group = group, units = collapsed, keep = keep }
      end
    end
  end
  local parent = {}
  for i = 1, #player do parent[i] = i end
  local function find(i)
    while parent[i] ~= i do parent[i] = parent[parent[i]] i = parent[i] end
    return i
  end
  for i = 1, #player do
    for j = i + 1, #player do
      if util.distance(player[i].group, player[j].group) <= radius then parent[find(i)] = find(j) end
    end
  end
  local clusters = {}
  for i = 1, #player do
    local root = find(i)
    clusters[root] = clusters[root] or {}
    clusters[root][#clusters[root] + 1] = player[i]
  end
  local used = {}
  for _, group in ipairs(groups or {}) do
    local num = type(group.name) == "string" and group.name:match("^NASAMS SITE (%d+)$")
    if num then used[tonumber(num)] = true end
  end
  local function nextSite()
    local i = 1
    while used[i] do i = i + 1 end
    used[i] = true
    return string.format("NASAMS SITE %02d", i)
  end
  local roots = {}
  for root in pairs(clusters) do roots[#roots + 1] = root end
  table.sort(roots)
  for _, root in ipairs(roots) do
    local members = clusters[root]
    table.sort(members, function(a, b) return tostring(a.group.name) < tostring(b.group.name) end)
    if #members == 1 then
      local g = members[1].group
      for _, unit in ipairs(g.units or {}) do
        if unit.name and not members[1].keep[unit.name] then destroyUnits[#destroyUnits + 1] = unit.name end
      end
    else
      -- A new name is added to the campaign file. Reusing a name would leave the old unit list in place.
      local site = nextSite()
      local units = {}
      for _, member in ipairs(members) do
        for _, unit in ipairs(member.units) do units[#units + 1] = unit end
        destroyGroups[#destroyGroups + 1] = member.group.name
      end
      units = world.collapseNasamsUnits(units, stack)
      if #units > 0 then
        local spawned = {}
        for i, unit in ipairs(units) do
          spawned[i] = {
            name = string.format("%s-%d", site, i),
            type = unit.type,
            x = unit.x, y = unit.y,
            heading = unit.heading or 0,
            skill = "Excellent",
          }
        end
        spawn[#spawn + 1] = {
          name = site,
          kind = "vehicle",
          coalition = members[1].group.coalition or "blue",
          country = members[1].group.country or 2,
          x = spawned[1].x, y = spawned[1].y, heading = spawned[1].heading,
          units = spawned,
        }
      end
    end
  end
  table.sort(destroyUnits)
  table.sort(destroyGroups)
  return { destroyUnits = destroyUnits, destroyGroups = destroyGroups, spawn = spawn }
end

-- Who holds each airdrome, for the airport entries of the next campaign file. A contested field
-- (getCoalition 3) keeps the owner it had at the last save.
function world.describeAirfields(state)
  CTD.state.airfieldOwners = CTD.state.airfieldOwners or {}
  local owners = CTD.state.airfieldOwners
  for _, ab in ipairs(CTD.dcs.airbases and CTD.dcs.airbases() or {}) do
    if ab.kind == "airdrome" and type(ab.id) == "number" and (ab.coalition == "red" or ab.coalition == "blue") then
      owners[ab.name] = { id = ab.id, side = ab.coalition }
    end
  end
  local list = {}
  for _, name in ipairs(util.keys(owners)) do
    local o = owners[name]
    list[#list + 1] = { name = name, id = o.id, side = o.side }
  end
  state.airfields = list
end

-- What the hook needs to write every FARP into the mission file as a real pad with its own warehouse.
function world.describeFarps(state)
  local farps = {}
  for _, name in ipairs(util.keys(CTD.state.farps or {})) do
    local farp = CTD.state.farps[name]
    if type(farp) == "table" and (farp.pending or farp.built or farp.editor) and farp.x and farp.y then
      farps[#farps + 1] = {
        name = name, x = farp.x, y = farp.y, lc = farp.lc == true, editor = farp.editor == true,
        pending = farp.pending == true, freq = farp.freq,
      }
    end
  end
  state.farps = farps
  local pads = {}
  for name, stock in pairs(CTD.state.padStock or {}) do
    if type(stock) == "table" and type(stock.fuelKg) == "number" and stock.fuelKg >= 0 and stock.fuelKg < 1000000 then
      pads[name] = stock.fuelKg
    end
  end
  state.pads = pads
  local fcfg = CTD.config.farp or {}
  state.farpServices = fcfg.services
  state.airframes = fcfg.airframes
  local helicopters = {}
  for typeName, info in pairs(CTD.config.airframes or {}) do
    if type(info) == "table" and not info.fixedWing then helicopters[#helicopters + 1] = typeName end
  end
  table.sort(helicopters)
  state.helicopters = #helicopters > 0 and helicopters or nil
end

-- A mission the hook wrote carries this zone. In that file the units are already the war.
function world.isSaveCopy()
  if not CTD.dcs.zonesWithPrefix then return false end
  local ok, zones = pcall(CTD.dcs.zonesWithPrefix, "CTD_SAVE_COPY")
  return ok and type(zones) == "table" and #zones > 0
end

-- The hook stamps the save time on the marker. Each export is at most 30 seconds behind the save.
world.STALE_AFTER = 300

function world.saveCopyIsStale(saved)
  if not CTD.dcs.zoneProperty or type(saved) ~= "table" or type(saved.savedAt) ~= "number" then return false end
  local ok, stamp = pcall(CTD.dcs.zoneProperty, "CTD_SAVE_COPY", "savedAt")
  stamp = ok and tonumber(stamp) or nil
  if not stamp or stamp <= 0 then return false end
  return saved.savedAt - stamp > world.STALE_AFTER
end

-- The destination a script gave a group. The campaign save keeps it, and the mission file
-- gets a route from the vehicle's position to that point.
function world.rememberRoute(groupName, point, onRoad, speedKmh)
  if type(groupName) ~= "string" or groupName == "" or type(point) ~= "table" then return end
  local dest = util.toVec2(point)
  if not dest or dest.x == nil or dest.y == nil then return end
  CTD.state.routes = CTD.state.routes or {}
  CTD.state.routes[groupName] = {
    x = dest.x, y = dest.y, onRoad = onRoad == true, speed = speedKmh or (onRoad and 80 or 20),
  }
end

-- Close enough to the waypoint that the next launch should leave the vehicle parked.
world.ARRIVED_M = 120

function world.attachRoutes(objects)
  local routes = CTD.state and CTD.state.routes
  if type(routes) ~= "table" then return end
  local alive = {}
  for _, obj in ipairs(objects or {}) do
    if obj.name then
      alive[obj.name] = true
      local route = routes[obj.name]
      if type(route) == "table" and route.x and route.y then
        if util.distance(obj, route) > world.ARRIVED_M then
          obj.route = { x = route.x, y = route.y, onRoad = route.onRoad == true, speed = route.speed or 80 }
        else
          routes[obj.name] = nil
          obj.route = { hold = true }
        end
      end
    end
  end
  for name in pairs(routes) do
    if not alive[name] then routes[name] = nil end
  end
end

-- The mission file may have parked the column. Task it again so it keeps driving.
function world.resumeRoutes()
  local routes = CTD.state and CTD.state.routes
  if type(routes) ~= "table" or not CTD.dcs or not CTD.dcs.routeGroup then return end
  for name, route in pairs(routes) do
    if type(route) == "table" and route.x and route.y and CTD.dcs.groupPosition then
      local pos = CTD.dcs.groupPosition(name)
      if pos and util.distance(pos, route) > world.ARRIVED_M then
        CTD.dcs.routeGroup(name, route, route.onRoad == true, route.speed)
      elseif pos then
        routes[name] = nil
      end
    end
  end
end

function world.capture()
  if not CTD.dcs.snapshotGround then return false end
  local roster = CTD.dcs.snapshotGround() or {}
  local state = CTD.state.world or { baseline = {} }
  state.baseline = state.baseline or {}
  if not state.baselineReady then
    state.baseline = {}
    for _, obj in ipairs(roster) do
      if not world.excluded(obj.name) and not world.farpOwned(obj.name) then
        state.baseline[obj.name] = true
      end
    end
    state.baselineReady = true
  end
  local retired = {}
  for name in pairs(CTD.state.retiredPads or {}) do
    if type(name) == "string" and name ~= "" then retired[name] = true end
  end
  local objects = {}
  for _, obj in ipairs(roster) do
    local fatUnit = false
    if CTD.logistics and CTD.logistics.isFatCow then
      for _, unit in ipairs(obj.units or {}) do
        if CTD.logistics.isFatCow(unit.name) then fatUnit = true end
      end
    end
    -- A decommissioned pad stays in the live mission. Leaving it out of the save is what
    -- makes the next campaign file drop it.
    if not world.excluded(obj.name) and not retired[obj.name] and not fatUnit then
      if world.farpOwned(obj.name) then obj.origin = "farp"
      elseif state.baseline[obj.name] then obj.origin = "baseline"
      else obj.origin = "runtime" end
      objects[#objects + 1] = obj
    end
  end
  table.sort(objects, function(a, b) return tostring(a.name) < tostring(b.name) end)
  world.attachRoutes(objects)
  state.objects = objects
  state.seen = state.seen or {}
  for _, obj in ipairs(objects) do state.seen[obj.name] = true end
  local retiredNames = {}
  for name in pairs(retired) do
    state.seen[name] = true
    retiredNames[#retiredNames + 1] = name
  end
  table.sort(retiredNames)
  state.retired = retiredNames
  world.describeFarps(state)
  world.describeAirfields(state)
  state.savedAt = CTD.dcs.wallclock()
  CTD.state.world = state
  local path = CTD.dcs.savePath and CTD.dcs.savePath("world.lua")
  if path and CTD.dcs.writeFile then CTD.dcs.writeFile(path, util.serialize(state)) end
  world._payload = util.serialize(state)
  return true
end

-- The server hook asks for this. It has file access even when the mission scripting sandbox does not.
function world.cachePayload()
  local ok, err = pcall(world.capture)
  if not ok then
    world._payload = "error: " .. tostring(err)
  end
  world._payload = world._payload or "error: nothing captured"
  return #world._payload
end

function world.payloadSlice(index, size)
  local text = world._payload or ""
  size = size or 4000
  index = index or 1
  local from = (index - 1) * size + 1
  return text:sub(from, from + size - 1)
end

-- DCS's own Esc > Save Mission includes script-spawned units. Attach the campaign so that file can resume the war.
function world.installOfficialSave()
  local dcsWorld = _G.world
  if type(dcsWorld) ~= "table" or type(dcsWorld.setPersistenceHandler) ~= "function" then
    util.log("DCS Save Mission persistence is not in this build")
    return
  end
  dcsWorld.setPersistenceHandler("Thunderdome", function()
    return { campaign = CTD.state }
  end)
  util.log("campaign will be stored inside a DCS Save Mission file")
end

function world.readOfficialSave()
  if CTD.state.world and CTD.state.world.baselineReady then return false end
  local dcsWorld = _G.world
  if type(dcsWorld) ~= "table" or type(dcsWorld.getPersistenceData) ~= "function" then return false end
  local ok, data = pcall(dcsWorld.getPersistenceData, "Thunderdome")
  if not ok or type(data) ~= "table" or type(data.campaign) ~= "table" then return false end
  for k, v in pairs(data.campaign) do CTD.state[k] = v end
  util.log("loaded the campaign stored in this mission's DCS save")
  return true
end

-- In a save copy the editor is allowed to add, move, and delete units. What the file holds is kept.
function world.planSaveCopy(saved, alive)
  local plan = world.plan(saved, alive)
  return { spawn = {}, destroy = {}, adopt = plan.adopt, refresh = {} }
end

function world.restore()
  local saved = CTD.state.world
  if not saved or not saved.baselineReady or not CTD.dcs.groundRoster then
    world.resumeRoutes()
    return { spawn = {}, destroy = {}, adopt = {}, refresh = {} }
  end
  world.hostingSaveCopy = world.isSaveCopy()
  if world.hostingSaveCopy and world.saveCopyIsStale(saved) then
    world.hostingSaveCopy = false
    util.log("world restore: the hosted save copy is older than the campaign save, so missing units are put back")
    CTD.dcs.message("all", "THUNDERDOME: this campaign file is older than the save. Host the newer td_syria_a or td_syria_b file. Missing units were put back from the save.", 60)
  end
  local plan
  if world.hostingSaveCopy then
    plan = world.planSaveCopy(saved, CTD.dcs.groundRoster())
    util.log("world restore: the hosted mission is a save copy, so its units are used as they are")
  else
    plan = world.plan(saved, CTD.dcs.groundRoster())
  end
  for _, name in ipairs(plan.destroy) do
    if CTD.dcs.destroyNamed then CTD.dcs.destroyNamed(name) end
  end
  for _, obj in ipairs(plan.refresh) do
    if CTD.dcs.destroyNamed then CTD.dcs.destroyNamed(obj.name) end
    if CTD.dcs.spawnSnapshot then CTD.dcs.spawnSnapshot(obj) end
  end
  for _, obj in ipairs(plan.spawn) do
    if CTD.dcs.spawnSnapshot then CTD.dcs.spawnSnapshot(obj) end
  end
  saved.baseline = saved.baseline or {}
  for _, name in ipairs(plan.adopt) do saved.baseline[name] = true end
  util.log("world restore: %d spawned, %d moved, %d removed, %d new editor units kept",
    #plan.spawn, #plan.refresh, #plan.destroy, #plan.adopt)
  world.resumeRoutes()
  return plan
end

return world
