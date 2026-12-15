local MILE = 1609.344

local function setup(state)
  local w = T.fresh()
  if state then for k, v in pairs(state) do CTD.state[k] = v end end
  w.zones = {
    { name = "CTD_FACTORY_1", point = { x = 0, y = 0 }, radius = 300 },
    { name = "CTD_OUTPOST_1", point = { x = 60000, y = 0 }, radius = 400 },
    { name = "CTD_ROADBLOCK_1", point = { x = 0, y = 60000 }, radius = 200 },
  }
  w.statics.hall = { side = "red", point = { x = 0, y = 0 }, alive = true, typeName = "Shelter" }
  CTD.dcs.mgrsGrid = function(p) return p.x == 0 and p.y == 0 and "WD04" or "YE72" end
  CTD.outposts.start()
  CTD.factories.start()
  CTD.intel.start()
  return w
end

local function ring(w, name) return w.drawings["intel-" .. name] end

local function onlyShelter(_, t) return t.z ~= nil and t.x == 0 and t.z == 0 and t.y >= 6 end

T.test("no ring until a blue unit has seen the site", function()
  local w = setup()
  w.addUnit("blue", { x = -11 * MILE, y = 0 })
  w.advance(11)
  T.eq(ring(w, "CTD_FACTORY_1"), nil)
  T.eq(ring(w, "CTD_OUTPOST_1"), nil)
  T.eq(ring(w, "CTD_ROADBLOCK_1"), nil)
end)

T.test("seeing the Shelter from 9 miles draws a dotted 5 mile ring that says Factory Located and the grid", function()
  local w = setup()
  w.lineOfSight = onlyShelter
  w.addUnit("blue", { x = -9 * MILE, y = 0 })
  w.advance(11)
  local r = ring(w, "CTD_FACTORY_1")
  T.ok(r, "ring drawn")
  T.eq(r.kind, "intel")
  T.eq(r.side, "blue")
  T.eq(r.radius, 2.5 * MILE)
  T.eq(r.text, "Factory Located WD04")
  T.ok(CTD.util.distance(r.point, { x = 0, y = 0 }) <= 0.6 * r.radius + 0.01, "factory inside the ring")
  T.ok(w.anyMessage("Factory Located WD04"))
end)

T.test("a plane overhead does not locate a factory a ground unit can see", function()
  local w = setup()
  w.addUnit("blue", { x = 1000, y = 0 }, { ground = false })
  w.advance(11)
  T.eq(ring(w, "CTD_FACTORY_1"), nil)
  w.addUnit("blue", { x = 1200, y = 0 })
  w.advance(11)
  T.ok(ring(w, "CTD_FACTORY_1"))
end)

T.test("infantry locates a site the same way any other ground unit does", function()
  local w = setup()
  w.addUnit("blue", { x = 800, y = 0 }, { ground = false, typeName = "UH-1H" })
  w.advance(11)
  T.eq(ring(w, "CTD_FACTORY_1"), nil)
  w.addUnit("blue", { x = 900, y = 0 }, { typeName = "Soldier M4" })
  w.advance(11)
  T.ok(ring(w, "CTD_FACTORY_1"))
  T.ok(w.anyMessage("Factory Located WD04"))
end)

T.test("no line of sight, no ring", function()
  local w = setup()
  w.lineOfSight = function() return false end
  w.addUnit("blue", { x = 1000, y = 0 })
  w.advance(11)
  T.eq(ring(w, "CTD_FACTORY_1"), nil)
end)

T.test("seeing a roadblock vehicle locates the roadblock", function()
  local w = setup()
  local guard = w.addUnit("red", { x = 50, y = 60050 }, { name = "rb guard" })
  w.lineOfSight = function(_, t) return t == guard.pos end
  w.addUnit("blue", { x = 0, y = 60000 + 8 * MILE })
  w.advance(11)
  T.eq(ring(w, "CTD_ROADBLOCK_1").text, "Roadblock Located YE72")
  T.eq(w.drawings["intel-exact-CTD_ROADBLOCK_1"], nil)
  T.eq(ring(w, "CTD_FACTORY_1"), nil)
end)

T.test("the ring stays when blue leaves and comes back in the same place after a restart", function()
  local w = setup()
  local u = w.addUnit("blue", { x = 60500, y = 0 })
  w.advance(11)
  local first = ring(w, "CTD_OUTPOST_1")
  T.eq(first.text, "Outpost Located YE72")
  u.alive = false
  w.advance(30)
  T.ok(ring(w, "CTD_OUTPOST_1"), "ring stays")
  local w2 = setup({ intel = CTD.state.intel })
  local again = ring(w2, "CTD_OUTPOST_1")
  T.ok(again, "ring drawn on launch")
  T.eq(again.point.x, first.point.x)
  T.eq(again.point.y, first.point.y)
end)

T.test("a destroyed factory keeps its ring through a restart until blue captures it", function()
  local w = setup()
  w.addUnit("blue", { x = 1000, y = 0 })
  w.advance(11)
  T.ok(ring(w, "CTD_FACTORY_1"))
  local saved = CTD.state.intel.CTD_FACTORY_1
  CTD.state.factories.CTD_FACTORY_1.status = "destroyed"
  w.advance(11)
  T.ok(ring(w, "CTD_FACTORY_1"), "ring stays while the building is down")
  T.eq(CTD.state.intel.CTD_FACTORY_1, saved)
  local w2 = setup({ intel = CTD.state.intel, factories = { CTD_FACTORY_1 = { status = "destroyed" } } })
  T.ok(ring(w2, "CTD_FACTORY_1"), "ring drawn on launch")
  CTD.state.factories.CTD_FACTORY_1.status = "captured"
  w2.advance(11)
  T.eq(ring(w2, "CTD_FACTORY_1"), nil)
  T.eq(CTD.state.intel.CTD_FACTORY_1, nil)
end)

T.test("a cleared roadblock loses its ring", function()
  local w = setup()
  w.addUnit("red", { x = 50, y = 60050 }, { name = "rb guard" })
  w.addUnit("blue", { x = 0, y = 61000 })
  w.advance(11)
  T.ok(ring(w, "CTD_ROADBLOCK_1"))
  CTD.state.roadblocks.CTD_ROADBLOCK_1 = { cleared = true }
  w.advance(11)
  T.eq(ring(w, "CTD_ROADBLOCK_1"), nil)
end)

T.test("a build that keeps the zone size as radius instead of zoneRadius still works", function()
  local w = setup()
  for _, o in ipairs(CTD.outposts.list) do o.radius, o.zoneRadius = o.zoneRadius, nil end
  for _, rb in ipairs(CTD.outposts.roadblocks) do rb.zoneRadius, rb.radius = rb.radius, nil end
  w.addUnit("blue", { x = 60500, y = 0 })
  w.advance(11)
  T.ok(ring(w, "CTD_OUTPOST_1"))
end)

local function guessSetup(extra)
  local w = T.fresh()
  w.zones = {
    { name = "CTD_FACTORY_1", point = { x = 0, y = 0 }, radius = 300 },
    { name = "CTD_OUTPOST_1", point = { x = 60000, y = 0 }, radius = 400 },
  }
  for _, zone in ipairs(extra or {}) do w.zones[#w.zones + 1] = zone end
  w.statics.hall = { side = "red", point = { x = 0, y = 0 }, alive = true, typeName = "Shelter" }
  w.statics.hall2 = { side = "red", point = { x = 700, y = 0 }, alive = true, typeName = "Shelter" }
  CTD.outposts.start()
  CTD.factories.start()
  CTD.intel.start()
  return w
end

local function post(w, id, user, text)
  local path = "save/intel_inbox.jsonl"
  local line = CTD.util.toJSON({ id = id, user = user, name = "Chuck", text = text })
  w.files[path] = (w.files[path] or "") .. line .. "\n"
end

local function replies(w)
  local raw = w.files["save/intel_replies.jsonl"] or ""
  local out = {}
  for line in (raw .. "\n"):gmatch("([^\n]*)\n") do
    if line ~= "" then
      local row = CTD.util.fromJSON(line)
      T.ok(row and type(row.text) == "string" and not row.text:find("%d"), "digit in reply: " .. tostring(row and row.text))
      out[#out + 1] = row.text
    end
  end
  return out
end

local function discordMessages(w)
  local n = 0
  for _, m in ipairs(w.messages) do if m.text:find("Discord intel", 1, true) then n = n + 1 end end
  return n
end

T.test("the written grid forms parse as one coordinate", function()
  T.fresh()
  local full = CTD.intel.parseGrid("look at 37S BV 12345 67890 thanks")
  T.eq(full.zone, "37S")
  T.eq(full.digraph, "BV")
  T.eq(full.easting, 12345)
  T.eq(full.northing, 67890)
  local compact = CTD.intel.parseGrid("37SBV1234567890")
  T.eq(compact.easting, 12345)
  T.eq(compact.northing, 67890)
  local eight = CTD.intel.parseGrid("37S BV 1234 6789")
  T.eq(eight.easting, 12340)
  T.eq(eight.northing, 67890)
  local six = CTD.intel.parseGrid("37SBV123678")
  T.eq(six.easting, 12300)
  T.eq(six.northing, 67800)
  local noZone = CTD.intel.parseGrid("BV 12345 67890")
  T.eq(noZone.zone, nil)
  T.eq(noZone.digraph, "BV")
  local decimal = CTD.intel.parseGrid("35.1234, 36.0789")
  T.eq(decimal.kind, "ll")
  T.eq(decimal.lat, 35.1234)
  T.eq(decimal.lon, 36.0789)
  local spaced = CTD.intel.parseGrid("35.1234 36.0789")
  T.eq(spaced.lat, 35.1234)
  local dmm = CTD.intel.parseGrid("N 35 12.345 E 36 07.890")
  T.ok(math.abs(dmm.lat - (35 + 12.345 / 60)) < 1e-9)
  T.ok(math.abs(dmm.lon - (36 + 7.890 / 60)) < 1e-9)
  T.eq(CTD.intel.parseGrid("hello"), nil)
  T.eq(CTD.intel.parseGrid("37S BV 12345 67890 and 36S BV 11111 22222"), nil)
end)

T.test("a grid on a live outpost uses the same square, and a roadblock does not", function()
  local w = guessSetup({ { name = "CTD_ROADBLOCK_1", point = { x = 0, y = 80000 }, radius = 200 } })
  CTD.dcs.pointFromMGRS = function() return { x = 60200, y = 0 } end
  CTD.dcs.pointFromLatLon = function() return nil end
  post(w, "outpost", "user-o", "37S BV 12345 67890")
  w.advance(6)
  local square = w.drawings["intel-exact-CTD_OUTPOST_1"]
  T.ok(square, "outpost square")
  T.eq(square.half, 5)
  T.eq(square.point.x, 60000)
  T.eq(w.drawings["intel-exact-CTD_FACTORY_1"], nil)
  T.eq(w.drawings["intel-exact-CTD_ROADBLOCK_1"], nil)
  T.eq(replies(w)[1], "Marked. The black square stays on the blue map until blue captures that outpost.")
  CTD.dcs.pointFromMGRS = function() return { x = 0, y = 80100 } end
  post(w, "block", "user-r", "37S BV 12345 67890")
  w.advance(6)
  T.eq(w.drawings["intel-exact-CTD_ROADBLOCK_1"], nil)
  T.eq(replies(w)[2], "No factory or outpost there.")
end)

T.test("a grid 400 m from a live factory pinpoints it once", function()
  local w = guessSetup()
  CTD.dcs.pointFromMGRS = function(zone, digraph, easting, northing)
    if zone == "37S" and digraph == "BV" and easting == 12345 and northing == 67890 then return { x = 400, y = 0 } end
    return nil
  end
  CTD.dcs.pointFromLatLon = function() return nil end
  post(w, "near", "user-a", "37S BV 12345 67890")
  w.advance(6)
  local square = w.drawings["intel-exact-CTD_FACTORY_1"]
  T.ok(square, "square drawn")
  T.eq(square.kind, "intelSquare")
  T.eq(square.point.x, 0)
  T.eq(square.point.y, 0)
  T.eq(square.half, 5)
  T.eq(discordMessages(w), 1)
  T.eq(replies(w)[1], "Marked. The black square stays on the blue map until blue captures that factory.")
  T.eq(w.files["save/intel_inbox.jsonl"], "")
end)

T.test("a grid 600 m from a factory and a destroyed factory are not a hit", function()
  local w = guessSetup()
  CTD.dcs.pointFromMGRS = function() return { x = 600, y = 0 } end
  CTD.dcs.pointFromLatLon = function() return nil end
  post(w, "far", "user-b", "37S BV 12345 67890")
  w.advance(6)
  T.eq(w.drawings["intel-exact-CTD_FACTORY_1"], nil)
  T.eq(w.drawings["intel-exact-CTD_OUTPOST_1"], nil)
  T.eq(replies(w)[1], "No factory or outpost there.")
  CTD.state.factories.CTD_FACTORY_1.status = "destroyed"
  CTD.dcs.pointFromMGRS = function() return { x = 100, y = 0 } end
  post(w, "dead", "user-c", "37S BV 12345 67890")
  w.advance(6)
  T.eq(w.drawings["intel-exact-CTD_FACTORY_1"], nil)
  T.eq(replies(w)[2], "No factory or outpost there.")
  T.eq(discordMessages(w), 0)
end)

T.test("a discord square with no ring is drawn again on the next launch", function()
  local w = guessSetup()
  CTD.dcs.pointFromMGRS = function() return { x = 100, y = 0 } end
  CTD.dcs.pointFromLatLon = function() return nil end
  post(w, "first", "user-a", "37S BV 12345 67890")
  w.advance(6)
  T.ok(w.drawings["intel-exact-CTD_FACTORY_1"])
  T.eq(CTD.state.intel and CTD.state.intel.CTD_FACTORY_1, nil)
  w.drawings["intel-exact-CTD_FACTORY_1"] = nil
  CTD.intel.start()
  local square = w.drawings["intel-exact-CTD_FACTORY_1"]
  T.ok(square, "square restored")
  T.eq(square.point.x, 0)
  T.eq(square.point.y, 0)
  T.eq(square.half, 5)
end)

T.test("a discord square outlasts a destroyed building, a restart rebuild, and goes on capture", function()
  local w = guessSetup()
  CTD.dcs.pointFromMGRS = function() return { x = 60100, y = 0 } end
  CTD.dcs.pointFromLatLon = function() return nil end
  post(w, "mark", "user-a", "37S BV 12345 67890")
  w.advance(6)
  T.ok(w.drawings["intel-exact-CTD_OUTPOST_1"], "square drawn")
  CTD.state.outposts.CTD_OUTPOST_1.status = "contested"
  w.advance(11)
  T.ok(w.drawings["intel-exact-CTD_OUTPOST_1"], "square stays while the building is down")
  post(w, "again", "user-b", "37S BV 12345 67890")
  w.advance(6)
  T.eq(replies(w)[2], "That outpost is already marked.")
  CTD.state.outposts.CTD_OUTPOST_1.status = "intact"
  w.drawings["intel-exact-CTD_OUTPOST_1"] = nil
  CTD.intel.start()
  T.ok(w.drawings["intel-exact-CTD_OUTPOST_1"], "square back after a restart rebuilt the outpost")
  CTD.state.outposts.CTD_OUTPOST_1.status = "captured"
  w.advance(11)
  T.eq(w.drawings["intel-exact-CTD_OUTPOST_1"], nil)
  T.eq(CTD.state.intelExact.CTD_OUTPOST_1, nil)
end)

T.test("a second guess on a factory that is already exact does not pinpoint again", function()
  local w = guessSetup()
  CTD.dcs.pointFromMGRS = function() return { x = 100, y = 0 } end
  CTD.dcs.pointFromLatLon = function() return nil end
  post(w, "first", "user-a", "37S BV 12345 67890")
  w.advance(6)
  post(w, "second", "user-b", "37S BV 12345 67890")
  w.advance(6)
  T.eq(discordMessages(w), 1)
  T.eq(replies(w)[2], "That factory is already marked.")
end)

T.test("two factories inside 500 m: the closer one is marked", function()
  local w = guessSetup({ { name = "CTD_FACTORY_2", point = { x = 700, y = 0 }, radius = 300 } })
  CTD.dcs.pointFromMGRS = function() return { x = 400, y = 0 } end
  CTD.dcs.pointFromLatLon = function() return nil end
  post(w, "between", "user-d", "37SBV1234567890")
  w.advance(6)
  T.eq(w.drawings["intel-exact-CTD_FACTORY_2"] ~= nil, true)
  T.eq(w.drawings["intel-exact-CTD_FACTORY_1"], nil)
  T.eq(w.drawings["intel-exact-CTD_FACTORY_2"].point.x, 700)
end)

T.test("the same discord user waits out the cooldown", function()
  local w = guessSetup()
  CTD.dcs.pointFromMGRS = function() return { x = 100, y = 0 } end
  CTD.dcs.pointFromLatLon = function() return nil end
  post(w, "one", "user-a", "37S BV 12345 67890")
  w.advance(6)
  post(w, "two", "user-a", "37S BV 12345 67890")
  w.advance(6)
  T.eq(replies(w)[2], "Wait before the next grid.")
  T.eq(discordMessages(w), 1)
end)

T.test("a message that is not one grid is refused, and a zone-less grid tries 37S then 36S", function()
  local w = guessSetup()
  local calls = {}
  CTD.dcs.pointFromMGRS = function(zone, digraph, easting, northing)
    calls[#calls + 1] = zone
    if zone == "36S" and digraph == "BV" and easting == 12345 then return { x = 200, y = 0 } end
    return nil
  end
  CTD.dcs.pointFromLatLon = function(lat, lon)
    if math.abs(lat - 35.1234) < 1e-9 and math.abs(lon - 36.0789) < 1e-9 then return { x = 90000, y = 0 } end
    return nil
  end
  post(w, "words", "user-e", "send help")
  w.advance(6)
  T.eq(replies(w)[1], "Send one MGRS grid or one latitude and longitude.")
  post(w, "pair", "user-f", "37S BV 12345 67890 and BV 11111 22222")
  w.advance(6)
  T.eq(replies(w)[2], "Send one MGRS grid or one latitude and longitude.")
  post(w, "bare", "user-g", "BV 12345 67890")
  w.advance(6)
  T.eq(calls[1], "37S")
  T.eq(calls[2], "36S")
  T.ok(w.drawings["intel-exact-CTD_FACTORY_1"])
  post(w, "ll", "user-h", "35.1234 36.0789")
  w.advance(6)
  T.eq(replies(w)[4], "No factory or outpost there.")
end)

T.test("the exact square is filled black and the label is one larger line", function()
  T.fresh()
  local rects, texts = {}, {}
  trigger = { action = {
    rectToAll = function(_, _, _, _, color, fill, lineType)
      rects[#rects + 1] = { color = color, fill = fill, lineType = lineType }
    end,
    textToAll = function(_, _, point, color, fill, fontSize, _, text)
      texts[#texts + 1] = { point = point, color = color, fill = fill, fontSize = fontSize, text = text }
    end,
    removeMark = function() end,
  } }
  land = { getHeight = function() return 0 end }
  world = { event = {
    S_EVENT_BIRTH = 1, S_EVENT_DEAD = 2, S_EVENT_UNIT_LOST = 3, S_EVENT_PILOT_DEAD = 4,
    S_EVENT_EJECTION = 5, S_EVENT_CRASH = 6, S_EVENT_PLAYER_LEAVE_UNIT = 7, S_EVENT_KILL = 8,
    S_EVENT_SHOT = 9, S_EVENT_LAND = 10, S_EVENT_MARK_ADDED = 11, S_EVENT_MARK_CHANGE = 12,
    S_EVENT_MARK_REMOVED = 13,
  } }
  dofile("src/ctd/dcs.lua")
  CTD.dcs.drawIntelSquare("intel-exact-CTD_FACTORY_1", "blue", { x = 10, y = 20 }, 5, "Factory 36S VE 99811 10887")
  T.eq(#rects, 1)
  T.eq(rects[1].fill[1], 0)
  T.eq(rects[1].fill[4], 1)
  T.eq(rects[1].color[4], 1)
  T.eq(#texts, 2)
  T.eq(texts[1].fontSize, 8)
  T.eq(texts[1].text, "#")
  T.eq(texts[1].fill[4], 1)
  T.eq(texts[2].fontSize, 16)
  T.eq(texts[2].text, "Factory 36S VE 99811 10887")
end)

T.test("a failing first check does not stop the campaign from starting", function()
  T.fresh()
  CTD.outposts = { list = { { name = "CTD_OUTPOST_X", point = { x = 0, y = 0 } } }, roadblocks = {},
    status = function() error("boom") end }
  CTD.intel.start()
  T.ok(true)
end)
