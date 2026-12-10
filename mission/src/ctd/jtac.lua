CTD = CTD or {}

local util = CTD.util

-- Blue ground JTAC. MOOSE DESIGNATE (Functional.Designate, class DESIGNATE) does the lasing.
-- DETECTION_UNITS supplies the targets. Ciribob CTLD and JTACAutoLase are not used.
-- dcs.lua is the only file that constructs those MOOSE objects. This module decides who qualifies.
local jtac = { active = {} }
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
-- A nil coalition or category is left to MOOSE's ground filter rather than guessed.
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
  if CTD.dcs.removeJtac then CTD.dcs.removeJtac(group, name) end
  util.log("jtac: %s dropped its laser (%s)", name, why or "gone")
  return true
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
  util.log("jtac: %s is lasing", name)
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

function jtac.start()
  if CTD.dcs.ensureJtac then CTD.dcs.ensureJtac(cfg()) end
  local found = CTD.dcs.jtacGroups and CTD.dcs.jtacGroups() or {}
  for _, group in ipairs(found) do jtac.adopt(group) end
  if not jtac.watching and CTD.every then
    jtac.watching = true
    CTD.every(5, jtac.sweep)
  end
  util.log("jtac: watching, %d already on the ground", util.count(jtac.active))
end

return jtac
