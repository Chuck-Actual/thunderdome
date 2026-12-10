local T = _G.T

local function tank(w, name, side, rounds)
  local full = nil
  if rounds then
    full = {}
    for k, v in pairs(rounds) do full[k] = v end
  end
  w.groups[name] = {
    side = side, kind = "ground", alive = 1, pos = { x = 1000, y = 2000 },
    units = {
      { name = name, type = "T-72B", point = { x = 1000, y = 2000 }, heading = 90, rounds = rounds, full = full, alive = true },
    },
  }
  return w.groups[name].units[1]
end

local function shot(name, group, weaponType, weapon)
  CTD.rearm.onShot({ initiatorName = name, groupName = group or name, initiatorCoalition = "red",
    initiatorCategory = "ground", weaponType = weaponType, weapon = weapon })
end

T.test("a red unit out of one weapon is refilled in place after 30 minutes", function()
  local w = T.fresh()
  local wait = CTD.config.redRearm.seconds
  local u = tank(w, "Tank", "red", { shell = 40, mg = 2000 })
  CTD.rearm.tick()
  u.rounds = { shell = 0, mg = 1500 }
  CTD.rearm.tick()
  T.eq(w.refills.Tank, nil, "the wait starts at winchester")
  w.t = wait - 1
  CTD.rearm.tick()
  T.eq(w.refills.Tank, nil)
  w.t = wait
  CTD.rearm.tick()
  T.eq(w.refills.Tank, 1, "put back full")
  T.eq(u.rounds.shell, 40)
  w.t = wait + 400
  CTD.rearm.tick()
  T.eq(w.refills.Tank, 1, "full again, so nothing more")
end)

T.test("a unit that has fired but still has every weapon is not refilled", function()
  local w = T.fresh()
  local u = tank(w, "Tank", "red", { shell = 40 })
  CTD.rearm.tick()
  u.rounds = { shell = 3 }
  CTD.rearm.tick()
  w.t = 600
  CTD.rearm.tick()
  T.eq(w.refills.Tank, nil)
end)

T.test("blue is never refilled", function()
  local w = T.fresh()
  local u = tank(w, "Blue", "blue", { shell = 40 })
  CTD.rearm.tick()
  u.rounds = { shell = 0 }
  CTD.rearm.onShot({ initiatorName = "Blue", initiatorCoalition = "blue", initiatorCategory = "ground", weaponType = "shell" })
  w.t = CTD.config.redRearm.seconds + 60
  CTD.rearm.tick()
  T.eq(w.refills.Blue, nil)
end)

T.test("a launcher whose ammo count never drops is winchester from its own shot", function()
  local w = T.fresh()
  local u = tank(w, "Rail", "red", { SA5V28 = 1 })
  u.type = "S-200_Launcher"
  CTD.rearm.tick()
  shot("Rail", nil, "SA5V28")
  CTD.rearm.tick()
  w.t = CTD.config.redRearm.seconds
  CTD.rearm.tick()
  T.eq(w.refills.Rail, 1, "refilled although getAmmo still shows the missile")
  w.t = CTD.config.redRearm.seconds + 500
  CTD.rearm.tick()
  T.eq(w.refills.Rail, 1, "the shot count was cleared by the refill")
end)

T.test("a unit with several rounds is not winchester until it fires them all", function()
  local w = T.fresh()
  local wait = CTD.config.redRearm.seconds
  tank(w, "Tor", "red", { SA9M330 = 8 })
  CTD.rearm.tick()
  for _ = 1, 7 do shot("Tor", nil, "SA9M330") end
  CTD.rearm.tick()
  w.t = wait + 60
  CTD.rearm.tick()
  T.eq(w.refills.Tor, nil, "one left")
  shot("Tor", nil, "SA9M330")
  CTD.rearm.tick()
  w.t = w.t + wait
  CTD.rearm.tick()
  T.eq(w.refills.Tor, 1)
end)

T.test("a unit DCS gives no ammo table for is refilled after it fires", function()
  local w = T.fresh()
  tank(w, "Odd", "red", nil)
  CTD.rearm.tick()
  shot("Odd", nil, "x")
  CTD.rearm.tick()
  w.t = CTD.config.redRearm.seconds
  CTD.rearm.tick()
  T.eq(w.refills.Odd, 1)
end)

T.test("a group waits while its missile is in the air, but not forever", function()
  local w = T.fresh()
  local wait = CTD.config.redRearm.seconds
  local cap = CTD.config.redRearm.inFlightSeconds
  tank(w, "Rail", "red", { SA5V28 = 1 })
  CTD.rearm.tick()
  local missile = { flying = true }
  shot("Rail", nil, "SA5V28", missile)
  CTD.rearm.tick()
  w.t = wait + 10
  CTD.rearm.tick()
  T.eq(w.refills.Rail, nil, "missile still guiding")
  missile.flying = false
  w.t = wait + 20
  CTD.rearm.tick()
  T.eq(w.refills.Rail, 1)
  shot("Rail", nil, "SA5V28", { flying = true })
  CTD.rearm.tick()
  w.t = w.t + wait + cap
  CTD.rearm.tick()
  T.eq(w.refills.Rail, 2, "refilled after the cap even if the weapon never reports gone")
end)

T.test("one refill covers every dry unit in the group, and a dead unit stays dead", function()
  local w = T.fresh()
  w.groups.Pair = {
    side = "red", kind = "ground", alive = 2, pos = { x = 0, y = 0 },
    units = {
      { name = "Pair-1", type = "T-72B", point = { x = 0, y = 0 }, rounds = { shell = 40 }, full = { shell = 40 }, alive = true },
      { name = "Pair-2", type = "T-72B", point = { x = 50, y = 0 }, rounds = { shell = 40 }, full = { shell = 40 }, alive = true },
      { name = "Pair-3", type = "T-72B", point = { x = 90, y = 0 }, rounds = { shell = 40 }, full = { shell = 40 }, alive = false },
    },
  }
  CTD.rearm.tick()
  w.groups.Pair.units[1].rounds = { shell = 0 }
  w.groups.Pair.units[2].rounds = { shell = 0 }
  CTD.rearm.tick()
  w.t = CTD.config.redRearm.seconds
  CTD.rearm.tick()
  T.eq(w.refills.Pair, 1, "one respawn for the group")
  T.eq(w.groups.Pair.units[2].rounds.shell, 40)
  T.eq(w.groups.Pair.units[3].alive, false, "the dead tank is not brought back")
end)

T.test("hidden templates and prisoners are left alone", function()
  local w = T.fresh()
  local u = tank(w, "CTD_TPL_Tank", "red", { shell = 40 })
  local p = tank(w, "CTD Prisoner 001", "red", { shell = 1 })
  CTD.rearm.tick()
  u.rounds = { shell = 0 }
  p.rounds = { shell = 0 }
  w.t = CTD.config.redRearm.seconds + 60
  CTD.rearm.tick()
  T.eq(w.refills["CTD_TPL_Tank"], nil)
  T.eq(w.refills["CTD Prisoner 001"], nil)
end)
