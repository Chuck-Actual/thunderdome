local function birth(name, typeName, unit)
  CTD.events.dispatch({ id = "birth", playerName = name, initiatorName = unit or (name .. "-unit"), initiatorType = typeName,
    initiatorCoalition = "blue", initiatorCategory = "helicopter" })
end

T.test("attack helicopters lose lives, utility helicopters do not", function()
  local w = T.fresh()
  CTD.lives.start()
  birth("Viper", "AH-64D_BLK_II")
  CTD.events.dispatch({ id = "crash", initiatorName = "Viper-unit" })
  w.advance(2)
  T.eq(CTD.lives.remaining("Viper"), 2)
  CTD.events.dispatch({ id = "pilotDead", initiatorName = "Viper-unit" })
  w.advance(2)
  T.eq(CTD.lives.remaining("Viper"), 2, "one sortie costs at most one life")

  birth("Viper", "UH-1H", "Huey-1")
  CTD.events.dispatch({ id = "crash", initiatorName = "Huey-1" })
  w.advance(2)
  T.eq(CTD.lives.remaining("Viper"), 2)
end)

T.test("out of lives: aircraft is removed and the player is told when lives return", function()
  local w = T.fresh()
  CTD.lives.start()
  for _ = 1, 3 do CTD.lives.lose("Ghost", "test") end
  birth("Ghost", "Ka-50")
  T.ok(w.anyMessage("no lives left"))
  w.advance(11)
  T.eq(w.destroyedUnits[1], "Ghost-unit")
end)

T.test("lives come back after 24 hours", function()
  local w = T.fresh()
  CTD.lives.lose("Ghost", "test")
  T.eq(CTD.lives.remaining("Ghost"), 2)
  w.wall = w.wall + 24 * 3600 + 1
  T.eq(CTD.lives.remaining("Ghost"), 3)
end)

T.test("rescue restores a life", function()
  T.fresh()
  CTD.lives.lose("Ghost", "test")
  CTD.lives.lose("Ghost", "test")
  T.eq(CTD.lives.restore("Ghost", 1), 1)
  T.eq(CTD.lives.remaining("Ghost"), 2)
end)

T.test("leaving the aircraft away from a base costs a life and creates a CSAR", function()
  local w = T.fresh()
  CTD.lives.start()
  local stranded = {}
  CTD.csar = { spawnStranded = function(pos, player) table.insert(stranded, player) end }
  CTD.logistics.register("CTD_FARP_ALPHA", { x = 0, y = 0 })

  birth("Viper", "AH-64D_BLK_II")
  CTD.events.dispatch({ id = "playerLeave", initiatorName = "Viper-unit", pos = { x = 100, y = 0, z = 100 }, onGround = true })
  T.eq(CTD.lives.remaining("Viper"), 3, "landed at FARP: no penalty")

  birth("Viper", "AH-64D_BLK_II")
  CTD.events.dispatch({ id = "playerLeave", initiatorName = "Viper-unit", pos = { x = 50000, y = 0, z = 0 }, onGround = false })
  T.eq(CTD.lives.remaining("Viper"), 2)
  T.eq(stranded[1], "Viper")
end)

T.test("reslot and disconnect do not cost a life or leave a CSAR", function()
  local w = T.fresh()
  CTD.lives.start()
  local stranded = {}
  CTD.csar = { spawnStranded = function(pos, player) table.insert(stranded, player) end, dropRecent = function() return 0 end }

  birth("Viper", "AH-64D_BLK_II")
  CTD.lives.excuse("Viper", "reslot")
  CTD.events.dispatch({ id = "playerLeave", initiatorName = "Viper-unit", pos = { x = 50000, y = 0, z = 0 }, onGround = false })
  T.eq(CTD.lives.remaining("Viper"), 3, "reslot")
  T.eq(#stranded, 0, "reslot leaves no pilot")

  birth("Viper", "AH-64D_BLK_II", "Viper-2")
  CTD.events.dispatch({ id = "crash", initiatorName = "Viper-2" })
  CTD.lives.excuse("Viper", "disconnect")
  w.advance(2)
  T.eq(CTD.lives.remaining("Viper"), 3, "disconnect after the crash event")
end)

T.test("a crash in the water does not cost a life", function()
  local w = T.fresh()
  CTD.lives.start()
  CTD.csar = { onWater = function() return true end, dropRecent = function() return 0 end }
  birth("Viper", "AH-64D_BLK_II")
  CTD.events.dispatch({ id = "crash", initiatorName = "Viper-unit", pos = { x = 1, y = 0, z = 1 } })
  w.advance(2)
  T.eq(CTD.lives.remaining("Viper"), 3)
end)

T.test("friendly fire costs a life and fails weapons until landing at a FARP", function()
  local w = T.fresh()
  CTD.lives.start()
  birth("Oops", "Mi-24P")
  CTD.events.dispatch({ id = "kill", playerName = "Oops", initiatorName = "Oops-unit", initiatorCoalition = "blue",
    targetCoalition = "blue", targetCategory = "ground", targetType = "M1A2" })
  T.eq(CTD.lives.remaining("Oops"), 2)
  CTD.events.dispatch({ id = "shot", playerName = "Oops", weapon = "missile-1" })
  w.advance(2)
  T.eq(w.destroyedWeapons[1], "missile-1")
  CTD.events.dispatch({ id = "land", playerName = "Oops", initiatorName = "Oops-unit", place = "FARP Alpha" })
  CTD.events.dispatch({ id = "shot", playerName = "Oops", weapon = "missile-2" })
  w.advance(2)
  T.eq(#w.destroyedWeapons, 1)
end)

T.test("killing red units is not friendly fire", function()
  T.fresh()
  CTD.lives.start()
  CTD.events.dispatch({ id = "kill", playerName = "Ace", initiatorName = "a", initiatorCoalition = "blue",
    targetCoalition = "red", targetCategory = "ground" })
  T.eq(CTD.lives.remaining("Ace"), 3)
end)
