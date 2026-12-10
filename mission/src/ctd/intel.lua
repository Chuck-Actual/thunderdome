CTD = CTD or {}

local util = CTD.util

-- A dotted black ring on the blue map once a blue ground unit has seen a factory Shelter, an
-- outpost building, a roadblock vehicle, or an SA-5 vehicle. Planes and helicopters do not locate a site: from
-- above the hills they can see into every valley inside the range. The ring is not centred on
-- the site, so it gives the area and not the spot. It is saved, drawn again on every launch,
-- and removed when that site is destroyed. A site that red rebuilds has to be located again.
local intel = {}
CTD.intel = intel

local function cfg() return CTD.config.intel end

local NAMES = { factory = "Factory", outpost = "Outpost", roadblock = "Roadblock", sa5 = "SA-5" }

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
  for _, site in ipairs(CTD.sa5 and CTD.sa5.list or {}) do
    local st = CTD.state.sa5 and CTD.state.sa5[site.name]
    out[#out + 1] = { name = site.name, point = site.point, radius = radiusOf(site, 250), kind = "sa5",
      gone = st ~= nil and st.cleared == true }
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
  if site.kind == "roadblock" or site.kind == "sa5" then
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

local drawn = {}
local drawnExact = {}

function intel.locate(site, source)
  local angle = math.random() * 2 * math.pi
  local dist = math.random() * cfg().offset * cfg().ringRadius
  local rec = { dx = math.cos(angle) * dist, dy = math.sin(angle) * dist }
  intel.saved()[site.name] = rec
  intel.draw(site, rec)
  drawn[site.name] = true
  CTD.dcs.message("blue", (source or "Intel") .. ": " .. intel.text(site) .. ". The dotted ring on the F10 map is its rough area.", 15)
  util.log("intel: %s located", site.name)
end

function intel.exactSaved()
  CTD.state.intelExact = CTD.state.intelExact or {}
  return CTD.state.intelExact
end

-- The building itself: the factory Shelter, or the road outpost, which is a unit of type "outpost".
function intel.objectPoint(site)
  local want = site.kind == "factory" and CTD.config.factory.hallType or CTD.config.outpost.structureType
  for _, s in ipairs(CTD.dcs.staticObjects()) do
    local p = { x = s.x, y = s.y }
    if s.side == "red" and s.typeName == want and util.distance(p, site.point) <= site.radius then return p end
  end
  if site.kind == "outpost" then
    for _, u in ipairs(CTD.dcs.groundUnitsInRadius("red", site.point, site.radius)) do
      if u.typeName == want then return util.toVec2(u.pos) end
    end
  end
  return util.toVec2(site.point)
end

function intel.exactText(site, point)
  local grid = CTD.dcs.mgrsFull and CTD.dcs.mgrsFull(point) or nil
  local text = NAMES[site.kind]
  if type(grid) == "string" and grid ~= "" then text = text .. " " .. grid end
  return text
end

function intel.drawExact(site, rec)
  CTD.dcs.drawIntelSquare("intel-exact-" .. site.name, "blue", rec, cfg().squareHalf, intel.exactText(site, rec))
end

function intel.pinpoint(site, source)
  local p = intel.objectPoint(site)
  local rec = { x = p.x, y = p.y }
  intel.exactSaved()[site.name] = rec
  intel.drawExact(site, rec)
  drawnExact[site.name] = true
  CTD.dcs.message("blue", string.format("%s: %s exact location %s. The black square on the F10 map is on it.",
    source or "Intel", NAMES[site.kind], intel.exactText(site, rec):sub(#NAMES[site.kind] + 2)), 20)
  util.log("intel: %s pinpointed", site.name)
end

-- A factory and the outposts it feeds. An outpost no factory feeds is a set of its own.
function intel.sets()
  local sets, byFactory = {}, {}
  for _, site in ipairs(intel.sites()) do
    if site.kind == "factory" then
      local set = { factory = site, sites = { site } }
      byFactory[site.name] = set
      sets[#sets + 1] = set
    end
  end
  for _, site in ipairs(intel.sites()) do
    if site.kind == "outpost" then
      local f = CTD.factories and CTD.factories.forOutpost and CTD.factories.forOutpost(site.name)
      local set = f and byFactory[f.name]
      if set then
        set.sites[#set.sites + 1] = site
      else
        sets[#sets + 1] = { sites = { site } }
      end
    end
  end
  return sets
end

function intel.blueBases()
  local out = {}
  for _, farp in ipairs(CTD.logistics and CTD.logistics.farps and CTD.logistics.farps() or {}) do
    if type(farp.x) == "number" and type(farp.y) == "number" then out[#out + 1] = { x = farp.x, y = farp.y } end
  end
  for _, ab in ipairs(CTD.dcs.airbases and CTD.dcs.airbases() or {}) do
    if ab.coalition == "blue" and ab.kind == "airdrome" and ab.logistics ~= false then out[#out + 1] = ab.point end
  end
  return out
end

local function baseDistance(point, bases)
  local best
  for _, b in ipairs(bases) do
    local d = util.distance(point, b)
    if not best or d < best then best = d end
  end
  return best or 0
end

local function pick(list)
  if #list == 0 then return nil end
  return list[math.random(#list)]
end

-- One prisoner or document case. The closest set to a blue FARP or airfield gives a ring for a
-- site that has none, then the exact spot of each outpost, then the exact spot of its factory.
-- A set with nothing left passes to the next closest.
function intel.nextFromPrisoner(source)
  local bases = intel.blueBases()
  local ranked = {}
  for _, set in ipairs(intel.sets()) do
    local live, nearest = {}, nil
    for _, site in ipairs(set.sites) do
      if not site.gone then
        live[#live + 1] = site
        local d = baseDistance(site.point, bases)
        if not nearest or d < nearest then nearest = d end
      end
    end
    if #live > 0 then ranked[#ranked + 1] = { sites = live, distance = nearest } end
  end
  table.sort(ranked, function(a, b) return a.distance < b.distance end)
  local rings, exact = intel.saved(), intel.exactSaved()
  for _, set in ipairs(ranked) do
    local unringed, outposts, factory = {}, {}, nil
    for _, site in ipairs(set.sites) do
      if not rings[site.name] then
        unringed[#unringed + 1] = site
      elseif not exact[site.name] then
        if site.kind == "outpost" then outposts[#outposts + 1] = site else factory = site end
      end
    end
    local site = pick(unringed)
    if site then
      intel.locate(site, source)
      return site, "ring"
    end
    site = pick(outposts) or factory
    if site then
      intel.pinpoint(site, source)
      return site, "exact"
    end
  end
  CTD.dcs.message("blue", (source or "Intel") .. ": nothing new. Every factory and outpost still standing is already marked.", 15)
  return nil
end

function intel.tick()
  local saved = intel.saved()
  local exact = intel.exactSaved()
  local statics, blue
  for _, site in ipairs(intel.sites()) do
    local rec = saved[site.name]
    if site.gone then
      if drawn[site.name] then CTD.dcs.removeDrawing("intel-" .. site.name) end
      if drawnExact[site.name] then CTD.dcs.removeDrawing("intel-exact-" .. site.name) end
      drawn[site.name], saved[site.name] = nil, nil
      drawnExact[site.name], exact[site.name] = nil, nil
    elseif rec then
      if not drawn[site.name] then
        intel.draw(site, rec)
        drawn[site.name] = true
      end
      if exact[site.name] and not drawnExact[site.name] then
        intel.drawExact(site, exact[site.name])
        drawnExact[site.name] = true
      end
    else
      if not statics then
        statics = {}
        for _, s in ipairs(CTD.dcs.staticObjects()) do
          if s.side == "red" then statics[#statics + 1] = s end
        end
        blue = CTD.dcs.groundUnitsInRadius("blue", nil, nil)
      end
      if intel.spotted(site, statics, blue) then intel.locate(site) end
    end
  end
end

function intel.report()
  local sites, located = 0, 0
  for _, site in ipairs(intel.sites()) do
    sites = sites + 1
    if intel.saved()[site.name] then located = located + 1 end
  end
  util.log("intel: watching %d factories, outposts, roadblocks, and SA-5 sites, %d already located", sites, located)
end

-- A failure here must not stop the rest of the campaign from starting.
function intel.start()
  drawn, drawnExact = {}, {}
  local ok, err = pcall(function()
    intel.tick()
    intel.report()
  end)
  if not ok then util.log("intel: first check failed: %s", tostring(err)) end
  CTD.every(cfg().interval, intel.tick, cfg().interval)
end

return intel
