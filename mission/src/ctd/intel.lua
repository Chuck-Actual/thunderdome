CTD = CTD or {}

local util = CTD.util

-- A dotted black ring on the blue map once a blue ground unit has seen a factory Shelter, an
-- outpost building, or a roadblock vehicle. Planes and helicopters do not locate a site: from
-- above the hills they can see into every valley inside the range. The ring is not centred on
-- the site, so it gives the area and not the spot. It is saved, drawn again on every launch,
-- and removed when that site is destroyed. A site that red rebuilds has to be located again.
local intel = {}
CTD.intel = intel

local function cfg() return CTD.config.intel end

local NAMES = { factory = "Factory", outpost = "Outpost", roadblock = "Roadblock" }

function intel.saved()
  CTD.state.intel = CTD.state.intel or {}
  return CTD.state.intel
end

local function roadblockCleared(name)
  local st = CTD.state.roadblocks and CTD.state.roadblocks[name]
  return st ~= nil and st.cleared == true
end

-- Other builds keep the zone size as radius or zoneRadius, so read either.
local function radiusOf(t, fallback)
  local r = tonumber(t.zoneRadius) or tonumber(t.radius) or 0
  if r > 0 then return r end
  return fallback
end

function intel.sites()
  local out = {}
  for _, f in ipairs(CTD.factories and CTD.factories.list or {}) do
    out[#out + 1] = { name = f.name, point = f.point, radius = radiusOf(f, 500), kind = "factory",
      gone = CTD.factories.status(f) ~= "active" }
  end
  for _, o in ipairs(CTD.outposts and CTD.outposts.list or {}) do
    out[#out + 1] = { name = o.name, point = o.point, radius = radiusOf(o, 500), kind = "outpost",
      gone = CTD.outposts.status(o) ~= "intact" }
  end
  for _, rb in ipairs(CTD.outposts and CTD.outposts.roadblocks or {}) do
    out[#out + 1] = { name = rb.name, point = rb.point, radius = radiusOf(rb, 200), kind = "roadblock",
      gone = roadblockCleared(rb.name) }
  end
  local valid = {}
  for _, site in ipairs(out) do
    if type(site.name) == "string" and type(site.point) == "table" then valid[#valid + 1] = site end
  end
  return valid
end

local function above(point, height)
  local p = util.toVec2(point)
  return { x = p.x, y = CTD.dcs.terrainHeight(p) + height, z = p.y }
end

-- What has to be seen: the building at the centre and any red static in the zone for a factory
-- or an outpost, and the vehicles for a roadblock, which has no building.
function intel.targets(site, statics)
  local out = {}
  if site.kind == "roadblock" then
    for _, r in ipairs(CTD.dcs.groundUnitsInRadius("red", site.point, site.radius)) do
      out[#out + 1] = r.pos3 or r.pos
    end
    return out
  end
  out[1] = above(site.point, cfg().buildingHeight)
  for _, s in ipairs(statics) do
    local p = { x = s.x, y = s.y }
    if util.distance(p, site.point) <= site.radius then out[#out + 1] = above(p, cfg().buildingHeight) end
  end
  return out
end

function intel.spotted(site, statics, blue)
  local near = {}
  for _, u in ipairs(blue) do
    if util.distance(u.pos, site.point) <= cfg().spotRange then near[#near + 1] = u end
  end
  if #near == 0 then return false end
  for _, t in ipairs(intel.targets(site, statics)) do
    for _, u in ipairs(near) do
      if CTD.dcs.lineOfSight(u.pos3 or u.pos, t) then return true end
    end
  end
  return false
end

function intel.text(site)
  local grid = CTD.dcs.mgrsGrid and CTD.dcs.mgrsGrid(site.point) or nil
  local text = NAMES[site.kind] .. " Located"
  if type(grid) == "string" and grid ~= "" then text = text .. " " .. grid end
  return text
end

function intel.draw(site, rec)
  local p = util.toVec2(site.point)
  local center = { x = p.x + rec.dx, y = p.y + rec.dy }
  CTD.dcs.drawIntelRing("intel-" .. site.name, "blue", center, cfg().ringRadius, intel.text(site))
end

function intel.locate(site)
  local angle = math.random() * 2 * math.pi
  local dist = math.random() * cfg().offset * cfg().ringRadius
  local rec = { dx = math.cos(angle) * dist, dy = math.sin(angle) * dist }
  intel.saved()[site.name] = rec
  intel.draw(site, rec)
  CTD.dcs.message("blue", "Intel: " .. intel.text(site) .. ". The dotted ring on the F10 map is its rough area.", 15)
  util.log("intel: %s located", site.name)
end

local drawn = {}

function intel.tick()
  local saved = intel.saved()
  local statics, blue
  for _, site in ipairs(intel.sites()) do
    local rec = saved[site.name]
    if site.gone then
      if drawn[site.name] then CTD.dcs.removeDrawing("intel-" .. site.name) end
      drawn[site.name], saved[site.name] = nil, nil
    elseif rec then
      if not drawn[site.name] then
        intel.draw(site, rec)
        drawn[site.name] = true
      end
    else
      if not statics then
        statics = {}
        for _, s in ipairs(CTD.dcs.staticObjects()) do
          if s.side == "red" then statics[#statics + 1] = s end
        end
        blue = CTD.dcs.groundUnitsInRadius("blue", nil, nil)
      end
      if intel.spotted(site, statics, blue) then
        intel.locate(site)
        drawn[site.name] = true
      end
    end
  end
end

function intel.report()
  local sites, located = 0, 0
  for _, site in ipairs(intel.sites()) do
    sites = sites + 1
    if intel.saved()[site.name] then located = located + 1 end
  end
  util.log("intel: watching %d factories, outposts, and roadblocks, %d already located", sites, located)
end

-- A failure here must not stop the rest of the campaign from starting.
function intel.start()
  drawn = {}
  local ok, err = pcall(function()
    intel.tick()
    intel.report()
  end)
  if not ok then util.log("intel: first check failed: %s", tostring(err)) end
  CTD.every(cfg().interval, intel.tick, cfg().interval)
end

return intel
