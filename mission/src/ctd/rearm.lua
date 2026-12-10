CTD = CTD or {}

local util = CTD.util

-- Red ground rearm, one unit at a time. A unit is winchester when any weapon it was loaded with
-- is spent. Two signs count: getAmmo no longer lists that weapon, or the unit's own shot events
-- add up to its starting count. The shots are needed because getAmmo on a ground launcher can
-- keep reporting the missile after it has left the rail. config.redRearm.seconds after
-- winchester, a hidden red ammo truck is placed beside the unit and DCS refills it in place.
-- The unit is not removed or rebuilt. Blue is never refilled here. Nothing runs on a restart.
local rearm = {}
CTD.rearm = rearm

local function cfg() return CTD.config.redRearm or {} end

local function reset()
  rearm.serial = 0
  rearm.loadout = {}   -- unit name -> weapon -> fullest count seen
  rearm.display = {}   -- unit name -> display name -> weapon key
  rearm.shots = {}     -- unit name -> weapon -> shots since the last refill
  rearm.dryAt = {}
  rearm.servedBy = {}  -- unit name -> truck name
  rearm.trucks = {}    -- truck name -> { point, placedAt, expires }
  rearm.typesLogged = {}
end
reset()

-- The hidden template stays in the mission. A built copy has a # in the name and is a real unit.
local function template(name)
  return type(name) == "string" and name:sub(1, 8) == "CTD_TPL_" and not string.find(name, "#", 1, true)
end

local function excluded(name, group)
  if type(name) ~= "string" then return true end
  if template(name) or template(group) then return true end
  if CTD.dcs.notCombatant and (CTD.dcs.notCombatant(name) or CTD.dcs.notCombatant(group)) then return true end
  return false
end

local function describe(rounds)
  local parts = {}
  for weapon, count in pairs(rounds or {}) do parts[#parts + 1] = string.format("%s x%d", weapon, count) end
  table.sort(parts)
  return #parts > 0 and table.concat(parts, ", ") or "nothing"
end

-- Units load full at mission start, so the first look is the full load.
local function remember(unit)
  local full = rearm.loadout[unit.name] or {}
  for weapon, count in pairs(unit.rounds or {}) do
    if not full[weapon] or count > full[weapon] then full[weapon] = count end
  end
  rearm.loadout[unit.name] = full
  local names = rearm.display[unit.name] or {}
  for shown, key in pairs(unit.display or {}) do names[shown] = key end
  rearm.display[unit.name] = names
  if unit.type and not rearm.typesLogged[unit.type] then
    rearm.typesLogged[unit.type] = true
    util.log("rearm: %s reports %s", unit.type, unit.rounds and describe(unit.rounds) or "no ammo table")
  end
end

local function shotKey(unitName, weaponType, weaponDisplay)
  local full = rearm.loadout[unitName] or {}
  if weaponType and full[weaponType] then return weaponType end
  local names = rearm.display[unitName] or {}
  if weaponDisplay and names[weaponDisplay] then return names[weaponDisplay] end
  if weaponDisplay and full[weaponDisplay] then return weaponDisplay end
  local only, n = nil, 0
  for weapon in pairs(full) do only, n = weapon, n + 1 end
  if n == 1 then return only end
  return weaponType or weaponDisplay or "weapon"
end

function rearm.onShot(event)
  local name = event.initiatorName
  if event.initiatorCoalition and event.initiatorCoalition ~= "red" then return end
  if event.initiatorCategory and event.initiatorCategory ~= "ground" then return end
  if excluded(name, event.groupName) then return end
  local key = shotKey(name, event.weaponType, event.weaponDisplay)
  local shots = rearm.shots[name] or {}
  shots[key] = (shots[key] or 0) + 1
  rearm.shots[name] = shots
  local full = rearm.loadout[name] and rearm.loadout[name][key]
  util.log("rearm %s fired %s (%d of %s)", name, key, shots[key], full and tostring(full) or "?")
end

function rearm.winchester(unit)
  local full = rearm.loadout[unit.name] or {}
  local shots = rearm.shots[unit.name] or {}
  local rounds = unit.rounds or {}
  for weapon, count in pairs(full) do
    if count > 0 then
      if unit.rounds and (rounds[weapon] or 0) <= 0 then return true end
      if (shots[weapon] or 0) >= count then return true end
    end
  end
  -- A unit DCS gives no ammo table for is winchester once it has fired anything.
  if not next(full) then
    for _, n in pairs(shots) do
      if n > 0 then return true end
    end
  end
  return false
end

function rearm.full(unit)
  if not unit.rounds then return true end
  for weapon, count in pairs(rearm.loadout[unit.name] or {}) do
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
  if not rearm.trucks[name] then return end
  rearm.trucks[name] = nil
  for unitName, truck in pairs(rearm.servedBy) do
    if truck == name then
      rearm.servedBy[unitName] = nil
      rearm.shots[unitName] = nil
    end
  end
  if CTD.dcs.destroyGroup then CTD.dcs.destroyGroup(name) end
  util.log("rearm truck %s removed", name)
end

local function release(unitName)
  local truck = rearm.servedBy[unitName]
  rearm.servedBy[unitName] = nil
  rearm.shots[unitName] = nil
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
  rearm.trucks[spawned] = { point = spot, placedAt = now, expires = now + (cfg().truckSeconds or 600) }
  rearm.servedBy[unit.name] = spawned
  util.log("rearm %s winchester, truck %s placed", unit.name, spawned)
  return spawned
end

function rearm.tick()
  local now = CTD.dcs.now and CTD.dcs.now() or 0
  local wait = cfg().seconds or 120
  local stay = cfg().refillSeconds or 180
  local alive = {}
  for _, unit in ipairs(CTD.dcs.redGround and CTD.dcs.redGround() or {}) do
    if unit.point and not excluded(unit.name, unit.group) and (unit.rounds or rearm.shots[unit.name]) then
      alive[unit.name] = true
      remember(unit)
      local truck = rearm.servedBy[unit.name]
      if truck and not rearm.trucks[truck] then
        rearm.servedBy[unit.name] = nil
        truck = nil
      end
      if truck then
        -- The truck stays long enough for DCS to reload, even when getAmmo already looks full.
        if now - rearm.trucks[truck].placedAt >= stay and rearm.full(unit) then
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
      rearm.loadout[name], rearm.display[name], rearm.dryAt[name], rearm.shots[name] = nil, nil, nil, nil
      if rearm.servedBy[name] then release(name) end
    end
  end
  for name, t in pairs(rearm.trucks) do
    if now >= t.expires then rearm.removeTruck(name) end
  end
  if not rearm.counted then
    rearm.counted = true
    local n = 0
    for _ in pairs(alive) do n = n + 1 end
    util.log("rearm: watching %d red ground units", n)
  end
end

function rearm.start()
  reset()
  rearm.counted = nil
  -- A truck is never saved, but one can survive a script reload in the same mission.
  if CTD.dcs.groupNamesWithPrefix and CTD.dcs.destroyGroup then
    for _, name in ipairs(CTD.dcs.groupNamesWithPrefix("CTD Rearm ")) do CTD.dcs.destroyGroup(name) end
  end
  CTD.events.on("shot", rearm.onShot)
  local every = cfg().tickSeconds or 10
  CTD.every(every, rearm.tick, every)
  util.log("rearm: red ground winchester refill after %d s", cfg().seconds or 120)
end

return rearm
