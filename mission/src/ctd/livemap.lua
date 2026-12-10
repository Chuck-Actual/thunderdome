CTD = CTD or {}

local util = CTD.util

-- Writes Saved Games\DCS\thunderdome\livemap.json for the live map web app.
-- A red ground unit is shown only while a blue ground unit is still within spotRange.
-- Aircraft do not spot. The mark comes off on the next pass after that ground unit leaves.
local livemap = { sightings = {}, spotRange = 6000 }
CTD.livemap = livemap

local function ll(point)
  local lat, lon = CTD.dcs.toLatLon(point)
  return math.floor(lat * 1e5 + 0.5) / 1e5, math.floor(lon * 1e5 + 0.5) / 1e5
end

local function withLL(t, point)
  t.lat, t.lon = ll(point)
  return t
end

function livemap.recordSightings(now)
  local blue = CTD.dcs.groundUnitsInRadius("blue", nil, nil)
  local keep = {}
  for _, b in ipairs(blue) do
    for _, r in ipairs(CTD.dcs.groundUnitsInRadius("red", b.pos, livemap.spotRange)) do
      local key = string.format("%s@%d:%d", r.name, math.floor(r.pos.x / 500), math.floor(r.pos.y / 500))
      keep[key] = true
      local prev = livemap.sightings[key]
      livemap.sightings[key] = {
        pos = r.pos, aa = r.isAA, typeName = r.typeName, seenAt = prev and prev.seenAt or now,
      }
    end
  end
  for key in pairs(livemap.sightings) do
    if not keep[key] then livemap.sightings[key] = nil end
  end
end

function livemap.snapshot()
  local now = CTD.dcs.wallclock()
  livemap.recordSightings(now)
  local snap = {
    campaign = CTD.config.campaignName,
    theatre = CTD.dcs.theatre(),
    generatedAt = now,
    missionTime = math.floor(CTD.dcs.now()),
    timeOfDay = math.floor(CTD.dcs.absTime() % 86400),
    restartIn = math.max(0, math.floor(CTD.config.restartHours * 3600 - CTD.dcs.now())),
    factories = {}, outposts = {}, farps = {}, mashes = {}, blueZones = {},
    threats = {}, redAir = {}, players = {}, csar = {}, marks = {}, convoy = nil,
  }

  for _, f in ipairs(CTD.factories and CTD.factories.list or {}) do
    local status = CTD.factories.status(f)
    if f.revealed or status ~= "active" then
      table.insert(snap.factories, withLL({ name = f.label, status = status }, f.point))
    end
  end
  for _, o in ipairs(CTD.outposts and CTD.outposts.list or {}) do
    table.insert(snap.outposts, withLL({
      name = o.label, status = CTD.outposts.status(o), color = o.color, radius = CTD.config.outpost.contestedRadius,
    }, o.point))
  end
  for _, farp in ipairs(CTD.logistics.farps()) do
    table.insert(snap.farps, withLL({ name = farp.name, lc = farp.lc, crates = farp.crates, built = farp.built }, farp))
  end
  for _, name in ipairs(util.keys(CTD.state.mashes)) do
    local m = CTD.state.mashes[name]
    table.insert(snap.mashes, withLL({ name = name, patients = m.patients, capacity = CTD.config.mash.capacity }, m))
  end
  for _, z in ipairs(CTD.logistics.blueZones()) do
    table.insert(snap.blueZones, withLL({ name = z.name, radius = z.radius }, z.point))
  end
  for _, s in pairs(livemap.sightings) do
    table.insert(snap.threats, withLL({ kind = s.aa and "aa" or "ground", type = s.typeName, age = now - s.seenAt }, s.pos))
  end
  for _, a in ipairs(CTD.dcs.redAircraft()) do
    table.insert(snap.redAir, withLL({ kind = a.kind, type = a.typeName, heading = a.heading }, a.pos))
  end
  for _, p in ipairs(CTD.dcs.players()) do
    table.insert(snap.players, withLL({
      name = p.name, type = p.typeName, coalition = p.coalition, heading = p.heading, altitude = p.altitude,
      lives = CTD.lives and not CTD.lives.isUnlimited(p.typeName) and CTD.lives.remaining(p.name, p.typeName) or nil,
    }, p.pos))
  end
  for _, c in ipairs(CTD.csar and CTD.csar.list() or {}) do
    table.insert(snap.csar, withLL({ name = c.name, description = c.description }, c.pos))
  end
  for _, m in ipairs(CTD.dcs.marks()) do
    table.insert(snap.marks, withLL({ text = m.text }, m.pos))
  end
  local c = CTD.convoy and CTD.convoy.active
  if c then
    local pos = CTD.dcs.groupPosition(c.trucks)
    if pos then
      snap.convoy = withLL({ from = c.origin, to = c.destination, underAttack = c.halted }, pos)
    end
  end
  return snap
end

function livemap.export()
  local snap = livemap.snapshot()
  CTD.dcs.writeFile(CTD.persistence.path("livemap.json"), util.toJSON(snap))
  return snap
end

function livemap.start()
  CTD.every(CTD.config.liveMapInterval, livemap.export, 20)
end

return livemap
