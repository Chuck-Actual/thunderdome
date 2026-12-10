CTD = CTD or {}

local util = CTD.util

-- Pilot lives, counted per player per aircraft type. Utility helicopters are unlimited, everything else gets three.
-- A life is lost only when the pilot dies, ejects, or crashes away from a blue airfield or FARP and not
-- over water. Releasing the slot or disconnecting never costs one. Every mission restart starts all
-- players at full lives, and a rescued pilot gives one back.
local lives = { sorties = {}, weaponsLocked = {}, released = {} }
CTD.lives = lives

local function cfg() return CTD.config.lives end

local function record(player, typeName)
  CTD.state.lives[player] = CTD.state.lives[player] or {}
  local key = typeName or "?"
  CTD.state.lives[player][key] = CTD.state.lives[player][key] or { lost = {} }
  return CTD.state.lives[player][key]
end

function lives.isUnlimited(typeName)
  return util.contains(cfg().unlimitedTypes, typeName)
end

function lives.prune(player, typeName)
  local rec = record(player, typeName)
  local now = CTD.dcs.wallclock()
  local kept = {}
  for _, t in ipairs(rec.lost) do
    if now - t < cfg().restoreAfter then table.insert(kept, t) end
  end
  rec.lost = kept
  return rec
end

function lives.remaining(player, typeName)
  return math.max(0, cfg().max - #lives.prune(player, typeName).lost)
end

-- Aircraft types this player has lost lives in, with what is left in each.
function lives.summary(player)
  local out = {}
  for typeName in pairs(CTD.state.lives[player] or {}) do
    local left = lives.remaining(player, typeName)
    if left < cfg().max then table.insert(out, { typeName = typeName, left = left }) end
  end
  table.sort(out, function(a, b) return a.typeName < b.typeName end)
  return out
end

function lives.lose(player, reason, typeName)
  local rec = lives.prune(player, typeName)
  if #rec.lost >= cfg().max then return 0 end
  table.insert(rec.lost, CTD.dcs.wallclock())
  local left = lives.remaining(player, typeName)
  CTD.dcs.message("blue", string.format("%s lost a life in the %s (%s). Lives remaining: %d.", player, typeName or "aircraft", reason, left), 15)
  return left
end

function lives.restore(player, count, typeName)
  local rec = lives.prune(player, typeName)
  local restored = 0
  for _ = 1, count or 1 do
    if #rec.lost == 0 then break end
    local newestIndex = 1
    for i, t in ipairs(rec.lost) do
      if t > rec.lost[newestIndex] then newestIndex = i end
    end
    table.remove(rec.lost, newestIndex)
    restored = restored + 1
  end
  if restored > 0 then
    CTD.dcs.message("blue", string.format("%s's pilot was rescued. %s lives remaining: %d.", player, typeName or "Aircraft", lives.remaining(player, typeName)), 15)
  end
  return restored
end

-- Ends a sortie, costing a life on limited airframes. Returns true if this call ended it.
function lives.endSortie(unitName, reason)
  local s = lives.sorties[unitName]
  if not s or s.ended then return false end
  s.ended = true
  if not s.unlimited then lives.lose(s.player, reason, s.typeName) end
  return true
end

function lives.onBirth(e)
  if not e.playerName or e.initiatorCoalition ~= "blue" then return end
  if e.initiatorCategory ~= "helicopter" and e.initiatorCategory ~= "plane" then return end
  local unlimited = lives.isUnlimited(e.initiatorType)
  lives.sorties[e.initiatorName] = { player = e.playerName, typeName = e.initiatorType, unlimited = unlimited }
  if unlimited then return end

  local left = lives.remaining(e.playerName, e.initiatorType)
  if left <= 0 then
    CTD.dcs.messageToUnit(e.initiatorName,
      "You have no lives left in this aircraft type. Lives come back at the next mission restart, or when your pilot is rescued. Utility helicopters have unlimited lives.", 20)
    lives.sorties[e.initiatorName].ended = true
    CTD.after(10, function() CTD.dcs.destroyUnit(e.initiatorName) end)
  else
    CTD.dcs.messageToUnit(e.initiatorName, string.format("%s lives remaining: %d of %d.", e.initiatorType, left, cfg().max), 10)
  end
end

-- DCS releases a reslotted or disconnected aircraft first and then reports the pilot dead in the
-- same moment (dcs.log: "left unit", then "pilot dead" 10 ms later). A real death comes first.
local RELEASE_WINDOW = 3

function lives.releasedNow(player)
  local t = player and lives.released[player]
  return t ~= nil and CTD.dcs.now() - t <= RELEASE_WINDOW
end

-- "airfield", "farp", or "water" when a death there does not cost a life.
function lives.safePlace(pos)
  if not pos or not CTD.csar then return nil end
  if CTD.csar.blocked then
    local where = CTD.csar.blocked(pos)
    if where then return where end
  end
  if CTD.csar.onWater and CTD.csar.onWater(pos) then return "water" end
  return nil
end

function lives.onLost(e)
  if not e.initiatorName then return end
  local s = lives.sorties[e.initiatorName]
  if not s or s.ended then return end
  if lives.releasedNow(s.player) then
    s.ended = true
    return
  end
  local place = lives.safePlace(e.pos)
  if place then
    s.ended = true
    if not s.unlimited then
      local where = place == "water" and "over water" or (place == "airfield" and "at a friendly airfield" or "at a FARP")
      CTD.dcs.message("blue", string.format("%s went down %s. No life lost.", s.player, where), 12)
    end
    return
  end
  local reason = e.id == "ejection" and "ejected" or (e.id == "crash" and "crashed" or "killed")
  lives.endSortie(e.initiatorName, reason)
end

-- Releasing the slot or disconnecting ends the sortie with no life lost and no CSAR.
function lives.onPlayerLeave(e)
  local s = lives.sorties[e.initiatorName]
  if not s then return end
  lives.released[s.player] = CTD.dcs.now()
  s.ended = true
end

-- Friendly fire: a life is lost and guided weapons fail until the pilot lands at a FARP.
function lives.onKill(e)
  if not e.playerName or e.initiatorCoalition ~= "blue" then return end
  if e.targetCoalition ~= "blue" and e.targetCoalition ~= "neutral" then return end
  if e.targetCategory ~= "ground" and e.targetCategory ~= "helicopter" and e.targetCategory ~= "plane" then return end
  if e.targetIsCsarPilot then return end
  lives.weaponsLocked[e.playerName] = true
  local s = lives.sorties[e.initiatorName]
  lives.lose(e.playerName, "friendly fire", s and s.typeName or e.initiatorType)
  CTD.dcs.messageToUnit(e.initiatorName, "FRIENDLY FIRE. Your weapons will fail until you land at a FARP.", 20)
  CTD.dcs.notify("teamkill", { player = e.playerName, target = e.targetType })
end

function lives.onShot(e)
  if e.playerName and lives.weaponsLocked[e.playerName] and e.weapon then
    CTD.after(cfg().teamkillWeaponDelay, function() CTD.dcs.destroyWeapon(e.weapon) end)
  end
end

function lives.onLand(e)
  if e.playerName and lives.weaponsLocked[e.playerName] and e.place then
    lives.weaponsLocked[e.playerName] = nil
    CTD.dcs.messageToUnit(e.initiatorName, "Weapons released. Fly safe.", 10)
  end
end

function lives.start()
  CTD.state.lives = {}
  CTD.events.on("birth", lives.onBirth)
  CTD.events.on("pilotDead", lives.onLost)
  CTD.events.on("ejection", lives.onLost)
  CTD.events.on("crash", lives.onLost)
  CTD.events.on("playerLeave", lives.onPlayerLeave)
  CTD.events.on("kill", lives.onKill)
  CTD.events.on("shot", lives.onShot)
  CTD.events.on("land", lives.onLand)
end

return lives
