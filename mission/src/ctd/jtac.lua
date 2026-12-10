CTD = CTD or {}

local util = CTD.util

-- Blue ground JTAC. dcs.lua holds the laser. This module decides who qualifies, which
-- target they keep, and the check-in text. Ciribob CTLD is not loaded: his JTAC lives
-- inside that script, and a second CTLD would fight the MOOSE one this mission already runs.
local jtac = { active = {}, callsigns = {}, nextCall = 0 }
CTD.jtac = jtac

local function cfg()
  return CTD.config.jtac or {}
end

-- CTLD's live group is "<template>-<random>#001" (SPAWN:NewWithAlias, then SPAWN appends #001).
-- The late-activated template name has neither marker, so the editor group does not lase.
function jtac.qualifies(name)
  if type(name) ~= "string" or name == "" then return false end
  -- The practice-target names start with this. They are red units, not a laser team.
  if name:sub(1, 12) == "JTAC Target " then return false end
  for _, template in ipairs(cfg().templates or {}) do
    if type(template) == "string" and template ~= "" then
      if name == template then return false end
      if name:sub(1, #template) == template then
        local mark = name:sub(#template + 1, #template + 1)
        if mark == "-" or mark == "#" then return true end
      end
    end
  end
  -- A group spawned in Olympus lases when its name contains JTAC.
  return name:upper():find("JTAC", 1, true) ~= nil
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
  if jtac.code then return jtac.code end
  local codes = cfg().laserCodes or {}
  return codes[1] or 1688
end

function jtac.setCode(code)
  for _, allowed in ipairs(cfg().laserCodes or {}) do
    if allowed == code then
      jtac.code = code
      return true
    end
  end
  return false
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
  if #names == 0 then return "No JTAC is on the ground. Drop a JTAC squad or Humvee, or name the Olympus group with JTAC in it." end
  local miles = (tonumber(cfg().seeDistance) or (10 * 1609.344)) / 1609.344
  local lines = {}
  for _, name in ipairs(names) do
    local call = jtac.callsigns[name] or name
    local seen = contacts[name]
    if type(seen) == "table" and seen.typeName then
      local dist = (tonumber(seen.distance) or 0) / 1609.344
      lines[#lines + 1] = string.format("%s (%s): lasing %s, code %s, %.1f miles.",
        call, jtac.kind(name), seen.typeName, tostring(seen.code or jtac.laserCode()), dist)
    else
      lines[#lines + 1] = string.format("%s (%s): no target within %.0f miles.", call, jtac.kind(name), miles)
    end
  end
  return table.concat(lines, "\n")
end

function jtac.smokeTargets()
  local contacts = CTD.dcs.jtacContacts and CTD.dcs.jtacContacts() or {}
  local colorName = cfg().smokeColor or "green"
  local colors = CTD.config.markers and CTD.config.markers.smokeColors or {}
  local color = colors[colorName] or 0
  local lines = {}
  for _, name in ipairs(sortedActive()) do
    local seen = contacts[name]
    if type(seen) == "table" and seen.point and CTD.dcs.smoke then
      CTD.dcs.smoke(seen.point, color)
      lines[#lines + 1] = string.format("%s: %s smoke on %s.", jtac.callsigns[name] or name, colorName, seen.typeName or "target")
    end
  end
  if #lines == 0 then return "No JTAC has a target to smoke." end
  return table.concat(lines, "\n")
end

-- F10 > JTAC. The same lines the chat commands run.
jtac.menu = {
  { "Check in", "-jtac" },
  { "Smoke targets", "-jtac smoke" },
  { "Laser 1688", "-jtac 1688" },
  { "Laser 1113 for Su-25T", "-jtac 1113" },
}

function jtac.command(text)
  local cmd = util.trim(text or ""):lower()
  if cmd:sub(1, 1) == "/" then cmd = "-" .. cmd:sub(2) end
  if cmd == "-jtac" then return jtac.report() end
  if cmd == "-jtac smoke" then return jtac.smokeTargets() end
  local digits = cmd:match("^%-jtac (%d+)$")
  local code = tonumber(digits)
  if code and jtac.setCode(code) then
    return string.format("JTAC laser code is %d.", code)
  end
  return "JTAC: /jtac or -jtac checks in. /jtac smoke marks the target. /jtac 1688 or /jtac 1113 sets the code."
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
  util.log("jtac: %s (%s) is lasing", call, name)
  return true
end

function jtac.hold(name)
  if CTD.dcs.calmGround then CTD.dcs.calmGround(name) end
end

function jtac.refreshMarks()
  if not CTD.dcs.drawLabel or not CTD.dcs.groupPosition then return end
  for name in pairs(jtac.active) do
    local point = CTD.dcs.groupPosition(name)
    if point then CTD.dcs.drawLabel("jtac-team-" .. name, "blue", point, jtac.callsigns[name] or "JTAC", 14) end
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
  if not CTD.dcs.refreshJtacLasers then return end
  local list = {}
  for name, group in pairs(jtac.active) do
    list[#list + 1] = { name = name, group = group, callsign = jtac.callsigns[name] }
  end
  CTD.dcs.refreshJtacLasers(list, jtac.laserCode())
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
  util.log("jtac: watching, %d already on the ground", util.count(jtac.active))
end

return jtac
