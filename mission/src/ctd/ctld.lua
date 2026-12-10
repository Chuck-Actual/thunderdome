CTD = CTD or {}

local util = CTD.util

-- MOOSE CTLD setup: troop transport, crates, sling loading, CH-47 dynamic cargo, repacking, persistence.
-- Campaign-specific rules (per-FARP crate stock, FARP/MASH/outpost construction, -wpzone, JTAC) hook in here.
local ctld = { instance = nil, fatCows = {} }
CTD.ctld = ctld

local function kitName(cargoName)
  for key, kit in pairs(CTD.config.kits) do
    if kit.name == cargoName then return key end
  end
end

local function templateKit(groupName)
  for key, kit in pairs(CTD.config.kits) do
    if util.startsWith(groupName, kit.template) then return key end
  end
end

local function deepCopy(value, seen)
  if type(value) ~= "table" then return value end
  seen = seen or {}
  if seen[value] then return seen[value] end
  local copy = {}
  seen[value] = copy
  for k, v in pairs(value) do
    copy[deepCopy(k, seen)] = deepCopy(v, seen)
  end
  return copy
end

-- CTLD hides a crate when its group template is not in the mission. The FARP kit is thrown away
-- after the build, so copy a vehicle template that is already there instead of asking for a new group.
function ctld.ensureKitTemplate(name)
  local groups = _DATABASE and _DATABASE.Templates and _DATABASE.Templates.Groups
  if not groups then
    util.log("crate template %s skipped: MOOSE group templates are not loaded", name)
    return false
  end
  if groups[name] then return true end
  local donorName, donor = "CTD_TPL_BLUE_HMMWV_TOW", nil
  donor = groups[donorName]
  if not donor then
    for existing, entry in pairs(groups) do
      if type(existing) == "string" and util.startsWith(existing, "CTD_TPL_BLUE_") and entry.Template then
        donorName, donor = existing, entry
        break
      end
    end
  end
  if not donor or not donor.Template then
    util.log("crate template %s skipped: no CTD_TPL_BLUE_ vehicle template is in the mission", name)
    return false
  end
  local copy = deepCopy(donor)
  copy.GroupName = name
  copy.Template.name = name
  groups[name] = copy
  -- SPAWN refuses the copy unless a group of that name is also in the live database.
  if _DATABASE.GROUPS and not _DATABASE.GROUPS[name] and GROUP and GROUP.Register then
    _DATABASE.GROUPS[name] = GROUP:Register(name)
  end
  util.log("crate template %s copied from %s", name, donorName)
  return true
end

function ctld.buildPoint(unit)
  if not unit or not unit.IsAlive or not unit:IsAlive() then return nil end
  local heading = unit:GetHeading() or 0
  local airframe = CTD.config.airframes[unit:GetTypeName()]
  local length = airframe and airframe.length or 15
  return unit:GetCoordinate():Translate(length / 2 + 10, (heading + 180) % 360):GetVec2()
end

local function isLogisticsTent(static)
  if CTD.logistics and CTD.logistics.isRepairKit and CTD.logistics.isRepairKit(static.name) then return false end
  if CTD.logistics and CTD.logistics.isFatCow and CTD.logistics.isFatCow(static.name) then return false end
  local name = string.lower(static.name or "")
  local kind = string.lower((static.typeName or "") .. " " .. (static.display or ""))
  -- The pad, fuel depot, and ammo dump all contain "farp". Only the tent should own the load circle.
  if string.find(kind, "tent04", 1, true) or string.find(kind, "m92", 1, true) then return false end
  if string.find(name, "mash", 1, true) then return false end
  if string.find(kind, "farp tent", 1, true) or string.find(kind, "palatka", 1, true) then return true end
  if string.sub(name, -5) == " tent" then return true end
  return false
end

-- The 150 m load circle sits on the logistics tent, not on the middle of a large trigger zone.
function ctld.tentPoints(farp)
  local search = math.max(farp.zoneRadius or 0, CTD.config.farp.loadRadius or 150)
  if search > 600 then search = 600 end
  local tents = {}
  for _, static in ipairs(CTD.dcs.staticObjects()) do
    if isLogisticsTent(static) and util.distance(static, farp) <= search then
      table.insert(tents, static)
    end
  end
  if #tents > 0 then return tents, true end
  return { { x = farp.x, y = farp.y } }, false
end

function ctld.zoneRadius(farp)
  if farp and (farp.lc or (CTD.logistics and CTD.logistics.hasUnlimitedCrates(farp))) then
    return CTD.config.farp.lcLoadRadius or 500
  end
  return CTD.config.farp.loadRadius or 150
end

function ctld.refreshZones()
  if not ctld.instance or not CTD.logistics then return end
  for _, farp in ipairs(CTD.logistics.farps()) do
    ctld.ensureFarpZone(farp)
  end
  if CTD.logistics.refreshMapLabels then CTD.logistics.refreshMapLabels() end
end

-- The saved flag loadZoneReady is ignored. Every FARP already in the campaign gets a zone
-- again on this mission, and a logistics center uses the apron radius.
ctld.zoneReady = {}

function ctld.ensureFarpZone(farp)
  if not ctld.instance or not farp or not farp.name then return end
  farp.loadZoneReady = nil
  local points, atTent = ctld.tentPoints(farp)
  farp.loadPoints = points
  local radius = ctld.zoneRadius(farp)
  for i, point in ipairs(points) do
    local zoneName = "CTD_LOAD_" .. farp.name .. "_" .. i
    if ZONE and ZONE_RADIUS then
      local zone = ZONE.FindByName and ZONE:FindByName(zoneName)
      if zone and zone.UpdateFromVec2 then
        zone:UpdateFromVec2({ x = point.x, y = point.y }, radius)
      elseif not zone then
        ZONE_RADIUS:New(zoneName, { x = point.x, y = point.y }, radius)
      end
      local key = farp.name .. ":" .. i
      if not ctld.zoneReady[key] then
        ctld.instance:AddCTLDZone(zoneName, CTLD.CargoZoneType.LOAD, SMOKECOLOR.Blue, true, false)
        ctld.zoneReady[key] = true
      end
    end
  end
  return atTent, radius
end

function ctld.drawLoadZones(farp)
  if not farp or not farp.name then return 0 end
  local points = (farp.loadPoints and #farp.loadPoints > 0) and farp.loadPoints or { { x = farp.x, y = farp.y } }
  local radius = ctld.zoneRadius(farp)
  local seconds = CTD.config.farp.displayCirclesFor or 60
  local drawn = 0
  for i, point in ipairs(points) do
    local id = "rh-load-" .. farp.name .. "-" .. i
    CTD.dcs.drawCircle(id, "blue", point, radius, { 0, 0.55, 1, 1 }, { 0, 0.55, 1, 0.18 }, "Load")
    drawn = drawn + 1
    CTD.after(seconds, function()
      CTD.dcs.removeDrawing(id)
      if CTD.logistics.refreshMapLabels then CTD.logistics.refreshMapLabels() end
    end)
  end
  return drawn
end

function ctld.addFarpZone(farp)
  local atTent = ctld.ensureFarpZone(farp)
  ctld.drawLoadZones(farp)
  return atTent
end

function ctld.reply(Group, text)
  if ctld.instance and ctld.instance._SendMessage then
    ctld.instance:_SendMessage(text, 10, false, Group)
  end
end

function ctld.create()
  local c = CTD.config
  local inst = CTLD:New(coalition.side.BLUE, { "" }, "CTD Logistics")
  inst:SetOwnSetPilotGroups(SET_GROUP:New():FilterCoalitions("blue"):FilterCategories({ "helicopter", "plane" }):FilterStart())

  inst.enableslingload = true
  inst.enableChinookGCLoading = true
  inst.enableFixedWing = true
  inst.dropcratesanywhere = true
  -- The load circle is 150 m at a FARP tent and 500 m at a logistics center. A MASH is built
  -- inside that circle, so MOOSE must not refuse a build there.
  inst.nobuildinloadzones = false
  -- Chinooks unload through the rearm/refuel window. Those crates were never "moved" by CTLD,
  -- and the default refuses to build them until they are packed and dropped again.
  inst.movecratesbeforebuild = false
  inst.forcehoverload = false
  -- Hovering into a load zone must not pull crates aboard. The pilot loads on purpose.
  inst.hoverautoloading = false
  inst.CrateDistance = 50
  inst.PackDistance = 50
  inst.buildtime = 5
  inst.repairtime = 60
  inst.usesubcats = true
  inst.allowcratepickupagain = true
  inst.TroopUnloadDistGroundHook = 15
  inst.useaircraftheadingforbuilds = true
  -- Same CDS box the C-130 loads (22 of them), for helicopters and the Hercules.
  inst.basetype = c.crateModel or "cds_crate"
  inst.C130basetype = inst.basetype

  inst.enableLoadSave = CTD.dcs.filesEnabled()
  inst.saveinterval = 30
  inst.filepath = CTD.dcs.saveDir()
  inst.filename = "ctld.csv"

  for typeName, a in pairs(c.airframes) do
    inst:SetUnitCapabilities(typeName, a.crates, a.troops, a.cratelimit, a.trooplimit, a.length, a.maxweight)
  end

  for _, t in ipairs(c.troops) do
    inst:AddTroopsCargo(t.name, { t.template }, CTLD_CARGO.Enum.TROOPS, t.size, c.troopWeight, nil, t.subcat)
  end
  local function addCrates(name, template, kind, crates, mass, subcat)
    inst:AddCratesCargo(name, { template }, kind, crates, mass, nil, subcat, nil, nil, nil, "Cargos", inst.basetype, nil, inst.basetype)
  end
  for _, v in ipairs(c.vehicles) do
    local crates = c.testVehicleCrates or v.crates
    addCrates(v.name, v.template, CTLD_CARGO.Enum.VEHICLE, crates, v.mass, v.subcat)
  end
  ctld.ensureKitTemplate(c.kits.farp.template)
  ctld.ensureKitTemplate(c.kits.mash.template)
  if c.kits.uhRepair then ctld.ensureKitTemplate(c.kits.uhRepair.template) end
  if c.kits.generalSupply then ctld.ensureKitTemplate(c.kits.generalSupply.template) end
  addCrates(c.kits.farp.name, c.kits.farp.template, CTLD_CARGO.Enum.FOB, CTD.logistics.farpCrateCount(), c.farp.farpCrateMass, "FARP MASH AND FATCOW")
  addCrates(c.kits.mash.name, c.kits.mash.template, CTLD_CARGO.Enum.FOB, c.mash.crates, c.mash.crateMass, "FARP MASH AND FATCOW")
  -- Testing: config.kits.outpost.crates is 1, so Get crates spawns one box and Build accepts one box.
  addCrates(c.kits.outpost.name, c.kits.outpost.template, CTLD_CARGO.Enum.FOB, c.kits.outpost.crates, c.kits.outpost.mass, "SUPPORT AND SUPPLIES")
  addCrates(c.kits.uhRepair.name, c.kits.uhRepair.template, CTLD_CARGO.Enum.FOB, c.kits.uhRepair.crates, c.kits.uhRepair.mass, "FARP MASH AND FATCOW")
  local supply = c.kits.generalSupply
  if supply then
    for _, batch in ipairs(supply.batches) do
      addCrates(supply.name .. " x" .. batch, supply.template, CTLD_CARGO.Enum.VEHICLE, batch, supply.mass, "SUPPORT AND SUPPLIES")
    end
  end

  for _, ship in ipairs(c.ships) do
    if UNIT:FindByName(ship.unit) then
      inst:AddCTLDZone(ship.unit, CTLD.CargoZoneType.SHIP, SMOKECOLOR.Blue, true, true, ship.length, ship.width)
    end
  end

  ctld.instance = inst
  if CTD.logistics.discoverEditorPads then CTD.logistics.discoverEditorPads() end
  if CTD.logistics.assignFarpNames then CTD.logistics.assignFarpNames() end
  if CTD.logistics.equipEditorFarps then CTD.logistics.equipEditorFarps() end
  if CTD.logistics.refreshMapLabels then CTD.logistics.refreshMapLabels() end
  local notes = {}
  for _, farp in ipairs(CTD.logistics.farps()) do
    local atTent = ctld.addFarpZone(farp)
    table.insert(notes, (farp.label or farp.name) .. (atTent and " (tent)" or " (zone center, no tent found)"))
  end
  if #notes > 0 then
    CTD.dcs.message("blue", "Logistics load zones shown in blue for 60 seconds: " .. table.concat(notes, ", ")
      .. ". A logistics center covers 500 m. A FARP tent covers 150 m. Crate counts stay on the map.", 25)
  end
  if CTD.logistics.refreshPlacedCenters then CTD.logistics.refreshPlacedCenters() end
  if CTD.logistics.refreshMapLabels then CTD.logistics.refreshMapLabels() end
  ctld.installHooks(inst)
  ctld.installFatcow(inst)
  ctld.guardChinook(inst)
  if not ctld.watchStarted and CTD.every then
    ctld.watchStarted = true
    CTD.every(1, ctld.watchFatcows)
  end
  ctld.installMenus(inst)
  inst:__Start(2)
  ctld.rebuildNasams()
  -- Crates come back through the world snapshot and are adopted below. Loading them from
  -- ctld.csv as well would put a second crate beside each one.
  inst.loadSavedCrates = false
  -- Once the world snapshot exists it restores vehicles itself. Loading CTLD's csv as well
  -- would build a second copy. The first run still reads the csv.
  if inst.enableLoadSave and not (CTD.state.world and CTD.state.world.baselineReady) then
    inst:__Load(10)
  end
  CTD.after(5, function() ctld.adoptCrates(inst) end)
  return inst
end

-- MOOSE names a dropped crate "<cargo>-<n>" and a crate it loaded from file "<cargo>-Container-<n>".
function ctld.crateCargoFor(inst, name)
  if type(name) ~= "string" then return nil end
  local base = name:match("^(.-)%-Container%-%d+$") or name:match("^(.-)%-%d+$")
  if not base then return nil end
  for _, cargo in pairs(inst.Cargo_Crates or {}) do
    if cargo.GetName and cargo:GetName() == base then return cargo end
  end
  return nil
end

-- A crate restored from the campaign file is a plain static. CTLD builds only from its own
-- Spawned_Cargo list, so each one is entered there as a dropped crate.
function ctld.adoptCrates(inst)
  if not (inst and CTLD_CARGO and STATIC and STATIC.FindByName and CTD.dcs.snapshotGround) then return 0 end
  inst.Spawned_Cargo = inst.Spawned_Cargo or {}
  local known = {}
  for _, crate in pairs(inst.Spawned_Cargo) do
    local obj = crate.GetPositionable and crate:GetPositionable()
    local name = obj and obj.GetName and obj:GetName()
    if name then known[name] = true end
  end
  local adopted = 0
  for _, obj in ipairs(CTD.dcs.snapshotGround() or {}) do
    local cargo = obj.kind == "static" and not known[obj.name] and ctld.crateCargoFor(inst, obj.name)
    local static = cargo and STATIC:FindByName(obj.name, false)
    if static then
      local ok, err = pcall(function()
        inst.CargoCounter = (inst.CargoCounter or 0) + 1
        local crate = CTLD_CARGO:New(inst.CargoCounter, cargo:GetName(), cargo:GetTemplates(), cargo:GetType(),
          true, false, cargo:GetCratesNeeded(), static, true, cargo.PerCrateMass, nil, cargo.Subcategory)
        if crate.SetDisplayName and cargo.GetDisplayName then crate:SetDisplayName(cargo:GetDisplayName()) end
        crate:SetStaticTypeAndShape(cargo:GetStaticTypeAndShape())
        if cargo.TypeNames and UTILS and UTILS.DeepCopy then crate.TypeNames = UTILS.DeepCopy(cargo.TypeNames) end
        table.insert(inst.Spawned_Cargo, crate)
      end)
      if ok then adopted = adopted + 1 else util.log("crate adopt %s: %s", tostring(obj.name), tostring(err)) end
    end
  end
  if adopted > 0 then util.log("CTLD crates restored from the campaign file: %d", adopted) end
  return adopted
end

-- Built vehicles stay on the crate. Moving them with Respawn appends another copy into the live group.
function ctld.isNasamsGroup(group)
  if not group then return false end
  local name = group.GetName and group:GetName() or ""
  if CTD.world.isNasamsTemplate(name) or (type(name) == "string" and name:find("NASAMS", 1, true)) then return true end
  local unit = group.GetUnit and group:GetUnit(1)
  local typeName = unit and unit.GetTypeName and unit:GetTypeName() or ""
  return type(typeName) == "string" and typeName:sub(1, 7) == "NASAMS_"
end

-- Thin stacked copies, then put nearby player-built pieces into one group. The spawn waits
-- until the old groups are gone so coalition.addGroup cannot append into them.
function ctld.rebuildNasams()
  if not CTD.dcs.snapshotGround or not CTD.world.planNasamsSites then return end
  local groups = {}
  for _, obj in ipairs(CTD.dcs.snapshotGround() or {}) do
    if obj.kind == "vehicle" then groups[#groups + 1] = obj end
  end
  local plan = CTD.world.planNasamsSites(groups)
  for _, name in ipairs(plan.destroyUnits) do CTD.dcs.destroyUnit(name) end
  for _, name in ipairs(plan.destroyGroups) do CTD.dcs.destroyNamed(name) end
  if #plan.destroyUnits == 0 and #plan.destroyGroups == 0 and #plan.spawn == 0 then return end
  if not CTD.after then return end
  local function stillThere(names, exists)
    for _, name in ipairs(names) do
      if exists(name) then return true end
    end
    return false
  end
  local function finish(attempt)
    CTD.after(1, function()
      local groupsLeft = stillThere(plan.destroyGroups, CTD.dcs.objectExists)
      local unitsLeft = CTD.dcs.unitExists and stillThere(plan.destroyUnits, CTD.dcs.unitExists)
      if groupsLeft or unitsLeft then
        if attempt < 5 then finish(attempt + 1)
        else CTD.util.log("NASAMS site left for the next launch, a removed piece is still alive") end
        return
      end
      for _, obj in ipairs(plan.spawn) do
        if not CTD.dcs.objectExists(obj.name) then CTD.dcs.spawnSnapshot(obj) end
      end
      if CTD.persistence and CTD.persistence.save then CTD.persistence.save() end
    end)
  end
  finish(1)
end

ctld.chinookCargoMessage = "The Chinook loads and unloads crates from the rearm/refuel cargo menu. Get Crates puts them on the ground. Unload at the tent, then use Return crates to tent."

function ctld.isChinook(unit)
  return unit and unit.GetTypeName and unit:GetTypeName() == "CH-47Fbl1"
end

function ctld.cargoVec2(cargo)
  if not cargo then return nil end
  if cargo.GetVec2 then
    local point = cargo:GetVec2()
    if point and point.x then return point end
  end
  if cargo.GetCoordinate then
    local coord = cargo:GetCoordinate()
    if coord and coord.GetVec2 then
      local point = coord:GetVec2()
      if point and point.x then return point end
    end
  end
  if cargo.x and cargo.y then return { x = cargo.x, y = cargo.y } end
end

function ctld.spawnedCratesNearby(inst, point, reach)
  local count = 0
  for _, crate in pairs(inst.Spawned_Cargo or {}) do
    local body = crate.GetPositionable and crate:GetPositionable()
    local alive = body and (not body.IsAlive or body:IsAlive())
    local pos = (alive and ctld.cargoVec2(body)) or ctld.cargoVec2(crate)
    if pos and util.distance(pos, point) <= reach then count = count + 1 end
  end
  return count
end

-- Chinook ground-crew cargo is not CTLD boarded cargo. Counting it here as well double-books the weight.
function ctld.forgetChinookGroundCrewCrates(inst)
  if not inst or not inst.Loaded_Cargo or not UNIT or not UNIT.FindByName then return end
  local gc = CTLD_CARGO and CTLD_CARGO.Enum and CTLD_CARGO.Enum.GCLOADABLE
  for unitName, loaded in pairs(inst.Loaded_Cargo) do
    local unit = UNIT:FindByName(unitName)
    if ctld.isChinook(unit) and type(loaded) == "table" and loaded.Cargo then
      local keep = {}
      local crates = 0
      for _, item in pairs(loaded.Cargo) do
        local kind = item and item.GetType and item:GetType()
        local groundCrew = item and (item.ClassName == "DYNAMICCARGO" or (gc and kind == gc))
        if not groundCrew then
          keep[#keep + 1] = item
          if kind ~= (CTLD_CARGO and CTLD_CARGO.Enum.TROOPS) and kind ~= (CTLD_CARGO and CTLD_CARGO.Enum.ENGINEERS) then
            crates = crates + 1
          end
        end
      end
      loaded.Cargo = keep
      loaded.Cratesloaded = crates
    end
  end
end

function ctld.guardChinook(inst)
  if not inst then return end
  inst.hoverautoloading = false
  local function block(methodName)
    local inner = inst[methodName]
    if not inner then return end
    inst[methodName] = function(self, Group, Unit, ...)
      local dropping = methodName == "_UnloadCrates" or methodName == "_UnloadSingleCrateSet"
      local loaded = dropping and ctld.loadedHold(self, Unit)
      local fat = loaded and ctld.fatcowAboardCount(loaded) or 0
      if fat > 0 and fat >= (loaded.Cratesloaded or 0) then
        ctld.unloadFatcowCrate(self, Group, Unit)
        return self
      end
      if ctld.isChinook(Unit) then
        self:_SendMessage(ctld.chinookCargoMessage, 15, false, Group)
        return self
      end
      return inner(self, Group, Unit, ...)
    end
  end
  block("_GetAndLoad")
  block("_LoadCratesNearby")
  block("_UnloadCrates")
  block("_UnloadSingleCrateSet")
  local handler = inst._EventHandler
  if handler then
    function inst:_EventHandler(EventData)
      handler(self, EventData)
      local id = EventData and EventData.id
      if EVENTS and (id == EVENTS.DynamicCargoLoaded or id == EVENTS.DynamicCargoUnloaded or id == EVENTS.DynamicCargoRemoved) then
        ctld.forgetChinookGroundCrewCrates(self)
      end
      if EVENTS and id == EVENTS.DynamicCargoUnloaded then
        local okSettle, cow = pcall(ctld.settleUnloadedCargo, EventData and EventData.IniDynamicCargo)
        if not okSettle then util.log("warehouse cargo: %s", tostring(cow)) end
        if okSettle and cow and CTD.dcs.messageToUnit then
          local who = EventData.IniUnitName
          if not who and EventData.initiator and EventData.initiator.getName then who = EventData.initiator:getName() end
          if who then
            CTD.dcs.messageToUnit(who, string.format("That cargo is in the %s warehouse.", cow), 20)
          end
        end
      end
    end
  end
end

function ctld.showLoadZones(group)
  local seconds = CTD.config.farp.displayCirclesFor or 60
  local drawn = 0
  for _, farp in ipairs(CTD.logistics.farps()) do
    ctld.ensureFarpZone(farp)
    drawn = drawn + ctld.drawLoadZones(farp)
  end
  if CTD.logistics.refreshMapLabels then CTD.logistics.refreshMapLabels() end
  ctld.reply(group, string.format("Logistics zones shown for %d seconds. Crate counts stay on the map.", seconds))
  return drawn
end

function ctld.attachReturnCommand(inst, group, unit)
  if not group or not MENU_GROUP_COMMAND then return end
  group.CTDReturnParents = group.CTDReturnParents or {}
  local parents = {}
  if group.CTLDTopmenu then table.insert(parents, group.CTLDTopmenu) end
  if group.MyTopCratesMenu then table.insert(parents, group.MyTopCratesMenu) end
  for _, parent in ipairs(parents) do
    if not group.CTDReturnParents[parent] then
      local commands = {
        { "Show logistics zones", function() ctld.showLoadZones(group) end },
        { "Return crates to tent", function() ctld.returnCratesToTent(inst, group, unit) end },
        { "Decommission FARP", function() ctld.decommissionFarpNearby(inst, group, ctld.liveUnit(group, unit) or unit) end },
      }
      for _, command in ipairs(commands) do
        local item = MENU_GROUP_COMMAND:New(group, command[1], parent, command[2])
        if item and item.Refresh then item:Refresh() end
      end
      group.CTDReturnParents[parent] = true
    end
  end
end

function ctld.liveUnit(group, fallback)
  local function alive(u)
    if not u or not u.GetVec2 then return nil end
    if u.IsAlive and not u:IsAlive() then return nil end
    local point = u:GetVec2()
    if point and point.x then return u end
  end
  if group and group.GetUnits then
    local units = group:GetUnits() or {}
    for _, u in pairs(units) do
      if u and u.GetPlayerName and u:GetPlayerName() and alive(u) then return u end
    end
    for _, u in pairs(units) do
      if alive(u) then return u end
    end
  end
  return alive(fallback)
end

function ctld.nearestTent(point, radius)
  local best, bestDist
  for _, static in ipairs(CTD.dcs.staticObjects()) do
    if isLogisticsTent(static) then
      local d = util.distance(static, point)
      if d <= radius and (not bestDist or d < bestDist) then best, bestDist = static, d end
    end
  end
  return best
end

-- The helicopter parks at the tent. The saved FARP point can be the pad or the zone center,
-- which is far enough away that a 500 m check from the helicopter misses.
function ctld.farpForReturn(point)
  local reach = CTD.config.farp.loadRadius or 150
  local tent = ctld.nearestTent(point, reach)
  local farp = CTD.logistics.farpAt(tent or point, tent and 1000 or 500)
  if farp or not tent then return farp, tent end
  local pad, padDist
  for _, static in ipairs(CTD.dcs.staticObjects()) do
    local kind = static.typeName or ""
    if (kind == "FARP" or kind == "Invisible FARP" or kind == "SINGLE_HELIPAD") and static.side ~= "red" then
      local d = util.distance(static, tent)
      if d <= 400 and (not padDist or d < padDist) then pad, padDist = static, d end
    end
  end
  local spot = pad or tent
  local name = (pad and pad.name and pad.name ~= "" and pad.name) or (tent.name ~= "" and tent.name) or "FARP"
  if CTD.state.farps[name] then return CTD.state.farps[name], tent end
  return CTD.logistics.register(name, spot, {
    editor = true,
    label = CTD.logistics.pickFarpName(),
  }), tent
end

function ctld.returnCratesToTent(inst, group, unit)
  unit = ctld.liveUnit(group, unit) or unit
  local point = unit and unit.GetVec2 and unit:GetVec2()
  local farp = point and ctld.farpForReturn(point)
  if not farp then
    ctld.reply(group, "Park within 150 m of the FARP tent, then return the crates.")
    return
  end
  local reach = CTD.config.farp.loadRadius or 150
  if inst and ctld.spawnedCratesNearby(inst, point, reach) == 0 then
    local worth = 0
    local removed = 0
    for name, cargo in pairs(inst.DynamicCargo or {}) do
      local pos = ctld.cargoVec2(cargo)
      if pos and util.distance(pos, point) <= reach then
        worth = worth + CTD.logistics.crateWorth(cargo.GetName and cargo:GetName() or name)
        if cargo.Destroy then cargo:Destroy(false) end
        inst.DynamicCargo[name] = nil
        removed = removed + 1
      end
    end
    if removed > 0 then
      local added = CTD.logistics.returnCrates(farp, worth)
      ctld.reply(group, string.format("%d crates returned to %s stock (now %s).", added, CTD.logistics.displayName(farp),
        CTD.logistics.hasUnlimitedCrates(farp) and "unlimited" or tostring(farp.crates)))
      return
    end
  end
  if not inst or not inst._RemoveCratesNearby then return end
  local previous = inst.CrateDistance
  inst.CrateDistance = math.max(previous or 50, CTD.config.farp.loadRadius or 150)
  local ok, err = pcall(inst._RemoveCratesNearby, inst, group, unit)
  inst.CrateDistance = previous
  if not ok then util.log("return crates failed: %s", tostring(err)) end
end

-- Manage Crates already has eight MOOSE entries. The return command also sits on the CTLD
-- menu itself, and it is added again whenever MOOSE rebuilds that menu.
-- A player who just entered has no MenusDone entry. Their CTLD menu is cleared in DCS and in the
-- MOOSE index first, so the rebuild below really adds it.
function ctld.resetEnteringMenus(inst)
  local set = inst.PilotGroups
  if not set or not set.GetSetObjects or not CTD.dcs.resetGroupMenu then return end
  inst.MenusDone = inst.MenusDone or {}
  for _, group in pairs(set:GetSetObjects() or {}) do
    local unit = group.GetFirstUnitAlive and group:GetFirstUnitAlive()
    local unitName = unit and unit.GetName and unit:GetName()
    if unitName and unit.IsPlayer and unit:IsPlayer() and not inst.MenusDone[unitName] then
      CTD.dcs.resetGroupMenu(group, "CTLD")
      group.CTLDTopmenu = nil
      group.MyTopCratesMenu = nil
      group.CTDReturnParents = nil
    end
  end
end

-- Each troop entry loads one squad when clicked. MOOSE builds a submenu with "1".."5" under it.
function ctld.flattenTroopMenus(inst, group, unit)
  if not group or not MENU_GROUP_COMMAND or type(group.CTLD_TroopMenus) ~= "table" then return end
  local menus = group.CTLD_TroopMenus
  group.CTLD_TroopMenus = {}
  for item, menu in pairs(menus) do
    local parent = menu and menu.ParentMenu
    local cargo = inst._FindTroopsCargoObject and inst:_FindTroopsCargoObject(item)
    if parent and cargo and menu.Remove then
      local text = menu.MenuText or item
      pcall(function() menu:Remove() end)
      local ok, err = pcall(function()
        local command = MENU_GROUP_COMMAND:New(group, text, parent, inst._LoadTroops, inst, group, unit, cargo)
        if command and command.Refresh then command:Refresh() end
      end)
      if not ok then util.log("troop menu %s: %s", tostring(text), tostring(err)) end
    end
  end
end

function ctld.afterMenus(inst)
  if not UNIT or not UNIT.FindByName then return end
  for key, value in pairs(inst.CtldUnits or {}) do
    local unitName = type(value) == "string" and value or key
    if type(unitName) == "string" then
      local unit = UNIT:FindByName(unitName)
      local group = unit and unit.GetGroup and unit:GetGroup()
      ctld.flattenTroopMenus(inst, group, unit)
      ctld.attachReturnCommand(inst, group, unit)
    end
  end
end

function ctld.installMenus(inst)
  local refresh = inst._RefreshF10Menus
  if not refresh then return end
  function inst:_RefreshF10Menus()
    ctld.resetEnteringMenus(self)
    local ok, err = pcall(refresh, self)
    if not ok then util.log("CTLD menu build failed: %s", tostring(err)) end
    ctld.afterMenus(self)
  end
end

function ctld.pilotPoint(group, unit)
  if unit and unit.GetVec2 then
    local point = unit:GetVec2()
    if point and point.x then return point end
  end
  if group and group.GetVec2 then
    local point = group:GetVec2()
    if point and point.x then return point end
  end
  if unit and unit.GetCoordinate then
    local coord = unit:GetCoordinate()
    if coord and coord.GetVec2 then return coord:GetVec2() end
  end
  if group and group.GetCoordinate then
    local coord = group:GetCoordinate()
    if coord and coord.GetVec2 then return coord:GetVec2() end
  end
end

function ctld.farpCargo(inst)
  local wanted = CTD.config.kits.farp.name
  for _, list in ipairs({ inst.Cargo_Crates, inst.Cargo_Statics }) do
    for _, cargo in pairs(list or {}) do
      local name = cargo.GetName and cargo:GetName() or cargo.Name
      if name == wanted then return cargo end
    end
  end
end

-- Pack turns the pad, tent, and service pieces back into FARP crates. They are ordinary CTLD cargo.
function ctld.decommissionFarpNearby(inst, group, unit)
  local point = ctld.pilotPoint(group, unit)
  if not point then
    ctld.reply(group, "Cannot find the helicopter, so the FARP was left up.")
    return false
  end
  local reach = CTD.config.farp.packRadius or 150
  local farp = CTD.logistics.nearestPackableFarp(point, reach)
  if not farp then
    local lc = CTD.logistics.nearestLogisticsCenter(point, reach)
    if lc then
      ctld.reply(group, CTD.logistics.displayName(lc) .. " is a logistics center. It stays up.")
    else
      ctld.reply(group, string.format("No FARP within %d m. Land next to the tent and decommission again.", reach))
    end
    return false
  end
  local cargo = ctld.farpCargo(inst)
  if not cargo or not inst._GetCrates then
    ctld.reply(group, "FARP crates are not on the CTLD list, so " .. farp.name .. " was left up.")
    return false
  end
  local count = CTD.logistics.farpCrateCount()
  local placed = inst:_GetCrates(group, unit, cargo, count, false, true, true)
  if placed ~= true then
    ctld.reply(group, farp.name .. " is still up. The crate was not placed.")
    return false
  end
  local packed = CTD.logistics.decommissionFarp(farp.name)
  local label = packed and (packed.label or packed.name) or farp.name
  ctld.reply(group, string.format(
    "%s packed. %d FARP crate%s on the ground. The pad model stays until the next restart, then it is gone. Load the crate and build it somewhere else, or return it to a logistics center or a FARP tent.",
    label, count, count == 1 and " is" or "s are"))
  return true
end

function ctld.mashCargo(inst)
  local wanted = CTD.config.kits.mash.name
  for _, list in ipairs({ inst.Cargo_Crates, inst.Cargo_Statics }) do
    for _, cargo in pairs(list or {}) do
      local name = cargo.GetName and cargo:GetName() or cargo.Name
      if name == wanted then return cargo end
    end
  end
end

-- Pack turns the hospital tent back into the six MASH crates. They are ordinary CTLD cargo
-- statics, so a utility helicopter loads them from CTLD and the Chinook loads them from rearm/refuel.
function ctld.packMashNearby(inst, group, unit, announceMiss)
  local point = ctld.pilotPoint(group, unit)
  if not point then
    if announceMiss then ctld.reply(group, "Cannot find the helicopter, so the MASH was left up.") end
    return false, false
  end
  local reach = CTD.config.mash.packRadius or 100
  local name = CTD.logistics.nearestPlayerMash(point, reach)
  if not name then
    if announceMiss then
      ctld.reply(group, string.format("No MASH within %d m. Land next to the hospital tent and pack again.", reach))
    end
    return false, false
  end
  local cargo = ctld.mashCargo(inst)
  if not cargo or not inst._GetCrates then
    ctld.reply(group, "MASH crates are not on the CTLD list, so the tent was left up.")
    return false, true
  end
  local count = CTD.config.mash.crates or 6
  local placed = inst:_GetCrates(group, unit, cargo, count, false, true, true)
  if placed ~= true then
    ctld.reply(group, name .. " is still up. The crates were not placed.")
    return false, true
  end
  local mash = CTD.logistics.packMash(name)
  local patients = mash and mash.patients or 0
  local label = mash and CTD.logistics.mashCallsign(mash) or "MASH"
  local text = string.format("%s packed. %d MASH crates are on the ground. Load them with CTLD, or with the Chinook rearm and refuel cargo menu.", label, count)
  if patients > 0 then
    text = text .. string.format(" The %d patients there are no longer at a hospital.", patients)
  end
  ctld.reply(group, text)
  return true, true
end

function ctld.outpostCargo(inst)
  local wanted = CTD.config.kits.outpost.name
  for _, list in ipairs({ inst.Cargo_Crates, inst.Cargo_Statics }) do
    for _, cargo in pairs(list or {}) do
      local name = cargo.GetName and cargo:GetName() or cargo.Name
      if name == wanted then return cargo end
    end
  end
end

-- Pack turns the outpost tent back into its build crates. Same cargo path as a MASH.
function ctld.packOutpostNearby(inst, group, unit, announceMiss)
  local point = ctld.pilotPoint(group, unit)
  if not point then
    if announceMiss then ctld.reply(group, "Cannot find the helicopter, so the outpost was left up.") end
    return false, false
  end
  local reach = (CTD.config.blueOutpost and CTD.config.blueOutpost.packRadius) or 100
  local name = CTD.logistics.nearestBlueOutpost(point, reach)
  if not name then
    if announceMiss then
      ctld.reply(group, string.format("No outpost within %d m. Land next to the outpost and pack again.", reach))
    end
    return false, false
  end
  local allowed, why = CTD.logistics.canPackBlueOutpost(name)
  if not allowed then
    ctld.reply(group, why)
    return false, true
  end
  local cargo = ctld.outpostCargo(inst)
  if not cargo or not inst._GetCrates then
    ctld.reply(group, "Outpost crates are not on the CTLD list, so the outpost was left up.")
    return false, true
  end
  local count = CTD.config.kits.outpost.crates or 1
  local placed = inst:_GetCrates(group, unit, cargo, count, false, true, true)
  if placed ~= true then
    ctld.reply(group, name .. " is still up. The crates were not placed.")
    return false, true
  end
  local packed, packWhy = CTD.logistics.packBlueOutpost(name)
  if not packed then
    ctld.reply(group, packWhy or name .. " is still up.")
    return false, true
  end
  local noun = count == 1 and "crate is" or "crates are"
  ctld.reply(group, string.format("%s packed. %d outpost %s on the ground. Load them with CTLD, or with the Chinook rearm and refuel cargo menu.", name, count, noun))
  return true, true
end

function ctld.installHooks(inst)
  local packNearby = inst._PackCratesNearby
  if packNearby then
    function inst:_PackCratesNearby(Group, Unit, ...)
      local packed, found = ctld.packMashNearby(self, Group, Unit, false)
      if found then return packed end
      packed, found = ctld.packOutpostNearby(self, Group, Unit, false)
      if found then return packed end
      return packNearby(self, Group, Unit, ...)
    end
  end

  -- Per-FARP crate stock. LCs and ships are unlimited; FARP construction crates only come from LCs and ships.
  -- Packing a MASH or an outpost places crates that already exist. It does not draw them from FARP stock.
  -- Outpost crates themselves come only from a logistics center or a FARP tent.
  function inst:CanGetCrates(Group, Unit, Cargo, number, drop, pack)
    if pack then return true end
    local point = Unit and Unit.GetVec2 and Unit:GetVec2()
    local cargoName = Cargo and Cargo.GetName and Cargo:GetName() or ""
    local kit = kitName(cargoName)
    if kit == "outpost" then
      local source = point and CTD.logistics.outpostCrateSource(point)
      if not source then
        ctld.reply(Group, CTD.logistics.blueOutpostReasons().crates)
        return false
      end
      local count = tonumber(number) or (Cargo.GetCratesNeeded and Cargo:GetCratesNeeded()) or 1
      if not CTD.logistics.takeCrates(source, count) then
        ctld.reply(Group, string.format("%s only has %d crates left. Ask a C-130 or a convoy to resupply it.", CTD.logistics.displayName(source), source.crates))
        return false
      end
      return true
    end
    local farp = point and CTD.logistics.farpAt(point)
    if not farp and point and CTD.logistics.nearestTent then
      local tent = CTD.logistics.nearestTent(point, CTD.config.farp.loadRadius or 150)
      if tent then farp = CTD.logistics.farpAt(tent, 1000) end
    end
    if not farp then return true end
    -- Testing: a FARP tent hands out FARP crates from its own stock. General supply stays at a logistics center or a ship.
    if CTD.logistics.isGeneralSupply(cargoName) and not CTD.logistics.hasUnlimitedCrates(farp) then
      ctld.reply(Group, "General supply crates are only available at Logistics Centers and ships.")
      return false
    end
    if kit == "farp" and not CTD.logistics.hasUnlimitedCrates(farp) and not (CTD.config.farp and CTD.config.farp.farpCratesFromTents) then
      ctld.reply(Group, "FARP crates are only available at Logistics Centers and ships.")
      return false
    end
    local count = tonumber(number) or Cargo:GetCratesNeeded() or 1
    if not CTD.logistics.takeCrates(farp, count) then
      ctld.reply(Group, string.format("%s only has %d crates left. Ask a C-130 or a convoy to resupply it.", CTD.logistics.displayName(farp), farp.crates))
      return false
    end
    return true
  end

  function inst:OnAfterRemoveCratesNearby(From, Event, To, Group, Unit, Cargotable)
    local farp = Unit and CTD.logistics.farpAt(Unit:GetVec2(), 500)
    if farp and Cargotable then
      local worth = 0
      for _, cargo in pairs(Cargotable) do
        local name = cargo.GetName and cargo:GetName() or ""
        worth = worth + CTD.logistics.crateWorth(name)
      end
      local added = CTD.logistics.returnCrates(farp, worth)
      if added > 0 then
        ctld.reply(Group, string.format("%d crates returned to %s stock (now %s).", added, CTD.logistics.displayName(farp),
          CTD.logistics.hasUnlimitedCrates(farp) and "unlimited" or tostring(farp.crates)))
      end
    end
  end

  function inst:OnAfterTroopsDeployed(From, Event, To, Group, Unit, Troops)
    if not Troops or not Troops:IsAlive() then return end
    local wp = CTD.markers.wpzoneFor(Troops:GetVec2())
    if wp then Troops:RouteGroundTo(COORDINATE:NewFromVec2(wp), 15, "Off Road", 2) end
    -- MOOSE CTLD (435e663) passes the GROUP SpawnFromVec2 returned. Its name is
    -- "<template>-<random>#001", not the template. A JTAC squad lasers from that group.
    if CTD.jtac and CTD.jtac.adopt then CTD.jtac.adopt(Troops) end
  end

  -- Mark the FARP when the countdown starts. The placeholder vehicle spawn can fail, and
  -- waiting for it is what left the last site unsaved.
  function inst:OnBeforeCratesBuild(From, Event, To, Group, Unit, cargoName)
    if type(cargoName) == "table" and cargoName.GetName then cargoName = cargoName:GetName() end
    if CTD.logistics.isGeneralSupply(cargoName) then
      ctld.reply(Group, "General supply is not a FARP. Drop it at a FARP tent and use Return crates to tent. Each crate adds 5.")
      return false
    end
    if cargoName == ctld.fatcowName() then
      local unitName = Unit and Unit.GetName and Unit:GetName()
      for _, cow in pairs(ctld.fatCows) do
        if cow.unitName == unitName then
          ctld.reply(Group, "This aircraft already has a Fat Cow up. It ends when you lift off. Build the next crate after that.")
          return false
        end
      end
    end
    return true
  end

  function inst:OnAfterCratesBuildStarted(From, Event, To, Group, Unit, cargoName)
    if type(cargoName) == "table" and cargoName.GetName then cargoName = cargoName:GetName() end
    if CTD.logistics.isGeneralSupply(cargoName) then return end
    if cargoName ~= CTD.config.kits.farp.name then return end
    local point = ctld.buildPoint(Unit) or (Unit and Unit.GetVec2 and Unit:GetVec2())
    if not point then return end
    local player = Unit and Unit.GetPlayerName and Unit:GetPlayerName() or "A pilot"
    local farp, reason = CTD.logistics.buildFarp(point, player)
    if not farp then ctld.reply(Group, "FARP was not marked: " .. tostring(reason)) end
  end

  function inst:OnAfterCratesBuild(From, Event, To, Group, Unit, Vehicle)
    if not Group or not Vehicle then return end
    local kit = templateKit(Vehicle:GetName())
    if kit == "generalSupply" or CTD.logistics.isGeneralSupply(Vehicle:GetName()) then
      Vehicle:Destroy(false)
      ctld.reply(Group, "General supply is not a FARP. Use Return crates to tent. Each crate adds 5 to that FARP.")
      return
    end
    if not kit then
      if ctld.isNasamsGroup(Vehicle) then ctld.rebuildNasams() end
      -- Vehicle is the spawned GROUP, named "<template>-<random>#001". A JTAC Humvee lasers here.
      if CTD.jtac and CTD.jtac.adopt then CTD.jtac.adopt(Vehicle) end
      return
    end
    local point = Vehicle:GetVec2()
    local behind = ctld.buildPoint(Unit)
    if behind then point = behind end
    local player = Unit and Unit:GetPlayerName() or "A pilot"
    local ok, reason
    if kit == "farp" then
      -- The spawned group is only the Humvee template CTLD needs in order to finish the build.
      Vehicle:Destroy(false)
      if not CTD.logistics.farpNear(point, 400) then
        local farp, reason = CTD.logistics.buildFarp(point, player)
        if not farp then ctld.reply(Group, "FARP was not marked: " .. tostring(reason)) end
      end
      return
    elseif kit == "mash" then
      ok, reason = CTD.logistics.buildMash(point, player)
    elseif kit == "outpost" then
      local objectName = Vehicle.GetName and Vehicle:GetName() or nil
      ok, reason = CTD.logistics.buildBlueOutpost(point, player, objectName)
    elseif kit == "uhRepair" then
      Vehicle:Destroy(false)
      ctld.finishFatcow(Group, Unit)
      return
    end
    if ok then
      -- The MASH kit is a placeholder and is removed. The outpost kit is the outpost unit, so it stays.
      if kit ~= "outpost" then Vehicle:Destroy(false) end
    else
      ctld.reply(Group, string.format("Cannot build here: %s. Pack the kit (CTLD > Pack) and move it.", tostring(reason)))
    end
  end
end

function ctld.fatcowKit()
  return CTD.config.kits and CTD.config.kits.uhRepair or {}
end

function ctld.fatcowName()
  return ctld.fatcowKit().name or "Fatcow Crate"
end

function ctld.fatcowCrates()
  return ctld.fatcowKit().crates or 1
end

function ctld.fatcowAboardMax()
  return ctld.fatcowKit().aboard or 3
end

function ctld.fatcowAboardCount(loaded)
  local n = 0
  for _, item in ipairs(loaded and loaded.Cargo or {}) do
    local name = item.GetName and item:GetName() or item.Name
    if name == ctld.fatcowName() then n = n + 1 end
  end
  return n
end

function ctld.fatcowMass()
  return ctld.fatcowKit().mass or 300
end

function ctld.fatcowBuildSeconds()
  return ctld.fatcowKit().buildSeconds or 20
end

function ctld.fatcowAhead()
  return ctld.fatcowKit().ahead or 25
end

function ctld.fatcowPadSide()
  return ctld.fatcowKit().padSide or 40
end

function ctld.fatcowLifetime()
  return ctld.fatcowKit().lifetime or 1800
end

-- DCS Unit.inAir is wheels-off. MOOSE InAir treats a helicopter under about 60 m as landed.
function ctld.airborne(inst, unit)
  if not unit then return true end
  local dcsUnit = unit.GetDCSObject and unit:GetDCSObject()
  if dcsUnit and dcsUnit.inAir then
    local ok, air = pcall(dcsUnit.inAir, dcsUnit)
    if ok then return air == true end
  end
  if inst and inst.IsUnitInAir then
    local ok, air = pcall(inst.IsUnitInAir, inst, unit)
    if ok then return air == true end
  end
  if unit.InAir then return unit:InAir() == true end
  return false
end

function ctld.pointAhead(point, headingDeg, meters)
  if not point then return nil end
  return util.offset(point, math.rad(headingDeg or 0), meters or 0)
end

function ctld.behindPoint(unit)
  local point = unit and unit.GetVec2 and unit:GetVec2()
  if not point then return nil end
  local heading = unit.GetHeading and unit:GetHeading() or 0
  local airframe = CTD.config.airframes[unit.GetTypeName and unit:GetTypeName() or ""]
  local length = airframe and airframe.length or 15
  return ctld.pointAhead(point, heading + 180, length / 2 + 10)
end

function ctld.makeFatcowCargo(template)
  local name = ctld.fatcowName()
  local templates = template and template.GetTemplates and template:GetTemplates() or {}
  local sorte = template and template.GetType and template:GetType() or "FOB"
  if CTLD_CARGO and CTLD_CARGO.New then
    return CTLD_CARGO:New(nil, name, templates, sorte, true, false, ctld.fatcowCrates(), nil, false, ctld.fatcowMass(), nil, "FARP MASH AND FATCOW")
  end
  return {
    Name = name,
    GetName = function() return name end,
    GetCratesNeeded = function() return ctld.fatcowCrates() end,
    GetTemplates = function() return templates end,
    GetType = function() return sorte end,
    GetMass = function() return ctld.fatcowMass() end,
    WasDropped = function() return false end,
    SetWasDropped = function() end,
    SetHasMoved = function() end,
  }
end

function ctld.loadedHold(inst, unit)
  local name = unit and unit.GetName and unit:GetName()
  if not inst or not name then return nil end
  inst.Loaded_Cargo = inst.Loaded_Cargo or {}
  local loaded = inst.Loaded_Cargo[name]
  if not loaded then
    loaded = { Troopsloaded = 0, Cratesloaded = 0, Cargo = {} }
    inst.Loaded_Cargo[name] = loaded
  end
  loaded.Cargo = loaded.Cargo or {}
  return loaded
end

function ctld.inLoadZone(inst, unit)
  if not inst or not inst.IsUnitInZone or not CTLD or not CTLD.CargoZoneType then return true end
  local ok, inside = pcall(inst.IsUnitInZone, inst, unit, CTLD.CargoZoneType.LOAD)
  if ok and inside then return true end
  if CTLD.CargoZoneType.SHIP then
    local okShip, ship = pcall(inst.IsUnitInZone, inst, unit, CTLD.CargoZoneType.SHIP)
    if okShip and ship then return true end
  end
  return false
end

-- Get Crates for this kit does not spawn a static beside the aircraft. One crate goes into
-- CTLD Loaded_Cargo, which is how a utility helicopter carries crates. The Chinook cargo bay stays free.
-- The normal airframe crate limit does not apply. The hold stops at fatcowAboardMax, which is 3.
function ctld.loadFatcowAboard(inst, group, unit, template, number)
  if ctld.airborne(inst, unit) then
    ctld.reply(group, "Land in the logistics zone before taking a Fatcow crate aboard.")
    return false
  end
  if not ctld.inLoadZone(inst, unit) then
    ctld.reply(group, "A Fatcow crate is picked up inside a logistics zone.")
    return false
  end
  local loaded = ctld.loadedHold(inst, unit)
  if not loaded then return false end
  local caps = inst._GetUnitCapabilities and inst:_GetUnitCapabilities(unit) or {}
  if caps.crates == false or caps.cratelimit == 0 then
    ctld.reply(group, "This aircraft cannot carry a Fatcow crate.")
    return false
  end
  local have = ctld.fatcowAboardCount(loaded)
  local maxAboard = ctld.fatcowAboardMax()
  if have >= maxAboard then
    ctld.reply(group, string.format("This aircraft already has %d Fatcow crates aboard. Each one builds its own Fat Cow.", maxAboard))
    return false
  end
  local maxweight = caps.cargomaxweight or caps.maxweight
  if type(maxweight) == "number" and maxweight > 0 then
    local mass = (loaded.Troopsloaded or 0) * (CTD.config.troopWeight or 100)
    for _, item in ipairs(loaded.Cargo) do
      mass = mass + (item.GetMass and item:GetMass() or 0)
    end
    if mass + ctld.fatcowMass() > maxweight then
      ctld.reply(group, "The aircraft is too heavy for another Fatcow crate.")
      return false
    end
  end
  -- One crate per selection, even when the menu asks for more.
  local take = 1
  if tonumber(number) and tonumber(number) < 1 then take = 0 end
  if take < 1 then
    ctld.reply(group, "The aircraft has no crate room left for a Fatcow crate.")
    return false
  end
  if inst.CanGetCrates and not inst:CanGetCrates(group, unit, template or { GetName = ctld.fatcowName, GetCratesNeeded = ctld.fatcowCrates }, take, false, false) then
    return false
  end
  loaded.Cargo[#loaded.Cargo + 1] = ctld.makeFatcowCargo(template)
  loaded.Cratesloaded = (loaded.Cratesloaded or 0) + take
  if inst._UpdateUnitCargoMass then pcall(inst._UpdateUnitCargoMass, inst, unit) end
  if inst._RefreshDropCratesMenu then pcall(inst._RefreshDropCratesMenu, inst, group, unit) end
  ctld.reply(group, string.format("Fatcow crate aboard (%d of %d). Each one builds its own Fat Cow. The Chinook cargo bay can still take warehouse fuel and ammunition. Land and choose Drop crates.", have + 1, maxAboard))
  return true
end

function ctld.unloadFatcowCrate(inst, group, unit)
  unit = ctld.liveUnit(group, unit) or unit
  if not unit or not inst then return false end
  if ctld.airborne(inst, unit) then
    ctld.reply(group, "Land before you unload a Fatcow crate.")
    return false
  end
  local loaded = inst.Loaded_Cargo and inst.Loaded_Cargo[unit:GetName()]
  if not loaded or type(loaded.Cargo) ~= "table" then
    ctld.reply(group, "No Fatcow crates are aboard.")
    return false
  end
  local index, cargo
  for i, item in ipairs(loaded.Cargo) do
    local name = item.GetName and item:GetName() or item.Name
    if name == ctld.fatcowName() then index, cargo = i, item break end
  end
  if not index then
    ctld.reply(group, "No Fatcow crates are aboard.")
    return false
  end
  table.remove(loaded.Cargo, index)
  loaded.Cratesloaded = math.max(0, (loaded.Cratesloaded or 1) - 1)
  local behind = ctld.behindPoint(unit)
  if inst._GetCrates then
    pcall(inst._GetCrates, inst, group, unit, cargo, 1, true, false, true, true)
    ctld.retargetFatcowCrate(inst, behind)
  end
  if inst._UpdateUnitCargoMass then pcall(inst._UpdateUnitCargoMass, inst, unit) end
  local left = 0
  for _, item in ipairs(loaded.Cargo) do
    local name = item.GetName and item:GetName() or item.Name
    if name == ctld.fatcowName() then left = left + 1 end
  end
  ctld.reply(group, string.format("Fatcow crate is on the ground behind the aircraft. %d still aboard. Build crates. One crate is one Fat Cow, and that build takes %d seconds.", left, ctld.fatcowBuildSeconds()))
  return true
end

function ctld.retargetFatcowCrate(inst, point)
  if not point or not inst or not inst.Spawned_Cargo or not SPAWNSTATIC or not COORDINATE then return end
  local cargo
  for _, item in pairs(inst.Spawned_Cargo) do
    local name = item.GetName and item:GetName() or item.Name
    if name == ctld.fatcowName() then cargo = item end
  end
  if not cargo then return end
  local old = cargo.GetPositionable and cargo:GetPositionable()
  if old and old.Destroy then pcall(old.Destroy, old, false) end
  local spot = COORDINATE:NewFromVec2(util.toVec2(point))
  local spawned
  local ok = pcall(function()
    local obj = SPAWNSTATIC:NewFromType(inst.basetype or "cds_crate", "Cargos", country.id.USA)
    obj:InitCargoMass(ctld.fatcowMass())
    obj:InitCargo(true)
    spawned = obj:SpawnFromCoordinate(spot, 0, ctld.fatcowName() .. "-" .. math.random(1000, 9999))
  end)
  if ok and spawned then cargo.Positionable = spawned end
end

function ctld.fatcowReadyToBuild(inst, group, unit)
  local point = ctld.pilotPoint(group, unit)
  if not point or not inst or not inst.Spawned_Cargo then return false end
  local reach = inst.CrateDistance or 50
  local found = 0
  for _, crate in pairs(inst.Spawned_Cargo) do
    local name = crate.GetName and crate:GetName() or crate.Name
    local dropped = not crate.WasDropped or crate:WasDropped()
    if name == ctld.fatcowName() and dropped then
      local body = crate.GetPositionable and crate:GetPositionable()
      local pos = ctld.cargoVec2(body) or ctld.cargoVec2(crate)
      if pos and util.distance(pos, point) <= reach then found = found + 1 end
    end
  end
  return found >= ctld.fatcowCrates()
end

-- Drop crates lists every set and a 1/2/3 count. A Fatcow crate is one click: Drop crates, then Fatcow.
function ctld.installFatcowDropMenu(inst)
  local refresh = inst._RefreshDropCratesMenu
  if not refresh then return end
  function inst:_RefreshDropCratesMenu(Group, Unit)
    local loaded = self.Loaded_Cargo and Unit and Unit.GetName and self.Loaded_Cargo[Unit:GetName()]
    local held = {}
    local others = 0
    if loaded and type(loaded.Cargo) == "table" then
      local keep = {}
      for _, item in ipairs(loaded.Cargo) do
        local name = item.GetName and item:GetName() or item.Name
        if name == ctld.fatcowName() then
          held[#held + 1] = item
        else
          keep[#keep + 1] = item
          others = others + 1
        end
      end
      loaded.Cargo = keep
      if type(loaded.Cratesloaded) == "number" then
        loaded.Cratesloaded = math.max(0, loaded.Cratesloaded - #held)
      end
    end
    local ok, err = pcall(refresh, self, Group, Unit)
    if loaded and #held > 0 then
      for _, item in ipairs(held) do loaded.Cargo[#loaded.Cargo + 1] = item end
      if type(loaded.Cratesloaded) == "number" then loaded.Cratesloaded = loaded.Cratesloaded + #held end
    end
    if not ok then error(err) end
    local menu = Group and Group.MyTopCratesMenu and Group.MyTopCratesMenu.DropCratesMenu
    if #held > 0 and menu and MENU_GROUP_COMMAND then
      if others == 0 and menu.RemoveSubMenus then pcall(menu.RemoveSubMenus, menu) end
      MENU_GROUP_COMMAND:New(Group, "Fatcow", menu, function()
        ctld.unloadFatcowCrate(self, Group, ctld.liveUnit(Group, Unit) or Unit)
      end)
    end
    return self
  end
end

function ctld.installFatcow(inst)
  if not inst then return end
  ctld.installFatcowDropMenu(inst)
  local getCrates = inst._GetCrates
  if getCrates then
    function inst:_GetCrates(Group, Unit, Cargo, number, drop, pack, quiet, suppress)
      local cname = Cargo and Cargo.GetName and Cargo:GetName()
      if cname == ctld.fatcowName() and not drop and not pack then
        return ctld.loadFatcowAboard(self, Group, Unit, Cargo, number)
      end
      return getCrates(self, Group, Unit, Cargo, number, drop, pack, quiet, suppress)
    end
  end
  local build = inst._BuildCrates
  if build then
    function inst:_BuildCrates(Group, Unit, Engineering, MultiDrop)
      local prev = self.buildtime
      if ctld.fatcowReadyToBuild(self, Group, Unit) then
        self.buildtime = ctld.fatcowBuildSeconds()
      end
      local ok, err = pcall(build, self, Group, Unit, Engineering, MultiDrop)
      self.buildtime = prev
      if not ok then error(err) end
      return self
    end
  end
end

function ctld.fatcowFreq(n)
  return 132 + (n % 8) * 0.5
end

function ctld.finishFatcow(group, unit)
  unit = ctld.liveUnit(group, unit) or unit
  if not unit or not unit.GetName then
    ctld.reply(group, "Fat Cow was not placed. The aircraft could not be found.")
    return nil
  end
  if ctld.airborne(ctld.instance, unit) then
    ctld.reply(group, "Fat Cow was not placed. Stay on the ground through the 20 second build.")
    return nil
  end
  local point = unit.GetVec2 and unit:GetVec2()
  local heading = unit.GetHeading and unit:GetHeading() or 0
  -- The pad is a short step to the right. The tent and the other pieces stay in front of the aircraft.
  local spot = ctld.pointAhead(point, heading + 90, ctld.fatcowPadSide())
  if not point or not spot or not CTD.dcs.spawnFatcow then
    ctld.reply(group, "Fat Cow was not placed.")
    return nil
  end
  local unitName = unit:GetName()
  for _, cow in pairs(ctld.fatCows) do
    if cow.unitName == unitName then
      ctld.reply(group, "This aircraft already has a Fat Cow up. It ends when you lift off. Build the next crate after that.")
      return nil
    end
  end
  local n = math.random(1000, 9999)
  local name = string.format("Fat Cow %d", n)
  local freq = ctld.fatcowFreq(n)
  local pieces = CTD.dcs.spawnFatcow(name, point, heading, freq)
  if not pieces then
    ctld.reply(group, "Fat Cow was not placed.")
    return nil
  end
  local now = CTD.dcs.now and CTD.dcs.now() or (timer and timer.getTime()) or 0
  ctld.fatCows[name] = {
    name = name, x = spot.x, y = spot.y, unitName = unitName, freq = freq,
    expiresAt = now + ctld.fatcowLifetime(), bornAt = now, pieces = pieces, shownMinute = nil, airTicks = 0,
  }
  ctld.reply(group, string.format("Fat Cow is up on %.1f AM, callsign Berlin. The tent is %d m ahead. It lasts 30 minutes while this aircraft stays on the ground. The pad is empty until fuel or ammunition is unloaded beside it.", freq, ctld.fatcowAhead() + 5))
  ctld.watchFatcows()
  return ctld.fatCows[name]
end

function ctld.removeFatcow(name, reason)
  local cow = ctld.fatCows[name]
  if not cow then return end
  ctld.fatCows[name] = nil
  for _, piece in ipairs(cow.pieces or { name }) do
    if piece == name and CTD.dcs.destroyFatcowPad then
      CTD.dcs.destroyFatcowPad(piece)
    else
      if CTD.dcs.destroyNamed then CTD.dcs.destroyNamed(piece) end
      if CTD.dcs.destroyStatic then CTD.dcs.destroyStatic(piece) end
      if CTD.dcs.destroyUnit then CTD.dcs.destroyUnit(piece) end
    end
  end
  if cow.unitName and CTD.dcs.messageToUnit then
    local text = reason == "air" and "Fat Cow is gone. The aircraft left the ground."
      or reason == "time" and "Fat Cow is gone. The 30 minutes ran out."
      or "Fat Cow is gone."
    CTD.dcs.messageToUnit(cow.unitName, text, 20, true)
  end
end

function ctld.watchFatcows()
  local now = CTD.dcs.now and CTD.dcs.now() or 0
  local lookup = UNIT and UNIT.FindByName
  for name, cow in pairs(ctld.fatCows) do
    local unit = lookup and UNIT:FindByName(cow.unitName)
    local dead = unit and unit.IsAlive and not unit:IsAlive()
    local missing = lookup and not unit and now > (cow.bornAt or 0) + 30
    -- The build can finish while the wheels are still light. Liftoff counts only after this settle.
    local settled = now >= (cow.bornAt or 0) + 15
    local airborne = settled and unit and ctld.airborne(nil, unit)
    cow.airTicks = airborne and (cow.airTicks or 0) + 1 or 0
    if dead or missing or cow.airTicks >= 3 then
      ctld.removeFatcow(name, "air")
    elseif now >= cow.expiresAt then
      ctld.removeFatcow(name, "time")
    else
      local minute = math.floor((cow.expiresAt - now) / 60)
      if minute ~= cow.shownMinute and CTD.dcs.messageToUnit then
        cow.shownMinute = minute
        CTD.dcs.messageToUnit(cow.unitName, string.format("Fat Cow: %d min left.", minute), 15, true)
      end
    end
  end
end

function ctld.nearestFatcow(point, radius)
  local best, bestDist
  for _, cow in pairs(ctld.fatCows) do
    local d = util.distance(cow, point)
    if d <= radius and (not bestDist or d < bestDist) then best, bestDist = cow, d end
  end
  return best
end

-- DCS names a warehouse pack callsign|time|PKGn, whatever 3D model the player picked.
-- https://forum.dcs.world/topic/355649-cargo-system-guide/
function ctld.warehouseCargoName(name)
  return type(name) == "string" and string.match(name, "|PKG%d+$") ~= nil
end

function ctld.readCargoInventory(cargo)
  if not cargo or not cargo.GetStorageObject then return nil, false end
  local okStore, storage = pcall(cargo.GetStorageObject, cargo)
  if not okStore or not storage or not storage.GetInventory then return nil, false end
  local ok, liquids, weapons = pcall(function()
    local _, liq, weap = storage:GetInventory()
    return liq, weap
  end)
  if not ok then return nil, false end
  return { liquids = liquids, weapons = weapons }, true
end

function ctld.inventoryHasStock(inv)
  if type(inv) ~= "table" then return false end
  if type(inv.liquids) == "table" then
    for _, amount in pairs(inv.liquids) do
      if type(amount) == "number" and amount > 0 then return true end
    end
  end
  if type(inv.weapons) == "table" then
    for item, amount in pairs(inv.weapons) do
      if type(amount) == "number" and amount > 0 then return true end
      if type(amount) == "table" then
        for _, count in pairs(amount) do
          if type(count) == "number" and count > 0 then return true end
        end
      end
    end
  end
  return false
end

-- A FARP delivery is cited at about 100 m from the pad. The crate is set down behind the aircraft,
-- so the check uses the same 150 m load radius as a logistics zone.
-- https://forum.dcs.world/topic/391222-rearming-at-a-farp/
function ctld.nearWarehouse(point, radius)
  if not point then return false end
  radius = radius or (CTD.config.farp and CTD.config.farp.loadRadius) or 150
  if ctld.nearestFatcow(point, radius) then return true end
  if CTD.state and CTD.state.farps then
    for _, farp in pairs(CTD.state.farps) do
      if type(farp) == "table" and farp.x and util.distance(farp, point) <= radius then return true end
    end
  end
  if CTD.dcs and CTD.dcs.airbases then
    local ok, list = pcall(CTD.dcs.airbases)
    if ok and type(list) == "table" then
      for _, ab in ipairs(list) do
        if type(ab) == "table" and ab.point and util.distance(ab.point, point) <= radius then return true end
      end
    end
  end
  return false
end

function ctld.destroyCargoObject(cargo)
  if not cargo then return end
  local name = cargo.GetName and cargo:GetName() or cargo.Name
  if cargo.Destroy then pcall(cargo.Destroy, cargo, false) end
  if type(name) == "string" and name ~= "" and CTD.dcs then
    if CTD.dcs.destroyStatic then CTD.dcs.destroyStatic(name) end
    if CTD.dcs.destroyNamed then CTD.dcs.destroyNamed(name) end
  end
end

-- ED deletes a resource cargo when it still has inventory and it is unloaded close to a warehouse.
-- https://forum.dcs.world/topic/382213-cargos-disappears-after-unloading-them/
-- The flight log shows the other half: GetInventory throws because the inventory is already nil,
-- and the crate stays. That shell is what this removes. A crate that still holds stock, and is
-- not beside a Fat Cow, stays on the ground.
function ctld.settleUnloadedCargo(cargo, attempt)
  if not cargo then return nil end
  local name = cargo.GetName and cargo:GetName() or ""
  if name == ctld.fatcowName() or (CTD.logistics and CTD.logistics.isFatCow(name)) then return nil end
  local point = ctld.cargoVec2(cargo)
  local near = ctld.nearWarehouse(point)
  local inv, readable = ctld.readCargoInventory(cargo)
  if ctld.warehouseCargoName(name) and near and (not readable or not ctld.inventoryHasStock(inv)) then
    if not readable and (attempt or 0) < 1 and CTD.after and not cargo._cargoRetry then
      cargo._cargoRetry = true
      CTD.after(2, function() ctld.settleUnloadedCargo(cargo, 1) end)
      return nil
    end
    ctld.destroyCargoObject(cargo)
    return nil
  end
  if readable and ctld.inventoryHasStock(inv) then return ctld.giveCargoToFatcow(cargo) end
  return nil
end

-- Shells saved into the campaign file from earlier flights. They are not editor props.
function ctld.removeSavedWarehouseCargo()
  if not CTD.dcs or not CTD.dcs.staticObjects then return 0 end
  local removed = 0
  for _, static in ipairs(CTD.dcs.staticObjects() or {}) do
    if ctld.warehouseCargoName(static.name) then
      if CTD.dcs.destroyStatic then CTD.dcs.destroyStatic(static.name) end
      if CTD.dcs.destroyNamed then CTD.dcs.destroyNamed(static.name) end
      removed = removed + 1
    end
  end
  if removed > 0 then util.log("removed %d delivered warehouse cargo shells", removed) end
  return removed
end

-- Warehouse fuel and weapons unloaded beside the pad are added to that pad's warehouse.
-- A CTLD crate has an empty storage, so it stays on the ground for Build.
function ctld.giveCargoToFatcow(cargo)
  if not cargo or not cargo.GetStorageObject then return nil end
  local name = cargo.GetName and cargo:GetName() or ""
  if name == ctld.fatcowName() or (CTD.logistics and CTD.logistics.isFatCow(name)) then return nil end
  local inv, readable = ctld.readCargoInventory(cargo)
  if not readable then return nil end
  local liquids, weapons = inv.liquids, inv.weapons
  local point = ctld.cargoVec2(cargo)
  local cow = point and ctld.nearestFatcow(point, CTD.config.farp.loadRadius or 150)
  if not cow or not CTD.dcs.farpWarehouse then return nil end
  local wh = CTD.dcs.farpWarehouse(cow.name)
  if not wh then
    -- The airbase warehouse can appear a couple of seconds after the pad.
    if CTD.after and not cargo._fatcowRetry then
      cargo._fatcowRetry = true
      CTD.after(2, function() ctld.giveCargoToFatcow(cargo) end)
    end
    return nil
  end
  local moved = false
  if type(liquids) == "table" then
    for id, amount in pairs(liquids) do
      local liquid = tonumber(id) or id
      if type(amount) == "number" and amount > 0 and wh.getLiquidAmount and wh.setLiquidAmount then
        local current = 0
        pcall(function() current = wh:getLiquidAmount(liquid) or 0 end)
        pcall(function() wh:setLiquidAmount(liquid, current + amount) end)
        moved = true
      end
    end
  end
  local function addItem(item, amount)
    if type(item) ~= "string" or type(amount) ~= "number" or amount <= 0 or not wh.getItemCount or not wh.setItem then return end
    local current = 0
    pcall(function() current = wh:getItemCount(item) or 0 end)
    pcall(function() wh:setItem(item, current + amount) end)
    moved = true
  end
  if type(weapons) == "table" then
    for item, amount in pairs(weapons) do
      if type(amount) == "table" then
        for nested, count in pairs(amount) do addItem(nested, count) end
      else
        addItem(item, amount)
      end
    end
  end
  if not moved then return nil end
  if cargo.Destroy then pcall(cargo.Destroy, cargo, false) end
  return cow.name
end

return ctld
