CTD = CTD or {}

local util = CTD.util

-- Red ground below a full load is replaced after config.redRearm.seconds.
-- The wait is 2 minutes while that number is 120. Full is the highest ammo total seen
-- for that type on a unit that has not fired. A shot counts on its own: getAmmo can keep
-- reporting the old total after a ground unit fires, which is why a zero-only check never ran.
-- Blue is left for a player and a truck. An SA-5 piece stays in its battery group.
-- A restart does not rebuild anything here. Only the SA-5 seed places a fresh site.
local rearm = { serial = 0 }
CTD.rearm = rearm

local due = {}
local fired = {}
local ceiling = {}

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

function rearm.short(unit)
  if fired[unit.name] then return true end
  if type(unit.ammo) ~= "number" then return false end
  local cap = unit.type and ceiling[unit.type]
  if cap and unit.ammo < cap then return true end
  -- Armed and empty, or a type we have seen loaded that now reports no rounds.
  if unit.ammo < 1 and (unit.armed or (cap and cap > 0)) then return true end
  return false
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
  fired[unit.name] = nil
  rearm.serial = rearm.serial + 1
  local fresh = string.format("%s#R%03d", unit.name, rearm.serial)
  local spawned = CTD.dcs.spawnGround and CTD.dcs.spawnGround(fresh, unit.type, unit.point, "red", unit.heading)
  util.log("rearm %s -> %s", unit.name, tostring(spawned))
  return spawned
end

function rearm.onShot(event)
  local name = event.initiatorName
  if type(name) ~= "string" then return end
  if event.initiatorCoalition and event.initiatorCoalition ~= "red" then return end
  if event.initiatorCategory and event.initiatorCategory ~= "ground" then return end
  if skipped({ name = name, group = event.groupName or "" }) then return end
  fired[name] = true
end

function rearm.tick()
  local now = CTD.dcs.now and CTD.dcs.now() or 0
  local wait = waitSeconds()
  local units = CTD.dcs.redGround and CTD.dcs.redGround() or {}
  local alive = {}
  for _, unit in ipairs(units) do
    if unit.name and not skipped(unit) and not fired[unit.name] and unit.armed and type(unit.ammo) == "number" then
      local cap = ceiling[unit.type]
      if not cap or unit.ammo > cap then ceiling[unit.type] = unit.ammo end
    end
  end
  local seen = {}
  for _, unit in ipairs(units) do
    if unit.name then alive[unit.name] = true end
    if unit.name and unit.point and unit.type and not skipped(unit) and rearm.short(unit) then
      seen[unit.name] = true
      if not due[unit.name] then
        due[unit.name] = now + wait
        util.log("rearm %s not full, back in %d s", unit.name, wait)
      elseif now >= due[unit.name] then
        rearm.replace(unit)
      end
    end
  end
  for name in pairs(due) do
    if not seen[name] then due[name] = nil end
  end
  for name in pairs(fired) do
    if not alive[name] then fired[name] = nil end
  end
end

function rearm.start()
  CTD.events.on("shot", rearm.onShot)
  CTD.every(30, rearm.tick, 30)
end

return rearm
