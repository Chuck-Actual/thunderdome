CTD = CTD or {}

local util = CTD.util

-- MOOSE CSAR setup plus the campaign extras: lives returned on rescue, MASH capacity of 30,
-- MASH -> airfield transport tasks, the -extract marker, and a no-spawn block around FARPs and
-- airfields so a crash on a pad does not leave a pilot on it. A downed pilot is held in
-- CTD.state.csarCache, off the map, until an on-duty helicopter lands inside his circle.
-- Downed pilots do not survive a restart. MASH patient counts do.
local csar = { instance = nil, manifests = {}, duty = {} }
CTD.csar = csar

local function pilotRecord(groupName)
  if not csar.instance then return nil end
  for _, p in pairs(csar.instance.downedPilots or {}) do
    if p.name == groupName then return p end
  end
end

function csar.isDownedPilot(groupName)
  return groupName ~= nil and pilotRecord(groupName) ~= nil
end

function csar.create()
  local inst = CSAR:New(coalition.side.BLUE, "CTD_TPL_DOWNED_PILOT", "CTD CSAR")
  inst.useprefix = false
  -- Drop-off is csar.dropOffAt: a MASH, a blue airfield, or a Logistics Center load zone.
  inst.allowFARPRescue = false
  inst.mashprefix = { CTD.config.prefixes.mash }
  inst.pilotRuntoExtractPoint = true
  inst.extractDistance = CTD.config.csar.landRadius
  -- The pilot has to reach the helicopter. Landing on top of him no longer skips the run.
  inst.loadDistance = 30
  inst.FARPRescueDistance = CTD.config.mash.radius
  inst.immortalcrew = true
  inst.invisiblecrew = false
  inst.PilotWeight = CTD.config.troopWeight
  inst.coordtype = 2
  inst.enableForAI = false
  inst.csarOncrash = true
  inst.autosmoke = false
  inst.EnableMenuSmokeMASH = true
  inst.enableLoadSave = false

  for typeName, a in pairs(CTD.config.airframes) do
    CSAR.AircraftType[typeName] = a.csar
  end

  csar.instance = inst
  csar.installHooks(inst)
  inst:__Start(2)
  return inst
end

function csar.installHooks(inst)
  -- The rescue loop in MOOSE only looks again every 20 seconds, which left the pilot standing
  -- at the helicopter long after the countdown. This timer owns the run and boards him when it hits zero.
  csar.runs = {}
  function inst:_OrderGroupToMoveToPoint(leader, destination)
    if not leader or not destination then return end
    leader:SetAIOn()
    leader:RouteToVec2(destination:GetVec2(), 8)
  end
  function inst:_CheckCloseWoundedGroup(distance, heliUnit, heliName, woundedGroup, woundedGroupName)
    if heliUnit:InAir() or distance > CTD.config.csar.landRadius then return false end
    local key = heliName .. "_" .. woundedGroupName
    if csar.runs[key] then return false end
    local _, pilot = self:_CheckNameInDownedPilots(woundedGroupName)
    if pilot then csar.beginRun(self, heliUnit, pilot, distance) end
    return false
  end

  -- A fresh alias every time. Spawning several pilots in one moment was reusing a name, so only one soldier appeared.
  csar.spawnSerial = 0
  function inst:_SpawnPilotInField(country, point, frequency, wetfeet)
    csar.spawnSerial = csar.spawnSerial + 1
    if point and point.IsSurfaceTypeWater and (point:IsSurfaceTypeWater() or wetfeet) then point.y = 0 end
    local template = (self.usewetfeet and wetfeet) and self.wetfeettemplate or self.template
    local alias = string.format("CTD Pilot %d", csar.spawnSerial)
    local group = SPAWN:NewWithAlias(template, alias):InitCoalition(self.coalition):InitCountry(country):InitDelayOff():SpawnFromCoordinate(point)
    return group, alias
  end

  -- Drop the pilots only at a MASH, a blue airfield, or a Logistics Center load zone.
  function inst:_ScheduledSARFlight(heliname, groupname, isairport, noreschedule)
    local heli = self:_GetSARHeli(heliname)
    if not heli then
      self.inTransitGroups[heliname] = nil
      return
    end
    local onboard = self.inTransitGroups[heliname]
    if not onboard or not onboard[groupname] then return end
    -- InAir() without an argument treats a helicopter under 60 m as landed. That dropped the pilots
    -- while still flying into the zone. DCS inAir() is false only when the wheels are on the ground.
    if csar.onGround(heli) and csar.dropOffAt(heli:GetVec2()) then
      self:_RescuePilots(heli)
      return
    end
    if not noreschedule then
      self:ScheduleOnce(5, self._ScheduledSARFlight, self, heliname, groupname, false, false)
    end
  end

  -- MOOSE deletes the previous pilot for this player before spawning the new one. Hide those
  -- records so the last few deaths all stay on the map.
  local stockHandler = inst._EventHandler
  function inst:_EventHandler(event)
    if csar.isEnterEvent(event) and event.IniGroup then csar.resetMenu(self, event.IniGroup) end
    local player = event and event.IniPlayerName
    local point = csar.eventPoint(event)
    local where = point and csar.blocked(point)
    local typeName = event and event.IniTypeName
    if (not typeName or typeName == "") and event and event.IniUnit and event.IniUnit.GetTypeName then
      local okType, name = pcall(event.IniUnit.GetTypeName, event.IniUnit)
      if okType then typeName = name end
    end
    local utility = typeName and CTD.lives and CTD.lives.isUnlimited(typeName)
    local skip = where or utility or (point and csar.onWater(point)) or (player and CTD.lives and CTD.lives.releasedNow(player))
    if csar.isSpawnEvent(event) and csar.eventIsAircraft(event) and skip then
      if where then
        local who = player or "A pilot"
        local place = where == "airfield" and "an airfield" or "a FARP"
        CTD.dcs.message("blue", string.format("No CSAR. %s went down at %s.", who, place), 12)
        csar.clearBlocked()
      end
      return
    end
    local crash = event and EVENTS and (event.id == EVENTS.PilotDead or event.id == EVENTS.Ejection)
    local hidden = {}
    if crash and player then
      for _, pilot in pairs(self.downedPilots or {}) do
        if pilot.alive and pilot.player == player then
          hidden[pilot] = player
          pilot.player = "\1" .. tostring(pilot.name)
        end
      end
    end
    local ok, err = pcall(stockHandler, self, event)
    for pilot, name in pairs(hidden) do
      if type(pilot.player) == "string" and string.sub(pilot.player, 1, 1) == "\1" then pilot.player = name end
    end
    if crash and player then csar.trimPlayerPilots(player) end
    csar.clearBlocked()
    if not ok then error(err) end
  end

  -- Crash, ejection, zone spawn, and disembark all come through here.
  if inst._AddCsar then
    local stockAdd = inst._AddCsar
    function inst:_AddCsar(coalitionSide, country, point, typeName, unitName, playerName, ...)
      local pos = csar.coordPoint(point)
      if pos and (csar.blocked(pos) or csar.onWater(pos)) then return end
      if playerName and CTD.lives and CTD.lives.releasedNow(playerName) then return end
      if not csar.spawnNow and typeName and CTD.lives and CTD.lives.isUnlimited(typeName) then return end
      if not csar.spawnNow then
        csar.hold(coalitionSide, country, point, pos, typeName, unitName, playerName, ...)
        return
      end
      return stockAdd(self, coalitionSide, country, point, typeName, unitName, playerName, ...)
    end
  end

  if inst.SpawnCSARAtZone then
    local stockZone = inst.SpawnCSARAtZone
    function inst:SpawnCSARAtZone(zone, ...)
      local pos = csar.coordPoint(zone)
      if pos and csar.blocked(pos) then return end
      return stockZone(self, zone, ...)
    end
  end

  local stockStatus = inst._CheckWoundedGroupStatus
  function inst:_CheckWoundedGroupStatus(heliname, woundedgroupname)
    if not csar.unitOnDuty(heliname) then return end
    return stockStatus(self, heliname, woundedgroupname)
  end

  local stockAll = inst._DisplayToAllSAR
  function inst:_DisplayToAllSAR(message, side, messagetime, toSrs, toScreen)
    local original = self.csarUnits
    local onDuty = {}
    for name in pairs(original or {}) do
      if csar.unitOnDuty(name) then onDuty[name] = name end
    end
    self.csarUnits = onDuty
    local ok, err = pcall(stockAll, self, message, side, messagetime, toSrs, toScreen)
    self.csarUnits = original
    if not ok then error(err) end
  end

  function inst:_AddMedevacMenuItem()
    local groups = self.allheligroupset and self.allheligroupset:GetSetObjects() or {}
    for _, group in pairs(groups) do
      local unit = group.GetFirstUnitAlive and group:GetFirstUnitAlive()
      if unit and unit:IsAlive() and unit:IsPlayer() then
        local cap = self.AircraftType[unit:GetTypeName()]
        if cap == nil or cap > 0 then
          local unitName = unit:GetName()
          self.csarUnits = self.csarUnits or {}
          self.csarUnits[unitName] = unitName
          local name = group:GetName()
          if self.addedTo[name] == nil then
            self.addedTo[name] = true
            csar.buildMenu(self, group, unitName)
          end
        end
      end
    end
  end

  function inst:OnAfterBoarded(From, Event, To, Heliname, Woundedgroupname, Description)
    local rec = pilotRecord(Woundedgroupname)
    local player = rec and rec.player or Description
    local typeName = rec and rec.typename
    local aboard = self.inTransitGroups and self.inTransitGroups[Heliname]
    if aboard and aboard[Woundedgroupname] then aboard[Woundedgroupname].typeName = typeName end
    csar.manifests[Heliname] = csar.manifests[Heliname] or {}
    table.insert(csar.manifests[Heliname], { player = player, typeName = typeName })
  end

  function inst:OnAfterRescued(From, Event, To, HeliUnit, HeliName, PilotsSaved)
    local manifest = csar.manifests[HeliName] or {}
    csar.manifests[HeliName] = nil
    local pos = HeliUnit and HeliUnit:GetVec2()
    local mashName = pos and CTD.logistics.mashAt(pos, CTD.config.mash.radius)
    if mashName then
      CTD.logistics.admitPatients(mashName, #manifest)
      csar.refreshMashAvailability()
    end
    for _, entry in ipairs(manifest) do
      if entry.player and entry.typeName then CTD.lives.restore(entry.player, 1, entry.typeName) end
    end
    local where = pos and csar.dropOffAt(pos)
    if where and not mashName and #manifest > 0 then
      CTD.dcs.messageToUnit(HeliName, string.format("%d pilot%s delivered to %s.", #manifest, #manifest == 1 and "" or "s", where), 12)
    end
  end

  inst:ScheduleOnce(2, csar.watch, inst)
  local function sweepPads()
    local n = csar.clearBlocked()
    local wet = csar.clearWater()
    if wet > 0 then
      CTD.dcs.message("blue", string.format("Removed %d downed pilot%s from the water.", wet, wet == 1 and "" or "s"), 15)
    end
    if n > 0 then
      CTD.dcs.message("blue", string.format("Removed %d downed pilot%s from FARP pads and airfields.", n, n == 1 and "" or "s"), 15)
    end
    CTD.after(30, sweepPads)
  end
  CTD.after(12, sweepPads)
end

-- A full MASH stops accepting rescues until a transport task empties it.
function csar.refreshMashAvailability()
  local inst = csar.instance
  if not inst or not inst.mash then return end
  for name in pairs(CTD.state.mashes) do
    local group = GROUP:FindByName(name)
    if group then
      if CTD.logistics.mashFull(name) then
        inst.mash:Remove(name, true)
      else
        inst.mash:Add(name, group)
      end
    end
  end
end

-- "farp" or "airfield" when a downed pilot must not be left at this point.
function csar.blocked(point)
  if type(point) ~= "table" then return nil end
  local ok, pos = pcall(util.toVec2, point)
  if not ok or type(pos) ~= "table" or pos.x == nil then return nil end
  local cfg = CTD.config.csar or {}
  local farpRadius = cfg.blockFarp or 400
  local fieldRadius = cfg.blockAirfield or 2500
  if CTD.state and CTD.state.farps then
    for _, farp in pairs(CTD.state.farps) do
      if farp.x and util.distance(farp, pos) <= farpRadius then return "farp" end
      for _, lp in ipairs(farp.loadPoints or {}) do
        if util.distance(lp, pos) <= farpRadius then return "farp" end
      end
    end
  end
  if CTD.dcs and CTD.dcs.airbases then
    for _, ab in ipairs(CTD.dcs.airbases() or {}) do
      if ab.point and ab.coalition ~= "red" then
        local field = ab.kind == "airdrome" and ab.logistics ~= false
        local radius = field and fieldRadius or farpRadius
        if util.distance(ab.point, pos) <= radius then return field and "airfield" or "farp" end
      end
    end
  end
  return nil
end

-- Name of the drop-off at this point: a MASH, a blue airfield, or a Logistics Center load zone.
function csar.dropOffAt(pos)
  if not pos then return nil end
  local mashName = CTD.logistics.mashAt(pos, CTD.config.mash.radius)
  if mashName then return mashName end
  local fieldRadius = CTD.config.csar.blockAirfield or 2500
  for _, ab in ipairs(CTD.dcs.airbases and CTD.dcs.airbases() or {}) do
    if ab.point and ab.coalition == "blue" and ab.kind == "airdrome" and util.distance(ab.point, pos) <= fieldRadius then
      return ab.name
    end
  end
  local lcRadius = CTD.config.farp.lcLoadRadius or 500
  for _, farp in pairs(CTD.state.farps or {}) do
    if type(farp) == "table" and farp.lc then
      local near = farp.x and util.distance(farp, pos) <= lcRadius
      for _, lp in ipairs(farp.loadPoints or {}) do
        if near then break end
        near = util.distance(lp, pos) <= lcRadius
      end
      if near then return farp.label or farp.name or "the Logistics Center" end
    end
  end
  return nil
end

function csar.coordPoint(point)
  if type(point) ~= "table" then return nil end
  if point.GetVec2 then
    local got, v = pcall(function() return point:GetVec2() end)
    if got and type(v) == "table" then return util.toVec2(v) end
  end
  if point.GetCoordinate then
    local got, coord = pcall(function() return point:GetCoordinate() end)
    if got and type(coord) == "table" and coord ~= point then
      local nested = csar.coordPoint(coord)
      if nested then return nested end
    end
  end
  if point.x ~= nil then
    local got, v = pcall(util.toVec2, point)
    if got then return v end
  end
  return nil
end

function csar.eventPoint(event)
  if not event then return nil end
  local unit = event.IniUnit or event.initiator
  local pos = csar.coordPoint(unit)
  if pos then return pos end
  return csar.coordPoint(event.IniVec3 or event.pos)
end

function csar.isSpawnEvent(event)
  if not event or event.id == nil or not EVENTS then return false end
  return event.id == EVENTS.PilotDead or event.id == EVENTS.Ejection
    or event.id == EVENTS.Dead or event.id == EVENTS.Crash
end

function csar.eventIsAircraft(event)
  local cat = event and event.IniCategory
  if cat == nil and event and type(event.initiator) == "table" and event.initiator.getDesc then
    local got, desc = pcall(event.initiator.getDesc, event.initiator)
    if got and type(desc) == "table" then cat = desc.category end
  end
  if Unit and Unit.Category then
    if cat == Unit.Category.AIRPLANE or cat == Unit.Category.HELICOPTER then return true end
  end
  if cat == 0 or cat == 1 then return true end
  if EVENTS and event and (event.id == EVENTS.PilotDead or event.id == EVENTS.Ejection or event.id == EVENTS.Crash) then
    return true
  end
  return false
end

function csar.isPilotGroupName(name)
  if type(name) ~= "string" then return false end
  if name == "CTD_TPL_DOWNED_PILOT" then return false end
  if string.sub(name, 1, 10) == "CTD Pilot " then return true end
  if string.sub(name, 1, 12) == "Downed Pilot" then return true end
  return false
end

function csar.removeDowned(inst, pilot)
  if not pilot then return end
  pilot.alive = false
  if pilot.group and pilot.group.Destroy then pcall(function() pilot.group:Destroy(false) end) end
  if pilot.name and CTD.dcs.destroyGroup then CTD.dcs.destroyGroup(pilot.name) end
  if inst and inst._RemoveNameFromDownedPilots and pilot.name then
    pcall(function() inst:_RemoveNameFromDownedPilots(pilot.name, true) end)
  end
end

-- Deletes downed pilots already standing on a pad or an airfield, including ones loaded from the CSAR save.
function csar.clearBlocked()
  local removed = 0
  local inst = csar.instance
  local seen = {}
  if inst then
    for _, pilot in pairs(inst.downedPilots or {}) do
      if pilot.alive ~= false then
        local pos = csar.positionOf(pilot)
        if pos and csar.blocked(pos) then
          if pilot.name then seen[pilot.name] = true end
          csar.removeDowned(inst, pilot)
          removed = removed + 1
        end
      end
    end
  end
  if CTD.dcs.groundRoster then
    for _, obj in ipairs(CTD.dcs.groundRoster()) do
      if obj.name and not seen[obj.name] and csar.isPilotGroupName(obj.name) and csar.blocked(obj) then
        seen[obj.name] = true
        CTD.dcs.destroyGroup(obj.name)
        removed = removed + 1
      end
    end
  end
  return removed + csar.dropCached(function(rec) return csar.blocked(rec) ~= nil end)
end

-- Shallow water and open water. land.SurfaceType is 2 and 3 on the Hoggit getSurfaceType page.
function csar.onWater(point)
  if type(point) ~= "table" or not land or not land.getSurfaceType then return false end
  local ok, pos = pcall(util.toVec2, point)
  if not ok or type(pos) ~= "table" or pos.x == nil then return false end
  local got, kind = pcall(land.getSurfaceType, { x = pos.x, y = pos.y })
  if not got or kind == nil then return false end
  local water = land.SurfaceType and land.SurfaceType.WATER or 3
  local shallow = land.SurfaceType and land.SurfaceType.SHALLOW_WATER or 2
  return kind == water or kind == shallow
end

-- A death over water does not count, so a pilot standing in the water is removed.
function csar.clearWater()
  local removed = 0
  local inst = csar.instance
  if inst then
    for _, pilot in pairs(inst.downedPilots or {}) do
      if pilot.alive ~= false then
        local pos = csar.positionOf(pilot)
        if pos and csar.onWater(pos) then
          csar.removeDowned(inst, pilot)
          removed = removed + 1
        end
      end
    end
  end
  return removed + csar.dropCached(function(rec) return csar.onWater(rec) end)
end

-- Cached pilots ------------------------------------------------------------------

function csar.cache()
  CTD.state.csarCache = CTD.state.csarCache or {}
  return CTD.state.csarCache
end

function csar.dropCached(test)
  local list = csar.cache()
  local removed = 0
  for i = #list, 1, -1 do
    if test(list[i]) then
      table.remove(list, i)
      removed = removed + 1
    end
  end
  return removed
end

function csar.describe(player, unitName, description, forcedesc)
  if forcedesc and description then return description end
  if player and player ~= "" and player ~= "AI MIA" then return "Pilot " .. player end
  if unitName then return "AI Pilot of " .. unitName end
  return "Downed pilot"
end

-- Called instead of the MOOSE spawn. The circle centre is offset so the map shows the area, not the spot.
function csar.hold(side, country, point, pos, typeName, unitName, player, freq, noMessage, description, forcedesc)
  if not pos then return end
  local cfg = CTD.config.csar
  local radius = cfg.zoneRadius or 300
  local angle = math.random() * 2 * math.pi
  local off = math.random() * (cfg.zoneOffset or 0.4) * radius
  local alt = type(point) == "table" and tonumber(point.y) or 0
  CTD.state.csarSerial = (CTD.state.csarSerial or 0) + 1
  local rec = {
    id = CTD.state.csarSerial, x = pos.x, y = pos.y, alt = alt,
    center = { x = pos.x + off * math.cos(angle), y = pos.y + off * math.sin(angle) },
    side = side, country = country, typeName = typeName, unitName = unitName, player = player,
    freq = freq, description = description, forcedesc = forcedesc and true or nil,
    desc = csar.describe(player, unitName, description, forcedesc),
  }
  if typeName and typeName ~= "" then rec.desc = rec.desc .. " (" .. typeName .. ")" end
  table.insert(csar.cache(), rec)
  if player then csar.trimPlayerPilots(player) end
  if not noMessage and csar.instance then
    csar.instance:_DisplayToAllSAR(string.format("MAYDAY. %s is down. CSAR > Show on map marks the area. Land inside the circle to pick him up.", rec.desc), side, 15)
  end
  return rec
end

-- The pilot appears where he went down and runs to the helicopter that landed in his circle.
function csar.release(inst, rec, heli)
  csar.dropCached(function(r) return r == rec end)
  local coord = COORDINATE:New(rec.x, rec.alt or 0, rec.y)
  csar.spawnNow = true
  local ok, group = pcall(inst._AddCsar, inst, rec.side, rec.country, coord, rec.typeName, rec.unitName, rec.player, rec.freq, true, rec.description, rec.forcedesc)
  csar.spawnNow = false
  if not ok then
    CTD.util.log("csar release: %s", tostring(group))
    return
  end
  local name = group and group.GetName and group:GetName()
  local _, pilot = name and inst:_CheckNameInDownedPilots(name)
  if pilot then
    pilot.rhPos = { x = rec.x, y = rec.y }
    csar.beginRun(inst, heli, pilot, util.distance(heli:GetVec2(), rec))
  end
end

function csar.releaseTick(inst)
  local list = csar.cache()
  if #list == 0 then return end
  local radius = CTD.config.csar.zoneRadius or 300
  csar.toldDuty = csar.toldDuty or {}
  for _, heli in ipairs(csar.playerHelicopters()) do
    if csar.onGround(heli.unit) then
      local hp = heli.unit:GetVec2()
      for i = #list, 1, -1 do
        local rec = list[i]
        if rec and util.distance(hp, rec.center) <= radius then
          if heli.onDuty then
            csar.release(inst, rec, heli.unit)
          else
            local key = heli.name .. "#" .. tostring(rec.id)
            if not csar.toldDuty[key] then
              csar.toldDuty[key] = true
              CTD.dcs.messageToUnit(heli.name, string.format("%s is close. Report on duty under CSAR to pick him up.", rec.desc), 10)
            end
          end
        end
      end
    end
  end
end

function csar.boardSeconds(distance)
  local seconds = math.floor((distance or 0) / 5)
  if seconds < 5 then seconds = 5 end
  local cap = CTD.config.csar.boardMaxSeconds or 60
  if seconds > cap then seconds = cap end
  return seconds
end

function csar.groupAlive(group)
  if not group or not group.IsAlive then return false end
  local ok, alive = pcall(function() return group:IsAlive() end)
  return ok and alive == true
end

function csar.onGround(unit)
  if not unit or not unit.GetDCSObject then return false end
  local dcs = unit:GetDCSObject()
  if not dcs or not dcs.inAir then return false end
  return dcs:inAir() == false
end

function csar.positionOf(pilot)
  if not pilot then return nil end
  if csar.groupAlive(pilot.group) then
    local ok, v = pcall(function() return pilot.group:GetVec2() end)
    if ok and v then pilot.rhPos = { x = v.x, y = v.y } end
  end
  return pilot.rhPos
end

-- Any blue player helicopter, including the one you took after crashing the first.
function csar.playerHelicopters()
  local list = {}
  if not SET_GROUP then return list end
  local set = SET_GROUP:New():FilterCoalitions("blue"):FilterCategories("helicopter"):FilterOnce()
  for _, group in pairs(set:GetSet() or {}) do
    pcall(function()
      local unit = group.GetFirstUnitAlive and group:GetFirstUnitAlive()
      if unit and unit:IsAlive() and unit.IsPlayer and unit:IsPlayer() then
        local player = unit.GetPlayerName and unit:GetPlayerName()
        table.insert(list, { unit = unit, name = unit:GetName(), onDuty = player ~= nil and csar.duty[player] == true })
      end
    end)
  end
  return list
end

function csar.nearestDutyHeli(inst, pos)
  local best, bestDist, told
  for _, heli in ipairs(csar.playerHelicopters()) do
    local d = util.distance(pos, heli.unit:GetVec2())
    if not bestDist or d < bestDist then
      best, bestDist, told = heli, d, heli.onDuty
    end
  end
  if best and not told then return nil, bestDist, best end
  if best then return best.unit, bestDist, best end
  return nil, nil, nil
end

function csar.syncPilots(inst)
  if not inst then return end
  for _, pilot in pairs(inst.downedPilots or {}) do
    if pilot.alive and csar.groupAlive(pilot.group) then
      local pos = csar.positionOf(pilot)
      local heli, dist = pos and csar.nearestDutyHeli(inst, pos)
      if heli and csar.onGround(heli) and dist and dist <= CTD.config.csar.landRadius then
        local key = heli:GetName() .. "_" .. pilot.name
        if not csar.runs[key] then csar.beginRun(inst, heli, pilot, dist) end
      end
      if heli and dist and dist <= 5000 then
        local heardKey = heli:GetName() .. "#" .. tostring(pilot.index or pilot.name)
        csar.heard = csar.heard or {}
        if not csar.heard[heardKey] then
          csar.heard[heardKey] = true
          inst:_DisplayMessageToSAR(heli, string.format("%s hears you, %.1f km out. Land within 1 km and he will run to the helicopter.", pilot.desc or "The pilot", dist / 1000), 10, false)
        end
      elseif dist and dist > 6000 and heli then
        if csar.heard then csar.heard[heli:GetName() .. "#" .. tostring(pilot.index or pilot.name)] = nil end
      end
    end
  end
end

function csar.watch(inst)
  if csar.instance ~= inst then return end
  local ok, err = pcall(csar.syncPilots, inst)
  if not ok then CTD.util.log("csar watch: %s", tostring(err)) end
  local rok, rerr = pcall(csar.releaseTick, inst)
  if not rok then CTD.util.log("csar release: %s", tostring(rerr)) end
  csar.menuTick = (csar.menuTick or 0) + 1
  if csar.menuTick % 2 == 0 then
    local mok, merr = pcall(csar.refreshSignalMenus)
    if not mok then CTD.util.log("csar menu: %s", tostring(merr)) end
  end
  inst:ScheduleOnce(2, csar.watch, inst)
end

function csar.beginRun(inst, heli, pilot, distance)
  local group = pilot.group
  if not group or not group:IsAlive() then return end
  local heliName = heli:GetName()
  local key = heliName .. "_" .. pilot.name
  if csar.runs[key] then return end
  local seconds = csar.boardSeconds(distance)
  csar.runToken = (csar.runToken or 0) + 1
  local token = csar.runToken
  csar.runs[key] = {
    token = token, deadline = timer.getTime() + seconds, paused = false,
    groupName = pilot.name, heliName = heliName, pilotIndex = pilot.index, lastAnnounced = seconds,
  }
  group:OptionAlarmStateGreen()
  inst:_OrderGroupToMoveToPoint(group, heli:GetCoordinate())
  inst:_DisplayMessageToSAR(heli, string.format("%s is running to the helicopter. Boarding in %d seconds.", pilot.desc or "The pilot", seconds), 5, false)
  inst:ScheduleOnce(1, csar.runTick, inst, key, token)
end

function csar.runTick(inst, key, token)
  local run = csar.runs[key]
  if not run or run.token ~= token or csar.instance ~= inst then return end
  local heli = inst:_GetSARHeli(run.heliName)
  local _, pilot = inst:_CheckNameInDownedPilots(run.groupName)
  if not pilot and run.pilotIndex then
    for _, p in pairs(inst.downedPilots or {}) do
      if p.index == run.pilotIndex and p.alive then pilot = p break end
    end
  end
  local group = pilot and pilot.group
  if not heli or not heli:IsAlive() or not pilot or not pilot.alive or not group or not group:IsAlive() then
    csar.runs[key] = nil
    return
  end
  local dist = util.distance(heli:GetVec2(), group:GetVec2())
  local pilotName = pilot.desc or "The pilot"
  if heli:InAir() or dist > CTD.config.csar.landRadius then
    if not run.paused then
      run.paused = true
      if group.RouteStop then group:RouteStop() end
      inst:_DisplayMessageToSAR(heli, string.format("%s stopped. Land within 1 km and he will start again.", pilotName), 6, false)
    end
    if dist > CTD.config.csar.landRadius * 3 then
      csar.runs[key] = nil
      return
    end
    inst:ScheduleOnce(1, csar.runTick, inst, key, token)
    return
  end
  if run.paused then
    local seconds = csar.boardSeconds(dist)
    run.deadline = timer.getTime() + seconds
    run.paused = false
    run.lastAnnounced = seconds
    run.groupName = pilot.name
    group:OptionAlarmStateGreen()
    inst:_OrderGroupToMoveToPoint(group, heli:GetCoordinate())
    inst:_DisplayMessageToSAR(heli, string.format("%s is running to the helicopter. Boarding in %d seconds.", pilotName, seconds), 5, false)
    inst:ScheduleOnce(1, csar.runTick, inst, key, token)
    return
  end
  local left = math.ceil(run.deadline - timer.getTime())
  if left <= 0 then
    csar.runs[key] = nil
    inst.landedStatus[key] = nil
    inst:_PickupUnit(heli, pilotName, group, pilot.name)
    return
  end
  if left ~= run.lastAnnounced and (left <= 5 or left % 10 == 0) then
    run.lastAnnounced = left
    inst:_DisplayMessageToSAR(heli, string.format("%s is running to the helicopter. Boarding in %d seconds.", pilotName, left), 4, false)
  end
  inst:ScheduleOnce(1, csar.runTick, inst, key, token)
end

function csar.list()
  local out = {}
  if not csar.instance then return out end
  for _, p in pairs(csar.instance.downedPilots or {}) do
    if p.alive then
      local pos = csar.positionOf(p)
      if pos then
        local label = p.desc or p.player or "Downed pilot"
        if p.typename and p.typename ~= "" and not string.find(label, p.typename, 1, true) then label = label .. " (" .. p.typename .. ")" end
        table.insert(out, { name = p.name, description = label, pos = pos })
      end
    end
  end
  for _, rec in ipairs(csar.cache()) do
    table.insert(out, { name = "CSAR " .. tostring(rec.id), description = rec.desc, pos = rec.center, cached = true })
  end
  return out
end

function csar.playerOf(unitName)
  local unit = UNIT and UNIT.FindByName and UNIT:FindByName(unitName)
  local player = unit and unit.GetPlayerName and unit:GetPlayerName()
  if player and player ~= "" then return player end
  return nil
end

function csar.unitOnDuty(unitName)
  local player = csar.playerOf(unitName)
  return player ~= nil and csar.duty[player] == true
end

function csar.setDuty(unitName, on)
  local player = csar.playerOf(unitName) or unitName
  csar.duty[player] = on and true or nil
  if on then
    CTD.dcs.messageToUnit(unitName, "You are on CSAR duty. You will hear pilots you fly over, and you can pick them up.", 12)
  else
    CTD.dcs.messageToUnit(unitName, "You are off CSAR duty. Pilot calls will stay quiet.", 12)
  end
end

function csar.requireDuty(unitName)
  if csar.unitOnDuty(unitName) then return true end
  CTD.dcs.messageToUnit(unitName, "Report on duty under CSAR before running a rescue.", 8)
  return false
end

function csar.trimPlayerPilots(player)
  local inst = csar.instance
  local mine = {}
  for _, pilot in pairs(inst and inst.downedPilots or {}) do
    if pilot.alive and pilot.player == player then table.insert(mine, pilot) end
  end
  table.sort(mine, function(a, b) return (a.index or 0) < (b.index or 0) end)
  local keep = CTD.config.csar.keepPerPlayer or 3
  local held = {}
  for _, rec in ipairs(csar.cache()) do
    if rec.player == player then table.insert(held, rec) end
  end
  -- Held pilots are newer than the ones already standing on the map, so the oldest standing ones go first.
  while #mine + #held > keep and #mine > 0 do
    local old = table.remove(mine, 1)
    if old.group and old.group.Destroy then old.group:Destroy(false) end
    old.alive = false
    inst:_RemoveNameFromDownedPilots(old.name, true)
  end
  while #held > keep do
    local old = table.remove(held, 1)
    csar.dropCached(function(r) return r == old end)
  end
end

-- A player entering a helicopter gets the CSAR menu built again. The old one is cleared in DCS
-- and in the MOOSE index, which can otherwise keep the item while DCS no longer shows it.
function csar.resetMenu(inst, group)
  if not group or not group.GetName then return end
  local groupName = group:GetName()
  if CTD.dcs.resetGroupMenu then CTD.dcs.resetGroupMenu(group, "CSAR") end
  if inst.addedTo then inst.addedTo[groupName] = nil end
  local kept = {}
  for _, slot in ipairs(csar.signalMenus or {}) do
    local name = slot.group and slot.group.GetName and slot.group:GetName()
    if name ~= groupName then kept[#kept + 1] = slot end
  end
  csar.signalMenus = kept
end

function csar.isEnterEvent(event)
  if not event or not EVENTS then return false end
  return (EVENTS.PlayerEnterAircraft ~= nil and event.id == EVENTS.PlayerEnterAircraft)
    or (EVENTS.PlayerEnterUnit ~= nil and event.id == EVENTS.PlayerEnterUnit)
end

function csar.buildMenu(inst, group, unitName)
  local root = MENU_GROUP:New(group, "CSAR")
  MENU_GROUP_COMMAND:New(group, "Report on duty", root, csar.setDuty, unitName, true)
  MENU_GROUP_COMMAND:New(group, "Report off duty", root, csar.setDuty, unitName, false)
  MENU_GROUP_COMMAND:New(group, "Show on map", root, function()
    if csar.requireDuty(unitName) then csar.showOnMap() end
  end)
  MENU_GROUP_COMMAND:New(group, "Disembark", root, function()
    if csar.requireDuty(unitName) then csar.disembark(group) end
  end)
  MENU_GROUP_COMMAND:New(group, "List active CSAR", root, function()
    if csar.requireDuty(unitName) then csar.reportActive(unitName) end
  end)
  MENU_GROUP_COMMAND:New(group, "Check onboard", root, function()
    if csar.requireDuty(unitName) then inst:_CheckOnboard(unitName) end
  end)
  local smokeMenu = MENU_GROUP:New(group, "Request smoke", root)
  local flareMenu = MENU_GROUP:New(group, "Request flare", root)
  csar.signalMenus = csar.signalMenus or {}
  table.insert(csar.signalMenus, { group = group, menu = smokeMenu, unitName = unitName, kind = "smoke" })
  table.insert(csar.signalMenus, { group = group, menu = flareMenu, unitName = unitName, kind = "flare" })
  csar.fillSignalMenu(group, smokeMenu, unitName, "smoke")
  csar.fillSignalMenu(group, flareMenu, unitName, "flare")

  local mash = MENU_GROUP:New(group, "MASH", root)
  MENU_GROUP_COMMAND:New(group, "Check MASH status", mash, function()
    local unit = UNIT and UNIT.FindByName and UNIT:FindByName(unitName)
    local pos = unit and unit.GetVec2 and unit:GetVec2()
    CTD.dcs.messageToUnit(unitName, CTD.logistics.mashStatus(pos), 20)
  end)
  MENU_GROUP_COMMAND:New(group, "Transport task: load patients", mash, function()
    csar.loadPatients(unitName)
  end)
  MENU_GROUP_COMMAND:New(group, "Smoke closest MASH", mash, function()
    inst:_ReqsmokeMash(unitName)
  end)
end

function csar.pilotsNear(unitName, radius)
  local heli = UNIT and UNIT.FindByName and UNIT:FindByName(unitName)
  if not heli or not heli:IsAlive() then return {} end
  local pos = heli:GetVec2()
  local out = {}
  for _, pilot in pairs((csar.instance and csar.instance.downedPilots) or {}) do
    if pilot.alive then
      local pp = csar.positionOf(pilot)
      if pp then
        local d = util.distance(pos, pp)
        if d <= radius then table.insert(out, { pilot = pilot, key = pilot.index, distance = d }) end
      end
    end
  end
  for _, rec in ipairs(csar.cache()) do
    local d = util.distance(pos, rec)
    if d <= radius then
      table.insert(out, { pilot = { desc = rec.desc, player = rec.player }, key = "held" .. tostring(rec.id), distance = d })
    end
  end
  table.sort(out, function(a, b) return a.distance < b.distance end)
  return out
end

function csar.refreshSignalMenus()
  for _, slot in ipairs(csar.signalMenus or {}) do
    if csar.groupAlive(slot.group) then
      csar.fillSignalMenu(slot.group, slot.menu, slot.unitName, slot.kind)
    end
  end
end

function csar.fillSignalMenu(group, menu, unitName, kind)
  if menu.RemoveSubMenus then menu:RemoveSubMenus() end
  if not csar.unitOnDuty(unitName) then
    MENU_GROUP_COMMAND:New(group, "Report on duty first", menu, function()
      csar.setDuty(unitName, true)
    end)
    return
  end
  local near = csar.pilotsNear(unitName, CTD.config.csar.signalRadius or 10000)
  if #near == 0 then
    MENU_GROUP_COMMAND:New(group, "None within 10 km", menu, function() end)
    return
  end
  for _, item in ipairs(near) do
    local who = item.pilot.desc or item.pilot.player or "Downed pilot"
    if #who > 18 then who = string.sub(who, 1, 18) end
    local label = string.format("%s %.1fkm", who, item.distance / 1000)
    local pilotIndex = item.key
    MENU_GROUP_COMMAND:New(group, label, menu, function()
      csar.signalPilot(unitName, pilotIndex, kind)
    end)
  end
end

function csar.reportActive(unitName)
  local heli = UNIT and UNIT.FindByName and UNIT:FindByName(unitName)
  local pilots = csar.list()
  if not heli or #pilots == 0 then
    CTD.dcs.messageToUnit(unitName, "No active CSAR.", 10)
    return
  end
  local pos = heli:GetVec2()
  table.sort(pilots, function(a, b) return util.distance(pos, a.pos) < util.distance(pos, b.pos) end)
  local lines = { "Active CSAR:" }
  for _, p in ipairs(pilots) do
    local area = p.cached and " (area)" or ""
    table.insert(lines, string.format("%s - %.1f km%s", p.description, util.distance(pos, p.pos) / 1000, area))
  end
  CTD.dcs.messageToUnit(unitName, table.concat(lines, "\n"), 20)
end

function csar.signalPilot(unitName, pilotIndex, kind)
  if not csar.requireDuty(unitName) then return end
  local inst = csar.instance
  local heli = inst and inst:_GetSARHeli(unitName)
  local pilot, pos
  for _, p in pairs(inst and inst.downedPilots or {}) do
    if p.alive and p.index == pilotIndex then pilot, pos = p, csar.positionOf(p) break end
  end
  -- A held pilot is not on the map, but he still signals from where he went down.
  for _, rec in ipairs(csar.cache()) do
    if pilotIndex == "held" .. tostring(rec.id) then pilot, pos = { desc = rec.desc, player = rec.player }, { x = rec.x, y = rec.y } break end
  end
  if not heli or not pilot then
    CTD.dcs.messageToUnit(unitName, "That pilot is no longer there.", 8)
    return
  end
  if not pos then return end
  local dist = util.distance(heli:GetVec2(), pos)
  if dist > (CTD.config.csar.signalRadius or 10000) then
    CTD.dcs.messageToUnit(unitName, "That pilot is more than 10 km away.", 8)
    return
  end
  local coord = COORDINATE:NewFromVec2(pos)
  local clock = inst:_GetClockDirection(heli, { GetCoordinate = function() return coord end })
  local who = pilot.desc or pilot.player or "The pilot"
  if kind == "flare" then
    coord:FlareRed(clock or 0)
    inst:_DisplayMessageToSAR(heli, string.format("%s fired a red flare at your %s o'clock, %.1f km.", who, tostring(clock), dist / 1000), 10, false)
  else
    coord:SmokeBlue()
    inst:_DisplayMessageToSAR(heli, string.format("%s popped blue smoke at your %s o'clock, %.1f km.", who, tostring(clock), dist / 1000), 10, false)
  end
end

function csar.loadPatients(unitName)
  local unit = Unit.getByName(unitName)
  if not unit then return end
  local pos = util.toVec2(unit:getPoint())
  local mashName = CTD.logistics.mashAt(pos, CTD.config.mash.radius)
  if not mashName or unit:inAir() then
    CTD.dcs.messageToUnit(unitName, "Land at a MASH to start a transport task.", 10)
    return
  end
  local cap = (CTD.config.airframes[unit:getTypeName()] or {}).csar or 6
  local taken = CTD.logistics.startTransport(unitName, mashName, cap)
  csar.refreshMashAvailability()
  CTD.dcs.messageToUnit(unitName, string.format("%d patients loaded from %s. Fly them to an airfield.", taken, CTD.logistics.mashCallsign(CTD.state.mashes[mashName])), 15)
end

function csar.disembark(group)
  local unit = group and group.GetFirstUnitAlive and group:GetFirstUnitAlive()
  if not unit or not unit:IsAlive() then return end
  local heliName = unit:GetName()
  local inst = csar.instance
  local onboard = inst and inst.inTransitGroups[heliName]
  if not onboard or not next(onboard) then
    CTD.dcs.messageToUnit(heliName, "No rescued pilots aboard.", 8)
    return
  end
  if not csar.onGround(unit) then
    CTD.dcs.messageToUnit(heliName, "Land before the pilots can get out.", 8)
    return
  end
  local pos = unit.GetVec2 and unit:GetVec2()
  if pos and csar.dropOffAt(pos) then
    inst:_RescuePilots(unit)
    return
  end
  if pos and csar.blocked(pos) then
    CTD.dcs.messageToUnit(heliName, "Pilots stay aboard. Fly them to a MASH, a blue airfield, or a Logistics Center.", 10)
    return
  end
  local heading = unit:GetHeading() or 0
  local waiting = {}
  for _, rec in pairs(onboard) do table.insert(waiting, rec) end
  -- They step out beside the helicopter, so they are not held off the map. Player and aircraft type
  -- go with them, so the right life comes back when they are picked up and delivered.
  csar.spawnNow = true
  for i, rec in ipairs(waiting) do
    -- Spread them out behind the tail. The same point was stacking every soldier into one model.
    local drop = unit:GetCoordinate():Translate(18 + (i - 1) * 12, (heading + 180 + (i - 1) * 25) % 360)
    pcall(inst._AddCsar, inst, coalition.side.BLUE, unit:GetCountry(), drop, rec.typeName, rec.originalUnit, rec.player, 0, true, rec.desc, true)
  end
  csar.spawnNow = false
  local n = #waiting
  inst.inTransitGroups[heliName] = nil
  inst:_UpdateUnitCargoMass(heliName)
  csar.manifests[heliName] = nil
  CTD.dcs.messageToUnit(heliName, string.format("%d pilot%s stepped out and can be picked up again.", n, n == 1 and "" or "s"), 12)
end

function csar.showOnMap()
  local pilots = csar.list()
  if #pilots == 0 then
    CTD.dcs.message("blue", "No downed pilots to mark.", 10)
    return
  end
  local cfg = CTD.config.csar
  local radius = cfg.zoneRadius or 300
  local seconds = cfg.mapSeconds or 60
  for _, p in ipairs(pilots) do
    local id = "csar-mark-" .. p.name
    CTD.dcs.drawCircle(id, "blue", p.pos, radius, { 0, 0.45, 1, 1 }, { 0, 0, 0, 0 }, p.description, 2)
    CTD.after(seconds, function() CTD.dcs.removeDrawing(id) end)
  end
  CTD.dcs.message("blue", string.format("%d downed pilot%s circled in blue for %d seconds. Land inside a circle to pick him up.", #pilots, #pilots == 1 and "" or "s", seconds), 10)
end

function csar.movePilotsTo(point, range, maxPilots)
  local moved = 0
  for _, p in ipairs(csar.list()) do
    if moved >= maxPilots then break end
    if util.distance(p.pos, point) <= range then
      local group = GROUP:FindByName(p.name)
      if group then
        group:RouteGroundTo(COORDINATE:NewFromVec2(point), 12, "Off Road", 1)
        moved = moved + 1
      end
    end
  end
  return moved
end

function csar.onLand(e)
  if not e.initiatorName or not CTD.logistics.transports[e.initiatorName] then return end
  if e.placeKind == "airdrome" or e.placeKind == "ship" then
    local n = CTD.logistics.completeTransport(e.initiatorName)
    CTD.dcs.messageToUnit(e.initiatorName, string.format("%d patients delivered to %s. MASH capacity freed.", n, e.place or "the airfield"), 15)
  end
end

function csar.start()
  -- Lives are wiped at every launch. A downed pilot from the previous run would still be on the
  -- board, so the cache and the MOOSE csar.csv go with them. MASH patient counts stay in the campaign.
  CTD.state.csarCache = {}
  if os and os.remove and CTD.dcs.savePath then pcall(os.remove, CTD.dcs.savePath("csar.csv")) end
  csar.create()
  CTD.events.on("land", csar.onLand)
end

return csar
