CTD = CTD or {}

local util = CTD.util

-- Survivors of a destroyed red vehicle, and document cases from red columns. A blue player
-- helicopter lands to take them aboard and lands again at a blue FARP or airfield to hand them
-- over. Each prisoner and each case is one step of intel from intel.nextFromPrisoner. Nothing
-- here is saved: survivors, cases, and what a helicopter carries are gone after a restart.
local prisoners = { pickups = {}, cargo = {}, hitAt = {}, handled = {}, serial = 0 }
CTD.prisoners = prisoners

local function cfg() return CTD.config.prisoners end

-- Only a factory's relief column to an outpost (factories.lua names it "Relief <outpost> <n>") carries documents.
local function inColumn(groupName)
  return type(groupName) == "string" and groupName:sub(1, 7) == "Relief "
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
    local cargo = i <= c.prisoners and "prisoners" or "documents"
    local source = cargo == "prisoners" and "Prisoner intel" or "Captured documents"
    local site, step = CTD.intel.nextFromPrisoner(source)
    if CTD.intel.reportReturn then CTD.intel.reportReturn(heli.name, cargo, site, step) end
    if not site then break end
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

function prisoners.start()
  prisoners.pickups, prisoners.cargo, prisoners.hitAt, prisoners.handled = {}, {}, {}, {}
  CTD.events.on("hit", prisoners.onHit)
  CTD.events.on("kill", prisoners.onKill)
  CTD.events.on("dead", function(event) prisoners.onDead(event) end)
  for _, id in ipairs({ "crash", "ejection", "pilotDead", "playerLeave" }) do
    CTD.events.on(id, prisoners.onAircraftLost)
  end
  CTD.every(cfg().interval, prisoners.tick, cfg().interval)
end

return prisoners
