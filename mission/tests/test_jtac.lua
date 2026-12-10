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

T.test("JTAC laser codes are 1688 and 1113, with a 10 mile see distance and green smoke", function()
  T.fresh()
  T.eq(CTD.config.jtac.laserCodes[1], 1688, "default code")
  T.eq(CTD.config.jtac.laserCodes[2], 1113, "Su-25T code")
  T.eq(#CTD.config.jtac.laserCodes, 2, "code list")
  T.eq(CTD.config.jtac.seeDistance, 10 * 1609.344, "see distance")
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
  T.ok(CTD.jtac.qualifies("JTAC Anvil"), "an Olympus group with JTAC in the name")
  T.ok(CTD.jtac.qualifies("jtac team"))
  T.ok(not CTD.jtac.qualifies("JTAC Target tank"), "a practice target is not a team")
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

T.test("a JTAC keeps its target, and a second JTAC takes the next nearest", function()
  T.fresh()
  local near = { name = "T-72-1", type = "T-72B", distance = 4000 }
  local far = { name = "BMP-1", type = "BMP-2", distance = 9000 }
  local held = CTD.jtac.pick({ unitName = "BMP-1" }, { near, far }, {})
  T.eq(held.name, "BMP-1", "keeps the unit it already has")
  local taken = { ["BMP-1"] = true }
  local other = CTD.jtac.pick(nil, { near, far }, taken)
  T.eq(other.name, "T-72-1", "the next JTAC does not share it")
  local lost = CTD.jtac.pick({ unitName = "gone" }, { near, far }, {})
  T.eq(lost.name, "T-72-1", "a dead target is replaced by the nearest")
end)

T.test("check-in names the team once and smoke marks only a current target", function()
  local w = T.fresh()
  T.eq(CTD.jtac.command("-jtac"), "No JTAC is on the ground. Drop a JTAC squad or Humvee, or name the Olympus group with JTAC in it.")
  local squad = group("CTD_TPL_BLUE_INF_JTAC_6-48291#001", true)
  local humvee = group("CTD_TPL_BLUE_HMMWV_JTAC-3#001", true)
  T.ok(CTD.jtac.adopt(squad))
  T.ok(CTD.jtac.adopt(humvee))
  T.eq(CTD.jtac.callsigns[squad.name], "Anvil")
  T.eq(CTD.jtac.callsigns[humvee.name], "Warrior")
  w.jtacContacts = {
    [squad.name] = { typeName = "T-72B", code = 1688, distance = 2 * 1609.344, point = { x = 10, y = 20 } },
  }
  local report = CTD.jtac.command("-jtac")
  T.ok(report:find("Anvil %(squad%): lasing T%-72B, code 1688, 2%.0 miles.", 1, false) ~= nil, report)
  T.ok(report:find("Warrior %(Humvee%): no target within 10 miles.", 1, false) ~= nil, report)
  T.eq(CTD.jtac.command("-jtac smoke"), "Anvil: green smoke on T-72B.")
  T.eq(#w.smokes, 1, "one smoke")
  T.eq(w.smokes[1].color, 0, "green")
  T.eq(CTD.jtac.command("/jtac"), report, "a slash checks in the same way")
  T.eq(CTD.jtac.menu[1][1], "Check in")
  T.eq(CTD.jtac.menu[2][2], "-jtac smoke")
  T.eq(CTD.jtac.menu[4][1], "Laser 1113 for Su-25T")
  T.eq(CTD.jtac.command("-jtac 1113"), "JTAC laser code is 1113.")
  T.eq(CTD.jtac.laserCode(), 1113)
  T.ok(CTD.jtac.command("-jtac 9999"):find("checks in", 1, true) ~= nil, "an unknown code is refused")
  T.eq(CTD.jtac.laserCode(), 1113, "the code stays")
end)

T.test("the practice range sits 4 miles out on flat ground, and a bowl is skipped", function()
  T.fresh()
  local origin = { x = 0, y = 0 }
  local miles = 4 * 1609.344
  local east = CTD.jtac.rangePoint(origin, 4, {})
  T.ok(math.abs(east.x - miles) < 1, "east")
  T.ok(math.abs(east.y) < 1, "on the east line")
  T.ok(not CTD.jtac.rangeOpen({ x = 1000, y = 0 }, origin, {}), "inside the capture ring is closed")
  T.ok(not CTD.jtac.rangeOpen({ x = 2 * 1609.344, y = 0 }, origin, {}), "2 miles still blocks the airfield spawn")
  local forced = CTD.jtac.rangePoint(origin, 2, {})
  T.ok(forced and math.abs(forced.x - miles) < 1, "a 2 mile request is pushed out to 4")
  local blocked = { { point = east, radius = 100 } }
  local shifted = CTD.jtac.rangePoint(origin, 2, blocked)
  T.ok(shifted and shifted.y > 1000, "the next bearing when east is inside a zone")
  local dry = CTD.jtac.rangePoint(origin, 2, {}, function(point) return math.abs(point.y) < 1 end)
  T.ok(dry and dry.y > 1000, "water on the east line moves the row")
  local bowl = CTD.jtac.rangePoint(origin, 2, {}, nil, function(point)
    if math.abs(point.y) < 1 then return 20, 400 end
    return 80, 10
  end)
  T.ok(bowl and bowl.y > 1000, "a bowl to the east is not used")
  T.ok(CTD.world.excluded("JTAC Target tank"))
  T.ok(not CTD.world.excluded("Red outpost 1"))
  T.eq(CTD.config.jtac.range, nil, "the script does not place a practice row")
end)

T.test("a blue group named JTAC is picked up after it appears", function()
  local w = T.fresh()
  CTD.jtac.start()
  T.eq(CTD.util.count(CTD.jtac.active), 0)
  local team = group("JTAC Anvil", true)
  local target = group("JTAC Target tank", true)
  w.jtacOnGround = { team, target }
  w.advance(5)
  T.eq(CTD.jtac.active[team.name], team)
  T.eq(CTD.jtac.active[target.name], nil)
  T.eq(CTD.jtac.callsigns[team.name], "Anvil")
end)
