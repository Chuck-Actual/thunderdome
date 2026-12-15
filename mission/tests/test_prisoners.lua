local function setup(opts)
  opts = opts or {}
  local w = T.fresh()
  CTD_CONFIG_OVERRIDES = nil
  w.zones = {
    { name = "CTD_FACTORY_A", point = { x = 20000, y = 0 }, radius = 300 },
    { name = "CTD_OUTPOST_A-1", point = { x = 10000, y = 0 }, radius = 400 },
    { name = "CTD_OUTPOST_A-2", point = { x = 12000, y = 3000 }, radius = 400 },
    { name = "CTD_FACTORY_B", point = { x = 80000, y = 0 }, radius = 300 },
    { name = "CTD_OUTPOST_B-1", point = { x = 70000, y = 0 }, radius = 400 },
  }
  w.statics.hallA = { side = "red", point = { x = 20050, y = 40 }, alive = true, typeName = "Shelter" }
  w.statics.hallB = { side = "red", point = { x = 80000, y = 0 }, alive = true, typeName = "Shelter" }
  w.lineOfSight = function() return false end
  CTD.state.farps["FARP Home"] = { name = "FARP Home", label = "Home", x = 0, y = 0 }
  CTD.outposts.start()
  CTD.factories.start()
  CTD.intel.start()
  CTD.config.prisoners.chance = opts.chance or 1
  CTD.config.prisoners.documentChance = opts.documentChance or 0
  CTD.config.prisoners.spawnDelay = opts.spawnDelay or 0
  CTD.prisoners.start()
  return w
end

local function kill(name, typeName, pos, groupName, hit)
  if hit ~= false then CTD.events.dispatch({ id = "hit", targetName = name }) end
  local e = { id = "dead", initiatorName = name, initiatorType = typeName, initiatorCoalition = "red",
    initiatorCategory = "ground", groupName = groupName or "Garrison", pos = pos }
  CTD.events.dispatch(e)
  CTD.events.dispatch(e)
end

local function heli(w, pos, onGround)
  w.players = { { name = "Huey", unitName = "Huey-1", typeName = "UH-1H", category = "helicopter",
    coalition = "blue", pos = pos, onGround = onGround } }
  return w.players[1]
end

local function rings(w)
  local n = 0
  for id, d in pairs(w.drawings) do if d.kind == "intel" and id:sub(1, 6) == "intel-" then n = n + 1 end end
  return n
end

local function squares(w)
  local out = {}
  for id, d in pairs(w.drawings) do if d.kind == "intelSquare" then out[id:sub(13)] = d end end
  return out
end

local function deliver(w, n)
  for _ = 1, n do
    local p = CTD.prisoners
    p.cargo["Huey-1"] = { prisoners = 1, documents = 0 }
    heli(w, { x = 100, y = 0 }, true)
    w.advance(3)
  end
end

T.test("a destroyed IFV that was hit leaves 2 to 4 survivors 40 m off, after the blast, once for both death events", function()
  local w = setup({ spawnDelay = 8 })
  w.attributes["BMP-2"] = { IFV = true, Vehicles = true }
  kill("bmp 1", "BMP-2", { x = 5000, y = 0, z = 0 })
  T.eq(#w.prisonersSpawned, 0, "nobody stands in the warhead's blast")
  T.ok(not w.anyMessage("survivor"))
  w.advance(9)
  T.eq(#w.prisonersSpawned, 1)
  local g = w.groups[w.prisonersSpawned[1]]
  T.ok(g.alive >= 2 and g.alive <= 4, "count " .. g.alive)
  local d = CTD.util.distance(g.pos, { x = 5000, y = 0 })
  T.ok(d >= 40 and d <= 45, "distance " .. d)
  T.ok(w.anyMessage("survivor"))
  T.ok(w.drawings["pickup-" .. w.prisonersSpawned[1]], "blue label")
end)

T.test("no survivors from a vehicle the script removed, from infantry, or on a failed roll", function()
  local w = setup()
  kill("reroll", "T-72B", { x = 5000, y = 0 }, nil, false)
  w.attributes["Soldier AK"] = { Infantry = true }
  kill("rifleman", "Soldier AK", { x = 5000, y = 0 })
  T.eq(#w.prisonersSpawned, 0)
  CTD.config.prisoners.chance = 0
  kill("tank", "T-72B", { x = 5000, y = 0 })
  T.eq(#w.prisonersSpawned, 0)
end)

T.test("a kill event that lands after the death still counts as a hit", function()
  local w = setup()
  CTD.events.dispatch({ id = "dead", initiatorName = "late", initiatorType = "T-72B", initiatorCoalition = "red",
    initiatorCategory = "ground", groupName = "Garrison", pos = { x = 5000, y = 0 } })
  CTD.events.dispatch({ id = "kill", targetName = "late" })
  w.advance(2)
  T.eq(#w.prisonersSpawned, 1)
end)

T.test("a dead column vehicle that reports only its name still rolls, from what the hit saw", function()
  local w = setup({ chance = 1, documentChance = 1 })
  w.attributes["BMP-2"] = { IFV = true }
  local name = "Relief Test 3#003-01"
  CTD.events.dispatch({ id = "hit", targetName = name, targetType = "BMP-2", targetCoalition = "red",
    targetCategory = "ground", targetGroupName = "Relief Test 3#003", targetPos = { x = 7000, y = 0, z = 500 } })
  CTD.events.dispatch({ id = "dead", initiatorName = name })
  CTD.events.dispatch({ id = "kill", targetName = name })
  CTD.events.dispatch({ id = "dead", initiatorName = name })
  w.advance(3)
  T.eq(#w.prisonersSpawned, 1)
  local cases = 0
  for n, s in pairs(w.statics) do if n:sub(1, 14) == "CTD Documents " and s.alive then cases = cases + 1 end end
  T.eq(cases, 1)
  T.ok(w.anyMessage("survivor"))
  T.ok(w.anyMessage("document case"))
end)

T.test("a kill event alone is enough when DCS sends no hit", function()
  local w = setup({ chance = 1, documentChance = 1 })
  CTD.events.dispatch({ id = "kill", targetName = "Relief Test 5#005-01", targetType = "T-72B", targetCoalition = "red",
    targetCategory = "ground", targetGroupName = "Relief Test 5#005", targetPos = { x = 7000, y = 0, z = 900 } })
  CTD.events.dispatch({ id = "dead", initiatorName = "Relief Test 5#005-01" })
  w.advance(3)
  T.eq(#w.prisonersSpawned, 1)
end)

T.test("only a factory relief column drops documents, and every red unit can leave survivors", function()
  local w = setup({ chance = 1, documentChance = 1 })
  local names = { "Relief A-1 1#001", "Convoy A#001", "Column A#001", "Garrison A-1#001", "Roadblock 3#002",
    "AO North#004", "Factory troops A#001", "Red SAM#001", "Editor group 7" }
  for i, g in ipairs(names) do kill("unit " .. i, "T-72B", { x = 5000 + i * 500, y = 0 }, g) end
  local cases = 0
  for n, s in pairs(w.statics) do if n:sub(1, 14) == "CTD Documents " and s.alive then cases = cases + 1 end end
  T.eq(cases, 1)
  T.eq(#w.prisonersSpawned, #names)
end)

T.test("prisoners do not count as red units and their deaths call no relief column", function()
  local w = setup()
  local red = #CTD.dcs.groundUnitsInRadius("red", { x = 10050, y = 0 }, 500)
  kill("tank", "T-72B", { x = 10050, y = 0 })
  local name = w.prisonersSpawned[1]
  T.eq(#CTD.dcs.groundUnitsInRadius("red", { x = 10050, y = 0 }, 500), red)
  local before = 0
  for _ in pairs(w.groups) do before = before + 1 end
  kill(name .. "-1", "Infantry AK", { x = 10050, y = 0 }, name)
  local after = 0
  for _ in pairs(w.groups) do after = after + 1 end
  T.eq(after, before)
end)

T.test("a landed helicopter boards them after the walk and a liftoff cancels it", function()
  local w = setup()
  kill("tank", "T-72B", { x = 5000, y = 0 })
  local name = w.prisonersSpawned[1]
  local spot = w.groups[name].pos
  local count = w.groups[name].alive
  heli(w, { x = spot.x + 100, y = spot.y }, false)
  w.advance(3)
  T.eq(CTD.prisoners.pickups[1].boarding, nil, "flying helicopter")
  heli(w, { x = spot.x + 100, y = spot.y }, true)
  w.advance(3)
  T.ok(CTD.prisoners.pickups[1].boarding, "walking")
  heli(w, { x = spot.x + 100, y = spot.y }, false)
  w.advance(3)
  T.eq(CTD.prisoners.pickups[1].boarding, nil, "cancelled")
  heli(w, { x = spot.x + 100, y = spot.y }, true)
  w.advance(60)
  T.eq(#CTD.prisoners.pickups, 0)
  T.eq(CTD.prisoners.cargo["Huey-1"].prisoners, count)
  T.eq(w.groups[name].alive, 0)
end)

T.test("landing at a blue FARP hands them over and each one is one step of intel", function()
  local w = setup()
  CTD.prisoners.cargo["Huey-1"] = { prisoners = 2, documents = 0 }
  heli(w, { x = 30000, y = 0 }, true)
  w.advance(3)
  T.eq(rings(w), 0, "not at a base")
  heli(w, { x = 200, y = 0 }, true)
  w.advance(3)
  T.eq(CTD.prisoners.cargo["Huey-1"], nil)
  T.eq(rings(w), 2)
  T.ok(w.anyMessage("Prisoner intel"))
end)

T.test("the closest set gives rings, then exact outposts, then the factory, then the next set", function()
  local w = setup()
  deliver(w, 3)
  T.eq(rings(w), 3, "set A ringed")
  T.ok(not CTD.state.intel["CTD_FACTORY_B"] and not CTD.state.intel["CTD_OUTPOST_B-1"], "set B untouched")
  deliver(w, 2)
  local sq = squares(w)
  T.ok(sq["CTD_OUTPOST_A-1"] and sq["CTD_OUTPOST_A-2"], "both outposts exact")
  T.eq(sq["CTD_FACTORY_A"], nil, "factory last")
  deliver(w, 1)
  sq = squares(w)
  T.ok(sq["CTD_FACTORY_A"], "factory exact")
  T.eq(sq["CTD_FACTORY_A"].point.x, 20050, "square on the Shelter")
  T.eq(sq["CTD_FACTORY_A"].text, "Factory 37S BV 20050 00040")
  T.ok(w.anyMessage("Factory exact location 37S BV 20050 00040"))
  deliver(w, 1)
  T.eq(rings(w), 4, "next set")
end)

T.test("a handover tells discord who brought it back and what it uncovered", function()
  local w = setup()
  CTD.prisoners.cargo["Huey-1"] = { prisoners = 1, documents = 0 }
  heli(w, { x = 100, y = 0 }, true)
  w.players[1].name = "Chuck"
  w.advance(3)
  local first = CTD.util.fromJSON((w.files["save/intel_replies.jsonl"] or ""):match("([^\n]+)"))
  T.ok(first and first.text:find("Chuck brought back a prisoner.", 1, true), first and first.text)
  T.ok(first.text:find("dotted ring", 1, true), first.text)
  for _ = 1, 20 do
    CTD.prisoners.cargo["Huey-1"] = { prisoners = 0, documents = 1 }
    heli(w, { x = 100, y = 0 }, true)
    w.players[1].name = "TJL"
    w.advance(3)
    if CTD.state.intelExact["CTD_FACTORY_A"] then break end
  end
  T.ok(CTD.state.intelExact["CTD_FACTORY_A"], "factory square")
  local last
  for line in ((w.files["save/intel_replies.jsonl"] or "") .. "\n"):gmatch("([^\n]*)\n") do
    if line ~= "" then last = CTD.util.fromJSON(line) end
  end
  T.ok(last and last.text:find("TJL brought back a document case.", 1, true), last and last.text)
  T.ok(last.text:find("black square", 1, true), last.text)
  CTD.state.intelExact["CTD_FACTORY_B"] = { x = 1, y = 1 }
  CTD.state.intelExact["CTD_OUTPOST_B-1"] = { x = 1, y = 1 }
  CTD.state.intel["CTD_FACTORY_B"] = { dx = 0, dy = 0 }
  CTD.state.intel["CTD_OUTPOST_B-1"] = { dx = 0, dy = 0 }
  CTD.prisoners.cargo["Huey-1"] = { prisoners = 1, documents = 0 }
  heli(w, { x = 100, y = 0 }, true)
  w.advance(3)
  local spent
  for line in ((w.files["save/intel_replies.jsonl"] or "") .. "\n"):gmatch("([^\n]*)\n") do
    if line ~= "" then spent = CTD.util.fromJSON(line) end
  end
  T.ok(spent and spent.text:find("Nothing new.", 1, true), spent and spent.text)
end)

T.test("sites already marked are skipped and a spent map says nothing new", function()
  local w = setup()
  CTD.state.intel["CTD_OUTPOST_A-1"] = { dx = 0, dy = 0 }
  CTD.state.intel["CTD_OUTPOST_A-2"] = { dx = 0, dy = 0 }
  CTD.state.intel["CTD_FACTORY_A"] = { dx = 0, dy = 0 }
  CTD.state.intelExact = { ["CTD_OUTPOST_A-1"] = { x = 10000, y = 0 } }
  local site, kind = CTD.intel.nextFromPrisoner("Test")
  T.eq(site.name, "CTD_OUTPOST_A-2")
  T.eq(kind, "exact")
  for _ = 1, 5 do CTD.intel.nextFromPrisoner("Test") end
  T.eq(CTD.intel.nextFromPrisoner("Test"), nil)
  T.ok(w.anyMessage("nothing new"))
end)

T.test("a destroyed set is passed over", function()
  local w = setup()
  CTD.factories.status = function(f) return f.name == "CTD_FACTORY_A" and "destroyed" or "active" end
  CTD.state.intel["CTD_OUTPOST_A-1"] = { dx = 0, dy = 0 }
  CTD.state.intel["CTD_OUTPOST_A-2"] = { dx = 0, dy = 0 }
  CTD.state.intelExact = { ["CTD_OUTPOST_A-1"] = { x = 1, y = 1 }, ["CTD_OUTPOST_A-2"] = { x = 1, y = 1 } }
  local site = CTD.intel.nextFromPrisoner("Test")
  T.ok(site, "something given")
  T.ok(site.name ~= "CTD_FACTORY_A", "not the destroyed factory: " .. site.name)
end)

T.test("exact squares come back after a restart, outlast a destroyed building, and go on capture", function()
  local w = setup()
  CTD.state.intel["CTD_OUTPOST_A-1"] = { dx = 0, dy = 0 }
  CTD.state.intelExact = { ["CTD_OUTPOST_A-1"] = { x = 10000, y = 0 } }
  CTD.intel.start()
  T.ok(w.drawings["intel-exact-CTD_OUTPOST_A-1"], "redrawn")
  local status = "contested"
  for _, o in ipairs(CTD.outposts.list) do
    if o.name == "CTD_OUTPOST_A-1" then CTD.outposts.status = function(x) return x == o and status or "intact" end end
  end
  w.advance(11)
  T.ok(w.drawings["intel-exact-CTD_OUTPOST_A-1"], "square stays while the building is down")
  T.ok(CTD.state.intelExact["CTD_OUTPOST_A-1"], "square stays saved")
  status = "captured"
  w.advance(11)
  T.eq(w.drawings["intel-exact-CTD_OUTPOST_A-1"], nil)
  T.eq(CTD.state.intelExact["CTD_OUTPOST_A-1"], nil)
end)

T.test("a column vehicle drops a document case that counts as one step", function()
  local w = setup({ chance = 0, documentChance = 1 })
  kill("relief tank", "T-72B", { x = 5000, y = 0 }, "Relief A-1 1")
  kill("garrison tank", "T-72B", { x = 6000, y = 0 }, "Garrison")
  local cases = {}
  for name, s in pairs(w.statics) do if name:sub(1, 14) == "CTD Documents " and s.alive then cases[#cases + 1] = s end end
  T.eq(#cases, 1)
  heli(w, { x = cases[1].point.x + 160, y = cases[1].point.y }, true)
  w.advance(3)
  T.eq(CTD.prisoners.cargo["Huey-1"], nil, "too far")
  heli(w, { x = cases[1].point.x + 140, y = cases[1].point.y }, true)
  w.advance(3)
  T.eq(CTD.prisoners.cargo["Huey-1"].documents, 1)
  T.eq(cases[1].alive, false)
  heli(w, { x = 0, y = 0 }, true)
  w.advance(3)
  T.eq(rings(w), 1)
  T.ok(w.anyMessage("Captured documents"))
end)

T.test("cargo is lost when the helicopter crashes", function()
  local w = setup()
  CTD.prisoners.cargo["Huey-1"] = { prisoners = 3, documents = 0 }
  CTD.events.dispatch({ id = "crash", initiatorName = "Huey-1" })
  heli(w, { x = 0, y = 0 }, true)
  w.advance(3)
  T.eq(rings(w), 0)
end)

T.test("survivors that die before pickup are reported and their label goes", function()
  local w = setup()
  kill("tank", "T-72B", { x = 5000, y = 0 })
  local name = w.prisonersSpawned[1]
  w.groups[name].alive = 0
  w.advance(3)
  T.eq(#CTD.prisoners.pickups, 0)
  T.eq(w.drawings["pickup-" .. name], nil)
  T.ok(w.anyMessage("are gone"))
end)

T.test("survivors left on the ground are removed after the lifetime", function()
  local w = setup()
  kill("tank", "T-72B", { x = 5000, y = 0 })
  local name = w.prisonersSpawned[1]
  w.advance(CTD.config.prisoners.lifetime + 5)
  T.eq(#CTD.prisoners.pickups, 0)
  T.eq(w.groups[name].alive, 0)
  T.eq(w.drawings["pickup-" .. name], nil)
end)
