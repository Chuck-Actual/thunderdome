local function birth(name, typeName, unit)
  CTD.events.dispatch({ id = "birth", playerName = name, initiatorName = unit or (name .. "-unit"), initiatorType = typeName,
    initiatorCoalition = "blue", initiatorCategory = "helicopter" })
end

T.test("attack helicopters lose lives, utility helicopters do not", function()
  T.fresh()
  CTD.lives.start()
  CTD.csar = {}
  birth("Viper", "AH-64D_BLK_II")
  CTD.events.dispatch({ id = "crash", initiatorName = "Viper-unit" })
  T.eq(CTD.lives.remaining("Viper", "AH-64D_BLK_II"), 2)
  CTD.events.dispatch({ id = "pilotDead", initiatorName = "Viper-unit" })
  T.eq(CTD.lives.remaining("Viper", "AH-64D_BLK_II"), 2, "one sortie costs at most one life")

  birth("Viper", "UH-1H", "Huey-1")
  CTD.events.dispatch({ id = "crash", initiatorName = "Huey-1" })
  T.eq(CTD.lives.remaining("Viper", "AH-64D_BLK_II"), 2)
  T.eq(CTD.lives.remaining("Viper", "UH-1H"), 3)
end)

T.test("out of lives: aircraft is removed and the player is told lives return at restart", function()
  local w = T.fresh()
  CTD.lives.start()
  for _ = 1, 3 do CTD.lives.lose("Ghost", "test", "Ka-50") end
  birth("Ghost", "Ka-50")
  T.ok(w.anyMessage("no lives left"))
  T.ok(w.anyMessage("next mission restart"))
  w.advance(11)
  T.eq(w.destroyedUnits[1], "Ghost-unit")
end)

T.test("lives come back after 24 hours", function()
  local w = T.fresh()
  CTD.lives.lose("Ghost", "test", "Ka-50")
  T.eq(CTD.lives.remaining("Ghost", "Ka-50"), 2)
  w.wall = w.wall + 24 * 3600 + 1
  T.eq(CTD.lives.remaining("Ghost", "Ka-50"), 3)
end)

T.test("rescue restores a life", function()
  T.fresh()
  CTD.lives.lose("Ghost", "test", "Ka-50")
  CTD.lives.lose("Ghost", "test", "Ka-50")
  T.eq(CTD.lives.restore("Ghost", 1, "Ka-50"), 1)
  T.eq(CTD.lives.remaining("Ghost", "Ka-50"), 2)
end)

T.test("releasing the slot or disconnecting costs no life, even in the air", function()
  local w = T.fresh()
  CTD.lives.start()
  CTD.csar = {}
  birth("Viper", "AH-64D_BLK_II")
  CTD.events.dispatch({ id = "playerLeave", initiatorName = "Viper-unit", pos = { x = 50000, y = 0, z = 0 }, onGround = false })
  CTD.events.dispatch({ id = "pilotDead", initiatorName = "Viper-unit", pos = { x = 50000, y = 0, z = 0 } })
  T.eq(CTD.lives.remaining("Viper", "AH-64D_BLK_II"), 3, "reslot in the air")
  w.advance(30)
  CTD.events.dispatch({ id = "crash", initiatorName = "Viper-unit" })
  T.eq(CTD.lives.remaining("Viper", "AH-64D_BLK_II"), 3, "the empty aircraft hitting the ground later")

  birth("Viper", "AH-64D_BLK_II", "Viper-2")
  CTD.events.dispatch({ id = "pilotDead", initiatorName = "Viper-2", pos = { x = 50000, y = 0, z = 0 } })
  T.eq(CTD.lives.remaining("Viper", "AH-64D_BLK_II"), 2, "a real death after the window still counts")
end)

T.test("a death at a blue airfield, a FARP, or over water costs no life", function()
  T.fresh()
  CTD.lives.start()
  local places = { [1] = "airfield", [2] = "farp", [3] = "water" }
  CTD.csar = {
    blocked = function(pos) local k = places[pos.x] return (k == "airfield" or k == "farp") and k or nil end,
    onWater = function(pos) return places[pos.x] == "water" end,
  }
  for x = 1, 3 do
    birth("Viper", "AH-64D_BLK_II", "Viper-" .. x)
    CTD.events.dispatch({ id = "crash", initiatorName = "Viper-" .. x, pos = { x = x, y = 0, z = 0 } })
  end
  T.eq(CTD.lives.remaining("Viper", "AH-64D_BLK_II"), 3)
  birth("Viper", "AH-64D_BLK_II", "Viper-4")
  CTD.events.dispatch({ id = "crash", initiatorName = "Viper-4", pos = { x = 4, y = 0, z = 0 } })
  T.eq(CTD.lives.remaining("Viper", "AH-64D_BLK_II"), 2, "out in the field")
end)

T.test("every mission restart gives every player full lives", function()
  T.fresh()
  CTD.lives.lose("Ghost", "test", "Ka-50")
  CTD.lives.lose("Ghost", "test", "Ka-50")
  T.eq(CTD.lives.remaining("Ghost", "Ka-50"), 1)
  CTD.lives.start()
  T.eq(CTD.lives.remaining("Ghost", "Ka-50"), 3)
end)

T.test("friendly fire costs a life and fails weapons until landing at a FARP", function()
  local w = T.fresh()
  CTD.lives.start()
  birth("Oops", "Mi-24P")
  CTD.events.dispatch({ id = "kill", playerName = "Oops", initiatorName = "Oops-unit", initiatorCoalition = "blue",
    targetCoalition = "blue", targetCategory = "ground", targetType = "M1A2" })
  T.eq(CTD.lives.remaining("Oops", "Mi-24P"), 2)
  CTD.events.dispatch({ id = "shot", playerName = "Oops", weapon = "missile-1" })
  w.advance(2)
  T.eq(w.destroyedWeapons[1], "missile-1")
  CTD.events.dispatch({ id = "land", playerName = "Oops", initiatorName = "Oops-unit", place = "FARP Alpha" })
  CTD.events.dispatch({ id = "shot", playerName = "Oops", weapon = "missile-2" })
  w.advance(2)
  T.eq(#w.destroyedWeapons, 1)
end)

T.test("lives are counted per aircraft type and a rescue returns the one it was lost in", function()
  T.fresh()
  CTD.lives.start()
  CTD.lives.lose("Ghost", "test", "Ka-50")
  CTD.lives.lose("Ghost", "test", "Ka-50")
  CTD.lives.lose("Ghost", "test", "AH-64D_BLK_II")
  T.eq(CTD.lives.remaining("Ghost", "Ka-50"), 1)
  T.eq(CTD.lives.remaining("Ghost", "AH-64D_BLK_II"), 2)
  T.eq(CTD.lives.remaining("Ghost", "Mi-24P"), 3)
  T.eq(CTD.lives.restore("Ghost", 1, "AH-64D_BLK_II"), 1)
  T.eq(CTD.lives.remaining("Ghost", "AH-64D_BLK_II"), 3)
  T.eq(CTD.lives.remaining("Ghost", "Ka-50"), 1, "the other aircraft is untouched")
  local rows = CTD.lives.summary("Ghost")
  T.eq(#rows, 1)
  T.eq(rows[1].typeName, "Ka-50")
end)

T.test("killing red units is not friendly fire", function()
  T.fresh()
  CTD.lives.start()
  CTD.events.dispatch({ id = "kill", playerName = "Ace", initiatorName = "a", initiatorCoalition = "blue",
    targetCoalition = "red", targetCategory = "ground" })
  T.eq(CTD.lives.remaining("Ace", "AH-64D_BLK_II"), 3)
end)
