CTD = CTD or {}

local util = CTD.util

-- Red ground rearm. A unit is winchester when any weapon it was loaded with is spent. Two signs
-- count: getAmmo no longer lists that weapon, or the unit's own shot events add up to its
-- starting count. The shots are needed because getAmmo on an S-200 launcher keeps reporting the
-- missile after it has left the rail. config.redRearm.seconds after winchester, the unit's group
-- is put back where it stands with only its living units, under the same names, full of ammo.
-- DCS has no Lua call that reloads a live ground unit, and a DCS supply truck takes far longer.
-- Dead units are not brought back. Blue is never refilled here. Nothing runs on a restart.
local rearm = {}
CTD.rearm = rearm

local function cfg() return CTD.config.redRearm or {} end

local function reset()
  rearm.loadout = {}   -- unit name -> weapon -> fullest count seen
  rearm.display = {}   -- unit name -> display name -> weapon key
  rearm.shots = {}     -- unit name -> weapon -> shots since the last refill
  rearm.dryAt = {}
  rearm.inFlight = {}  -- group name -> weapons it has fired that may still be in the air
  rearm.typesLogged = {}
  rearm.counted = nil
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
  if event.groupName and event.weapon then
    local list = rearm.inFlight[event.groupName] or {}
    list[#list + 1] = event.weapon
    rearm.inFlight[event.groupName] = list
  end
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

-- Respawning a SAM group drops the guidance of a missile it has in the air, so that waits.
local function stillFlying(groupName)
  local list = rearm.inFlight[groupName]
  if not list then return false end
  local kept = {}
  for _, w in ipairs(list) do
    if CTD.dcs.weaponInFlight and CTD.dcs.weaponInFlight(w) then kept[#kept + 1] = w end
  end
  rearm.inFlight[groupName] = #kept > 0 and kept or nil
  return #kept > 0
end

function rearm.refill(groupName, members, why)
  if not CTD.dcs.respawnInPlace or not CTD.dcs.respawnInPlace(groupName) then
    util.log("rearm %s could not be put back", groupName)
    return false
  end
  for _, name in ipairs(members) do
    rearm.shots[name], rearm.dryAt[name] = nil, nil
  end
  rearm.inFlight[groupName] = nil
  util.log("rearm %s refilled in place, %d units (%s was winchester)", groupName, #members, why)
  return true
end

function rearm.tick()
  local now = CTD.dcs.now and CTD.dcs.now() or 0
  local wait = cfg().seconds or 120
  local flightCap = cfg().inFlightSeconds or 180
  local alive, members, due = {}, {}, {}
  for _, unit in ipairs(CTD.dcs.redGround and CTD.dcs.redGround() or {}) do
    if unit.point and not excluded(unit.name, unit.group) and (unit.rounds or rearm.shots[unit.name]) then
      alive[unit.name] = true
      remember(unit)
      local group = unit.group or unit.name
      members[group] = members[group] or {}
      table.insert(members[group], unit.name)
      if rearm.winchester(unit) then
        if not rearm.dryAt[unit.name] then
          rearm.dryAt[unit.name] = now
          util.log("rearm %s winchester, refill in %d s", unit.name, wait)
        elseif now - rearm.dryAt[unit.name] >= wait and not due[group] then
          due[group] = unit.name
        end
      else
        rearm.dryAt[unit.name] = nil
      end
    end
  end
  for group, dryUnit in pairs(due) do
    local late = now - rearm.dryAt[dryUnit] >= wait + flightCap
    if late or not stillFlying(group) then
      rearm.refill(group, members[group], dryUnit)
    end
  end
  for name in pairs(rearm.loadout) do
    if not alive[name] then
      rearm.loadout[name], rearm.display[name], rearm.dryAt[name], rearm.shots[name] = nil, nil, nil, nil
    end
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
  CTD.events.on("shot", rearm.onShot)
  local every = cfg().tickSeconds or 10
  CTD.every(every, rearm.tick, every)
  util.log("rearm: red ground winchester refill after %d s", cfg().seconds or 120)
end

return rearm
