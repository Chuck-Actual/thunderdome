local T = _G.T

local function setup()
  local w = T.fresh()
  table.insert(w.zones, { name = "CTD_FARP_Paphos", point = { x = 0, y = 0 }, radius = 250 })
  table.insert(w.zones, { name = "CTD_SA5_Petra", point = { x = 8000, y = 0 }, radius = 250 })
  return w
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
  for i, u in ipairs(g.units) do
    T.ok(CTD.util.distance(u.point, center) <= 250, "inside the zone")
    T.eq(u.heading, 180, "faces the farp")
    for j = 1, i - 1 do
      T.ok(CTD.util.distance(u.point, g.units[j].point) >= 20, "pieces are not stacked")
    end
  end
  for id in pairs(w.drawings) do
    T.ok(id:find("SA-5", 1, true) == nil and id:sub(1, 4) ~= "sa5-", "no F10 mark " .. id)
  end
  T.ok(not CTD.world.excluded("SA-5 Petra#001"), "the hook saves the battery with the other ground units")
  local before = w.spawnCount
  CTD.sa5.seed()
  T.eq(w.spawnCount, before, "a later launch does not build a second battery")
end)

T.test("a tight SA-5 zone still holds the whole battery", function()
  local w = T.fresh()
  table.insert(w.zones, { name = "CTD_SA5", point = { x = 0, y = 0 }, radius = 120 })
  CTD.sa5.seed()
  local g
  for _, group in pairs(w.groups) do if group.units then g = group end end
  T.eq(#g.units, 9)
  for _, u in ipairs(g.units) do
    T.ok(CTD.util.distance(u.point, { x = 0, y = 0 }) <= 120, "inside a 120 m zone")
    T.eq(u.heading, 0, "faces north when no farp is drawn")
  end
end)

T.test("killing the Square Pair takes the SA-5 down, and it is not rebuilt", function()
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
  CTD.sa5.seed()
  T.eq(w.spawnCount, before, "a dead radar is not replaced")
  T.eq(w.groups[name].alive > 0, true, "the launchers that are left stay")
end)

T.test("raising the SA-5 roll builds the battery again", function()
  local w = setup()
  CTD.sa5.seed()
  local first
  for name, g in pairs(w.groups) do if g.units and g.alive > 0 then first = name end end
  CTD.config.sa5.roll = 2
  CTD.sa5.seed()
  T.eq(w.groups[first].alive, 0)
  local again = 0
  for _, g in pairs(w.groups) do
    if g.units and g.alive > 0 then again = again + 1 end
  end
  T.eq(again, 1)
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
