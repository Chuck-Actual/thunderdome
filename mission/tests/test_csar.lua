-- CSAR block around FARPs and airfields. A crash on a pad must not leave a downed pilot there.
local w = T.fresh()
dofile("src/ctd/csar.lua")

local function place()
  CTD.state.farps = {
    COPPERHEAD = { name = "COPPERHEAD", x = 0, y = 0, loadPoints = { { x = 70, y = 0 } } },
  }
  w.airbases = {
    { name = "Bassel Al-Assad", point = { x = 10000, y = 0 }, kind = "airdrome", coalition = "blue", logistics = true },
    { name = "Enemy", point = { x = 0, y = 20000 }, kind = "airdrome", coalition = "red", logistics = true },
    { name = "Deck", point = { x = 0, y = 5000 }, kind = "ship", coalition = "blue", logistics = false },
  }
end

T.test("a pad and an airfield are blocked, the field beyond them is open", function()
  place()
  T.eq(CTD.csar.blocked({ x = 100, y = 0 }), "farp", "on the pad")
  T.eq(CTD.csar.blocked({ x = 350, y = 0 }), "farp", "inside 400 m of the tent")
  T.eq(CTD.csar.blocked({ x = 900, y = 0 }), nil, "outside the FARP block")
  T.eq(CTD.csar.blocked({ x = 11000, y = 0 }), "airfield", "on the airfield")
  T.eq(CTD.csar.blocked({ x = 13000, y = 0 }), nil, "past the airfield block")
  T.eq(CTD.csar.blocked({ x = 0, y = 20000 }), nil, "a red airfield stays a real CSAR")
  T.eq(CTD.csar.blocked({ x = 0, y = 5200 }), "farp", "a ship deck")
end)

T.test("pilots already on a pad are deleted and one in the field stays", function()
  place()
  local destroyed = {}
  local inst = {
    downedPilots = {
      { name = "CTD Pilot 1", alive = true, rhPos = { x = 20, y = 10 }, group = { Destroy = function() destroyed[#destroyed + 1] = "group" end } },
      { name = "CTD Pilot 2", alive = true, rhPos = { x = 4000, y = 4000 } },
    },
    _RemoveNameFromDownedPilots = function(_, name) destroyed[#destroyed + 1] = name end,
  }
  CTD.csar.instance = inst
  w.groups["Downed Pilot-9"] = { alive = 1, pos = { x = 80, y = 0 } }
  CTD.dcs.groundRoster = function()
    return { { name = "Downed Pilot-9", x = 80, y = 0 }, { name = "CTD_TPL_DOWNED_PILOT", x = 0, y = 0 } }
  end
  T.eq(CTD.csar.clearBlocked(), 2, "pad record plus the saved group")
  T.eq(inst.downedPilots[1].alive, false, "pad pilot is dead")
  T.eq(inst.downedPilots[2].alive, true, "field pilot stays")
  T.eq(w.groups["Downed Pilot-9"].alive, 0, "saved pilot group is destroyed")
  T.eq(CTD.world.excluded("CTD Pilot 4"), true, "pilot names stay out of the mission file")
  T.eq(CTD.world.excluded("Downed Pilot-9"), true, "moose pilot names stay out of the mission file")
  T.eq(CTD.world.excluded("CTD_TPL_DOWNED_PILOT"), true, "the template stays in the mission")
end)

T.test("entering a helicopter again rebuilds the CSAR menu", function()
  place()
  EVENTS = { PlayerEnterAircraft = 42, PilotDead = 9, Ejection = 10, Dead = 8, Crash = 11 }
  local built = 0
  MENU_GROUP = { New = function(_, _, text) if text == "CSAR" then built = built + 1 end return {} end }
  MENU_GROUP_COMMAND = { New = function() return {} end }
  local reset = {}
  CTD.dcs.resetGroupMenu = function(group, root) reset[#reset + 1] = group:GetName() .. ":" .. root end
  local heli = {
    GetName = function() return "UH-1" end,
    GetFirstUnitAlive = function()
      return {
        IsAlive = function() return true end,
        IsPlayer = function() return true end,
        GetName = function() return "UH-1-1" end,
        GetTypeName = function() return "UH-1H" end,
      }
    end,
  }
  local inst = {
    addedTo = { ["UH-1"] = true },
    downedPilots = {},
    AircraftType = {},
    allheligroupset = { GetSetObjects = function() return { heli } end },
    ScheduleOnce = function() end,
  }
  inst._EventHandler = function(self) self:_AddMedevacMenuItem() end
  CTD.csar.installHooks(inst)
  inst:_AddMedevacMenuItem()
  T.eq(built, 0, "a menu already built is left alone")
  inst:_EventHandler({ id = EVENTS.PlayerEnterAircraft, IniGroup = heli, IniPlayerName = "Hill" })
  T.eq(reset[1], "UH-1:CSAR")
  T.eq(built, 1)
  T.eq(inst.addedTo["UH-1"], true)
  MENU_GROUP = nil
  MENU_GROUP_COMMAND = nil
end)

T.test("a crash on the pad does not call the MOOSE spawn", function()
  place()
  EVENTS = { PilotDead = 9, Ejection = 10, Dead = 8, Crash = 11 }
  local calls = 0
  local added = 0
  local inst = {
    downedPilots = {},
    csarUnits = {},
    addedTo = {},
    inTransitGroups = {},
    ScheduleOnce = function() end,
    _EventHandler = function() calls = calls + 1 end,
    _DisplayToAllSAR = function() end,
    _AddCsar = function() added = added + 1 end,
  }
  CTD.csar.installHooks(inst)
  CTD.csar.instance = inst
  inst:_EventHandler({
    id = EVENTS.PilotDead,
    IniPlayerName = "Hill",
    IniCategory = 1,
    IniUnit = { GetVec2 = function() return { x = 10, y = 5 } end },
  })
  T.eq(calls, 0, "moose handler skipped")
  T.eq(w.messages[#w.messages].text, "No CSAR. Hill went down at a FARP.", "the flight is told")
  inst:_AddCsar(2, 2, { x = 0, y = 0, z = 0 })
  T.eq(added, 0, "add on the pad is refused")
  inst:_EventHandler({
    id = EVENTS.PilotDead,
    IniPlayerName = "Hill",
    IniCategory = 1,
    IniUnit = { GetVec2 = function() return { x = 4000, y = 4000 } end },
  })
  T.eq(calls, 1, "a crash in the field still goes to MOOSE")
  CTD.state.csarCache = {}
  inst:_AddCsar(2, 2, { x = 4000, y = 0, z = 4000 }, "AH-64D_BLK_II", "Viper-1", "Hill")
  T.eq(added, 0, "the pilot is held, not spawned")
  T.eq(#CTD.csar.cache(), 1, "add in the field is kept in the cache")
  CTD.csar.instance = nil
end)

T.test("a held pilot shows only as a circle and appears when a helicopter lands inside it", function()
  place()
  CTD.state.csarCache = {}
  CTD.csar.duty = { Hill = true }
  local spawned = {}
  local inst = {
    downedPilots = {}, csarUnits = {}, addedTo = {}, inTransitGroups = {},
    ScheduleOnce = function() end,
    _EventHandler = function() end,
    _DisplayToAllSAR = function() end,
    _AddCsar = function(self, side, country, point, typeName, unitName, player)
      table.insert(spawned, { x = point.x, z = point.z, player = player })
      return nil
    end,
  }
  COORDINATE = { New = function(_, x, y, z) return { x = x, y = y, z = z } end }
  CTD.csar.installHooks(inst)
  CTD.csar.instance = inst
  inst:_AddCsar(2, 2, { x = 4000, y = 0, z = 4000 }, "AH-64D_BLK_II", "Viper-1", "Viper")
  local rec = CTD.csar.cache()[1]
  T.ok(rec, "held")
  T.ok(CTD.util.distance(rec.center, rec) <= 0.4 * 300 + 0.01, "circle centre is near the pilot")
  T.eq(#spawned, 0, "nothing on the map yet")
  local listed = CTD.csar.list()
  T.eq(#listed, 1)
  T.eq(listed[1].pos, rec.center, "listed at the circle, not the spot")

  T.ok(string.find(listed[1].description, "Pilot Viper", 1, true), "player name on the marker")
  T.ok(string.find(listed[1].description, "AH-64D_BLK_II", 1, true), "aircraft type on the marker")
  CTD.csar.showOnMap()
  local ring = w.drawings["csar-mark-" .. listed[1].name]
  T.ok(ring, "show on map draws the circle")
  T.eq(ring.fill[4], 0, "no fill inside the circle")
  T.eq(ring.lineType, 2, "dashed blue line")
  T.eq(ring.line[3], 1)

  local heliAt = { x = 4000 + 3000, y = 4000 }
  local stockUnit = UNIT
  UNIT = { FindByName = function() return { IsAlive = function() return true end, GetVec2 = function() return heliAt end } end }
  local near = CTD.csar.pilotsNear("Rescue-1", 10000)
  T.eq(#near, 1, "a held pilot is offered for smoke and flare")
  T.eq(near[1].distance, 3000, "measured to where he went down")
  local smoked
  inst._GetSARHeli = function() return { GetVec2 = function() return heliAt end } end
  inst._GetClockDirection = function() return 12 end
  inst._DisplayMessageToSAR = function() end
  local stockCoord = COORDINATE
  COORDINATE = { NewFromVec2 = function(_, v) return { SmokeBlue = function() smoked = v end, FlareRed = function() end } end,
    New = stockCoord.New }
  local stockOnDuty = CTD.csar.unitOnDuty
  CTD.csar.unitOnDuty = function() return true end
  CTD.csar.signalPilot("Rescue-1", near[1].key, "smoke")
  CTD.csar.unitOnDuty = stockOnDuty
  T.eq(smoked and smoked.x, 4000, "smoke rises at the pilot while he is still held")
  T.eq(#spawned, 0, "smoke does not spawn him")
  COORDINATE = stockCoord
  UNIT = stockUnit

  local onGround = false
  local heli = {
    GetVec2 = function() return { x = rec.center.x + 200, y = rec.center.y } end,
    GetName = function() return "Rescue-1" end,
    GetDCSObject = function() return { inAir = function() return not onGround end } end,
  }
  local stockHelis = CTD.csar.playerHelicopters
  CTD.csar.playerHelicopters = function() return { { unit = heli, name = "Rescue-1", onDuty = true } } end
  CTD.csar.releaseTick(inst)
  T.eq(#spawned, 0, "flying over the circle does not release him")
  onGround = true
  CTD.csar.releaseTick(inst)
  T.eq(#spawned, 1, "landing inside the circle releases him")
  T.eq(spawned[1].x, 4000, "he appears where he went down")
  T.eq(spawned[1].z, 4000)
  T.eq(#CTD.csar.cache(), 0)
  CTD.csar.instance = nil
  CTD.csar.playerHelicopters = stockHelis
  COORDINATE = nil
end)

T.test("a utility aircraft crash leaves no CSAR", function()
  place()
  CTD.state.csarCache = {}
  EVENTS = { PilotDead = 9, Ejection = 10, Dead = 8, Crash = 11 }
  local calls = 0
  local inst = { downedPilots = {}, ScheduleOnce = function() end, _EventHandler = function() calls = calls + 1 end, _AddCsar = function() end }
  CTD.csar.installHooks(inst)
  inst:_EventHandler({ id = EVENTS.PilotDead, IniPlayerName = "Hill", IniTypeName = "CH-47Fbl1", IniCategory = 1,
    IniUnit = { GetVec2 = function() return { x = 4000, y = 4000 } end } })
  T.eq(calls, 0, "MOOSE never sees the Chinook crash")
  inst:_AddCsar(2, 2, { x = 4000, y = 0, z = 4000 }, "CH-47Fbl1", "Hill-1", "Hill")
  T.eq(#CTD.csar.cache(), 0)
end)

T.test("a MASH, a blue airfield, and a Logistics Center load zone take the pilots", function()
  place()
  CTD.state.mashes = { ["MASH YE72"] = { x = 30000, y = 30000 } }
  CTD.state.farps.LC = { name = "LC", label = "Paphos LC", lc = true, x = 50000, y = 0, loadPoints = { { x = 50600, y = 0 } } }
  T.eq(CTD.csar.dropOffAt({ x = 30050, y = 30000 }), "MASH YE72")
  T.eq(CTD.csar.dropOffAt({ x = 11000, y = 0 }), "Bassel Al-Assad", "blue airfield")
  T.eq(CTD.csar.dropOffAt({ x = 0, y = 20000 }), nil, "a red airfield is not")
  T.eq(CTD.csar.dropOffAt({ x = 50900, y = 0 }), "Paphos LC", "inside the LC load zone")
  T.eq(CTD.csar.dropOffAt({ x = 0, y = 0 }), nil, "a plain FARP is not")
  CTD.state.mashes = {}
end)

T.test("a pilot over water or after a reslot is not held", function()
  place()
  CTD.state.csarCache = {}
  local inst = { downedPilots = {}, ScheduleOnce = function() end, _EventHandler = function() end, _AddCsar = function() end }
  CTD.csar.installHooks(inst)
  land = { SurfaceType = { LAND = 1, SHALLOW_WATER = 2, WATER = 3 }, getSurfaceType = function() return 3 end }
  inst:_AddCsar(2, 2, { x = 4000, y = 0, z = 4000 }, "AH-64D_BLK_II", "Viper-1", "Viper")
  T.eq(#CTD.csar.cache(), 0, "water")
  land = nil
  CTD.lives.released.Viper = CTD.dcs.now()
  inst:_AddCsar(2, 2, { x = 4000, y = 0, z = 4000 }, "AH-64D_BLK_II", "Viper-1", "Viper")
  T.eq(#CTD.csar.cache(), 0, "reslot")
  CTD.lives.released.Viper = nil
end)
