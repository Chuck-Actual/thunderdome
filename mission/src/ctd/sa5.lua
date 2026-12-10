CTD = CTD or {}

local util = CTD.util

-- A CTD_SA5 zone is one S-200 / SA-5 Gammon battery. DCS fires it only when the Square Pair
-- track radar and the launchers are in the same group. The Tin Shield is the search radar.
-- Nothing is drawn on the F10 map. A wiped radar stays down. Raising config.sa5.roll builds
-- every site again.
local sa5 = { list = {} }
CTD.sa5 = sa5

local function cfg() return CTD.config.sa5 end

local function siteState(name)
  CTD.state.sa5 = CTD.state.sa5 or {}
  CTD.state.sa5[name] = CTD.state.sa5[name] or {}
  return CTD.state.sa5[name]
end

-- CTD_SA5-3 and CTD_SA5_3 are both 3. The bare CTD_SA5 is 0.
function sa5.label(name)
  local prefix = CTD.config.prefixes.sa5 or "CTD_SA5"
  local rest = tostring(name or ""):sub(#prefix + 1):gsub("^[-_]", "")
  if rest == "" then return "0" end
  return rest
end

function sa5.groupPrefix(label)
  return "SA-5 " .. label .. "#"
end

-- Face the nearest blue FARP. 0 is north. With no FARP, face north.
local function approachDegrees(point)
  local prefix = CTD.config.prefixes.farp
  local best, bestDist
  if prefix and CTD.dcs.zonesWithPrefix then
    for _, zone in ipairs(CTD.dcs.zonesWithPrefix(prefix)) do
      local d = util.distance(point, zone.point)
      if not bestDist or d < bestDist then best, bestDist = zone, d end
    end
  end
  if not best then return 0 end
  local from, to = util.toVec2(point), util.toVec2(best.point)
  return math.floor((math.deg(math.atan2(to.y - from.y, to.x - from.x)) % 360) + 0.5) % 360
end

-- Square Pair just behind the centre, Tin Shield off to one flank, one ammo truck on the
-- other, and six launchers in a fan toward the threat. Distances shrink to stay in the zone.
function sa5.pieces(center, radius, facingDeg)
  local spec = cfg()
  local facing = tonumber(facingDeg) or 0
  local function at(offDeg, meters)
    return util.offset(center, math.rad(facing + offDeg), meters)
  end
  local reach = math.max(tonumber(radius) or 0, 80) * 0.88
  local ring = math.min(170, reach)
  local back = math.min(45, reach * 0.28)
  local flank = math.min(110, reach * 0.62)
  local units = {
    { role = "track", type = spec.track, point = at(180, back), heading = facing },
    { role = "search", type = spec.search, point = at(110, flank), heading = facing },
    { role = "truck", type = spec.truck, point = at(250, math.min(70, flank * 0.75)), heading = facing },
  }
  local n = spec.launchers or 6
  local arc = 100
  for i = 1, n do
    local off = -arc / 2 + (i - 0.5) * (arc / n)
    units[#units + 1] = { role = "launcher", type = spec.launcher, point = at(off, ring), heading = facing }
  end
  return units
end

local function trackAlive(groupName, trackType)
  if not CTD.dcs.groupUnits then return CTD.dcs.groupAliveCount(groupName) > 0 end
  for _, u in ipairs(CTD.dcs.groupUnits(groupName)) do
    if u.type == trackType then return true end
  end
  return false
end

function sa5.seed()
  sa5.list = {}
  local prefix = CTD.config.prefixes.sa5
  local spec = cfg()
  if not prefix or not spec or not spec.track then return end
  for _, zone in ipairs(CTD.dcs.zonesWithPrefix(prefix)) do
    local st = siteState(zone.name)
    local label = sa5.label(zone.name)
    local site = { name = zone.name, point = zone.point, radius = zone.radius or 0, label = label, groups = {} }
    local existing = CTD.dcs.groupNamesWithPrefix and CTD.dcs.groupNamesWithPrefix(sa5.groupPrefix(label)) or {}
    local roll = spec.roll or 0
    if (st.roll or 0) ~= roll then
      for _, name in ipairs(existing) do
        if CTD.outposts and CTD.outposts.suppress then CTD.outposts.suppress(name) end
        if CTD.dcs.destroyGroup then CTD.dcs.destroyGroup(name) end
      end
      existing = {}
      st.cleared = nil
      st.persistent = nil
      st.seeded = nil
      st.radarDead = nil
      st.roll = roll
      util.log("sa5 %s rerolled", label)
    end
    if st.cleared or st.persistent or #existing > 0 then
      st.persistent = true
      st.seeded = true
      for _, name in ipairs(existing) do site.groups[#site.groups + 1] = name end
    elseif not st.cleared then
      local facing = approachDegrees(zone.point)
      local pieces = sa5.pieces(zone.point, zone.radius, facing)
      local name = CTD.dcs.spawnBattery and CTD.dcs.spawnBattery("SA-5 " .. label, pieces)
      if name then site.groups[#site.groups + 1] = name end
      st.seeded = #site.groups > 0
      st.persistent = st.seeded
      util.log("sa5 %s spawned %s", label, tostring(name))
    end
    sa5.list[#sa5.list + 1] = site
  end
  util.log("sa5: %d zones", #sa5.list)
end

local function gridOf(site)
  local grid = CTD.dcs.mgrsGrid and CTD.dcs.mgrsGrid(site.point) or nil
  if type(grid) == "string" and grid ~= "" then return grid end
  return site.label
end

function sa5.tick()
  local track = cfg() and cfg().track
  for _, site in ipairs(sa5.list or {}) do
    local st = siteState(site.name)
    if st.seeded and not st.cleared and #site.groups > 0 then
      local alive, radar = false, false
      for _, name in ipairs(site.groups) do
        if CTD.dcs.groupAliveCount(name) > 0 then alive = true end
        if trackAlive(name, track) then radar = true end
      end
      if not alive or not radar then
        st.cleared = true
        st.radarDead = not radar
        if CTD.dcs.message then
          CTD.dcs.message("all", string.format("SA-5 in %s was destroyed", gridOf(site)), 20)
        end
      end
    end
  end
end

function sa5.onDead(event)
  if type(event.initiatorName) == "string" and event.initiatorName:sub(1, 5) == "SA-5 " then
    sa5.tick()
  end
end

function sa5.start()
  sa5.seed()
  CTD.events.on("dead", sa5.onDead)
end

return sa5
