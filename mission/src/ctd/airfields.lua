CTD = CTD or {}

local util = CTD.util

-- A CTD_REDAIRFIELD zone is a red airfield garrison: 6 to 12 single-vehicle groups spread over the
-- whole zone, off the runways, taxiways, aprons, and parking spots, on random headings.
local airfields = { list = {} }
CTD.airfields = airfields

local function cfg() return CTD.config.redAirfield end

local function zoneState(name)
  CTD.state.redAirfields = CTD.state.redAirfields or {}
  CTD.state.redAirfields[name] = CTD.state.redAirfields[name] or {}
  return CTD.state.redAirfields[name]
end

-- CTD_REDAIRFIELD-3 is 3 and CTD_REDAIRFIELD_3 is 3. The bare CTD_REDAIRFIELD is 0.
function airfields.label(name)
  local prefix = CTD.config.prefixes.redAirfield
  local rest = tostring(name or ""):sub(#prefix + 1):gsub("^[-_]", "")
  if rest == "" then return "0" end
  return rest
end

function airfields.groupPrefix(label)
  return "Red airfield " .. label .. " "
end

-- Two Tors, two tanks, two IFVs, and the rest drawn at random, shuffled so the required ones are not bunched.
function airfields.garrisonBag(total)
  local spec = cfg()
  local bag = {}
  for _, req in ipairs(spec.required) do
    for _ = 1, req.count do bag[#bag + 1] = req.template end
  end
  local extra = total - #bag
  if extra > 0 then
    for _, t in ipairs(util.mixTemplates(spec.pool, extra)) do bag[#bag + 1] = t end
  end
  for i = #bag, 2, -1 do
    local j = math.random(i)
    bag[i], bag[j] = bag[j], bag[i]
  end
  return bag
end

local function insideRunway(p, rw, buffer)
  local dx, dy = p.x - rw.x, p.y - rw.y
  local along = dx * rw.ux + dy * rw.uy
  local across = -dx * rw.uy + dy * rw.ux
  return math.abs(along) <= rw.length / 2 + buffer and math.abs(across) <= rw.width / 2 + buffer
end

-- A FARP pad of either side, so nothing ends up inside the 40 m around one.
local function padPoints()
  local out = {}
  if CTD.dcs.helipads then
    for _, pad in ipairs(CTD.dcs.helipads() or {}) do out[#out + 1] = { x = pad.x, y = pad.y } end
  end
  return out
end

-- relax 0 is every rule. 1 halves the spacing. 2 also drops the object and slope checks.
-- The runway, taxiway, apron, and parking rules are never relaxed.
function airfields.spotOk(p, zone, layout, placed, pads, relax)
  local spec = cfg()
  if util.distance(p, zone.point) > zone.radius * spec.edgeFraction then return false end
  if CTD.dcs.inWater and CTD.dcs.inWater(p) then return false end
  if CTD.dcs.isPaved then
    if CTD.dcs.isPaved(p) then return false end
    for ring = 1, 2 do
      local d = spec.pavedBuffer * ring / 2
      for k = 0, 7 do
        if CTD.dcs.isPaved(util.offset(p, k * math.pi / 4, d)) then return false end
      end
    end
  end
  for _, rw in ipairs(layout.runways) do
    if insideRunway(p, rw, spec.runwayBuffer) then return false end
  end
  for _, spot in ipairs(layout.parking) do
    if util.distance(p, spot) < spec.parkingBuffer then return false end
  end
  for _, pad in ipairs(pads) do
    if util.distance(p, pad) < spec.padKeepout then return false end
  end
  local spacing = relax >= 1 and spec.spacing / 2 or spec.spacing
  for _, q in ipairs(placed) do
    if util.distance(p, q) < spacing then return false end
  end
  if relax < 2 then
    if CTD.dcs.objectNear and CTD.dcs.objectNear(p, spec.objectBuffer) then return false end
    if CTD.dcs.groundRise and CTD.dcs.groundRise(p, 15) > spec.maxRise then return false end
  end
  return true
end

-- Best of several valid draws: the one farthest from every vehicle already placed. That spreads the
-- garrison over the whole zone instead of clumping where the first draws landed.
function airfields.pickSpot(zone, layout, placed, pads)
  local spec = cfg()
  for relax = 0, 2 do
    local best, bestGap
    local found = 0
    for _ = 1, spec.attempts do
      local p = util.randomPointInCircle(zone.point, zone.radius * spec.edgeFraction)
      if airfields.spotOk(p, zone, layout, placed, pads, relax) then
        found = found + 1
        local gap = math.huge
        for _, q in ipairs(placed) do
          local d = util.distance(p, q)
          if d < gap then gap = d end
        end
        if not bestGap or gap > bestGap then best, bestGap = p, gap end
        if found >= spec.candidates then break end
      end
    end
    if best then return best end
  end
  return nil
end

function airfields.baseIn(zone, layout)
  local best, bestDist
  for _, b in ipairs(layout.bases) do
    local d = util.distance(b.point, zone.point)
    if d <= zone.radius + 1000 and (not bestDist or d < bestDist) then best, bestDist = b, d end
  end
  return best
end

function airfields.clear(label)
  if not CTD.dcs.groupNamesWithPrefix or not CTD.dcs.destroyGroup then return 0 end
  local n = 0
  for _, name in ipairs(CTD.dcs.groupNamesWithPrefix(airfields.groupPrefix(label))) do
    CTD.dcs.destroyGroup(name)
    n = n + 1
  end
  return n
end

function airfields.seedZone(zone)
  local spec = cfg()
  local label = airfields.label(zone.name)
  local layout = CTD.dcs.airfieldLayout and CTD.dcs.airfieldLayout(zone.point, zone.radius + 4000) or { bases = {}, runways = {}, parking = {} }
  local base = airfields.baseIn(zone, layout)
  if base and base.side == "blue" then
    util.log("red airfield %s: %s is blue, no garrison", label, base.name)
    return 0
  end
  local total = math.random(spec.min, spec.max)
  local bag = airfields.garrisonBag(total)
  local pads = padPoints()
  local placed, spawned, inCapture = {}, 0, 0
  for i, template in ipairs(bag) do
    local spot = airfields.pickSpot(zone, layout, placed, pads)
    if spot then
      placed[#placed + 1] = spot
      local name = CTD.dcs.spawnGroup(template, spot, string.format("Red airfield %s %d", label, i), math.random(0, 359))
      if name then
        spawned = spawned + 1
        if base and util.distance(spot, base.point) <= spec.captureRadius then inCapture = inCapture + 1 end
      end
    else
      util.log("red airfield %s: no clear ground for vehicle %d (%s)", label, i, template)
    end
  end
  util.log("red airfield %s: %d of %d vehicles at %s, %d inside its 2 km capture circle, %d runways and %d parking spots kept clear",
    label, spawned, total, base and base.name or "no airfield found", inCapture, #layout.runways, #layout.parking)
  return spawned
end

function airfields.start()
  local spec = cfg()
  local prefix = CTD.config.prefixes.redAirfield
  if not spec or not prefix or not CTD.dcs.zonesWithPrefix or not CTD.dcs.spawnGroup then return end
  airfields.list = CTD.dcs.zonesWithPrefix(prefix)
  for _, zone in ipairs(airfields.list) do
    local label = airfields.label(zone.name)
    local st = zoneState(zone.name)
    local existing = CTD.dcs.groupNamesWithPrefix and CTD.dcs.groupNamesWithPrefix(airfields.groupPrefix(label)) or {}
    -- These vehicles are not written into the campaign file. A new launch finds none and places
    -- a garrison again. A launch that still has them, and the same roll, does not add a second set.
    if #existing == 0 or st.roll ~= spec.roll then
      if st.roll ~= spec.roll then
        local removed = airfields.clear(label)
        if removed > 0 then util.log("red airfield %s rerolled, %d old vehicles removed", label, removed) end
      end
      st.count = airfields.seedZone(zone)
      st.roll = spec.roll
    end
  end
  util.log("red airfields: %d zones", #airfields.list)
end

return airfields
