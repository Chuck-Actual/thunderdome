T.test("parses marker commands", function()
  T.fresh()
  local p = CTD.markers.parse
  T.eq(p("-illumination").cmd, "illumination")
  T.eq(p("  -WPZONE ").cmd, "wpzone")
  T.eq(p("-farp?").cmd, "farp?")
  T.eq(p("-extract").cmd, "extract")
  T.eq(p("-look").cmd, "look")
  local s = p("-smoke,green")
  T.eq(s.cmd, "smoke")
  T.eq(s.color, "green")
  T.eq(p("-smoke,purple").cmd, "invalid")
  T.eq(p("SA-15 here"), nil)
  T.eq(p(nil), nil)
end)

T.test("smoke requires the player within 15 km", function()
  local w = T.fresh()
  CTD.markers.handle({ text = "-smoke,red", pos = { x = 0, y = 0, z = 0 }, initiatorName = "u1", initiatorPos = { x = 20000, y = 0, z = 0 } })
  T.eq(#w.smokes, 0)
  T.ok(w.anyMessage("within 15 km"))
  CTD.markers.handle({ text = "-smoke,red", pos = { x = 0, y = 0, z = 0 }, initiatorName = "u1", initiatorPos = { x = 5000, y = 0, z = 0 } })
  T.eq(#w.smokes, 1)
  T.eq(w.smokes[1].color, 1)
end)

T.test("illumination drops several bursts over time", function()
  local w = T.fresh()
  CTD.markers.handle({ text = "-illumination", pos = { x = 0, y = 0, z = 0 } })
  T.eq(#w.illuminations, 1)
  w.advance(CTD.config.markers.illuminationSpacing * 10)
  T.eq(#w.illuminations, CTD.config.markers.illuminationBursts)
end)

T.test("wpzone is found within 1 NM and removed with the mark", function()
  T.fresh()
  CTD.markers.handle({ text = "-wpzone", pos = { x = 1000, y = 0, z = 1000 }, markId = 7 })
  local wp = CTD.markers.wpzoneFor({ x = 1500, y = 1500 })
  T.ok(wp ~= nil, "wpzone should be found")
  T.eq(wp.x, 1000)
  T.eq(CTD.markers.wpzoneFor({ x = 9000, y = 9000 }), nil)
  CTD.markers.onRemoved({ markId = 7 })
  T.eq(CTD.markers.wpzoneFor({ x = 1500, y = 1500 }), nil)
end)

T.test("a blue -look mark points from the nearest blue field toward the mark", function()
  local w = T.fresh()
  w.airbases = {
    { name = "Paphos", point = { x = 0, y = 0 }, kind = "airdrome", coalition = "blue", logistics = true },
    { name = "Akrotiri", point = { x = 80000, y = 40000 }, kind = "airdrome", coalition = "blue", logistics = true },
  }
  CTD.state.farps["FARP Near"] = { name = "FARP Near", label = "Near", x = 3000, y = 1000 }
  CTD.markers.handle({
    text = "-look", pos = { x = 0, y = 0, z = 20000 }, markId = 4, coalition = "blue",
    initiatorName = "Apache", initiatorPos = { x = 500, y = 0, z = 200 },
  })
  local arrow = w.drawings["look-4"]
  T.eq(arrow.side, "blue")
  T.eq(arrow.from.x, 0)
  T.eq(arrow.from.y, 0)
  T.eq(arrow.to.y, 20000)
  T.eq(arrow.text, "Look east")
  T.ok(w.anyMessage("Look east from Paphos"))
  CTD.markers.handle({ text = "noted", pos = { x = 0, y = 0, z = 20000 }, markId = 4, coalition = "blue" })
  T.eq(w.drawings["look-4"], nil)
end)

T.test("deleting the mark takes the arrow down, and red cannot set one", function()
  local w = T.fresh()
  w.airbases = { { name = "Paphos", point = { x = 0, y = 0 }, kind = "airdrome", coalition = "blue", logistics = true } }
  CTD.markers.handle({
    text = "-look", pos = { x = 10000, y = 0, z = 10000 }, markId = 9, coalition = "blue", initiatorPos = { x = 0, y = 0, z = 0 },
  })
  T.eq(w.drawings["look-9"].text, "Look northeast")
  CTD.markers.onRemoved({ markId = 9 })
  T.eq(w.drawings["look-9"], nil)
  CTD.markers.handle({
    text = "-look", pos = { x = 10000, y = 0, z = 0 }, markId = 10, coalition = "red",
    initiatorName = "Red", initiatorPos = { x = 0, y = 0, z = 0 },
  })
  T.eq(w.drawings["look-10"], nil)
  T.ok(w.anyMessage("Only blue"))
end)

T.test("a mark on the airfield itself draws no arrow", function()
  local w = T.fresh()
  w.airbases = { { name = "Paphos", point = { x = 0, y = 0 }, kind = "airdrome", coalition = "blue", logistics = true } }
  CTD.markers.handle({
    text = "-look", pos = { x = 100, y = 0, z = 100 }, markId = 3, coalition = "blue", initiatorPos = { x = 0, y = 0, z = 0 },
  })
  T.eq(w.drawings["look-3"], nil)
  T.ok(w.anyMessage("farther out"))
end)

T.test("-farp? shows circles then clears them, and is rate limited", function()
  local w = T.fresh()
  CTD.logistics.register("CTD_FARP_ALPHA", { x = 0, y = 0 })
  CTD.markers.handle({ text = "-farp?", pos = { x = 0, y = 0, z = 0 } })
  T.ok(w.drawings["farp?-CTD_FARP_ALPHA"] ~= nil, "circle drawn")
  T.eq(w.drawings["farp?-CTD_FARP_ALPHA"].radius, CTD.config.farp.minSeparation)
  CTD.markers.handle({ text = "-farp?", pos = { x = 0, y = 0, z = 0 } })
  T.ok(w.anyMessage("already displayed"))
  w.advance(61)
  T.eq(w.drawings["farp?-CTD_FARP_ALPHA"], nil)
end)
