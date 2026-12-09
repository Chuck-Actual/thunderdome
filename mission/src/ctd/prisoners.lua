CTD = CTD or {}

local util = CTD.util

-- Survivors of a destroyed red vehicle, and document cases from red columns. A blue player
-- helicopter lands to take them aboard and lands again at a blue FARP or airfield to hand them
-- over. Each prisoner and each case is one step of intel from intel.nextFromPrisoner. Nothing
-- here is saved: survivors, cases, and what a helicopter carries are gone after a restart.
local prisoners = { pickups = {}, cargo = {}, hitAt = {}, handled = {}, serial = 0, testGroups = {} }
CTD.prisoners = prisoners

local function cfg() return CTD.config.prisoners end

local COLUMN_PREFIXES = { "Relief ", "Column ", "Convoy " }

local function inColumn(groupName)
  if type(groupName) ~= "string" then return false end
  for _, prefix in ipairs(COLUMN_PREFIXES) do
    if groupName:sub(1, #prefix) == prefix then return true end
  end
  return false
end

-- Tanks carry a crew of 1 or 2, infantry carriers 2 to 4, a truck its driver.
function prisoners.dismounts(typeName)
  local a = CTD.dcs.unitAttributes and CTD.dcs.unitAttributes(typeName) or nil
  if not a then return math.random(1, 2) end
  if a.Infantry then return 0 end
  if a.IFV or a.APC or a["Infantry carriers"] then return math.random(2, 4) end
  if a.Tanks then return math.random(1, 2) end
  if a.Trucks or a["Unarmed vehicles"] then return 1 end
  return math.random(1, 2)
end

local function gridText(point)
  local grid = CTD.dcs.mgrsGrid and CTD.dcs.mgrsGrid(point) or nil
  if type(grid) == "string" and grid ~= "" then return " near " .. grid end
  return ""
end

local function offset(point, distance)
  local a = math.random() * 2 * math.pi
  local p = util.toVec2(point)
  return { x = p.x + math.cos(a) * distance, y = p.y + math.sin(a) * distance }, math.deg(a) % 360
end

function prisoners.addPickup(kind, name, point, count)
  local life = kind == "documents" and cfg().documentLifetime or cfg().lifetime
  local pickup = { kind = kind, name = name, point = point, count = count, expires = CTD.dcs.now() + life }
  prisoners.pickups[#prisoners.pickups + 1] = pickup
  local label = kind == "documents" and "Documents" or string.format("Prisoners x%d", count)
  CTD.dcs.drawLabel("pickup-" .. name, "blue", point, label, 12, nil, { 1, 1, 1, 1 })
  return pickup
end

function prisoners.spawnSurvivors(typeName, wreck)
  local n = prisoners.dismounts(typeName)
  if n <= 0 then return nil end
  prisoners.serial = prisoners.serial + 1
  local name = string.format("CTD Prisoner %d", prisoners.serial)
  local spot, heading = offset(wreck, cfg().runDistance + math.random() * 5)
  if not CTD.dcs.spawnPrisoners(name, cfg().infantryType, spot, n, heading) then return nil end
  prisoners.addPickup("prisoners", name, spot, n)
  CTD.dcs.message("blue", string.format("%d survivor%s bailed out of a destroyed %s%s. Land within %d m to take them aboard.",
    n, n == 1 and "" or "s", typeName or "vehicle", gridText(spot), cfg().pickupRadius), 15)
  util.log("prisoners: %s, %d from %s", name, n, tostring(typeName))
  return name
end

function prisoners.dropDocuments(wreck)
  prisoners.serial = prisoners.serial + 1
  local name = string.format("CTD Documents %d", prisoners.serial)
  local spot = offset(wreck, 8)
  if not CTD.dcs.spawnDocuments(name, spot) then return nil end
  prisoners.addPickup("documents", name, spot, 1)
  CTD.dcs.message("blue", string.format("A document case fell from a destroyed column vehicle%s. Land within %d m to pick it up.",
    gridText(spot), cfg().documentPickupRadius), 15)
  util.log("prisoners: %s dropped", name)
  return name
end

-- What the vehicle was while it still existed. A dead unit often reports no side, type, group,
-- or position, so the death is judged from the last hit or kill.
function prisoners.onHit(event)
  local name = event.targetName
  if type(name) ~= "string" then return end
  local rec = prisoners.hitAt[name] or {}
  rec.t = CTD.dcs.now()
  rec.type = event.targetType or rec.type
  rec.coalition = event.targetCoalition or rec.coalition
  rec.category = event.targetCategory or rec.category
  rec.groupName = event.targetGroupName or rec.groupName
  rec.pos = event.targetPos or rec.pos
  prisoners.hitAt[name] = rec
end

local function recentHit(name)
  local rec = prisoners.hitAt[name]
  if rec and CTD.dcs.now() - rec.t <= 300 then return rec end
  return nil
end

-- DCS sends kill, dead, and unit lost for the same vehicle, so each name is handled once. A vehicle the
-- script removed was never hit, so a reroll does not leave survivors.
function prisoners.destroyed(name, info)
  if type(name) ~= "string" or prisoners.handled[name] then return false end
  if CTD.dcs.isPrisoner and CTD.dcs.isPrisoner(name) then return false end
  local rec = recentHit(name)
  if not rec then return false end
  local side = info.coalition or rec.coalition
  local category = info.category or rec.category
  local pos = info.pos or rec.pos
  if side ~= "red" or category ~= "ground" or not pos then return false end
  prisoners.handled[name] = true
  prisoners.hitAt[name] = nil
  local typeName = info.type or rec.type
  local groupName = info.groupName or rec.groupName
  local survivors = math.random() < cfg().chance
  local column = inColumn(groupName) or inColumn(name)
  local documents = column and math.random() < cfg().documentChance
  util.log("prisoners: %s (%s) destroyed, survivors %s, %s", name, tostring(typeName),
    survivors and "yes" or "no", column and (documents and "document case" or "no document case") or "not a column")
  if survivors then
    local delay = cfg().spawnDelay or 0
    if delay > 0 then
      CTD.after(delay, function() prisoners.spawnSurvivors(typeName, pos) end)
    else
      prisoners.spawnSurvivors(typeName, pos)
    end
  end
  if documents then prisoners.dropDocuments(pos) end
  return true
end

function prisoners.onKill(event)
  prisoners.onHit(event)
  prisoners.destroyed(event.targetName, {
    coalition = event.targetCoalition, category = event.targetCategory, pos = event.targetPos,
    type = event.targetType, groupName = event.targetGroupName,
  })
end

-- The kill event can land after the death, so a death with no hit yet is checked again a second later.
function prisoners.onDead(event, retried)
  local name = event.initiatorName
  if type(name) ~= "string" or prisoners.handled[name] then return end
  local info = {
    coalition = event.initiatorCoalition, category = event.initiatorCategory, pos = event.pos,
    type = event.initiatorType, groupName = event.groupName,
  }
  if not recentHit(name) then
    if not retried then CTD.after(1, function() prisoners.onDead(event, true) end) end
    return
  end
  prisoners.destroyed(name, info)
end

function prisoners.onAircraftLost(event)
  local name = event.initiatorName
  if name and prisoners.cargo[name] then prisoners.cargo[name] = nil end
  for _, p in ipairs(prisoners.pickups) do
    if p.boarding and p.boarding.unit == name then p.boarding = nil end
  end
end

local function removePickup(i)
  local p = table.remove(prisoners.pickups, i)
  CTD.dcs.removeDrawing("pickup-" .. p.name)
  if CTD.state.routes then CTD.state.routes[p.name] = nil end
  return p
end

local function clearPickup(p)
  if p.kind == "documents" then CTD.dcs.destroyStatic(p.name) else CTD.dcs.destroyGroup(p.name) end
end

local function load(unitName, kind, n)
  local c = prisoners.cargo[unitName] or { prisoners = 0, documents = 0 }
  c[kind] = c[kind] + n
  prisoners.cargo[unitName] = c
  return c
end

function prisoners.atBlueBase(pos)
  local farp = CTD.logistics and CTD.logistics.farpAt and CTD.logistics.farpAt(pos, cfg().farpRadius)
  if farp then return farp.label or farp.name or "the FARP" end
  for _, ab in ipairs(CTD.dcs.airbases and CTD.dcs.airbases() or {}) do
    if ab.coalition == "blue" and ab.kind == "airdrome" and util.distance(ab.point, pos) <= cfg().airfieldRadius then
      return ab.name
    end
  end
  return nil
end

function prisoners.deliver(heli, base)
  local c = prisoners.cargo[heli.unitName]
  prisoners.cargo[heli.unitName] = nil
  local parts = {}
  if c.prisoners > 0 then parts[#parts + 1] = string.format("%d prisoner%s", c.prisoners, c.prisoners == 1 and "" or "s") end
  if c.documents > 0 then parts[#parts + 1] = string.format("%d document case%s", c.documents, c.documents == 1 and "" or "s") end
  CTD.dcs.messageToUnit(heli.unitName, string.format("Handed over %s at %s.", table.concat(parts, " and "), base), 10)
  util.log("prisoners: %s delivered %d prisoners, %d documents at %s", heli.unitName, c.prisoners, c.documents, base)
  for i = 1, c.prisoners + c.documents do
    local source = i <= c.prisoners and "Prisoner intel" or "Captured documents"
    if not CTD.intel.nextFromPrisoner(source) then break end
  end
end

local function landedNear(helis, point, radius)
  local best, bestDist
  for _, h in ipairs(helis) do
    if h.onGround then
      local d = util.distance(h.pos, point)
      if d <= radius and (not bestDist or d < bestDist) then best, bestDist = h, d end
    end
  end
  return best, bestDist
end

function prisoners.tick()
  local now = CTD.dcs.now()
  local helis, byUnit = {}, {}
  for _, p in ipairs(CTD.dcs.players()) do
    if p.coalition == "blue" and p.category == "helicopter" and p.unitName then
      helis[#helis + 1] = p
      byUnit[p.unitName] = p
    end
  end
  for unitName in pairs(prisoners.cargo) do
    if not byUnit[unitName] then prisoners.cargo[unitName] = nil end
  end

  for i = #prisoners.pickups, 1, -1 do
    local p = prisoners.pickups[i]
    local alive = p.kind == "documents" and CTD.dcs.isStaticAlive(p.name) or
      (p.kind == "prisoners" and CTD.dcs.groupAliveCount(p.name) > 0)
    if not alive then
      removePickup(i)
      if p.kind == "prisoners" then
        CTD.dcs.message("blue", string.format("The survivors%s are gone.", gridText(p.point)), 10)
        util.log("prisoners: %s died before pickup", p.name)
      end
    elseif now >= p.expires and not p.boarding then
      clearPickup(p)
      removePickup(i)
    elseif p.kind == "documents" then
      local heli = landedNear(helis, p.point, cfg().documentPickupRadius)
      if heli then
        clearPickup(p)
        removePickup(i)
        load(heli.unitName, "documents", 1)
        CTD.dcs.messageToUnit(heli.unitName, "Document case aboard. Land at a blue FARP or airfield to hand it over.", 10)
      end
    elseif p.boarding then
      local heli = byUnit[p.boarding.unit]
      if not heli or not heli.onGround or util.distance(heli.pos, p.point) > cfg().pickupRadius + 30 then
        if heli then CTD.dcs.messageToUnit(heli.unitName, "The prisoners stopped. Land again within " .. cfg().pickupRadius .. " m.", 8) end
        p.boarding = nil
      elseif now >= p.boarding.at then
        local n = CTD.dcs.groupAliveCount(p.name)
        clearPickup(p)
        removePickup(i)
        local c = load(heli.unitName, "prisoners", n)
        CTD.dcs.messageToUnit(heli.unitName, string.format("%d prisoner%s aboard, %d in total. Land at a blue FARP or airfield to hand them over.",
          n, n == 1 and "" or "s", c.prisoners), 10)
      end
    else
      local heli, d = landedNear(helis, p.point, cfg().pickupRadius)
      if heli then
        local seconds = math.max(5, math.floor(d / cfg().walkSpeed + 0.5))
        p.boarding = { unit = heli.unitName, at = now + seconds }
        if CTD.dcs.routeGroup then CTD.dcs.routeGroup(p.name, heli.pos, false, 7) end
        CTD.dcs.messageToUnit(heli.unitName, string.format("%d prisoner%s walking to the helicopter. Stay on the ground, boarding in %d seconds.",
          p.count, p.count == 1 and "" or "s", seconds), 8)
      end
    end
  end

  for _, heli in ipairs(helis) do
    if heli.onGround and prisoners.cargo[heli.unitName] then
      local base = prisoners.atBlueBase(heli.pos)
      if base then prisoners.deliver(heli, base) end
    end
  end
end

local MILE = 1609.344

function prisoners.paphos()
  for _, ab in ipairs(CTD.dcs.airbases and CTD.dcs.airbases() or {}) do
    if type(ab.name) == "string" and ab.name:lower() == "paphos" and ab.point then return util.toVec2(ab.point) end
  end
  if CTD.dcs.zonesWithPrefix then
    for _, z in ipairs(CTD.dcs.zonesWithPrefix("CTD_FARP_")) do
      if z.name == "CTD_FARP_Paphos" and z.point then return util.toVec2(z.point) end
    end
  end
  return nil
end

-- Spots this far apart along a road path. A short path gives fewer spots.
function prisoners.spread(path, spacing, count)
  if type(path) ~= "table" or #path == 0 or count < 1 then return {} end
  local spots = { util.toVec2(path[1]) }
  local acc = 0
  for i = 2, #path do
    local a, b = util.toVec2(path[i - 1]), util.toVec2(path[i])
    local seg = util.distance(a, b)
    local walked = 0
    while walked < seg - 0.01 and #spots < count do
      local need = spacing - acc
      if walked + need <= seg + 0.01 then
        local t = seg > 0 and (walked + need) / seg or 0
        spots[#spots + 1] = { x = a.x + (b.x - a.x) * t, y = a.y + (b.y - a.y) * t }
        walked = walked + need
        acc = 0
      else
        acc = acc + (seg - walked)
        walked = seg
      end
    end
    if #spots >= count then break end
  end
  return spots
end

-- The road point nearest the 5 mile ring. Anything inside testMinMiles is inside reach of the 2 km capture ring
-- once the road bends, so it is rejected.
function prisoners.testRoad(base)
  local want = (cfg().testMiles or 5) * MILE
  local floorDist = (cfg().testMinMiles or 4) * MILE
  local best
  for i = 0, 23 do
    local bearing = i * (math.pi / 12)
    local aim = util.offset(base, bearing, want)
    local road = CTD.dcs.roadPoint and CTD.dcs.roadPoint(aim) or nil
    if road then
      local fromBase = util.distance(road, base)
      local snap = util.distance(road, aim)
      if fromBase >= floorDist and fromBase < want * 1.4 and snap < 1500 then
        local err = math.abs(fromBase - want) + snap * 0.25
        if not best or err < best.err then best = { point = road, bearing = bearing, err = err } end
      end
    end
  end
  return best
end

-- Eight of the same vehicles a real column uses, parked on the road. The 25% rolls are the live ones.
-- Removed on the install after this test: set config.prisoners.testColumn false.
function prisoners.placeTestColumn()
  if not cfg().testColumn then return 0 end
  local base = prisoners.paphos()
  if not base then
    util.log("prisoners: test column skipped, Paphos was not found")
    return 0
  end
  local picked = prisoners.testRoad(base)
  if not picked then
    util.log("prisoners: test column found no road about %d miles from Paphos", cfg().testMiles or 5)
    CTD.dcs.message("blue", string.format("Test column found no road about %d miles from Paphos.", cfg().testMiles or 5), 15)
    return 0
  end
  local count = cfg().testCount or 8
  local spacing = cfg().testSpacing or 120
  local floorDist = (cfg().testMinMiles or 4) * MILE
  local far = util.offset(picked.point, picked.bearing, spacing * (count - 1) + 400)
  local path = CTD.dcs.roadPath and CTD.dcs.roadPath(picked.point, far) or nil
  local spots = {}
  for _, spot in ipairs(path and prisoners.spread(path, spacing, count) or {}) do
    if util.distance(spot, base) >= floorDist then spots[#spots + 1] = spot end
  end
  if #spots < 4 then
    spots = { picked.point }
    local prev = picked.point
    for _ = 2, count do
      local aim = util.offset(prev, picked.bearing, spacing)
      local road = CTD.dcs.roadPoint and CTD.dcs.roadPoint(aim) or aim
      if util.distance(road, base) < floorDist or util.distance(road, prev) < 40 then road = aim end
      if util.distance(road, base) < floorDist then break end
      spots[#spots + 1] = road
      prev = road
    end
  end
  local pool = CTD.config.outpost and CTD.config.outpost.columnPool or {}
  if #pool == 0 then return 0 end
  local picks = util.mixTemplates(pool, #spots)
  local names = {}
  local facing = math.floor((math.deg(picked.bearing) % 360) + 0.5) % 360
  for i, spot in ipairs(spots) do
    local name = CTD.dcs.spawnGroup(picks[i], spot, "Relief Test " .. i, facing)
    if name then
      names[#names + 1] = name
      if CTD.dcs.holdFire then CTD.dcs.holdFire(name) end
    end
  end
  if #names == 0 then
    util.log("prisoners: test column spawned nothing")
    return 0
  end
  prisoners.testGroups, prisoners.testRespawnAt = names, nil
  local head = spots[1]
  CTD.dcs.drawLabel("test-column", "blue", head, "Test column", 16, nil, { 1, 0.85, 0.2, 1 })
  if CTD.dcs.smoke then
    local color = trigger and trigger.smokeColor and trigger.smokeColor.Orange or 3
    CTD.dcs.smoke(head, color)
  end
  local miles = cfg().testMiles or 5
  CTD.dcs.message("blue", string.format(
    "Test column parked on the road %d miles from Paphos%s. The yellow Test column mark is on the F10 map, and orange smoke is on the first vehicle. %d vehicles, weapons held. They will not shoot. Each one still rolls 25%% for prisoners and 25%% for a document case.",
    miles, gridText(head), #names), 30)
  util.log("prisoners: test column, %d vehicles, %.0f m from Paphos", #names, util.distance(head, base))
  return #names
end

-- Once every test vehicle is dead, a fresh column parks in the same place after testRespawn seconds.
function prisoners.watchTestColumn()
  if not cfg().testColumn or #prisoners.testGroups == 0 then return end
  local now = CTD.dcs.now()
  if prisoners.testRespawnAt then
    if now >= prisoners.testRespawnAt then
      prisoners.testRespawnAt = nil
      local ok, err = pcall(prisoners.placeTestColumn)
      if not ok then util.log("prisoners: test column failed: %s", tostring(err)) end
    end
    return
  end
  for _, name in ipairs(prisoners.testGroups) do
    if CTD.dcs.groupAliveCount(name) > 0 then return end
  end
  local wait = cfg().testRespawn or 120
  prisoners.testRespawnAt = now + wait
  CTD.dcs.message("blue", string.format("Test column destroyed. A new one parks in the same place in %d minutes.",
    math.max(1, math.floor(wait / 60 + 0.5))), 15)
end

function prisoners.start()
  prisoners.pickups, prisoners.cargo, prisoners.hitAt, prisoners.handled = {}, {}, {}, {}
  prisoners.testGroups, prisoners.testRespawnAt = {}, nil
  CTD.every(10, prisoners.watchTestColumn, 10)
  CTD.events.on("hit", prisoners.onHit)
  CTD.events.on("kill", prisoners.onKill)
  CTD.events.on("dead", function(event) prisoners.onDead(event) end)
  for _, id in ipairs({ "crash", "ejection", "pilotDead", "playerLeave" }) do
    CTD.events.on(id, prisoners.onAircraftLost)
  end
  CTD.every(cfg().interval, prisoners.tick, cfg().interval)
  local ok, err = pcall(prisoners.placeTestColumn)
  if not ok then util.log("prisoners: test column failed: %s", tostring(err)) end
end

return prisoners
