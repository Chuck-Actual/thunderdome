T.test("a unit outside the drawn circle is outside even when it sits in the search square", function()
  T.fresh()
  local radius = 1.5 * 1852
  local center = { x = 0, y = 0 }
  local gap = 0.4 * 1609.344
  local out = (radius + gap) / math.sqrt(2)
  T.ok(out < radius, "still inside the square DCS searches")
  T.ok(CTD.util.distance(center, { x = out, y = out }) > radius, "outside the circle on the map")
  T.ok(CTD.util.distance(center, { x = radius, y = 0 }) <= radius)
end)

T.test("serialize round-trips nested tables", function()
  T.fresh()
  local u = CTD.util
  local data = { a = 1, b = "two \"quoted\"", list = { 1, 2, 3 }, nested = { ["key with space"] = true, x = 1.5 } }
  local back = u.deserialize(u.serialize(data))
  T.eq(back.a, 1)
  T.eq(back.b, "two \"quoted\"")
  T.eq(#back.list, 3)
  T.eq(back.nested["key with space"], true)
  T.eq(back.nested.x, 1.5)
end)

T.test("deserialize rejects code", function()
  T.fresh()
  local result = CTD.util.deserialize("os.exit(1)")
  T.eq(result, nil)
end)

T.test("toJSON encodes arrays, objects and escapes", function()
  T.fresh()
  local json = CTD.util.toJSON({ list = { 1, 2 }, empty = {}, s = "a\"b\n", flag = false })
  T.eq(json, '{"empty":[],"flag":false,"list":[1,2],"s":"a\\"b\\n"}')
end)

T.test("config overrides merge into nested tables", function()
  CTD = nil
  CTD_CONFIG_OVERRIDES = { lives = { max = 5 }, campaignName = "Test" }
  dofile("src/ctd/util.lua")
  dofile("src/ctd/config.lua")
  T.eq(CTD.config.lives.max, 5)
  T.eq(CTD.config.lives.restoreAfter, 24 * 3600)
  T.eq(CTD.config.campaignName, "Test")
  CTD_CONFIG_OVERRIDES = nil
end)

T.test("persistence saves and loads campaign state", function()
  local w = T.fresh()
  CTD.state.factories.F1 = { status = "captured" }
  CTD.persistence.save()
  CTD.state.factories = {}
  T.ok(CTD.persistence.load(), "load should succeed")
  T.eq(CTD.state.factories.F1.status, "captured")
  T.eq(CTD.state.stats.restarts, 1)
end)
