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
  for _, template in ipairs(cfg().templates or {}) do
    if type(template) == "string" and template ~= "" and name:sub(1, #template) == template then
      local mark = name:sub(#template + 1, #template + 1)
      if mark == "-" or mark == "#" then return true end
    end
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
    return ok and live == true
  end
  if group.isExist then
    local ok, live = pcall(group.isExist, group)
    return ok and live == true
  end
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
  if #names == 0 then return "No JTAC is on the ground. Drop a JTAC squad or the JTAC Humvee." end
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

function jtac.command(text)
  local cmd = util.trim(text or ""):lower()
  if cmd == "-jtac" then return jtac.report() end
  if cmd == "-jtac smoke" then return jtac.smokeTargets() end
  local digits = cmd:match("^%-jtac (%d+)$")
  local code = tonumber(digits)
  if code and jtac.setCode(code) then
    return string.format("JTAC laser code is %d.", code)
  end
  return "JTAC: -jtac checks in. -jtac smoke marks the target. -jtac 1688 or -jtac 1113 sets the code."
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
  jtac.active[name] = group
  local call = jtac.assignCallsign(name)
  util.log("jtac: %s (%s) is lasing", call, name)
  return true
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

-- A practice spot stays 4 statute miles from the airfield, and outside every trigger zone.
-- bearings are tried east first, which is inland from Paphos.
function jtac.rangeOpen(point, origin, zones)
  if not point or not origin then return false end
  if util.distance(point, origin) < 4 * 1609.344 - 1 then return false end
  for _, zone in ipairs(zones or {}) do
    local center = zone.point or zone
    local reach = (tonumber(zone.radius) or 0) + 500
    if util.distance(point, center) <= reach then return false end
  end
  return true
end

function jtac.rangePoint(origin, miles, zones, blocked)
  local want = tonumber(miles) or 6
  if want < 4 then want = 4 end
  local dist = want * 1609.344
  local bearings = { 0, math.pi / 4, math.pi / 2, -math.pi / 4, math.pi * 0.75 }
  for _, bearing in ipairs(bearings) do
    local point = util.offset(origin, bearing, dist)
    if jtac.rangeOpen(point, origin, zones) and not (blocked and blocked(point)) then return point end
  end
end

function jtac.tick()
  jtac.sweep()
  if not CTD.dcs.refreshJtacLasers then return end
  local list = {}
  for name, group in pairs(jtac.active) do
    list[#list + 1] = { name = name, group = group, callsign = jtac.callsigns[name] }
  end
  CTD.dcs.refreshJtacLasers(list, jtac.laserCode())
end

function jtac.start()
  if CTD.dcs.ensureJtac then CTD.dcs.ensureJtac(cfg()) end
  if cfg().range and CTD.dcs.spawnJtacRange then CTD.dcs.spawnJtacRange(cfg().range) end
  local found = CTD.dcs.jtacGroups and CTD.dcs.jtacGroups() or {}
  for _, group in ipairs(found) do jtac.adopt(group) end
  if not jtac.watching and CTD.every then
    jtac.watching = true
    CTD.every(5, jtac.tick)
  end
  util.log("jtac: watching, %d already on the ground", util.count(jtac.active))
end

return jtac
