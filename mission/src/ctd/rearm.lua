CTD = CTD or {}

local util = CTD.util

-- Red ground that has fired itself dry is replaced after config.redRearm.seconds.
-- The wait is 2 minutes while that number is 120. Blue is left for a player and a truck.
-- An SA-5 piece stays in its battery group, which has its own refill. A restart does not
-- rebuild anything here. Only the SA-5 seed places a fresh site.
local rearm = { serial = 0 }
CTD.rearm = rearm

local due = {}

local function waitSeconds()
  return (CTD.config.redRearm and CTD.config.redRearm.seconds) or 120
end

-- The hidden template stays in the mission. A built copy has a # in the name and is a real unit.
local function template(name)
  return type(name) == "string" and name:sub(1, 8) == "CTD_TPL_" and not string.find(name, "#", 1, true)
end

local function skipped(unit)
  local name, group = unit.name or "", unit.group or ""
  if name:sub(1, 5) == "SA-5 " or group:sub(1, 5) == "SA-5 " then return true end
  if template(name) or template(group) then return true end
  return false
end

local function quiet(name)
  if type(name) ~= "string" or name == "" then return end
  if CTD.outposts and CTD.outposts.suppress then CTD.outposts.suppress(name) end
  if CTD.prisoners and CTD.prisoners.handled then
    CTD.prisoners.handled[name] = true
    if CTD.prisoners.hitAt then CTD.prisoners.hitAt[name] = nil end
  end
end

function rearm.replace(unit)
  quiet(unit.name)
  local alone = (unit.siblings or 1) <= 1
  if alone then quiet(unit.group) end
  if alone and CTD.dcs.destroyGroup then
    CTD.dcs.destroyGroup(unit.group or unit.name)
  elseif CTD.dcs.destroyUnit then
    CTD.dcs.destroyUnit(unit.name)
  end
  due[unit.name] = nil
  rearm.serial = rearm.serial + 1
  local fresh = string.format("%s#R%03d", unit.name, rearm.serial)
  local spawned = CTD.dcs.spawnGround and CTD.dcs.spawnGround(fresh, unit.type, unit.point, "red", unit.heading)
  util.log("rearm %s -> %s", unit.name, tostring(spawned))
  return spawned
end

function rearm.tick()
  local now = CTD.dcs.now and CTD.dcs.now() or 0
  local wait = waitSeconds()
  local seen = {}
  for _, unit in ipairs(CTD.dcs.redGround and CTD.dcs.redGround() or {}) do
    local dry = unit.armed and type(unit.ammo) == "number" and unit.ammo < 1 and unit.point and unit.type
    if unit.name and dry and not skipped(unit) then
      seen[unit.name] = true
      if not due[unit.name] then
        due[unit.name] = now + wait
        util.log("rearm %s empty, back in %d s", unit.name, wait)
      elseif now >= due[unit.name] then
        rearm.replace(unit)
      end
    end
  end
  for name in pairs(due) do
    if not seen[name] then due[name] = nil end
  end
end

function rearm.start()
  CTD.every(30, rearm.tick, 30)
end

return rearm
