CTD = CTD or {}

local util = CTD.util

-- Red ground rearm. A unit is winchester when any weapon it was loaded with is spent: DCS drops
-- that weapon from getAmmo. config.redRearm.seconds after that, a hidden red ammo truck is
-- placed beside it and DCS refills the unit in place. The unit is not removed or rebuilt.
-- The truck leaves when the unit is full again, or after truckSeconds. Blue is never refilled
-- here. Nothing in this module runs on a restart.
local rearm = { serial = 0, loadout = {}, dryAt = {}, servedBy = {}, trucks = {} }
CTD.rearm = rearm

local function cfg() return CTD.config.redRearm or {} end

-- The hidden template stays in the mission. A built copy has a # in the name and is a real unit.
local function template(name)
  return type(name) == "string" and name:sub(1, 8) == "CTD_TPL_" and not string.find(name, "#", 1, true)
end

local function watched(unit)
  if type(unit.name) ~= "string" or type(unit.rounds) ~= "table" then return false end
  if template(unit.name) or template(unit.group) then return false end
  if CTD.dcs.notCombatant and (CTD.dcs.notCombatant(unit.name) or CTD.dcs.notCombatant(unit.group)) then return false end
  return true
end

-- The fullest count seen for each weapon. Units load full at mission start, so the first look is full.
local function remember(unit)
  local full = rearm.loadout[unit.name] or {}
  for weapon, count in pairs(unit.rounds) do
    if not full[weapon] or count > full[weapon] then full[weapon] = count end
  end
  rearm.loadout[unit.name] = full
  return full
end

function rearm.winchester(unit)
  local full = rearm.loadout[unit.name]
  if not full then return false end
  for weapon, count in pairs(full) do
    if count > 0 and (unit.rounds[weapon] or 0) <= 0 then return true end
  end
  return false
end

function rearm.full(unit)
  local full = rearm.loadout[unit.name]
  if not full then return true end
  for weapon, count in pairs(full) do
    if (unit.rounds[weapon] or 0) < count then return false end
  end
  return true
end

local function nearPad(point, pads, clearance)
  for _, pad in ipairs(pads) do
    if util.distance(point, pad) < clearance then return true end
  end
  return false
end

-- Behind the unit first, then around it, then twice as far. Never near a FARP pad or in water.
function rearm.truckSpot(unit)
  local spec = cfg()
  local dist = spec.truckDistance or 30
  local pads = {}
  for _, pad in ipairs(CTD.dcs.helipads and CTD.dcs.helipads() or {}) do pads[#pads + 1] = { x = pad.x, y = pad.y } end
  local clearance = spec.padClearance or 60
  local back = (unit.heading or 0) + 180
  for _, reach in ipairs({ dist, dist * 2 }) do
    for k = 0, 7 do
      local bearing = math.rad(back + k * 45)
      local p = { x = unit.point.x + math.cos(bearing) * reach, y = unit.point.y + math.sin(bearing) * reach }
      local wet = CTD.dcs.inWater and CTD.dcs.inWater(p)
      if not wet and not nearPad(p, pads, clearance) then return p end
    end
  end
  return nil
end

local function sharedTruck(point)
  local radius = cfg().shareRadius or 150
  for name, t in pairs(rearm.trucks) do
    if util.distance(point, t.point) <= radius then return name end
  end
  return nil
end

function rearm.removeTruck(name)
  local t = rearm.trucks[name]
  if not t then return end
  rearm.trucks[name] = nil
  for unitName, truck in pairs(rearm.servedBy) do
    if truck == name then rearm.servedBy[unitName] = nil end
  end
  if CTD.dcs.destroyGroup then CTD.dcs.destroyGroup(name) end
  util.log("rearm truck %s removed", name)
end

local function release(unitName)
  local truck = rearm.servedBy[unitName]
  rearm.servedBy[unitName] = nil
  if not truck or not rearm.trucks[truck] then return end
  for _, other in pairs(rearm.servedBy) do
    if other == truck then return end
  end
  rearm.removeTruck(truck)
end

function rearm.sendTruck(unit, now)
  local shared = sharedTruck(unit.point)
  if shared then
    rearm.servedBy[unit.name] = shared
    util.log("rearm %s covered by %s", unit.name, shared)
    return shared
  end
  local spot = rearm.truckSpot(unit)
  if not spot then
    util.log("rearm %s has no clear spot for a truck", unit.name)
    return nil
  end
  rearm.serial = rearm.serial + 1
  local name = string.format("CTD Rearm %03d", rearm.serial)
  local spawned = CTD.dcs.spawnRearmTruck and CTD.dcs.spawnRearmTruck(name, cfg().truck or "Ural-375", spot, unit.heading or 0)
  if not spawned then return nil end
  rearm.trucks[spawned] = { point = spot, expires = now + (cfg().truckSeconds or 600) }
  rearm.servedBy[unit.name] = spawned
  util.log("rearm %s winchester, truck %s placed", unit.name, spawned)
  return spawned
end

function rearm.tick()
  local now = CTD.dcs.now and CTD.dcs.now() or 0
  local wait = cfg().seconds or 120
  local alive = {}
  for _, unit in ipairs(CTD.dcs.redGround and CTD.dcs.redGround() or {}) do
    if watched(unit) and unit.point then
      alive[unit.name] = true
      remember(unit)
      local truck = rearm.servedBy[unit.name]
      if truck and not rearm.trucks[truck] then
        rearm.servedBy[unit.name] = nil
        truck = nil
      end
      if truck then
        if rearm.full(unit) then
          util.log("rearm %s full", unit.name)
          release(unit.name)
        end
      elseif rearm.winchester(unit) then
        if not rearm.dryAt[unit.name] then
          rearm.dryAt[unit.name] = now
          util.log("rearm %s winchester, truck in %d s", unit.name, wait)
        elseif now - rearm.dryAt[unit.name] >= wait then
          if rearm.sendTruck(unit, now) then rearm.dryAt[unit.name] = nil end
        end
      else
        rearm.dryAt[unit.name] = nil
      end
    end
  end
  for name in pairs(rearm.loadout) do
    if not alive[name] then
      rearm.loadout[name] = nil
      rearm.dryAt[name] = nil
      if rearm.servedBy[name] then release(name) end
    end
  end
  for name, t in pairs(rearm.trucks) do
    if now >= t.expires then rearm.removeTruck(name) end
  end
end

function rearm.start()
  rearm.serial, rearm.loadout, rearm.dryAt, rearm.servedBy, rearm.trucks = 0, {}, {}, {}, {}
  -- A truck left by the last mission is not saved, but one can survive a script reload.
  if CTD.dcs.groupNamesWithPrefix and CTD.dcs.destroyGroup then
    for _, name in ipairs(CTD.dcs.groupNamesWithPrefix("CTD Rearm ")) do CTD.dcs.destroyGroup(name) end
  end
  local every = cfg().tickSeconds or 10
  CTD.every(every, rearm.tick, every)
  util.log("rearm: red ground winchester refill after %d s", cfg().seconds or 120)
end

return rearm
