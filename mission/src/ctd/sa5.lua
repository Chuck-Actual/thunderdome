CTD = CTD or {}

local util = CTD.util

-- A CTD_SA5 zone is one S-200 / SA-5 Gammon battery plus one SA-15 Tor. DCS fires the SA-5
-- only when the Square Pair track radar and the launchers are in the same group. The Tor is
-- its own group, so it keeps fighting after that radar is dead. The Tin Shield is the search
-- radar. Nothing is drawn on the F10 map. A wiped radar stays down until the next launch.
-- Every launch removes the saved battery and the Tor and places both again.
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

function sa5.guardPrefix(label)
  return "SA-15 " .. label .. "#"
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

-- Launchers sit on the zone border and scale with it. The two radars stay near the middle,
-- splash meters apart when the circle is large enough that a bomb on one does not reach the other.
function sa5.pieces(center, radius, facingDeg)
  local spec = cfg()
  local facing = tonumber(facingDeg) or 0
  local function at(offDeg, meters)
    return util.offset(center, math.rad(facing + offDeg), meters)
  end
  radius = math.max(tonumber(radius) or 0, 40)
  local skill = spec.skill or "Excellent"
  local edge = radius * (spec.edgeFraction or 0.95)
  local splash = spec.radarSpacing or 150
  local minGap = 35
  -- Toward the middle, never out with the launchers. A large zone keeps the radars splash/2 from
  -- the centre so they are one bomb apart. A small zone pulls that in so they still fit.
  local radarR = math.min(splash / 2, radius * 0.30)
  if radarR > edge - minGap then radarR = math.max(minGap / 2, (edge - minGap) / 2) end
  if radarR < minGap / 2 then radarR = minGap / 2 end
  local track = { role = "track", type = spec.track, point = at(180, radarR), heading = facing, skill = skill }
  local search = { role = "search", type = spec.search, point = at(0, radarR), heading = facing, skill = skill }
  local want = math.min(splash, math.max(minGap, edge * 0.45))
  local truckR = radarR
  local truck = at(90, truckR)
  local guard = 0
  while guard < 16 and truckR < edge - minGap do
    local fromTrack = util.distance(truck, track.point)
    local fromSearch = util.distance(truck, search.point)
    if fromTrack >= want and fromSearch >= want then break end
    truckR = truckR + math.max(8, (want - math.min(fromTrack, fromSearch)) * 0.6)
    if truckR > edge - minGap then truckR = edge - minGap end
    truck = at(90, truckR)
    guard = guard + 1
  end
  local units = {
    track,
    search,
    { role = "truck", type = spec.truck, point = truck, heading = facing, skill = skill },
  }
  local n = spec.launchers or 6
  for i = 1, n do
    local off = (i - 1) * (360 / n)
    units[#units + 1] = { role = "launcher", type = spec.launcher, point = at(off, edge), heading = facing, skill = skill }
  end
  return units
end

-- The SA-15 stands on the open flank, opposite the ammo truck, inside the launcher ring.
-- A large zone keeps it with the radars. A small zone pulls it in until it clears them.
function sa5.guard(center, radius, facingDeg, battery)
  local spec = cfg()
  local facing = tonumber(facingDeg) or 0
  radius = math.max(tonumber(radius) or 0, 40)
  local edge = radius * (spec.edgeFraction or 0.95)
  local gap = spec.guardGap or 40
  local cap = math.min(spec.radarSpacing or 150, math.max(gap, edge - gap))
  local function at(off, meters)
    return util.offset(center, math.rad(facing + off), meters)
  end
  local function clear(p)
    if util.distance(p, center) > radius - 2 then return false end
    for _, u in ipairs(battery or {}) do
      if u.point and util.distance(p, u.point) < gap then return false end
    end
    return true
  end
  for _, off in ipairs({ 270, 225, 315, 200, 160, 135, 45, 90 }) do
    local meters = cap
    while meters >= gap / 2 do
      local p = at(off, meters)
      if clear(p) then
        return { role = "guard", type = spec.tor or "Tor 9A331", point = p, heading = facing, skill = spec.torSkill or "Average" }
      end
      meters = meters - 8
    end
  end
  return { role = "guard", type = spec.tor or "Tor 9A331", point = at(270, math.min(cap, radius * 0.4)), heading = facing, skill = spec.torSkill or "Average" }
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
    -- Every launch places a full battery and a new Tor. A site that was damaged last mission does not come back that way.
    local function retire(prefix)
      local existing = CTD.dcs.groupNamesWithPrefix and CTD.dcs.groupNamesWithPrefix(prefix) or {}
      for _, name in ipairs(existing) do
        if CTD.outposts and CTD.outposts.suppress then CTD.outposts.suppress(name) end
        if CTD.dcs.destroyGroup then CTD.dcs.destroyGroup(name) end
      end
    end
    retire(sa5.groupPrefix(label))
    retire(sa5.guardPrefix(label))
    st.cleared = nil
    st.persistent = nil
    st.seeded = nil
    st.radarDead = nil
    -- Fields from the old rebuild-to-rearm, still in older saves.
    st.rearmAt, st.rearming, st.fired = nil, nil, nil
    local facing = approachDegrees(zone.point)
    local pieces = sa5.pieces(zone.point, zone.radius, facing)
    local name = CTD.dcs.spawnBattery and CTD.dcs.spawnBattery("SA-5 " .. label, pieces)
    if name then site.groups[#site.groups + 1] = name end
    local guard = sa5.guard(zone.point, zone.radius, facing, pieces)
    local guardName = CTD.dcs.spawnBattery and CTD.dcs.spawnBattery("SA-15 " .. label, { guard })
    site.guard = guardName
    st.seeded = #site.groups > 0
    util.log("sa5 %s spawned %s, guard %s", label, tostring(name), tostring(guardName))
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
