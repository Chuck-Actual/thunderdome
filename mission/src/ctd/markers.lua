CTD = CTD or {}

local util = CTD.util

-- F10 map marker commands:
--   -illumination        illumination flares over the mark for several minutes
--   -smoke,<color>       smoke at the mark (green, red, orange, blue, white); you must be within 15 km
--   -wpzone              deployed troops nearby walk to this mark instead of charging the enemy
--   -farp?               shows the 1 mile no-build circle around every FARP and Logistics Center
--   -extract             downed pilots within 4 km (up to 4) walk to this mark for pickup
--   -look                yellow arrow on the blue map, from the nearest blue airfield or FARP to this mark
local markers = { wpzones = {}, lastFarpQuery = -math.huge }
CTD.markers = markers

local function cfg() return CTD.config.markers end

function markers.parse(text)
  if type(text) ~= "string" then return nil end
  local t = util.trim(text):lower()
  if t:sub(1, 1) ~= "-" then return nil end
  if t == "-illumination" or t == "-illum" then return { cmd = "illumination" } end
  if t == "-wpzone" then return { cmd = "wpzone" } end
  if t == "-farp?" then return { cmd = "farp?" } end
  if t == "-extract" or t == "-extraction" then return { cmd = "extract" } end
  if t == "-look" then return { cmd = "look" } end
  local color = t:match("^%-smoke%s*,%s*(%a+)$")
  if color then
    if cfg().smokeColors[color] then return { cmd = "smoke", color = color } end
    return { cmd = "invalid", reason = "unknown smoke color '" .. color .. "'. Use green, red, orange, blue or white." }
  end
  return nil
end

function markers.illuminate(point)
  local burst = 0
  local function drop()
    burst = burst + 1
    local p = util.randomPointInCircle(point, 300)
    CTD.dcs.illumination(p, cfg().illuminationAltitude)
    if burst < cfg().illuminationBursts then CTD.after(cfg().illuminationSpacing, drop) end
  end
  drop()
end

-- x is north and y is east, so atan2(east, north) is degrees clockwise from north.
function markers.compass(from, to)
  local a, b = util.toVec2(from), util.toVec2(to)
  local deg = math.deg(math.atan2(b.y - a.y, b.x - a.x)) % 360
  local names = { "north", "northeast", "east", "southeast", "south", "southwest", "west", "northwest" }
  return names[math.floor((deg + 22.5) / 45) % 8 + 1]
end

-- Where blue takes off. The arrow starts at the airfield or FARP closest to the player who placed
-- the mark, so it shows the direction from there. A FARP still waiting on crates is not a start point.
function markers.launchPoint(playerPos)
  local origin = playerPos and util.toVec2(playerPos) or nil
  local best, bestDist, bestName
  local function consider(point, name)
    if not point then return end
    local d = origin and util.distance(point, origin) or 0
    if not bestDist or d < bestDist then best, bestDist, bestName = util.toVec2(point), d, name end
  end
  for _, ab in ipairs(CTD.dcs.airbases and CTD.dcs.airbases() or {}) do
    if ab.coalition == "blue" and ab.kind == "airdrome" and ab.logistics ~= false then
      consider(ab.point, ab.name)
    end
  end
  for _, farp in pairs(CTD.state.farps or {}) do
    if not farp.pending then consider(farp, farp.label or farp.name) end
  end
  return best, bestName
end

local function clearLook(markId)
  if markId ~= nil and CTD.dcs.removeDrawing then CTD.dcs.removeDrawing("look-" .. tostring(markId)) end
end

function markers.pointLook(e)
  local reply = function(msg)
    if e.initiatorName then CTD.dcs.messageToUnit(e.initiatorName, msg, 12) else CTD.dcs.message("blue", msg, 12) end
  end
  if e.coalition == "red" then
    clearLook(e.markId)
    reply("Only blue can set the look arrow.")
    return
  end
  local head = util.toVec2(e.pos)
  local tail, place = markers.launchPoint(e.initiatorPos)
  if not tail then
    reply("No blue airfield or FARP to start the arrow from.")
    return
  end
  if util.distance(tail, head) < cfg().lookMin then
    clearLook(e.markId)
    reply("Mark a point farther out. The arrow starts at " .. (place or "the nearest blue field") .. ".")
    return
  end
  local id = "look-" .. tostring(e.markId or "mark")
  local way = markers.compass(tail, head)
  local text = "Look " .. way
  if not CTD.dcs.drawArrow(id, "blue", tail, head, { 1, 0.9, 0.2, 1 }, text) then
    reply("The look arrow could not be drawn.")
    return
  end
  CTD.dcs.message("blue", string.format("%s from %s. The yellow arrow on the F10 map points the way. Delete the mark to take it down.",
    text, place or "the field"), 15)
end

function markers.handle(e)
  local command = markers.parse(e.text)
  if not command or command.cmd ~= "look" then clearLook(e.markId) end
  if not command then return end
  local point = util.toVec2(e.pos)
  local reply = function(msg)
    if e.initiatorName then CTD.dcs.messageToUnit(e.initiatorName, msg, 10) else CTD.dcs.message("blue", msg, 10) end
  end

  if command.cmd == "invalid" then
    reply(command.reason)
  elseif command.cmd == "look" then
    markers.pointLook(e)
  elseif command.cmd == "illumination" then
    markers.illuminate(point)
    reply("Illumination rounds inbound on your mark.")
  elseif command.cmd == "smoke" then
    if e.initiatorPos and util.distance(e.initiatorPos, point) > cfg().smokeRange then
      reply("Smoke request denied: you must be within 15 km of the mark.")
      return
    end
    CTD.dcs.smoke(point, cfg().smokeColors[command.color])
    reply(command.color:gsub("^%l", string.upper) .. " smoke deployed.")
  elseif command.cmd == "wpzone" then
    markers.wpzones[e.markId or (#markers.wpzones + 1)] = { point = point, coalition = e.coalition }
    reply("Waypoint zone set. Troops deployed within 1 NM will move here.")
  elseif command.cmd == "farp?" then
    local now = CTD.dcs.now()
    if now - markers.lastFarpQuery < 60 then
      reply("FARP circles are already displayed.")
      return
    end
    markers.lastFarpQuery = now
    local n = CTD.logistics.showFarpCircles()
    reply(string.format("Showing no-build circles around %d FARPs / LCs for 60 seconds.", n))
  elseif command.cmd == "extract" then
    local moved = CTD.csar and CTD.csar.movePilotsTo(point, cfg().extractRange, cfg().extractMaxPilots) or 0
    reply(string.format("%d downed pilot(s) are moving to the extraction point.", moved))
  end
end

function markers.onRemoved(e)
  if e.markId then markers.wpzones[e.markId] = nil end
  clearLook(e.markId)
end

function markers.wpzoneFor(point)
  local best, bestDist
  for _, wp in pairs(markers.wpzones) do
    local d = util.distance(wp.point, point)
    if d <= cfg().wpzoneRange and (not bestDist or d < bestDist) then best, bestDist = wp, d end
  end
  return best and best.point or nil
end

function markers.start()
  CTD.events.on("markAdded", markers.handle)
  CTD.events.on("markChanged", markers.handle)
  CTD.events.on("markRemoved", markers.onRemoved)
end

return markers
