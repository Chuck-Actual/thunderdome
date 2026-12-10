local T = _G.T

local function tank(w, name, side, rounds)
  w.groups[name] = {
    side = side, kind = "ground", alive = 1, pos = { x = 1000, y = 2000 },
    units = {
      { name = name, type = "T-72B", point = { x = 1000, y = 2000 }, heading = 90, rounds = rounds, alive = true },
    },
  }
  return w.groups[name].units[1]
end

local function trucks(w)
  local n = 0
  for _, g in pairs(w.groups) do
    if g.kind == "rearm" and g.alive > 0 then n = n + 1 end
  end
  return n
end

T.test("a red unit out of one weapon gets an ammo truck after 2 minutes and is not rebuilt", function()
  local w = T.fresh()
  local u = tank(w, "Tank", "red", { shell = 40, mg = 2000 })
  CTD.rearm.tick()
  u.rounds = { shell = 0, mg = 1500 }
  CTD.rearm.tick()
  T.eq(trucks(w), 0, "the wait starts at winchester")
  w.t = 119
  CTD.rearm.tick()
  T.eq(trucks(w), 0)
  w.t = 120
  CTD.rearm.tick()
  T.eq(trucks(w), 1, "a truck is placed")
  T.eq(w.groups["Tank"].alive, 1, "the tank is the same unit")
  T.eq(u.alive, true)
  local truck = w.groups["CTD Rearm 001"]
  T.eq(truck.template, "Ural-375")
  T.eq(truck.side, "red")
  T.eq(truck.hidden, true)
  local d = CTD.util.distance(truck.pos, u.point)
  T.ok(d >= 20 and d <= 70, "truck beside the unit " .. d)
  T.ok(CTD.world.excluded("CTD Rearm 001"), "the truck is not saved")
  u.rounds = { shell = 40, mg = 2000 }
  w.t = 130
  CTD.rearm.tick()
  T.eq(truck.alive, 1, "the truck stays long enough for DCS to reload")
  w.t = 300
  CTD.rearm.tick()
  T.eq(truck.alive, 0, "the truck leaves once the unit is full")
end)

T.test("a unit that has fired but still has every weapon is not rearmed", function()
  local w = T.fresh()
  local u = tank(w, "Tank", "red", { shell = 40 })
  CTD.rearm.tick()
  u.rounds = { shell = 3 }
  CTD.rearm.tick()
  w.t = 600
  CTD.rearm.tick()
  T.eq(trucks(w), 0)
end)

T.test("a blue unit, an unarmed truck, and a hidden template get no rearm truck", function()
  local w = T.fresh()
  local blue = tank(w, "Blue", "blue", { shell = 40 })
  local ural = tank(w, "Ural", "red", nil)
  local tpl = tank(w, "CTD_TPL_RED_ARMOR", "red", { shell = 40 })
  CTD.rearm.tick()
  blue.rounds, tpl.rounds = {}, {}
  CTD.rearm.tick()
  w.t = 300
  CTD.rearm.tick()
  T.eq(trucks(w), 0)
  T.eq(ural.alive, true)
end)

T.test("a truck that never fills the unit leaves after its time, and the wait starts again", function()
  local w = T.fresh()
  local u = tank(w, "Tank", "red", { shell = 40 })
  CTD.rearm.tick()
  u.rounds = {}
  CTD.rearm.tick()
  w.t = 120
  CTD.rearm.tick()
  T.eq(trucks(w), 1)
  w.t = 720
  CTD.rearm.tick()
  T.eq(trucks(w), 0, "gone after truckSeconds")
  w.t = 730
  CTD.rearm.tick()
  w.t = 850
  CTD.rearm.tick()
  T.eq(trucks(w), 1, "a new truck after another 2 minutes")
end)

T.test("two dry units close together share one truck", function()
  local w = T.fresh()
  local a = tank(w, "A", "red", { shell = 40 })
  local b = tank(w, "B", "red", { shell = 40 })
  b.point = { x = 1050, y = 2000 }
  CTD.rearm.tick()
  a.rounds, b.rounds = {}, {}
  CTD.rearm.tick()
  w.t = 120
  CTD.rearm.tick()
  T.eq(trucks(w), 1)
  a.rounds = { shell = 40 }
  w.t = 300
  CTD.rearm.tick()
  T.eq(trucks(w), 1, "the truck stays for the unit still dry")
  b.rounds = { shell = 40 }
  w.t = 310
  CTD.rearm.tick()
  T.eq(trucks(w), 0)
end)

T.test("the truck is never placed within 60 m of a FARP pad", function()
  local w = T.fresh()
  local u = tank(w, "Tank", "red", { shell = 40 })
  w.airbasePads["Red FARP 1"] = { point = { x = 970, y = 2000 }, side = "red" }
  CTD.rearm.tick()
  u.rounds = {}
  CTD.rearm.tick()
  w.t = 120
  CTD.rearm.tick()
  local truck = w.groups["CTD Rearm 001"]
  T.ok(truck ~= nil)
  T.ok(CTD.util.distance(truck.pos, { x = 970, y = 2000 }) >= 60)
end)

T.test("a rearm truck does not count as red for a capture circle", function()
  local w = T.fresh()
  CTD.dcs.spawnRearmTruck("CTD Rearm 001", "Ural-375", { x = 0, y = 0 }, 0)
  T.eq(#CTD.dcs.groundUnitsInRadius("red", { x = 0, y = 0 }, 500), 0)
end)

T.test("a launcher whose ammo count never drops is winchester from its own shot", function()
  local w = T.fresh()
  local u = tank(w, "Rail", "red", { ["5V28"] = 1 })
  u.type = "S-200_Launcher"
  CTD.rearm.tick()
  CTD.rearm.onShot({ initiatorName = "Rail", groupName = "Rail", initiatorCoalition = "red",
    initiatorCategory = "ground", weaponType = "5V28", weaponDisplay = "5V28 (SA-5 Gammon)" })
  CTD.rearm.tick()
  w.t = 120
  CTD.rearm.tick()
  T.eq(trucks(w), 1, "truck after 2 minutes although getAmmo still shows the missile")
  w.t = 300
  CTD.rearm.tick()
  T.eq(trucks(w), 0, "the truck leaves after the reload time")
  w.t = 500
  CTD.rearm.tick()
  T.eq(trucks(w), 0, "the shot count was cleared by the refill")
end)

T.test("a unit with several rounds of a weapon is not winchester until it fires them all", function()
  local w = T.fresh()
  tank(w, "Tor", "red", { ["9M330"] = 8 })
  CTD.rearm.tick()
  local shot = { initiatorName = "Tor", groupName = "Tor", initiatorCoalition = "red", initiatorCategory = "ground", weaponType = "9M330" }
  for _ = 1, 7 do CTD.rearm.onShot(shot) end
  CTD.rearm.tick()
  w.t = 300
  CTD.rearm.tick()
  T.eq(trucks(w), 0, "one left")
  CTD.rearm.onShot(shot)
  CTD.rearm.tick()
  w.t = 420
  CTD.rearm.tick()
  T.eq(trucks(w), 1)
end)

T.test("a unit DCS gives no ammo table for is rearmed after it fires", function()
  local w = T.fresh()
  tank(w, "Odd", "red", nil)
  CTD.rearm.tick()
  CTD.rearm.onShot({ initiatorName = "Odd", groupName = "Odd", initiatorCoalition = "red", initiatorCategory = "ground", weaponType = "x" })
  CTD.rearm.tick()
  w.t = 120
  CTD.rearm.tick()
  T.eq(trucks(w), 1)
end)

T.test("a blue shot is ignored", function()
  local w = T.fresh()
  tank(w, "Blue", "blue", { shell = 1 })
  CTD.rearm.onShot({ initiatorName = "Blue", initiatorCoalition = "blue", initiatorCategory = "ground", weaponType = "shell" })
  CTD.rearm.tick()
  w.t = 300
  CTD.rearm.tick()
  T.eq(trucks(w), 0)
end)
