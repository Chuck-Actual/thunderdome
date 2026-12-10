local T = _G.T

local function tank(w, name, side, ammo, armed)
  w.groups[name] = {
    side = side, kind = "ground", alive = 1,
    units = {
      {
        name = name, type = "T-72B", point = { x = 10, y = 20 }, heading = 90,
        ammo = ammo, armed = armed, alive = true,
      },
    },
  }
end

T.test("a dry red ground unit is replaced after 2 minutes and a restart does not rebuild it", function()
  local w = T.fresh()
  tank(w, "Tank", "red", 0, true)
  CTD.rearm.tick()
  T.eq(w.groups["Tank"].alive, 1, "the mission starting does not rebuild it")
  T.eq(w.groups["Tank"].units[1].alive, true)
  w.t = 119
  CTD.rearm.tick()
  T.eq(w.groups["Tank"].alive, 1)
  w.t = 120
  CTD.rearm.tick()
  T.eq(w.groups["Tank"].alive, 0)
  T.eq(w.groups["Tank#R001"] and w.groups["Tank#R001"].template, "T-72B")
  T.eq(w.groups["Tank#R001"].side, "red")
  T.eq(CTD.prisoners.handled["Tank"], true)
end)

T.test("a blue unit and an unarmed red unit are not rearmed by the script", function()
  local w = T.fresh()
  tank(w, "Blue", "blue", 0, true)
  tank(w, "Ural", "red", nil, false)
  w.t = 120
  CTD.rearm.tick()
  T.eq(w.groups["Blue"].alive, 1)
  T.eq(w.groups["Blue"].units[1].alive, true)
  T.eq(w.groups["Ural"].alive, 1)
  T.eq(w.groups["Ural"].units[1].alive, true)
  T.eq(w.groups["Blue#R001"], nil)
  T.eq(w.groups["Ural#R001"], nil)
end)

T.test("an SA-5 piece and a hidden template are not split out and rearmed on their own", function()
  local w = T.fresh()
  table.insert(w.zones, { name = "CTD_SA5", point = { x = 0, y = 0 }, radius = 250 })
  CTD.sa5.seed()
  local group, rail
  for _, g in pairs(w.groups) do
    if g.units and g.alive > 0 then
      group = g
      for _, u in ipairs(g.units) do
        if u.type == "S-200_Launcher" then rail = u end
      end
    end
  end
  rail.ammo = 0
  tank(w, "CTD_TPL_Tank", "red", 0, true)
  tank(w, "CTD_TPL_Tank#001", "red", 0, true)
  CTD.rearm.tick()
  w.t = 120
  CTD.rearm.tick()
  T.eq(group.alive > 0, true)
  T.eq(rail.alive, true)
  T.eq(rail.ammo, 0, "the battery refill owns the launcher")
  T.eq(w.groups["CTD_TPL_Tank"].units[1].alive, true)
  T.eq(w.groups["CTD_TPL_Tank#001"].alive, 0)
  T.eq(w.groups["CTD_TPL_Tank#001#R001"].template, "T-72B")
end)
