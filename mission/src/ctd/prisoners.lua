CTD = CTD or {}

local util = CTD.util

-- Survivors of a destroyed red vehicle, and document cases from red columns. A blue player
-- helicopter lands to take them aboard and lands again at a blue FARP or airfield to hand them
-- over. Each prisoner and each case is one step of intel from intel.nextFromPrisoner. Nothing
-- here is saved: survivors, cases, and what a helicopter carries are gone after a restart.
local prisoners = { pickups = {}, cargo = {}, hitAt = {}, handled = {}, serial = 0 }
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

function prisoners.onHit(event)
  if event.targetName then prisoners.hitAt[event.targetName] = CTD.dcs.now() end
end

local function recentlyHit(name)
  local hit = prisoners.hitAt[name]
  return hit ~= nil and CTD.dcs.now() - hit <= 300
end

-- DCS sends dead and unit lost for the same vehicle, so each name is handled once. A vehicle the
-- script removed was never hit, so a reroll does not leave survivors. The kill event can land
-- after the death, so a death with no hit yet is checked again a second later.
function prisoners.onDead(event, retried)
  local name = event.initiatorName
  if type(name) ~= "string" or prisoners.handled[name] then return end
  if CTD.dcs.isPrisoner and CTD.dcs.isPrisoner(name) then return end
  if event.initiatorCoalition ~= "red" or event.initiatorCategory ~= "ground" or not event.pos then return end
  if not recentlyHit(name) then
    if not retried then CTD.after(1, function() prisoners.onDead(event, true) end) end
    return
  end
  prisoners.handled[name] = true
  prisoners.hitAt[name] = nil
  if math.random() < cfg().chance then prisoners.spawnSurvivors(event.initiatorType, event.pos) end
  if inColumn(event.groupName) and math.random() < cfg().documentChance then prisoners.dropDocuments(event.pos) end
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
  CTD.events.on("kill", prisoners.onHit)
  CTD.events.on("dead", function(event) prisoners.onDead(event) end)
  for _, id in ipairs({ "crash", "ejection", "pilotDead", "playerLeave" }) do
    CTD.events.on(id, prisoners.onAircraftLost)
  end
  CTD.every(cfg().interval, prisoners.tick, cfg().interval)
end

return prisoners
