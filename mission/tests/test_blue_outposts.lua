local function hub()
  local w = T.fresh()
  CTD.logistics.register("LC Bassel", { x = 0, y = 0 }, { lc = true, airbase = "Bassel" })
  return w
end

local function edgeMile()
  return CTD.logistics.blueOutpostEdge()
end

local function reasons()
  return CTD.logistics.blueOutpostReasons()
end

T.test("the first outpost draws a dashed 4 mile circle and the hub draws nothing", function()
  local w = hub()
  local edge, mile = edgeMile()
  T.eq(edge, 6437.376)
  T.eq(edge, mile * 4)
  local name = CTD.logistics.buildBlueOutpost({ x = 10000, y = 0 }, "Viper")
  T.eq(name, "Blue Outpost 01")
  local drawing = w.drawings["blueoutpost-line"]
  T.eq(drawing.kind, "circle")
  T.eq(drawing.radius, edge)
  T.eq(drawing.lineType, 2)
  T.eq(drawing.point.x, 10000)
  T.eq(w.drawings["blueoutpost-hub-LC Bassel"], nil)
  T.eq(w.outpostsSpawned[1], name)
  T.ok(CTD.logistics.inBlueZone({ x = 10000 + edge, y = 0 }))
  local corner = { x = 10000 + edge, y = edge }
  T.ok(CTD.util.distance({ x = 10000, y = 0 }, corner) > edge)
  T.ok(not CTD.logistics.inBlueZone(corner))
  local onEdge = CTD.logistics.buildBlueOutpost({ x = 10000 + edge, y = 0 }, "Viper")
  T.eq(onEdge, "Blue Outpost 02")
  local outside, why = CTD.logistics.buildBlueOutpost({ x = 10000, y = -(edge + 20) }, "Viper")
  T.eq(outside, nil)
  T.eq(why, reasons().outside)
  T.ok(not CTD.logistics.inBlueZone({ x = 10000, y = -(edge + 20) }))
end)

T.test("an outpost can sit on the logistics center and stays 1 mile from other outposts", function()
  local w = hub()
  local _, mile = edgeMile()
  local onHub = CTD.logistics.buildBlueOutpost({ x = 0, y = 0 }, "Viper")
  T.eq(onHub, "Blue Outpost 01")
  T.eq(w.statics[onHub].typeName, "outpost")
  local near, why = CTD.logistics.buildBlueOutpost({ x = mile - 1, y = 0 }, "Viper")
  T.eq(near, nil)
  T.eq(why, reasons().close)
  local nextName = CTD.logistics.buildBlueOutpost({ x = mile, y = 0 }, "Viper")
  T.eq(nextName, "Blue Outpost 02")
  T.ok(not CTD.logistics.isMashTent({ name = onHub, typeName = "outpost" }))
  T.ok(CTD.logistics.isMashTent({ name = "MASH 01 tent", typeName = "Tent04", display = "M92_Tent04" }))
end)

T.test("the sixth outpost inside the line is refused and a far tent cannot start a second line", function()
  hub()
  local _, mile = edgeMile()
  local spots = {
    { x = 5000, y = 0 },
    { x = 5000 + mile, y = 0 },
    { x = 5000 + mile * 2, y = 0 },
    { x = 5000 + mile, y = mile },
    { x = 5000 + mile, y = -mile },
  }
  for i, spot in ipairs(spots) do
    local name, why = CTD.logistics.buildBlueOutpost(spot, "Viper")
    T.eq(name, string.format("Blue Outpost %02d", i), why)
  end
  local sixth, why = CTD.logistics.buildBlueOutpost({ x = 5000 + mile * 2, y = mile }, "Viper")
  T.eq(sixth, nil)
  T.eq(why, reasons().limit)
  T.eq(CTD.util.count(CTD.state.blueOutposts), 5)
  CTD.logistics.register("LC Aleppo", { x = 80000, y = 0 }, { lc = true, airbase = "Aleppo" })
  local other, otherWhy = CTD.logistics.buildBlueOutpost({ x = 80000 + mile, y = 0 }, "Viper")
  T.eq(other, nil)
  T.eq(otherWhy, reasons().outside)
end)

T.test("two outposts share one outline 4 miles outside the pair", function()
  local w = hub()
  local edge, mile = edgeMile()
  local a = CTD.logistics.buildBlueOutpost({ x = 8000, y = 0 }, "Viper")
  local b = CTD.logistics.buildBlueOutpost({ x = 8000 + mile * 3, y = 0 }, "Viper")
  T.eq(a, "Blue Outpost 01")
  T.eq(b, "Blue Outpost 02")
  local mid = { x = 8000 + mile * 1.5, y = edge }
  T.ok(CTD.logistics.inBlueZone(mid), "the straight side is 4 miles out")
  T.ok(not CTD.logistics.inBlueZone({ x = mid.x, y = edge + 20 }))
  T.ok(CTD.logistics.inBlueZone({ x = 8000 + mile * 3 + edge, y = 0 }))
  T.ok(not CTD.logistics.inBlueZone({ x = 8000 + mile * 3 + edge + 20, y = 0 }))
  local outline = CTD.logistics.blueOutpostOutline(CTD.logistics.blueOutpostPoints(), edge)
  local maxX, maxY = outline[1].x, outline[1].y
  for i = 2, #outline do
    if outline[i].x > maxX then maxX = outline[i].x end
    if outline[i].y > maxY then maxY = outline[i].y end
  end
  T.ok(math.abs(maxX - (8000 + mile * 3 + edge)) < 30, "the east cap is 4 miles past the right tent")
  T.ok(math.abs(maxY - edge) < 30, "the straight side is 4 miles north of both tents")
  local drawing = w.drawings["blueoutpost-line"]
  T.eq(drawing.kind, "polyline")
  T.eq(drawing.lineType, 2)
  T.eq(drawing.closed, true)
  T.ok(#drawing.points >= 8)
  T.eq(w.drawings["blueoutpost-hub-LC Bassel"], nil)
end)

T.test("three outer tents get a rounded outline 4 miles past each one", function()
  hub()
  local edge, mile = edgeMile()
  CTD.state.blueOutposts["Blue Outpost 01"] = { x = 20000, y = 0 }
  CTD.state.blueOutposts["Blue Outpost 02"] = { x = 20000 + mile * 3, y = 0 }
  CTD.state.blueOutposts["Blue Outpost 03"] = { x = 20000 + mile * 1.5, y = mile * 2 }
  T.eq(#CTD.logistics.blueOutpostHull(CTD.logistics.blueOutpostPoints()), 3)
  local north = { x = 20000 + mile * 1.5, y = mile * 2 + edge }
  T.ok(CTD.logistics.insideBlueWeb(north))
  T.ok(not CTD.logistics.insideBlueWeb({ x = north.x, y = north.y + 20 }))
  local west = { x = 20000 - edge, y = 0 }
  T.ok(CTD.logistics.insideBlueWeb(west))
  T.ok(not CTD.logistics.insideBlueWeb({ x = west.x - 20, y = 0 }))
  local inside = { x = 20000 + mile * 1.5, y = mile }
  T.ok(CTD.logistics.insideBlueWeb(inside))
  local outline = CTD.logistics.blueOutpostOutline(CTD.logistics.blueOutpostPoints(), edge)
  local maxY = outline[1].y
  for i = 2, #outline do if outline[i].y > maxY then maxY = outline[i].y end end
  T.ok(math.abs(maxY - (mile * 2 + edge)) < 30, "the north arc reaches 4 miles past the top tent")
end)

T.test("a tent between two others does not push the line", function()
  hub()
  local edge, mile = edgeMile()
  CTD.logistics.buildBlueOutpost({ x = 20000, y = 0 }, "Viper")
  CTD.logistics.buildBlueOutpost({ x = 20000 + mile * 3, y = 0 }, "Viper")
  local before = { x = 20000 + mile * 1.5, y = edge }
  T.ok(CTD.logistics.inBlueZone(before))
  T.ok(not CTD.logistics.inBlueZone({ x = before.x, y = edge + 30 }))
  local middle = CTD.logistics.buildBlueOutpost({ x = 20000 + mile * 1.5, y = 0 }, "Viper")
  T.eq(middle, "Blue Outpost 03")
  T.eq(#CTD.logistics.blueOutpostHull(CTD.logistics.blueOutpostPoints()), 2)
  T.ok(CTD.logistics.inBlueZone(before))
  T.ok(not CTD.logistics.inBlueZone({ x = before.x, y = edge + 30 }))
end)

T.test("the rear tent packs into 1 crate and the tent holding the line does not", function()
  local w = hub()
  dofile("src/ctd/ctld.lua")
  local edge = edgeMile()
  local anchor = CTD.logistics.buildBlueOutpost({ x = 20000, y = 0 }, "Viper")
  local inner = CTD.logistics.buildBlueOutpost({ x = 20000 + edge, y = 0 }, "Viper")
  local rear = CTD.logistics.buildBlueOutpost({ x = 20000 + edge * 2, y = 0 }, "Viper")
  T.eq(anchor, "Blue Outpost 01")
  T.eq(inner, "Blue Outpost 02")
  T.eq(rear, "Blue Outpost 03")
  local allowed, why = CTD.logistics.canPackBlueOutpost(inner)
  T.eq(allowed, false)
  T.eq(why, reasons().pack)
  T.ok(CTD.logistics.canPackBlueOutpost(rear))

  CTD.state.farps["CTD_FARP_ALPHA"] = { name = "CTD_FARP_ALPHA", x = 40000, y = 0, crates = 2 }
  local calls = {}
  local replies = {}
  local cargo = { Name = "OUTPOST", GetName = function() return "OUTPOST" end, GetCratesNeeded = function() return 1 end }
  local inst = {
    Cargo_Crates = { cargo },
    _GetCrates = function(_, _, _, got, number, drop, pack, quiet)
      calls[#calls + 1] = { number = number, drop = drop, pack = pack, quiet = quiet, cargo = got }
      return true
    end,
    _SendMessage = function(_, text) replies[#replies + 1] = text end,
  }
  CTD.ctld.instance = inst
  local unit = { GetVec2 = function() return { x = 20000 + edge + 30, y = 0 } end }
  local packed, found = CTD.ctld.packOutpostNearby(inst, {}, unit, true)
  T.eq(packed, false)
  T.eq(found, true)
  T.eq(#calls, 0)
  T.eq(replies[#replies], reasons().pack)
  T.ok(CTD.state.blueOutposts[inner])
  T.eq(w.statics[inner].alive, true)

  unit = { GetVec2 = function() return { x = 20000 + edge * 2 + 30, y = 0 } end }
  packed, found = CTD.ctld.packOutpostNearby(inst, {}, unit, true)
  T.eq(packed, true)
  T.eq(found, true)
  T.eq(calls[1].number, 1)
  T.eq(calls[1].pack, true)
  T.eq(calls[1].drop, false)
  T.eq(calls[1].cargo, cargo)
  T.ok(replies[#replies]:find("1 outpost crate"))
  T.eq(CTD.state.blueOutposts[rear], nil)
  T.eq(w.statics[rear].alive, false)
  T.eq(w.drawings["blueoutpost-" .. rear], nil)
  T.eq(w.drawings["blueoutpost-line"].kind, "polyline")
  T.eq(CTD.state.farps["CTD_FARP_ALPHA"].crates, 2, "packing does not take FARP crates")
  T.ok(CTD.logistics.packBlueOutpost(inner))
  T.eq(CTD.state.blueOutposts[inner], nil)
  T.eq(w.drawings["blueoutpost-line"].kind, "circle")
  T.ok(CTD.logistics.packBlueOutpost(anchor))
  T.eq(w.drawings["blueoutpost-line"], nil)
end)

T.test("CTLD tells the pilot the reason instead of nil", function()
  local w = hub()
  dofile("src/ctd/ctld.lua")
  local replies = {}
  local inst = { _SendMessage = function(_, text) replies[#replies + 1] = text end }
  CTD.ctld.instance = inst
  CTD.ctld.installHooks(inst)
  local vehicle = {
    destroyed = false,
    GetName = function() return "CTD_TPL_BLUE_OUTPOST_KIT#001" end,
    GetVec2 = function() return { x = 100, y = 0 } end,
    Destroy = function(self) self.destroyed = true end,
  }
  inst:OnAfterCratesBuild(nil, nil, nil, {}, { GetPlayerName = function() return "Viper" end }, vehicle)
  T.eq(vehicle.destroyed, false, "the outpost unit CTLD spawned stays up")
  T.eq(CTD.state.blueOutposts["Blue Outpost 01"].objectName, "CTD_TPL_BLUE_OUTPOST_KIT#001")
  T.eq(w.outpostsSpawned[1], nil)
  T.eq(#w.mashesSpawned, 0)
  T.ok(CTD.world.excluded("CTD_TPL_BLUE_OUTPOST_KIT#001"))
  T.ok(CTD.world.excluded("CTD_TPL_BLUE_OUTPOST_KIT"))
  local near = {
    destroyed = false,
    GetName = function() return "CTD_TPL_BLUE_OUTPOST_KIT#002" end,
    GetVec2 = function() return { x = 200, y = 0 } end,
    Destroy = function(self) self.destroyed = true end,
  }
  inst:OnAfterCratesBuild(nil, nil, nil, {}, { GetPlayerName = function() return "Viper" end }, near)
  T.eq(near.destroyed, false)
  T.ok(replies[#replies]:find("Too close", 1, true))
  T.ok(not replies[#replies]:find("nil", 1, true))
  local edge, mile = edgeMile()
  CTD.logistics.buildBlueOutpost({ x = mile * 2, y = 0 }, "Viper")
  vehicle.GetVec2 = function() return { x = mile * 2 + edge + 50, y = 0 } end
  inst:OnAfterCratesBuild(nil, nil, nil, {}, { GetPlayerName = function() return "Viper" end }, vehicle)
  T.ok(replies[#replies]:find("Outside the blue line.", 1, true))
end)

T.test("outpost crates come from a logistics center or a FARP tent that has the crates", function()
  hub()
  dofile("src/ctd/ctld.lua")
  local farp = CTD.logistics.register("CTD_FARP_ALPHA", { x = 20000, y = 0 })
  farp.crates = 1
  local lc = CTD.state.farps["LC Bassel"]
  local replies = {}
  local inst = { _SendMessage = function(_, text) replies[#replies + 1] = text end }
  CTD.ctld.instance = inst
  CTD.ctld.installHooks(inst)
  local cargo = { GetName = function() return "OUTPOST" end, GetCratesNeeded = function() return 1 end }
  local function at(x)
    return { GetVec2 = function() return { x = x, y = 0 } end }
  end
  T.eq(CTD.config.kits.outpost.crates, 1)
  T.eq(inst:CanGetCrates({}, at(0), cargo, 1), true)
  T.eq(lc.crates, -1, "a logistics center does not spend crates")
  T.eq(inst:CanGetCrates({}, at(400), cargo, 1), true, "the logistics apron is 500 m")
  T.eq(inst:CanGetCrates({}, at(20000), cargo, 1), true)
  T.eq(farp.crates, 0)
  farp.crates = 0
  T.eq(inst:CanGetCrates({}, at(20000), cargo, 1), false)
  T.eq(farp.crates, 0)
  T.ok(replies[#replies]:find("0 crates left", 1, true))
  T.eq(inst:CanGetCrates({}, at(20180), cargo, 1), false, "past the 150 m tent circle")
  T.eq(replies[#replies], reasons().crates)
  local stock = farp.crates
  T.eq(inst:CanGetCrates({}, at(90000), cargo, 1, false, true), true, "placing packed crates does not draw stock")
  T.eq(farp.crates, stock)
  T.eq(inst:CanGetCrates({}, at(90000), cargo, 1), false)
  T.eq(replies[#replies], reasons().crates)
end)

T.test("a saved outpost comes back on the next launch with its circle", function()
  local w = hub()
  local edge = edgeMile()
  CTD.state.blueOutposts["Blue Outpost 01"] = { x = 2000, y = 0, radius = 5000 }
  CTD.state.world = {
    objects = { { name = "Blue Outpost 01", x = 2000, y = 0 }, { name = "Humvee", x = 10, y = 10 } },
    baseline = { ["Blue Outpost 01"] = true },
  }
  w.statics["Blue Outpost 01"] = {
    alive = true, typeName = "Tent04", point = { x = 2000, y = 0 }, side = "blue",
  }
  CTD.logistics.start()
  T.eq(w.outpostsSpawned[1], "Blue Outpost 01")
  T.eq(w.statics["Blue Outpost 01"].alive, true)
  T.eq(w.statics["Blue Outpost 01"].typeName, "outpost")
  T.eq(#CTD.state.world.objects, 1)
  T.eq(CTD.state.world.objects[1].name, "Humvee")
  T.eq(CTD.state.world.baseline["Blue Outpost 01"], nil)
  T.ok(CTD.world.excluded("Blue Outpost 01"))
  T.ok(not CTD.world.excluded("CTD_FARP_Bassel Tent"))
  local drawing = w.drawings["blueoutpost-line"]
  T.eq(drawing.kind, "circle")
  T.eq(drawing.radius, edge)
  T.eq(drawing.lineType, 2)
  T.ok(CTD.logistics.inBlueZone({ x = 2000 + edge, y = 0 }))
  T.ok(not CTD.logistics.inBlueZone({ x = 2000 + edge, y = edge }))
end)

T.test("drawRect uses rectToAll from one corner to the opposite corner", function()
  T.fresh()
  local calls = {}
  trigger = { action = {
    rectToAll = function(side, id, startPoint, endPoint, color, fill, lineType, readOnly, message)
      calls[#calls + 1] = {
        side = side, id = id, startPoint = startPoint, endPoint = endPoint,
        lineType = lineType, readOnly = readOnly, message = message,
      }
    end,
    textToAll = function() end,
    removeMark = function() end,
  } }
  land = { getHeight = function() return 0 end }
  world = { event = {
    S_EVENT_BIRTH = 1, S_EVENT_DEAD = 2, S_EVENT_UNIT_LOST = 3, S_EVENT_PILOT_DEAD = 4,
    S_EVENT_EJECTION = 5, S_EVENT_CRASH = 6, S_EVENT_PLAYER_LEAVE_UNIT = 7, S_EVENT_KILL = 8,
    S_EVENT_SHOT = 9, S_EVENT_LAND = 10, S_EVENT_MARK_ADDED = 11, S_EVENT_MARK_CHANGE = 12,
    S_EVENT_MARK_REMOVED = 13,
  } }
  local saved = CTD.dcs
  dofile("src/ctd/dcs.lua")
  local edge = 6437.376
  CTD.dcs.drawRect("blueoutpost-hub-LC", "blue", { x = -edge, y = -edge }, { x = edge, y = edge },
    { 0, 0.4, 1, 1 }, { 0, 0.4, 1, 0.08 }, "LC Bassel")
  T.eq(#calls, 1)
  T.eq(calls[1].side, 2)
  T.eq(calls[1].lineType, 1)
  T.eq(calls[1].readOnly, true)
  T.eq(calls[1].message, "")
  T.eq(calls[1].startPoint.x, -edge)
  T.eq(calls[1].startPoint.z, -edge)
  T.eq(calls[1].endPoint.x, edge)
  T.eq(calls[1].endPoint.z, edge)
  CTD.dcs = saved
  trigger, land, world = nil, nil, nil
end)

T.test("the outpost web uses a dashed circle, then dashed lines", function()
  T.fresh()
  local calls = {}
  trigger = { action = {
    circleToAll = function(side, id, center, radius, color, fill, lineType, readOnly, message)
      calls[#calls + 1] = { kind = "circle", side = side, radius = radius, lineType = lineType, readOnly = readOnly, message = message, center = center }
    end,
    lineToAll = function(side, id, startPoint, endPoint, color, lineType, readOnly, message)
      calls[#calls + 1] = {
        kind = "line", side = side, lineType = lineType, readOnly = readOnly, message = message,
        startPoint = startPoint, endPoint = endPoint,
      }
    end,
    textToAll = function() end,
    removeMark = function() end,
  } }
  land = { getHeight = function() return 0 end }
  world = { event = {
    S_EVENT_BIRTH = 1, S_EVENT_DEAD = 2, S_EVENT_UNIT_LOST = 3, S_EVENT_PILOT_DEAD = 4,
    S_EVENT_EJECTION = 5, S_EVENT_CRASH = 6, S_EVENT_PLAYER_LEAVE_UNIT = 7, S_EVENT_KILL = 8,
    S_EVENT_SHOT = 9, S_EVENT_LAND = 10, S_EVENT_MARK_ADDED = 11, S_EVENT_MARK_CHANGE = 12,
    S_EVENT_MARK_REMOVED = 13,
  } }
  local saved = CTD.dcs
  dofile("src/ctd/dcs.lua")
  CTD.dcs.drawCircle("blueoutpost-line", "blue", { x = 10000, y = 0 }, 6437.376, { 0, 0.4, 1, 1 }, { 0, 0.4, 1, 0.08 }, nil, 2)
  T.eq(calls[1].kind, "circle")
  T.eq(calls[1].side, 2)
  T.eq(calls[1].lineType, 2)
  T.eq(calls[1].radius, 6437.376)
  T.eq(calls[1].center.z, 0)
  CTD.dcs.drawPolyline("blueoutpost-line", "blue", {
    { x = 0, y = 0 }, { x = 100, y = 0 }, { x = 100, y = 50 },
  }, { 0, 0.4, 1, 1 }, true)
  T.eq(calls[2].kind, "line")
  T.eq(calls[2].lineType, 2)
  T.eq(calls[2].readOnly, true)
  T.eq(calls[2].message, "")
  T.eq(calls[2].startPoint.x, 0)
  T.eq(calls[2].startPoint.z, 0)
  T.eq(calls[4].endPoint.x, 0)
  T.eq(#calls, 4)
  CTD.dcs = saved
  trigger, land, world = nil, nil, nil
end)
