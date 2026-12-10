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
  T.eq(CTD.config.jtac.laserSeconds, 300, "five minute laser")
  T.eq(CTD.config.jtac.smokeColor, "green", "smoke")
  T.eq(CTD.jtac.smokeColorList()[1].name, "red", "red smoke is first")
  T.eq(#CTD.config.jtac.templates, 3, "three templates")
  T.eq(#CTD.config.jtac.callsigns, 10, "ten callsigns")
  T.eq(CTD.config.jtac.callsigns[2], "Reaper")
  local joined = table.concat(CTD.config.jtac.callsigns, ",")
  T.ok(not joined:find("Pointer", 1, true), "Pointer is gone")
  T.ok(not joined:find("Eyeball", 1, true), "Eyeball is gone")
  T.ok(not joined:find("Sundown", 1, true), "Sundown is gone")
  T.ok(joined:find("Warlock", 1, true) ~= nil)
  T.ok(joined:find("Spectre", 1, true) ~= nil)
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
  T.ok(CTD.jtac.qualifies("JTAC (6)-12#001"), "the JTAC squad cargo name")
  T.ok(CTD.jtac.qualifies("HMMWV M1025 JTAC-4#001"), "the JTAC Humvee cargo name")
  T.ok(not CTD.jtac.qualifies("JTAC Anvil"), "a loose name is not a team")
  T.ok(not CTD.jtac.qualifies("jtac team"))
  T.ok(not CTD.jtac.qualifies("M1043 HMMWV MG-1#001"))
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
    "CTD_TPL_BLUE_HMMWV_MG-2#001",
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

T.test("check-in is one team, and lase and smoke hit only the unit that was clicked", function()
  local w = T.fresh()
  T.eq(CTD.jtac.command("-jtac"), "No JTAC is on the ground. Drop a JTAC squad or the JTAC Humvee.")
  local squad = group("CTD_TPL_BLUE_INF_JTAC_6-48291#001", true)
  local humvee = group("CTD_TPL_BLUE_HMMWV_JTAC-3#001", true)
  local rifle = group("CTD_TPL_BLUE_INF_STD_6-9#001", true)
  local mg = group("CTD_TPL_BLUE_HMMWV_MG-8#001", true)
  T.ok(CTD.jtac.adopt(squad))
  T.ok(CTD.jtac.adopt(humvee))
  T.ok(not CTD.jtac.adopt(rifle))
  T.ok(not CTD.jtac.adopt(mg))
  T.eq(CTD.jtac.callsigns[squad.name], "Anvil")
  T.eq(CTD.jtac.callsigns[humvee.name], "Reaper")
  T.eq(CTD.jtac.mapLabel(squad.name), "JTAC Anvil")
  w.groups[squad.name] = { pos = { x = 10, y = 20 } }
  CTD.jtac.refreshMarks()
  T.eq(w.drawings["jtac-team-" .. squad.name].text, "JTAC Anvil")
  w.jtacSeen = {
    [squad.name] = {
      { name = "BTR-1", type = "BTR-80", distance = 5 * 1609.344, point = { x = 5, y = 6 } },
      { name = "T-72-1", type = "T-72B", distance = 2.3 * 1609.344, point = { x = 1, y = 2 } },
    },
    [humvee.name] = {
      { name = "BMP-1", type = "BMP-2", distance = 4 * 1609.344, point = { x = 3, y = 4 } },
    },
  }
  CTD.dcs.jtacSeen = function(name) return w.jtacSeen[name] or {} end
  local menu = CTD.jtac.radioMenu("pilot-1")
  T.eq(menu[1].label, "Check-IN JTAC ANVIL")
  T.eq(menu[1].action.kind, "in")
  T.eq(menu[2].label, "Check-IN JTAC REAPER")
  T.eq(menu[1].items, nil)
  T.eq(CTD.jtac.perform("pilot-1", menu[1].action), "Checked in with JTAC ANVIL.")
  menu = CTD.jtac.radioMenu("pilot-1")
  T.eq(menu[1].label, "T-72B (2 mi)")
  T.eq(menu[2].label, "BTR-80 (5 mi)")
  T.eq(menu[3].label, "Check Out")
  T.eq(menu[4], nil, "the Check-IN list is gone while checked in")
  local btr = menu[2]
  T.eq(btr.items[1].label, "Display Coordinates")
  T.eq(btr.items[2].label, "Smoke Target")
  T.eq(btr.items[3].label, "Lase Target 1688")
  T.eq(btr.items[4].label, "Lase Target 1113")
  T.eq(#btr.items[2].items, 5, "five smoke colors")
  T.eq(btr.items[2].items[1].label, "Red")
  local pulses = {}
  local halted = {}
  CTD.dcs.refreshJtacLasers = function(entries)
    pulses[#pulses + 1] = entries
    return w.laserOk ~= false
  end
  CTD.dcs.stopJtacLaser = function(name) halted[#halted + 1] = name end
  w.laserOk = true
  T.eq(CTD.jtac.perform("pilot-1", btr.items[3].action), "JTAC ANVIL lasing BTR-80, code 1688.")
  T.eq(CTD.jtac.tasks[squad.name].unitName, "BTR-1")
  T.eq(CTD.jtac.tasks[squad.name].code, 1688)
  T.eq(pulses[1][1].task.unitName, "BTR-1", "the click starts the laser")
  T.eq(pulses[1][1].task.code, 1688)
  T.eq(CTD.jtac.tasks[humvee.name], nil, "Reaper is not tasked")
  local board = CTD.jtac.radioMenu("pilot-1")
  T.eq(board[3].label, "Stop Lasing")
  T.eq(board[4].label, "Check Out")
  T.eq(board[2].items[5].label, "Stop Lasing")
  local started = CTD.jtac.tasks[squad.name].started
  w.t = started + 299
  T.eq(#CTD.jtac.expireLasers(), 0, "still lasing at 4:59")
  w.t = started + 300
  CTD.jtac.paintLasers()
  T.eq(CTD.jtac.tasks[squad.name], nil, "the laser drops at 5 minutes")
  T.ok(w.lastMessage():find("stopped lasing after 5 minutes", 1, true) ~= nil)
  T.eq(halted[#halted], squad.name)
  T.eq(CTD.jtac.perform("pilot-1", btr.items[3].action), "JTAC ANVIL lasing BTR-80, code 1688.")
  board = CTD.jtac.radioMenu("pilot-1")
  T.eq(CTD.jtac.perform("pilot-1", board[3].action), "JTAC ANVIL stopped lasing.")
  T.eq(CTD.jtac.tasks[squad.name], nil)
  local green
  for _, item in ipairs(btr.items[2].items) do
    if item.label == "Green" then green = item end
  end
  T.ok(CTD.jtac.perform("pilot-1", green.action):find("green smoke on BTR%-80", 1, false) ~= nil)
  T.eq(#w.smokes, 1, "one smoke")
  T.eq(w.smokes[1].point.x, 5)
  T.eq(w.smokes[1].color, 0, "green")
  CTD.dcs.toLatLon = function() return 34.5, 32.25 end
  local text, seconds = CTD.jtac.perform("pilot-1", btr.items[1].action)
  T.eq(seconds, 40, "coordinates stay up another 15 seconds")
  T.ok(text:find("MGRS: 37S BV 00005 00006", 1, true) ~= nil)
  T.ok(text:find("Decimal degrees: N 34.500000", 1, true) ~= nil)
  T.ok(text:find("Degrees decimal minutes:", 1, true) ~= nil)
  T.ok(text:find("Degrees minutes seconds:", 1, true) ~= nil)
  w.laserOk = false
  T.ok(CTD.jtac.perform("pilot-1", btr.items[3].action):find("could not start the laser", 1, true) ~= nil)
  T.eq(CTD.jtac.tasks[squad.name], nil)
  T.eq(CTD.jtac.perform("pilot-1", menu[3].action), "Checked out from JTAC ANVIL.")
  T.eq(CTD.jtac.tasks[squad.name], nil)
  menu = CTD.jtac.radioMenu("pilot-1")
  T.eq(menu[1].label, "Check-IN JTAC ANVIL")
  T.eq(menu[1].action.kind, "in", "Anvil is a check-in command again")
  T.eq(menu[2].label, "Check-IN JTAC REAPER")
  T.eq(CTD.jtac.command("/jtac"):find("JTAC Anvil: standing by.", 1, true) ~= nil, true)
  T.ok(CTD.jtac.command("-jtac 1113"):find("F10 > JTAC", 1, true) ~= nil)
end)

T.test("coordinate lines use the DCS lat long formats", function()
  T.fresh()
  local lines = CTD.jtac.latLines(34.5, 32.25)
  T.eq(lines[1], "Decimal degrees: N 34.500000° E 032.250000°")
  T.eq(lines[2], "Degrees decimal minutes: N 34° 30.000' E 032° 15.000'")
  T.eq(lines[3], "Degrees minutes seconds: N 34° 30' 00.00\" E 032° 15' 00.00\"")
  local west = CTD.jtac.latLines(-34.5, -32.25)
  T.ok(west[1]:find("S 34.500000", 1, true) ~= nil)
  T.ok(west[1]:find("W 032.250000", 1, true) ~= nil)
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

T.test("a dropped JTAC squad is picked up, and a plain squad or Humvee is not", function()
  local w = T.fresh()
  CTD.jtac.start()
  T.eq(CTD.util.count(CTD.jtac.active), 0)
  local team = group("CTD_TPL_BLUE_INF_JTAC_2-5#001", true)
  local rifle = group("CTD_TPL_BLUE_INF_STD_12-2#001", true)
  local humvee = group("CTD_TPL_BLUE_HMMWV_MG-6#001", true)
  local loose = group("JTAC Anvil", true)
  w.jtacOnGround = { team, rifle, humvee, loose }
  w.advance(5)
  T.eq(CTD.jtac.active[team.name], team)
  T.eq(CTD.jtac.active[rifle.name], nil)
  T.eq(CTD.jtac.active[humvee.name], nil)
  T.eq(CTD.jtac.active[loose.name], nil)
  T.eq(CTD.jtac.mapLabel(team.name), "JTAC Anvil")
end)
