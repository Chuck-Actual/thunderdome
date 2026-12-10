CTD = CTD or {}

local util = CTD.util

-- Blue ground JTAC. dcs.lua holds the laser. This module decides who qualifies, which
-- target they keep, and the check-in text. Ciribob CTLD is not loaded: his JTAC lives
-- inside that script, and a second CTLD would fight the MOOSE one this mission already runs.
local jtac = { active = {}, callsigns = {}, nextCall = 0, tasks = {}, sessions = {} }
CTD.jtac = jtac

local function cfg()
  return CTD.config.jtac or {}
end

-- A live CTLD group is "<template>-<random>#001" or, when CTLD uses the cargo name,
-- "<cargo>-<random>#001". The late-activated template itself has neither mark.
-- Only the JTAC squads and the JTAC Humvee match. A standard squad, a mortar, a TOW
-- Humvee, or an MG Humvee does not, even when the name happens to contain those letters.
function jtac.spawnedFrom(name, prefix)
  if type(name) ~= "string" or type(prefix) ~= "string" or prefix == "" then return false end
  if name == prefix then return false end
  if name:sub(1, #prefix) ~= prefix then return false end
  local mark = name:sub(#prefix + 1, #prefix + 1)
  return mark == "-" or mark == "#"
end

function jtac.cargoNames()
  local want = {}
  for _, template in ipairs(cfg().templates or {}) do want[template] = true end
  local names = {}
  local function take(list)
    for _, row in ipairs(list or {}) do
      if type(row) == "table" and want[row.template] and type(row.name) == "string" and row.name ~= "" then
        names[#names + 1] = row.name
      end
    end
  end
  take(CTD.config and CTD.config.troops)
  take(CTD.config and CTD.config.vehicles)
  return names
end

function jtac.qualifies(name)
  if type(name) ~= "string" or name == "" then return false end
  if name:sub(1, 12) == "JTAC Target " then return false end
  for _, template in ipairs(cfg().templates or {}) do
    if jtac.spawnedFrom(name, template) then return true end
  end
  for _, cargo in ipairs(jtac.cargoNames()) do
    if jtac.spawnedFrom(name, cargo) then return true end
  end
  return false
end

function jtac.groupName(group)
  if type(group) == "string" then return group end
  if type(group) ~= "table" or not group.GetName then return nil end
  local ok, name = pcall(group.GetName, group)
  if ok and type(name) == "string" then return name end
  return nil
end

function jtac.alive(group)
  if type(group) ~= "table" then return false end
  if group.IsAlive then
    local ok, live = pcall(group.IsAlive, group)
    if ok and live == true then return true end
  elseif group.isExist then
    local ok, live = pcall(group.isExist, group)
    if ok and live == true then return true end
  end
  -- A Humvee replaced in place keeps its name after the MOOSE wrapper is gone.
  local name = jtac.groupName(group)
  if name and CTD.dcs.groupPosition and CTD.dcs.groupPosition(name) then return true end
  return false
end

-- Red ground only. Prisoners and downed pilots are named so the check works without a live unit.
function jtac.isPrisonerName(name)
  return type(name) == "string" and name:sub(1, 13) == "CTD Prisoner "
end

function jtac.isPilotName(name)
  if CTD.csar and CTD.csar.isPilotGroupName and CTD.csar.isPilotGroupName(name) then return true end
  if type(name) ~= "string" then return false end
  if name == "CTD_TPL_DOWNED_PILOT" then return false end
  return name:sub(1, 10) == "CTD Pilot " or name:sub(1, 12) == "Downed Pilot"
end

function jtac.isRearmName(name)
  return type(name) == "string" and name:sub(1, 10) == "CTD Rearm "
end

function jtac.isBlueTemplate(name)
  return type(name) == "string" and name:sub(1, 12) == "CTD_TPL_BLUE"
end

-- coalitionName is "red", "blue", or "neutral". category is "ground", "air", "ship", or "other".
-- A nil coalition or category is not guessed. The laser search only offers red ground.
function jtac.rejectedTarget(unitName, groupName, coalitionName, category)
  if jtac.isPrisonerName(unitName) or jtac.isPrisonerName(groupName) then return true end
  if jtac.isPilotName(unitName) or jtac.isPilotName(groupName) then return true end
  if jtac.isRearmName(unitName) or jtac.isRearmName(groupName) then return true end
  if jtac.isBlueTemplate(unitName) or jtac.isBlueTemplate(groupName) then return true end
  if coalitionName and coalitionName ~= "red" then return true end
  if category and category ~= "ground" then return true end
  return false
end

function jtac.drop(name, why)
  local group = jtac.active[name]
  if not group then return false end
  jtac.active[name] = nil
  jtac.callsigns[name] = nil
  jtac.tasks[name] = nil
  for _, session in pairs(jtac.sessions) do session[name] = nil end
  if CTD.dcs.removeDrawing then CTD.dcs.removeDrawing("jtac-team-" .. name) end
  if CTD.dcs.removeJtac then CTD.dcs.removeJtac(group, name) end
  util.log("jtac: %s dropped its laser (%s)", name, why or "gone")
  return true
end

function jtac.assignCallsign(name)
  if jtac.callsigns[name] then return jtac.callsigns[name] end
  local list = cfg().callsigns
  if type(list) ~= "table" or #list == 0 then list = { "JTAC" } end
  jtac.nextCall = jtac.nextCall + 1
  local base = list[((jtac.nextCall - 1) % #list) + 1]
  local lap = math.floor((jtac.nextCall - 1) / #list)
  local call = lap == 0 and base or string.format("%s %d", base, lap + 1)
  jtac.callsigns[name] = call
  return call
end

function jtac.kind(name)
  local humvee = "CTD_TPL_BLUE_HMMWV_JTAC"
  if type(name) == "string" and name:sub(1, #humvee) == humvee then return "Humvee" end
  return "squad"
end

function jtac.laserCode()
  local codes = cfg().laserCodes or {}
  return codes[1] or 1688
end

function jtac.codeAllowed(code)
  code = tonumber(code)
  for _, allowed in ipairs(cfg().laserCodes or {}) do
    if allowed == code then return true end
  end
  return false
end

function jtac.mapLabel(name)
  local call = jtac.callsigns[name] or "JTAC"
  if call:sub(1, 5) == "JTAC " then return call end
  return "JTAC " .. call
end

function jtac.smokeColorList()
  local have = CTD.config and CTD.config.markers and CTD.config.markers.smokeColors or {}
  local order = { "red", "green", "white", "orange", "blue" }
  local out = {}
  for _, name in ipairs(order) do
    if have[name] ~= nil then out[#out + 1] = { name = name, color = have[name] } end
  end
  if #out == 0 then
    out = {
      { name = "red", color = 1 }, { name = "green", color = 0 }, { name = "white", color = 2 },
      { name = "orange", color = 3 }, { name = "blue", color = 4 },
    }
  end
  return out
end

function jtac.seen(team)
  if not CTD.dcs.jtacSeen then return {} end
  local ok, rows = pcall(CTD.dcs.jtacSeen, team)
  if not ok or type(rows) ~= "table" then return {} end
  local copy = {}
  for i, row in ipairs(rows) do copy[i] = row end
  table.sort(copy, function(a, b) return (a.distance or 0) < (b.distance or 0) end)
  return copy
end

function jtac.findSeen(team, unitName)
  for _, row in ipairs(jtac.seen(team)) do
    if row.name == unitName then return row end
  end
end

function jtac.isIn(player, team)
  local session = jtac.sessions[player]
  return session ~= nil and session[team] == true
end

function jtac.anyoneIn(team)
  for _, session in pairs(jtac.sessions) do
    if session[team] then return true end
  end
  return false
end

function jtac.milesText(distance)
  local miles = (tonumber(distance) or 0) / 1609.344
  local shown = math.floor(miles + 0.5)
  if shown < 1 then return "<1 mi" end
  return string.format("%d mi", shown)
end

function jtac.targetLabel(row, used)
  local base = string.format("%s (%s)", row.type or row.name or "target", jtac.milesText(row.distance))
  local label = base
  local n = 2
  while used[label] do
    label = string.format("%s %d", base, n)
    n = n + 1
  end
  used[label] = true
  return label
end

-- Keep the target this JTAC already holds when it is still in the list and not taken.
-- Otherwise the nearest remaining candidate. taken is unit name -> true.
function jtac.pick(current, candidates, taken)
  taken = taken or {}
  if type(current) == "table" and current.unitName and not taken[current.unitName] then
    for _, row in ipairs(candidates or {}) do
      if row.name == current.unitName then return row end
    end
  end
  local best
  for _, row in ipairs(candidates or {}) do
    if row.name and not taken[row.name] and (not best or (row.distance or 0) < (best.distance or 0)) then
      best = row
    end
  end
  return best
end

local function sortedActive()
  local names = {}
  for name in pairs(jtac.active) do names[#names + 1] = name end
  table.sort(names)
  return names
end

function jtac.report()
  local contacts = CTD.dcs.jtacContacts and CTD.dcs.jtacContacts() or {}
  local names = sortedActive()
  if #names == 0 then return "No JTAC is on the ground. Drop a JTAC squad or the JTAC Humvee." end
  local lines = {}
  for _, name in ipairs(names) do
    local call = jtac.mapLabel(name)
    local task = jtac.tasks[name]
    local seen = contacts[name]
    if task and type(seen) == "table" and seen.typeName then
      lines[#lines + 1] = string.format("%s: lasing %s, code %d, %s.",
        call, seen.typeName, tonumber(task.code) or tonumber(seen.code) or jtac.laserCode(), jtac.milesText(seen.distance))
    elseif task then
      lines[#lines + 1] = string.format("%s: lasing %s, code %d.", call, task.typeName or "target", tonumber(task.code) or jtac.laserCode())
    else
      lines[#lines + 1] = string.format("%s: standing by.", call)
    end
  end
  return table.concat(lines, "\n")
end

function jtac.checkInLabel(name)
  return "Check-IN " .. jtac.mapLabel(name):upper()
end

-- The formats DCS puts on the F10 coordinate list: decimal degrees, degrees decimal
-- minutes, and degrees minutes seconds. lat and lon are degrees, north and east positive.
function jtac.latLines(lat, lon)
  if type(lat) ~= "number" or type(lon) ~= "number" then return {} end
  local function pad(n, width)
    return string.format("%0" .. width .. "d", n)
  end
  local function split(value)
    local mag = math.abs(value)
    local deg = math.floor(mag + 1e-9)
    local minutes = (mag - deg) * 60
    local whole = math.floor(minutes + 1e-9)
    local seconds = (minutes - whole) * 60
    if seconds >= 59.995 then
      seconds = 0
      whole = whole + 1
    end
    if whole >= 60 then
      whole = 0
      deg = deg + 1
    end
    return deg, whole + seconds / 60, whole, seconds
  end
  local function frac(value)
    local mag = math.abs(value)
    local deg = math.floor(mag + 1e-9)
    local n = math.floor((mag - deg) * 1000000 + 0.5)
    if n >= 1000000 then
      n = 0
      deg = deg + 1
    end
    return deg, n
  end
  local ns = lat >= 0 and "N" or "S"
  local ew = lon >= 0 and "E" or "W"
  local latDeg, latMin, latWhole, latSec = split(lat)
  local lonDeg, lonMin, lonWhole, lonSec = split(lon)
  local latD, latF = frac(lat)
  local lonD, lonF = frac(lon)
  return {
    string.format("Decimal degrees: %s %s.%06d° %s %s.%06d°", ns, pad(latD, 2), latF, ew, pad(lonD, 3), lonF),
    string.format("Degrees decimal minutes: %s %s° %06.3f' %s %s° %06.3f'", ns, pad(latDeg, 2), latMin, ew, pad(lonDeg, 3), lonMin),
    string.format("Degrees minutes seconds: %s %s° %02d' %05.2f\" %s %s° %02d' %05.2f\"",
      ns, pad(latDeg, 2), latWhole, latSec, ew, pad(lonDeg, 3), lonWhole, lonSec),
  }
end

function jtac.coordinateText(row)
  local kind = row.type or row.name or "Target"
  local lines = { kind }
  local grid = CTD.dcs.mgrsFull and row.point and CTD.dcs.mgrsFull(row.point)
  if type(grid) == "string" and grid ~= "" then lines[#lines + 1] = "MGRS: " .. grid end
  local lat, lon
  if CTD.dcs.toLatLon and row.point then
    local ok, a, b = pcall(CTD.dcs.toLatLon, row.point)
    if ok and type(a) == "number" and type(b) == "number" then lat, lon = a, b end
  end
  for _, line in ipairs(jtac.latLines(lat, lon)) do lines[#lines + 1] = line end
  if #lines == 1 then
    local point = row.point or {}
    lines[#lines + 1] = string.format("x %.0f, y %.0f", tonumber(point.x) or 0, tonumber(point.y) or 0)
  end
  return table.concat(lines, "\n")
end

function jtac.unitActions(team, row)
  local smokeItems = {}
  for _, color in ipairs(jtac.smokeColorList()) do
    local title = color.name:sub(1, 1):upper() .. color.name:sub(2)
    smokeItems[#smokeItems + 1] = {
      label = title,
      action = { kind = "smoke", team = team, unit = row.name, color = color.name },
    }
  end
  local items = {
    { label = "Display Coordinates", action = { kind = "coords", team = team, unit = row.name } },
    { label = "Smoke Target", items = smokeItems },
    { label = "Lase Target 1688", action = { kind = "lase", team = team, unit = row.name, code = 1688 } },
    { label = "Lase Target 1113", action = { kind = "lase", team = team, unit = row.name, code = 1113 } },
  }
  local task = jtac.tasks[team]
  if task and task.unitName == row.name then
    items[#items + 1] = { label = "Stop Lasing", action = { kind = "stop", team = team } }
  end
  return items
end

-- The team this pilot is checked in with. One team at a time. A dead team does not count.
function jtac.checkedTeam(player)
  local session = jtac.sessions[player]
  if type(session) ~= "table" then return nil end
  local found
  for name, on in pairs(session) do
    if on and jtac.active[name] then
      if not found or jtac.mapLabel(name) < jtac.mapLabel(found) then found = name end
    end
  end
  return found
end

function jtac.releaseTeam(team)
  if jtac.anyoneIn(team) then return end
  jtac.tasks[team] = nil
  if CTD.dcs.stopJtacLaser then CTD.dcs.stopJtacLaser(team) end
end

function jtac.teamBoard(name)
  local children = {}
  local used = {}
  local seen = jtac.seen(name)
  for i = 1, math.min(#seen, 8) do
    local row = seen[i]
    children[#children + 1] = { label = jtac.targetLabel(row, used), items = jtac.unitActions(name, row) }
  end
  if #seen == 0 then
    children[#children + 1] = { label = "No targets in sight", action = { kind = "quiet" } }
  end
  if jtac.tasks[name] then
    children[#children + 1] = { label = "Stop Lasing", action = { kind = "stop", team = name } }
  end
  children[#children + 1] = { label = "Check Out", action = { kind = "out", team = name } }
  return children
end

-- Checked out: F10 > JTAC > Check-IN JTAC ANVIL for every team.
-- Checked in: the unit list, Stop Lasing while a code is on, and Check Out. No Check-IN line.
function jtac.radioMenu(player)
  local open = jtac.checkedTeam(player)
  if open then return jtac.teamBoard(open) end
  local teams = sortedActive()
  table.sort(teams, function(a, b) return jtac.mapLabel(a) < jtac.mapLabel(b) end)
  if #teams == 0 then
    return { { label = "No JTAC on the ground", action = { kind = "none" } } }
  end
  local items = {}
  for _, name in ipairs(teams) do
    items[#items + 1] = { label = jtac.checkInLabel(name), action = { kind = "in", team = name } }
  end
  return items
end

-- Ask the game to put the spot on the tasked unit now. A missing laser function is the
-- unit-test fake, which has no DCS spot, so the task still counts. A real call that
-- returns false did not create the spot.
function jtac.pushLaser(team)
  if not CTD.dcs.refreshJtacLasers or not jtac.tasks[team] then return true end
  local ok = CTD.dcs.refreshJtacLasers({
    { name = team, group = jtac.active[team], callsign = jtac.callsigns[team], task = jtac.tasks[team] },
  })
  return ok ~= false
end

function jtac.laserLimit()
  return tonumber(cfg().laserSeconds) or 300
end

function jtac.expireLasers()
  local now = CTD.dcs.now and CTD.dcs.now() or 0
  local limit = jtac.laserLimit()
  local stopped = {}
  for name, task in pairs(jtac.tasks) do
    if not task.started then task.started = now end
    if now - task.started >= limit then
      jtac.tasks[name] = nil
      if CTD.dcs.stopJtacLaser then CTD.dcs.stopJtacLaser(name) end
      stopped[#stopped + 1] = name
    end
  end
  table.sort(stopped)
  return stopped
end

function jtac.paintLasers()
  local stopped = jtac.expireLasers()
  for _, name in ipairs(stopped) do
    local text = jtac.mapLabel(name):upper() .. " stopped lasing after 5 minutes."
    if CTD.dcs.message then CTD.dcs.message("blue", text, 20) end
    util.log("jtac: %s", text)
  end
  if not CTD.dcs.refreshJtacLasers then return end
  local list = {}
  for name, group in pairs(jtac.active) do
    list[#list + 1] = { name = name, group = group, callsign = jtac.callsigns[name], task = jtac.tasks[name] }
  end
  CTD.dcs.refreshJtacLasers(list)
end

function jtac.perform(player, action)
  action = action or {}
  if action.kind == "none" then return "No JTAC is on the ground. Drop a JTAC squad or the JTAC Humvee." end
  if action.kind == "quiet" then return "No targets in sight." end
  local team = action.team
  if not team or not jtac.active[team] then return "That JTAC is gone." end
  local shown = jtac.mapLabel(team):upper()
  if action.kind == "in" then
    local previous = jtac.sessions[player]
    jtac.sessions[player] = { [team] = true }
    if type(previous) == "table" then
      for other, on in pairs(previous) do
        if on and other ~= team then jtac.releaseTeam(other) end
      end
    end
    return "Checked in with " .. shown .. "."
  end
  if action.kind == "out" then
    local session = jtac.sessions[player]
    if session then session[team] = nil end
    jtac.releaseTeam(team)
    return "Checked out from " .. shown .. "."
  end
  if not jtac.isIn(player, team) then return "Check in with that JTAC first." end
  if action.kind == "stop" then
    jtac.tasks[team] = nil
    if CTD.dcs.stopJtacLaser then CTD.dcs.stopJtacLaser(team) end
    return shown .. " stopped lasing."
  end
  local row = jtac.findSeen(team, action.unit)
  if not row then return "That unit is no longer in sight." end
  if action.kind == "coords" then
    -- 25 seconds is the usual radio line. Coordinates stay up another 15.
    return jtac.mapLabel(team) .. ":\n" .. jtac.coordinateText(row), 40
  end
  if action.kind == "lase" then
    if not jtac.codeAllowed(action.code) then return "That laser code is not available." end
    local now = CTD.dcs.now and CTD.dcs.now() or 0
    jtac.tasks[team] = { unitName = row.name, code = action.code, typeName = row.type, started = now }
    if not jtac.pushLaser(team) then
      jtac.tasks[team] = nil
      if CTD.dcs.stopJtacLaser then CTD.dcs.stopJtacLaser(team) end
      return string.format("%s could not start the laser on %s.", shown, row.type or "target")
    end
    return string.format("%s lasing %s, code %d.", shown, row.type or "target", action.code)
  end
  if action.kind == "smoke" then
    local color
    for _, entry in ipairs(jtac.smokeColorList()) do
      if entry.name == action.color then color = entry.color end
    end
    if color == nil or not row.point or not CTD.dcs.smoke then return "Smoke is not available." end
    CTD.dcs.smoke(row.point, color)
    return string.format("%s: %s smoke on %s.", shown, action.color, row.type or "target")
  end
  return "Use F10 > JTAC."
end

function jtac.command(text)
  local cmd = util.trim(text or ""):lower()
  if cmd:sub(1, 1) == "/" then cmd = "-" .. cmd:sub(2) end
  if cmd == "-jtac" then return jtac.report() end
  return "Use F10 > JTAC. Check in with one team, then pick the unit."
end

-- Start designation for a group that is already on the ground. A second call does not add it again.
function jtac.adopt(group)
  local name = jtac.groupName(group)
  if not jtac.qualifies(name) then return false end
  if not jtac.alive(group) then
    if jtac.active[name] then jtac.drop(name, "dead") end
    return false
  end
  if jtac.active[name] then return true end
  if CTD.dcs.addJtac and CTD.dcs.addJtac(group, name) == false then return false end
  if CTD.dcs.asUnarmedHumvee then CTD.dcs.asUnarmedHumvee(name) end
  jtac.active[name] = group
  local call = jtac.assignCallsign(name)
  jtac.hold(name)
  jtac.refreshMarks()
  util.log("jtac: %s (%s) is standing by", call, name)
  return true
end

function jtac.hold(name)
  if CTD.dcs.calmGround then CTD.dcs.calmGround(name) end
end

function jtac.refreshMarks()
  if not CTD.dcs.drawLabel or not CTD.dcs.groupPosition then return end
  for name in pairs(jtac.active) do
    local point = CTD.dcs.groupPosition(name)
    if point then CTD.dcs.drawLabel("jtac-team-" .. name, "blue", point, jtac.mapLabel(name), 14) end
  end
end

function jtac.sweep()
  local removed = {}
  for name, group in pairs(jtac.active) do
    if not jtac.alive(group) then
      jtac.drop(name, "dead")
      removed[#removed + 1] = name
    end
  end
  return removed
end

-- A living red vehicle inside about 2 km captures the airfield and DCS then reports every
-- parking spot occupied. A row at 2 miles still did that at Paphos. 4 statute miles stays clear.
local RANGE_MILES = 4
local RANGE_CLEAR = RANGE_MILES * 1609.344

function jtac.rangeOpen(point, origin, zones)
  if not point or not origin then return false end
  if util.distance(point, origin) < RANGE_CLEAR - 1 then return false end
  for _, zone in ipairs(zones or {}) do
    local center = zone.point or zone
    local reach = (tonumber(zone.radius) or 0) + 500
    if util.distance(point, center) <= reach then return false end
  end
  return true
end

-- shape(point) returns height, rim rise. The flattest spot wins, then the lower one.
-- East is first, so a tie stays on the inland side of Paphos.
function jtac.rangePoint(origin, miles, zones, blocked, shape)
  local want = tonumber(miles) or RANGE_MILES
  local dist = want * 1609.344
  if dist < RANGE_CLEAR then dist = RANGE_CLEAR end
  local best, bestScore
  for step = 0, 11 do
    local point = util.offset(origin, step * math.pi / 6, dist)
    if jtac.rangeOpen(point, origin, zones) and not (blocked and blocked(point)) then
      local height, rise = 0, 0
      if shape then height, rise = shape(point) end
      local score = (rise or 0) * 100000 + (height or 0)
      if not bestScore or score < bestScore then best, bestScore = point, score end
    end
  end
  return best
end

function jtac.discover()
  local found = CTD.dcs.jtacGroups and CTD.dcs.jtacGroups() or {}
  for _, group in ipairs(found) do jtac.adopt(group) end
end

function jtac.tick()
  jtac.discover()
  jtac.sweep()
  for name in pairs(jtac.active) do jtac.hold(name) end
  jtac.refreshMarks()
  if CTD.dcs.refreshJtacMenu then CTD.dcs.refreshJtacMenu() end
  jtac.paintLasers()
end

function jtac.start()
  if CTD.dcs.patchJtacHumveeTemplate then CTD.dcs.patchJtacHumveeTemplate() end
  if CTD.dcs.ensureJtac then CTD.dcs.ensureJtac(cfg()) end
  if cfg().range and CTD.dcs.spawnJtacRange then CTD.dcs.spawnJtacRange(cfg().range) end
  jtac.discover()
  if not jtac.watching and CTD.every then
    jtac.watching = true
    CTD.every(5, jtac.tick)
  end
  -- DCS drops a laser spot that is not moved. Once a second keeps the beam on the unit.
  if not jtac.painting and CTD.every then
    jtac.painting = true
    CTD.every(1, jtac.paintLasers)
  end
  util.log("jtac: watching, %d already on the ground", util.count(jtac.active))
end

return jtac
