local T = _G.T

local function setup()
  local w = T.fresh()
  table.insert(w.zones, { name = "CTD_FARP_Paphos", point = { x = 0, y = 0 }, radius = 250 })
  table.insert(w.zones, { name = "CTD_SA5_Petra", point = { x = 8000, y = 0 }, radius = 250 })
  return w
end

local function batteryOf(w)
  for name, g in pairs(w.groups) do
    if g.units and (g.alive or 0) > 0 and type(name) == "string" and name:sub(1, 5) == "SA-5 " then return name, g end
  end
end

local function guardOf(w)
  for name, g in pairs(w.groups) do
    if g.units and (g.alive or 0) > 0 and type(name) == "string" and name:sub(1, 6) == "SA-15 " then return name, g end
  end
end

local function counts(units)
  local n = { track = 0, search = 0, launcher = 0, truck = 0 }
  for _, u in ipairs(units) do
    if u.type == "RPC_5N62V" then n.track = n.track + 1
    elseif u.type == "RLS_19J6" then n.search = n.search + 1
    elseif u.type == "S-200_Launcher" then n.launcher = n.launcher + 1
    elseif u.type == "Ural-375" then n.truck = n.truck + 1
    end
  end
  return n
end

T.test("an SA-5 zone is one group: Square Pair, Tin Shield, six launchers, and an ammo truck", function()
  local w = setup()
  CTD.sa5.seed()
  local groups = {}
  for name, g in pairs(w.groups) do
    if g.alive > 0 and name:sub(1, 5) == "SA-5 " then groups[#groups + 1] = g end
  end
  T.eq(#groups, 1)
  local g = groups[1]
  T.eq(#g.units, 9)
  local n = counts(g.units)
  T.eq(n.track, 1)
  T.eq(n.search, 1)
  T.eq(n.launcher, 6)
  T.eq(n.truck, 1)
  local center = { x = 8000, y = 0 }
  local track, search
  local rim = 0
  for i, u in ipairs(g.units) do
    local d = CTD.util.distance(u.point, center)
    T.ok(d <= 250, "inside the zone")
    T.eq(u.heading, 180, "faces the farp")
    if u.type == "RPC_5N62V" then track = u
    elseif u.type == "RLS_19J6" then search = u
    elseif u.type == "S-200_Launcher" then
      T.ok(d >= 220, "launcher on the border " .. d)
      rim = rim + 1
    end
    for j = 1, i - 1 do
      T.ok(CTD.util.distance(u.point, g.units[j].point) >= 20, "pieces are not stacked")
    end
  end
  T.eq(rim, 6)
  for _, u in ipairs(g.units) do T.eq(u.skill, "Excellent", u.type) end
  local _, tor = guardOf(w)
  T.eq(#tor.units, 1)
  T.eq(tor.units[1].type, "Tor 9A331")
  T.eq(tor.units[1].skill, "Average")
  local torD = CTD.util.distance(tor.units[1].point, center)
  T.ok(torD <= 160 and torD < 220, "the Tor stays near the middle " .. torD)
  for _, u in ipairs(g.units) do
    T.ok(CTD.util.distance(tor.units[1].point, u.point) >= 40, "the Tor is clear of " .. u.type)
  end
  T.ok(CTD.util.distance(track.point, center) <= 90, "Square Pair stays near the middle")
  T.ok(CTD.util.distance(search.point, center) <= 90, "Tin Shield stays near the middle")
  T.ok(CTD.util.distance(track.point, search.point) >= 140, "one bomb does not reach both radars")
  for id in pairs(w.drawings) do
    T.ok(id:find("SA-5", 1, true) == nil and id:sub(1, 4) ~= "sa5-", "no F10 mark " .. id)
  end
  T.ok(not CTD.world.excluded("SA-5 Petra#001"), "the hook saves the battery with the other ground units")
  local before = w.spawnCount
  CTD.sa5.seed()
  T.ok(w.spawnCount > before, "a later launch places a full battery again")
  local _, again = batteryOf(w)
  local _, torAgain = guardOf(w)
  T.eq(#again.units, 9)
  T.eq(torAgain.units[1].type, "Tor 9A331")
end)

T.test("a tight SA-5 zone still holds the whole battery", function()
  local w = T.fresh()
  table.insert(w.zones, { name = "CTD_SA5", point = { x = 0, y = 0 }, radius = 120 })
  CTD.sa5.seed()
  local _, g = batteryOf(w)
  local _, tor = guardOf(w)
  T.eq(#g.units, 9)
  T.ok(CTD.util.distance(tor.units[1].point, { x = 0, y = 0 }) <= 120, "the Tor stays inside a 120 m zone")
  for _, u in ipairs(g.units) do
    T.ok(CTD.util.distance(tor.units[1].point, u.point) >= 40, "the Tor is clear of " .. u.type)
  end
  local center = { x = 0, y = 0 }
  local radarNear, launcherNear = 999, 999
  for _, u in ipairs(g.units) do
    local d = CTD.util.distance(u.point, center)
    T.ok(d <= 120, "inside a 120 m zone")
    T.eq(u.heading, 0, "faces north when no farp is drawn")
    if u.type == "S-200_Launcher" then
      T.ok(d >= 100, "launchers still use the rim")
      if d < launcherNear then launcherNear = d end
    elseif u.type == "RPC_5N62V" or u.type == "RLS_19J6" then
      if d < radarNear then radarNear = d end
    end
  end
  T.ok(radarNear < launcherNear, "radars stay inside the launcher ring")
end)

T.test("a large SA-5 zone puts the launchers on that zone's border and leaves the radars in the middle", function()
  local w = T.fresh()
  table.insert(w.zones, { name = "CTD_SA5_Wide", point = { x = 0, y = 0 }, radius = 800 })
  CTD.sa5.seed()
  local track, search
  for _, g in pairs(w.groups) do
    for _, u in ipairs(g.units or {}) do
      local d = CTD.util.distance(u.point, { x = 0, y = 0 })
      if u.type == "S-200_Launcher" then T.ok(d >= 740 and d <= 800, "rim of the 800 m zone " .. d)
      elseif u.type == "RPC_5N62V" then track = u
      elseif u.type == "RLS_19J6" then search = u
      end
    end
  end
  T.ok(CTD.util.distance(track.point, { x = 0, y = 0 }) <= 80)
  T.ok(CTD.util.distance(search.point, { x = 0, y = 0 }) <= 80)
  T.ok(CTD.util.distance(track.point, search.point) >= 140)
  local _, tor = guardOf(w)
  local torD = CTD.util.distance(tor.units[1].point, { x = 0, y = 0 })
  T.ok(torD <= 160, "the Tor stays with the radars on a large zone " .. torD)
end)

T.test("killing the Square Pair takes the SA-5 down until the next launch", function()
  local w = setup()
  CTD.dcs.mgrsGrid = function() return "WD04" end
  CTD.sa5.seed()
  local name, track
  for gname, g in pairs(w.groups) do
    if g.units then
      name = gname
      for _, u in ipairs(g.units) do
        if u.type == "RPC_5N62V" then track = u end
      end
    end
  end
  track.alive = false
  CTD.sa5.tick()
  T.eq(CTD.state.sa5.CTD_SA5_Petra.cleared, true)
  local told = 0
  for _, m in ipairs(w.messages) do
    if m.text == "SA-5 in WD04 was destroyed" then told = told + 1 end
  end
  T.eq(told, 1)
  CTD.sa5.tick()
  told = 0
  for _, m in ipairs(w.messages) do
    if m.text == "SA-5 in WD04 was destroyed" then told = told + 1 end
  end
  T.eq(told, 1)
  local before = w.spawnCount
  CTD.sa5.tick()
  T.eq(w.spawnCount, before, "it stays down during the mission")
  CTD.sa5.seed()
  T.ok(w.spawnCount > before, "a restart places the whole site again")
  local _, fresh = batteryOf(w)
  local _, tor = guardOf(w)
  local radar = false
  for _, u in ipairs(fresh.units) do
    if u.type == "RPC_5N62V" and u.alive then radar = true end
  end
  T.eq(#fresh.units, 9)
  T.eq(tor.units[1].alive, true, "the Tor is placed again too")
  T.ok(radar, "the Square Pair is back")
  T.eq(CTD.state.sa5.CTD_SA5_Petra.cleared, nil)
  T.eq(w.groups[name].alive, 0, "the damaged group is gone")
end)

T.test("a restart throws the saved battery away and places one full site", function()
  local w = setup()
  CTD.sa5.seed()
  local first
  for name, g in pairs(w.groups) do if g.units and g.alive > 0 then first = name end end
  w.groups["Tank"] = {
    side = "red", kind = "ground", alive = 1,
    units = { { name = "Tank", type = "T-72B", point = { x = 1, y = 2 }, heading = 0, ammo = 0, alive = true } },
  }
  CTD.sa5.seed()
  T.eq(w.groups[first].alive, 0)
  T.eq(w.groups["Tank"].alive, 1, "a tank is not rebuilt with the site")
  T.eq(w.groups["Tank"].units[1].alive, true)
  local again = 0
  for _, g in pairs(w.groups) do
    if g.units and g.alive > 0 and type(g.alias) == "string" and g.alias:sub(1, 5) == "SA-5 " then
      again = again + 1
      T.eq(#g.units, 9)
    end
  end
  T.eq(again, 1)
end)

T.test("a fired SA-5 rail is refilled in place after the rearm wait, without a new battery", function()
  local w = setup()
  CTD.sa5.seed()
  local groupName, rails = nil, {}
  for gname, g in pairs(w.groups) do
    for _, u in ipairs(g.units or {}) do
      if u.type == "S-200_Launcher" then groupName = gname; rails[#rails + 1] = u end
    end
  end
  CTD.rearm.tick()
  local rail = rails[1]
  CTD.rearm.onShot({ initiatorName = rail.name, groupName = groupName, initiatorCoalition = "red",
    initiatorCategory = "ground", weaponType = "5V28" })
  local before = w.spawnCount
  local guardName = guardOf(w)
  CTD.rearm.tick()
  w.t = w.t + CTD.config.redRearm.seconds
  CTD.rearm.tick()
  T.eq(w.spawnCount, before, "no new battery")
  T.eq(w.groups[groupName].alive, 9, "the same group, every piece still there")
  T.eq(w.refills[groupName], 1, "the group was put back in place")
  T.eq(w.refills[guardName], nil, "the Tor was not dry")
  w.t = w.t + 300
  CTD.rearm.tick()
  T.eq(w.refills[groupName], 1, "once")
  CTD.sa5.tick()
  T.eq(CTD.state.sa5.CTD_SA5_Petra.cleared, nil)
end)

T.test("intel treats an SA-5 like a site and drops the ring when its radar is dead", function()
  setup()
  CTD.sa5.seed()
  local found
  for _, site in ipairs(CTD.intel.sites()) do
    if site.kind == "sa5" then found = site end
  end
  T.eq(found.name, "CTD_SA5_Petra")
  T.eq(found.gone, false)
  local targets = CTD.intel.targets(found, {})
  T.ok(#targets >= 1, "a vehicle in the zone is what gets seen")
  CTD.state.sa5.CTD_SA5_Petra.cleared = true
  for _, site in ipairs(CTD.intel.sites()) do
    if site.name == "CTD_SA5_Petra" then T.eq(site.gone, true) end
  end
end)
