-- The FARP warehouse the owner confirmed in DCS. These fail when another change moves a count,
-- stocks fuel or air-to-ground from the shelf, or stops saving a player pad.

T.test("FARP warehouse contract: 10000 of everything except fuel and air-to-ground, helicopters at 999", function()
  T.fresh()
  local miz = dofile("src/ctd/miz.lua")
  T.eq(miz.FARP_STOCK, 10000)
  T.eq(CTD.config.farp.airframes, 999)
  local categories = { "shells", "gunmounts", "nurs", "containers", "adapters", "missiles", "bombs", "torpedoes", "droptanks" }
  for _, category in ipairs(categories) do
    T.eq(CTD.config.farp.supply[category], miz.FARP_STOCK, category .. " matches the file stock")
  end

  local entry = miz.normalizeFarp({
    unlimitedMunitions = true,
    weapons = {
      { wsType = { 4, 4, 8, 1 }, initialAmount = 100 },
      { wsType = { 4, 4, 7, 1 }, initialAmount = 100 },
    },
    aircrafts = {
      helicopters = { ["UH-1H"] = { unlimited = true, initialAmount = 1 } },
      planes = { ["F-16C_50"] = { unlimited = true, initialAmount = 100 } },
    },
  }, nil, { fuelKg = 2000, airframes = CTD.config.farp.airframes })
  T.eq(entry.unlimitedMunitions, false)
  T.eq(entry.unlimitedAircrafts, false)
  T.eq(entry.unlimitedFuel, false)
  T.eq(entry.jet_fuel.InitFuel, 2)
  local byKind = {}
  for _, w in ipairs(entry.weapons) do byKind[w.wsType[3]] = w.initialAmount end
  T.eq(byKind[8], 0, "air-to-ground stays at the saved amount, which a fresh layout writes as 0")
  T.eq(byKind[7], miz.FARP_STOCK)
  T.eq(entry.aircrafts.helicopters["UH-1H"].initialAmount, 999)
  T.eq(entry.aircrafts.helicopters["UH-1H"].unlimited, false)
  T.eq(entry.aircrafts.planes["F-16C_50"].initialAmount, 0)
  T.eq(entry.aircrafts.planes["F-16C_50"].unlimited, false)

  T.ok(CTD.logistics.keepHauledWeapon("weapons.missiles.AGM_114K"))
  T.ok(CTD.logistics.keepHauledWeapon("weapons.missiles.AGR_20A"), "APKWS is limited")
  T.eq(CTD.logistics.farpSupplyCount("missiles", "weapons.missiles.AGM_114K"), nil)
  T.eq(CTD.logistics.farpSupplyCount("missiles", "weapons.missiles.AIM_9X"), miz.FARP_STOCK)
  T.eq(CTD.logistics.farpSupplyCount("bombs", "weapons.bombs.Mk_82"), miz.FARP_STOCK)
  T.eq(CTD.logistics.farpSupplyCount("torpedoes", "weapons.torpedoes.MK46"), miz.FARP_STOCK)
end)

T.test("FARP warehouse contract: a player pad is saved by its record, and a retired or editor name is not", function()
  T.fresh()
  CTD.state.farps["FARP DAGGER"] = { name = "FARP DAGGER", built = true }
  CTD.state.farps["FARP DAGGER Tent"] = { name = "FARP DAGGER Tent", editor = true, built = true }
  CTD.state.farps["LC Bassel"] = { name = "LC Bassel", lc = true, built = true }
  CTD.state.farps["FARP GHOST"] = { name = "FARP GHOST", built = true, pending = true }
  CTD.state.retiredPads = { ["FARP OLD"] = true }
  CTD.dcs.farpPads = function() return { "FARP OLD" } end
  T.eq(table.concat(CTD.logistics.limitedPads(), ","), "FARP DAGGER")
end)
