local function group(name, alive)
  return {
    name = name,
    alive = alive ~= false,
    GetName = function(self) return self.name end,
    IsAlive = function(self) return self.alive end,
  }
end

local function listed(template)
  for _, troop in ipairs(CTD.config.troops) do
    if troop.template == template then return true end
  end
  for _, vehicle in ipairs(CTD.config.vehicles) do
    if vehicle.template == template then return true end
  end
  return false
end

T.test("JTAC laser codes are 1688 and 1113, with an 8 km see distance and green smoke", function()
  T.fresh()
  T.eq(CTD.config.jtac.laserCodes[1], 1688, "default code")
  T.eq(CTD.config.jtac.laserCodes[2], 1113, "Su-25T code")
  T.eq(#CTD.config.jtac.laserCodes, 2, "code list")
  T.eq(CTD.config.jtac.seeDistance, 8000, "see distance")
  T.eq(CTD.config.jtac.smokeColor, "green", "smoke")
  T.eq(#CTD.config.jtac.templates, 3, "three templates")
  for _, template in ipairs(CTD.config.jtac.templates) do
    T.ok(listed(template), template .. " is a troop or vehicle template")
  end
end)

T.test("spawned JTAC squads and the JTAC Humvee qualify, and the template group does not", function()
  T.fresh()
  T.ok(CTD.jtac.qualifies("CTD_TPL_BLUE_INF_JTAC_6-48291#001"))
  T.ok(CTD.jtac.qualifies("CTD_TPL_BLUE_INF_JTAC_2-7#001"))
  T.ok(CTD.jtac.qualifies("CTD_TPL_BLUE_HMMWV_JTAC-9#001"))
  T.ok(CTD.jtac.qualifies("CTD_TPL_BLUE_HMMWV_JTAC#001"))
  T.ok(not CTD.jtac.qualifies("CTD_TPL_BLUE_INF_JTAC_6"))
  T.ok(not CTD.jtac.qualifies("CTD_TPL_BLUE_INF_JTAC_2"))
  T.ok(not CTD.jtac.qualifies("CTD_TPL_BLUE_HMMWV_JTAC"))
end)

T.test("a standard squad, mortar, special ops, and a TOW Humvee do not lase", function()
  T.fresh()
  local names = {
    "CTD_TPL_BLUE_INF_STD_6-15#001",
    "CTD_TPL_BLUE_INF_STD_12-1#001",
    "CTD_TPL_BLUE_INF_AT_6-1#001",
    "CTD_TPL_BLUE_INF_AA_2-1#001",
    "CTD_TPL_BLUE_INF_MORTAR_6-1#001",
    "CTD_TPL_BLUE_INF_SOF_6-1#001",
    "CTD_TPL_BLUE_HMMWV_TOW-4#001",
    "CTD_TPL_BLUE_ABRAMS-1#001",
  }
  for _, name in ipairs(names) do
    T.ok(not CTD.jtac.qualifies(name), name)
    T.ok(not CTD.jtac.adopt(group(name, true)), name .. " adopt")
  end
  T.eq(CTD.util.count(CTD.jtac.active), 0, "no active JTAC")
end)

T.test("a dead JTAC is removed and drops its laser", function()
  local w = T.fresh()
  local squad = group("CTD_TPL_BLUE_INF_JTAC_2-7#001", true)
  T.ok(CTD.jtac.adopt(squad))
  T.eq(CTD.jtac.active[squad.name], squad)
  T.eq(w.jtacAdded[1], squad.name)
  T.ok(CTD.jtac.adopt(squad), "second adopt keeps the same group")
  T.eq(#w.jtacAdded, 1, "not added twice")
  squad.alive = false
  local removed = CTD.jtac.sweep()
  T.eq(CTD.jtac.active[squad.name], nil)
  T.eq(removed[1], squad.name)
  T.eq(w.jtacRemoved[1], squad.name)
  T.ok(not CTD.jtac.adopt(squad), "a dead group is not adopted")
end)

T.test("a JTAC already on the ground at launch is adopted, and a plain squad beside it is not", function()
  local w = T.fresh()
  local humvee = group("CTD_TPL_BLUE_HMMWV_JTAC-4#001", true)
  local rifle = group("CTD_TPL_BLUE_INF_STD_6-3#001", true)
  w.jtacOnGround = { humvee, rifle }
  CTD.jtac.start()
  T.eq(CTD.jtac.active[humvee.name], humvee)
  T.eq(CTD.jtac.active[rifle.name], nil)
  T.eq(w.jtacConfig.laserCodes[1], 1688)
  T.eq(w.jtacConfig.smokeColor, "green")
  humvee.alive = false
  w.advance(5)
  T.eq(CTD.jtac.active[humvee.name], nil)
  T.eq(w.jtacRemoved[1], humvee.name)
end)

T.test("prisoners, downed pilots, friendlies, aircraft, and rearm trucks are not lased", function()
  T.fresh()
  T.ok(CTD.jtac.rejectedTarget("CTD Prisoner 1-1", "CTD Prisoner 1", "red", "ground"))
  T.ok(CTD.jtac.rejectedTarget("CTD Pilot 2#001-1", "CTD Pilot 2#001", "blue", "ground"))
  T.ok(CTD.jtac.rejectedTarget("Downed Pilot 4-1", "Downed Pilot 4", "blue", "ground"))
  T.ok(not CTD.jtac.rejectedTarget("CTD_TPL_DOWNED_PILOT", nil, nil, nil))
  T.ok(CTD.jtac.rejectedTarget("CTD_TPL_BLUE_INF_STD_6-1#001-1", "CTD_TPL_BLUE_INF_STD_6-1#001", "blue", "ground"))
  T.ok(CTD.jtac.rejectedTarget("Hummer-1", "FARP Humvee", "blue", "ground"))
  T.ok(CTD.jtac.rejectedTarget("MiG-29-1", "MiG", "red", "air"))
  T.ok(CTD.jtac.rejectedTarget("CTD Rearm 001-1", "CTD Rearm 001", "red", "ground"))
  T.ok(not CTD.jtac.rejectedTarget("T-72B-1", "Armor", "red", "ground"))
end)
