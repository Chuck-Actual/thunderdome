CTD = CTD or {}

local util = CTD.util

-- FARPs, Logistics Centers (LCs), MASHes, blue outposts and blue zones.
-- FARPs hold a limited stock of generic crates. LCs (a FARP within 1 NM of an airfield) and ships have unlimited crates.
local logistics = {}
CTD.logistics = logistics

local function fcfg() return CTD.config.farp end
local function mcfg() return CTD.config.mash end

-- FARPs ------------------------------------------------------------------------

function logistics.farps()
  local list = {}
  for _, name in ipairs(util.keys(CTD.state.farps)) do table.insert(list, CTD.state.farps[name]) end
  return list
end

function logistics.register(name, point, opts)
  opts = opts or {}
  local existing = CTD.state.farps[name]
  if existing then
    -- The mission-editor zone wins over a saved position, so moving the zone moves the FARP.
    existing.x, existing.y = point.x, point.y
    if opts.zoneRadius then existing.zoneRadius = opts.zoneRadius end
    if opts.editor then existing.editor = true end
    if opts.label then existing.label = opts.label end
    return existing
  end
  local farp = {
    name = name,
    x = point.x,
    y = point.y,
    lc = opts.lc or false,
    built = opts.built or false,
    editor = opts.editor or false,
    label = opts.label,
    airbase = opts.airbase,
    zoneRadius = opts.zoneRadius,
    pending = opts.pending or false,
    crates = opts.crates or (opts.lc and -1 or fcfg().startingCrates),
    liquids = opts.liquids,
    ammoItems = opts.ammoItems,
  }
  CTD.state.farps[name] = farp
  return farp
end

function logistics.discoverPlaced()
  local prefix = CTD.config.prefixes.farp
  for _, zone in ipairs(CTD.dcs.zonesWithPrefix(prefix)) do
    local airbase = logistics.airfieldNear(zone.point, fcfg().lcAirfieldRadius)
    logistics.register(zone.name, zone.point, {
      lc = airbase ~= nil and airbase.coalition ~= "red",
      airbase = airbase and airbase.name,
      zoneRadius = zone.radius,
    })
  end
  logistics.refreshPlacedCenters()
end

local PLACEHOLDER_NAMES = {
  ALPHA = true, BRAVO = true, CHARLIE = true, DELTA = true,
  ECHO = true, FOXTROT = true, GOLF = true, HOTEL = true,
}

function logistics.labelIsPlaceholder(label)
  if type(label) ~= "string" or label == "" then return true end
  local rest = label:gsub("^FARP ", "")
  if PLACEHOLDER_NAMES[rest] then return true end
  if string.match(rest, "^%d+$") then return true end
  return false
end

-- The test override is 1. Nil uses the real six-crate kit.
function logistics.farpCrateCount()
  local test = fcfg().testCratesForFarp
  if type(test) == "number" and test >= 1 then return math.floor(test) end
  return fcfg().cratesForFarp or 6
end

function logistics.farpNameInUse(label, except)
  if type(label) == "string" and (CTD.state.retiredPads or {})[label] then return true end
  for _, farp in pairs(CTD.state.farps) do
    if farp ~= except and (farp.label == label or farp.name == label) then return true end
  end
  return false
end

function logistics.padIsTracked(name)
  if type(name) ~= "string" or name == "" then return false end
  for _, farp in pairs(CTD.state.farps or {}) do
    if farp.name == name or farp.label == name then return true end
  end
  return false
end

-- A name stays reserved until a later launch no longer has that pad. DCS will not delete it before then.
function logistics.retirePadName(name)
  if type(name) ~= "string" or name == "" then return end
  if logistics.padIsTracked(name) then return end
  CTD.state.retiredPads = CTD.state.retiredPads or {}
  CTD.state.retiredPads[name] = true
end

-- One unused name from the bank. Decommissioning the FARP drops the record, which frees the name.
function logistics.pickFarpName(except)
  local free = {}
  for _, name in ipairs(fcfg().names or {}) do
    local label = "FARP " .. name
    if not logistics.farpNameInUse(label, except) then free[#free + 1] = label end
  end
  if #free == 0 then return nil end
  return free[math.random(#free)]
end

function logistics.isBankName(label)
  if type(label) ~= "string" then return false end
  for _, name in ipairs(fcfg().names or {}) do
    if label == "FARP " .. name then return true end
  end
  return false
end

-- Existing FARPs in the save get a bank name too. A logistics center keeps its own name.
function logistics.assignFarpNames()
  for _, farp in pairs(CTD.state.farps) do
    farp.loadZoneReady = nil
    if not farp.lc and not logistics.isBankName(farp.label) then
      local picked = logistics.pickFarpName(farp)
      if picked then farp.label = picked end
    end
  end
end

-- Every FARP pad in the live mission. DCS lists a pad as an airbase, so the static list alone can miss it.
function logistics.livePads()
  local pads, seen = {}, {}
  local function add(row)
    local kind = row.typeName or ""
    local pad = kind == "FARP" or kind == "Invisible FARP" or kind == "SINGLE_HELIPAD" or kind == "FARP_SINGLE_01"
    if pad and type(row.name) == "string" and row.name ~= "" and not seen[row.name] and row.x and row.y then
      seen[row.name] = true
      pads[#pads + 1] = row
    end
  end
  for _, static in ipairs(CTD.dcs.staticObjects and CTD.dcs.staticObjects() or {}) do add(static) end
  if CTD.dcs.helipads then
    local ok, list = pcall(CTD.dcs.helipads)
    if ok and type(list) == "table" then
      for _, row in ipairs(list) do add(row) end
    end
  end
  table.sort(pads, function(a, b) return a.name < b.name end)
  return pads
end

-- The tent stands about 70 m from its pad. A pad with nothing there was decommissioned:
-- DCS leaves the pad model, and the tent is already gone.
function logistics.tentNear(point, radius)
  radius = radius or 100
  if not CTD.dcs.staticObjects or not point then return false end
  for _, static in ipairs(CTD.dcs.staticObjects()) do
    if logistics.isTent(static) and util.distance(static, point) <= radius then return true end
  end
  return false
end

function logistics.editorPads()
  local pads = {}
  if not CTD.dcs.staticObjects then return pads end
  for _, static in ipairs(CTD.dcs.staticObjects()) do
    local kind = static.typeName or ""
    if (kind == "FARP" or kind == "Invisible FARP" or kind == "SINGLE_HELIPAD") and static.side ~= "red" and not logistics.isFatCow(static.name) then
      table.insert(pads, static)
    end
  end
  table.sort(pads, function(a, b) return (a.name or "") < (b.name or "") end)
  return pads
end

-- The UH Repair kit is a FARP Tent parked with the other templates. It is not a FARP.
-- A built copy has a # in the name and is left alone.
-- A deployed Fat Cow is a temporary repair point. It is not a FARP and it does not get a load zone.
function logistics.isFatCow(name)
  return type(name) == "string" and string.find(string.lower(name), "fat cow", 1, true) ~= nil
end

function logistics.isRepairKit(name)
  local kit = CTD.config.kits and CTD.config.kits.uhRepair
  local template = kit and kit.template
  if type(name) ~= "string" or type(template) ~= "string" or template == "" then return false end
  if string.find(name, "#", 1, true) then return false end
  return name == template or name:sub(1, #template + 1) == template .. "-"
end

function logistics.isTent(static)
  if logistics.isRepairKit(static.name) or logistics.isFatCow(static.name) then return false end
  local name = string.lower(static.name or "")
  local kind = string.lower((static.typeName or "") .. " " .. (static.display or ""))
  if string.find(kind, "tent04", 1, true) or string.find(kind, "m92", 1, true) then return false end
  if string.find(name, "mash", 1, true) then return false end
  if string.find(kind, "farp tent", 1, true) or string.find(kind, "palatka", 1, true) then return true end
  if string.sub(name, -5) == " tent" then return true end
  return false
end

function logistics.lcTentName(farp)
  return (farp.name or "LC") .. " Tent"
end

-- A logistics center is a zone, not a pad. The tent has to be on the zone center.
function logistics.ensureCenterTent(farp)
  if not farp or not farp.lc or farp.editor or not farp.x or not farp.y then return false end
  if logistics.nearestTent(farp, 40) then return false end
  if not CTD.dcs.spawnFarpTent then return false end
  return CTD.dcs.spawnFarpTent(logistics.lcTentName(farp), farp) and true or false
end

function logistics.ensureLcTents()
  local spawned = {}
  for _, farp in pairs(CTD.state.farps or {}) do
    if logistics.ensureCenterTent(farp) then spawned[#spawned + 1] = farp.name end
  end
  table.sort(spawned)
  return spawned
end

function logistics.nearestTent(point, radius)
  local best, bestDist
  if not CTD.dcs.staticObjects then return nil end
  for _, static in ipairs(CTD.dcs.staticObjects()) do
    if logistics.isTent(static) then
      local d = util.distance(static, point)
      if d <= radius and (not bestDist or d < bestDist) then best, bestDist = static, d end
    end
  end
  return best
end

local function registerEditorSite(name, point, index)
  if not name or name == "" then return nil end
  local existing = logistics.farpAt(point, 200)
  if existing then
    if existing.editor and not existing.lc and logistics.labelIsPlaceholder(existing.label) then
      existing.label = logistics.pickFarpName(existing) or existing.label
    end
    return nil
  end
  local airfield = logistics.airfieldNear(point, fcfg().lcAirfieldRadius)
  local lc = airfield ~= nil and airfield.coalition ~= "red"
  return logistics.register(name, point, {
    editor = true,
    label = lc and nil or logistics.pickFarpName(),
    lc = lc,
    airbase = airfield and airfield.name,
    crates = lc and -1 or nil,
  })
end

-- A CTD_REDFARP site is the Mi-26 base. Its tent is red and is never a blue FARP with a bank name and crates.
function logistics.isRedFarpPiece(static)
  if type(static) ~= "table" then return false end
  if static.side == "red" then return true end
  local name = static.name or ""
  return name:sub(1, #"Red FARP ") == "Red FARP "
end

local function nearRedFarpZone(point)
  local prefix = CTD.config.prefixes and CTD.config.prefixes.redFarp
  if not prefix or not point or not CTD.dcs.zonesWithPrefix then return false end
  for _, zone in ipairs(CTD.dcs.zonesWithPrefix(prefix)) do
    if util.distance(zone.point, point) <= math.max(200, zone.radius or 0) then return true end
  end
  return false
end

-- A red FARP tent was once registered as a blue FARP (FARP LONGBOW and FARP DAGGER, 2026-12-07).
-- That record, its crate label, and the "<tent> Humvee" it spawned are removed.
function logistics.dropRedFarps()
  local removed = {}
  for name, farp in pairs(CTD.state.farps) do
    if type(farp) == "table" and not farp.lc
      and (name:sub(1, #"Red FARP ") == "Red FARP " or (farp.editor and nearRedFarpZone(farp))) then
      removed[#removed + 1] = name
    end
  end
  table.sort(removed)
  for _, name in ipairs(removed) do
    CTD.state.farps[name] = nil
    if CTD.state.padStock then CTD.state.padStock[name] = nil end
    if CTD.dcs.destroyGroup then CTD.dcs.destroyGroup(name .. " Humvee") end
    if CTD.dcs.removeDrawing then CTD.dcs.removeDrawing("farp-stock-" .. name) end
    util.log("%s is a red FARP piece, not a blue FARP", name)
  end
  return removed
end

-- A pad or tent with no CTD_FARP_ zone still holds crate stock. It is already in the mission, so it is not rebuilt.
function logistics.discoverEditorPads()
  local removed = logistics.removedPieces or {}
  for i, pad in ipairs(logistics.editorPads()) do
    if not (CTD.state.retiredPads or {})[pad.name] and not removed[pad.name] and logistics.tentNear(pad, 100) then
      registerEditorSite(pad.name, pad, i)
    end
  end
  if not CTD.dcs.staticObjects then return end
  local tents = {}
  for _, static in ipairs(CTD.dcs.staticObjects()) do
    if logistics.isTent(static) and not removed[static.name or ""] and not logistics.isRedFarpPiece(static) then
      tents[#tents + 1] = static
    end
  end
  table.sort(tents, function(a, b) return (a.name or "") < (b.name or "") end)
  for _, tent in ipairs(tents) do
    if not logistics.pieceOfKnownFarp(tent.name) then
      local index = 0
      for _ in pairs(CTD.state.farps) do index = index + 1 end
      local name = tent.name ~= "" and tent.name or "FARP"
      registerEditorSite(name, tent, index + 1)
    end
  end
end

-- Dynamic spawn needs the four landing spots empty. A helicopter placed into a crate explodes, and one
-- placed on top of a crate starts running a foot in the air. Service pieces stand 45 m out or farther.
logistics.PAD_CLEAR_STATIC = 40
logistics.PAD_CLEAR_UNIT = 35

function logistics.clearPads()
  if not CTD.dcs.staticObjects then return {} end
  local statics = CTD.dcs.staticObjects()
  local pads, keep = {}, {}
  for _, static in ipairs(statics) do
    local kind = static.typeName or ""
    if kind == "FARP" or kind == "Invisible FARP" or kind == "SINGLE_HELIPAD" or kind == "FARP_SINGLE_01" then
      pads[#pads + 1] = static
      keep[static.name] = true
    end
  end
  for farpName in pairs(CTD.state.farps) do
    for piece in pairs(logistics.pieceNames(farpName)) do keep[piece] = true end
  end
  local removed = {}
  for _, pad in ipairs(pads) do
    for _, static in ipairs(statics) do
      if not keep[static.name] and util.distance(static, pad) <= logistics.PAD_CLEAR_STATIC then
        keep[static.name] = true
        CTD.dcs.destroyStatic(static.name)
        removed[#removed + 1] = static.name
        util.log("cleared %s (%s) off pad %s", static.name, static.typeName or "?", pad.name)
      end
    end
    if CTD.dcs.groundUnitsInRadius and CTD.dcs.destroyUnit then
      for _, side in ipairs({ "blue", "neutral", "red" }) do
        for _, unit in ipairs(CTD.dcs.groundUnitsInRadius(side, pad, logistics.PAD_CLEAR_UNIT) or {}) do
          if not keep[unit.name] and not logistics.isServiceHumvee(unit) then
            keep[unit.name] = true
            CTD.dcs.destroyUnit(unit.name)
            removed[#removed + 1] = unit.name
            util.log("cleared %s (%s) off pad %s", unit.name, unit.typeName or "?", pad.name)
          end
        end
      end
    end
  end
  if #removed > 0 and CTD.dcs.message then
    CTD.dcs.message("all", string.format("THUNDERDOME: cleared %d crate(s) or vehicle(s) sitting on FARP landing spots so helicopters can spawn.", #removed), 20)
  end
  return removed
end

-- "FARP Pinto Tent" belongs to FARP Pinto even after the pad is moved away from it in the editor.
function logistics.pieceOfKnownFarp(name)
  if type(name) ~= "string" then return false end
  for farpName, farp in pairs(CTD.state.farps) do
    if not farp.editor and name ~= farpName and logistics.pieceNames(farpName)[name] then return true end
  end
  return false
end

-- East of the tent, between the tent and the pad. Bearing 90 is east in this map.
function logistics.humveePoint(farp)
  local tent = logistics.nearestTent(farp, 400)
  if tent then return util.offset(tent, math.rad(90), 25) end
  return util.offset(farp, math.rad(270), 45)
end

function logistics.isServiceHumvee(unit)
  local name = unit.name or ""
  if logistics.isFatCow(name) then return false end
  if string.find(name, "CTD_TPL_", 1, true) or string.find(name, "#", 1, true) then return false end
  local kind = unit.typeName or ""
  if kind == "Hummer" or kind == "M1025 HMMWV" then return true end
  return string.sub(name, -7) == " Humvee"
end

-- One service Humvee per FARP. The keeper is the one already sitting just east of the tent.
function logistics.oneHumvee(farp)
  if not farp or farp.lc or farp.pending then return end
  local point = logistics.humveePoint(farp)
  local named = (farp.name or "FARP") .. " Humvee"
  local keep
  if CTD.dcs.groundUnitsInRadius then
    local bestDist
    for _, unit in ipairs(CTD.dcs.groundUnitsInRadius("blue", farp, 150) or {}) do
      local pos = unit.pos or unit
      if logistics.isServiceHumvee(unit) and util.distance(pos, point) <= 120 then
        local d = util.distance(pos, point)
        local nearer = not bestDist or d < bestDist - 0.5
        local sameSpot = bestDist and math.abs(d - bestDist) <= 0.5 and unit.name == named
        if nearer or sameSpot then keep, bestDist = unit.name, d end
      end
    end
    for _, unit in ipairs(CTD.dcs.groundUnitsInRadius("blue", farp, 150) or {}) do
      local pos = unit.pos or unit
      if unit.name ~= keep and logistics.isServiceHumvee(unit) and util.distance(pos, point) <= 120 then
        if CTD.dcs.destroyNamed then CTD.dcs.destroyNamed(unit.name) end
        if CTD.dcs.destroyUnit then CTD.dcs.destroyUnit(unit.name) end
      end
    end
  end
  if not keep and CTD.dcs.objectExists and CTD.dcs.spawnVehicle and not CTD.dcs.objectExists(named) then
    CTD.dcs.spawnVehicle(named, "Hummer", point, 90)
  end
end

function logistics.trimHumvees()
  for _, farp in pairs(CTD.state.farps or {}) do
    logistics.oneHumvee(farp)
  end
end

-- The editor FARP already has the tent and the pad. It still needs the Humvee the rearm window uses.
function logistics.equipEditorFarps()
  for _, farp in pairs(CTD.state.farps) do
    if farp.editor and not farp.lc and not farp.pending then
      logistics.oneHumvee(farp)
      if CTD.dcs.airbases and CTD.dcs.writePadStock then
        local pad, padDist
        for _, ab in ipairs(CTD.dcs.airbases()) do
          if ab.kind == "helipad" and ab.coalition ~= "red" then
            local d = util.distance(ab.point, farp)
            if d <= 400 and (not padDist or d < padDist) then pad, padDist = ab, d end
          end
        end
        if pad then logistics.writeLimitedStock(pad.name) end
      end
      for _, site in ipairs(logistics.editorPads()) do
        if util.distance(site, farp) <= 400 then logistics.writeLimitedStock(site.name) end
      end
    end
  end
end

-- A mission-editor logistics tent on an airfield is that airfield's Logistics Center.
-- Player-built FARPs are left alone. An existing save is promoted when the tent is close enough.
function logistics.refreshPlacedCenters()
  local radius = fcfg().placedLcRadius or fcfg().lcAirfieldRadius
  for _, farp in pairs(CTD.state.farps) do
    if not farp.built and not farp.pending and not farp.editor then
      local points = { { x = farp.x, y = farp.y } }
      for _, lp in ipairs(farp.loadPoints or {}) do table.insert(points, lp) end
      for _, p in ipairs(points) do
        local ab = logistics.airfieldNear(p, radius)
        if ab and ab.coalition ~= "red" then
          farp.lc = true
          farp.airbase = ab.name
          farp.crates = -1
          break
        end
      end
    end
  end
end

function logistics.airfieldNear(point, radius)
  local best, bestDist
  for _, ab in ipairs(CTD.dcs.airbases()) do
    if ab.kind == "airdrome" and ab.logistics ~= false then
      local d = util.distance(ab.point, point)
      if d <= radius and (not bestDist or d < bestDist) then best, bestDist = ab, d end
    end
  end
  return best
end

function logistics.farpAt(point, radius)
  radius = radius or fcfg().zoneRadius
  local best, bestDist
  for _, farp in pairs(CTD.state.farps) do
    local d = util.distance(farp, point)
    local covered = d <= radius
    if not covered then
      for _, lp in ipairs(farp.loadPoints or {}) do
        if util.distance(lp, point) <= fcfg().loadRadius then covered = true break end
      end
    end
    if covered and (not bestDist or d < bestDist) then best, bestDist = farp, d end
  end
  return best
end

function logistics.hasUnlimitedCrates(farp)
  return farp.lc or farp.crates == -1
end

function logistics.takeCrates(farp, n)
  if logistics.hasUnlimitedCrates(farp) then return true end
  if farp.crates < n then return false end
  farp.crates = farp.crates - n
  logistics.refreshMapLabels()
  return true
end

function logistics.isGeneralSupply(name)
  return type(name) == "string" and name:sub(1, #"General supply") == "General supply"
end

-- A normal crate returned at a tent is worth 1. A general-supply crate is worth 5, per the wiki.
function logistics.crateWorth(name)
  if logistics.isGeneralSupply(name) then return fcfg().generalSupplyWorth or CTD.config.kits.generalSupply.worth or 5 end
  return 1
end

function logistics.displayName(farp)
  if type(farp) == "table" and farp.label then return farp.label end
  local name = type(farp) == "table" and farp.name or farp or ""
  local prefix = CTD.config.prefixes.farp
  if util.startsWith(name, prefix) then return "FARP " .. name:sub(#prefix + 1):gsub("_", " ") end
  return name
end

function logistics.labelPoint(farp)
  local anchor = farp
  if CTD.dcs.staticObjects then
    for _, static in ipairs(CTD.dcs.staticObjects()) do
      if static.name == farp.name then anchor = static break end
    end
  end
  if anchor == farp then anchor = logistics.nearestTent(farp, 400) or farp end
  return util.offset(anchor, math.pi / 2, 25)
end

function logistics.mapLabelText(farp)
  local name = logistics.displayName(farp)
  if farp.pending then return name .. "\nbuilds on next restart" end
  local crates = logistics.hasUnlimitedCrates(farp) and "unlimited" or tostring(farp.crates or 0)
  return string.format("%s\nCrates: %s", name, crates)
end

function logistics.refreshMapLabels()
  if not CTD.dcs.drawLabel then return end
  for _, farp in ipairs(logistics.farps()) do
    farp.stockMark = nil
    if farp.x and farp.y then
      local ok, err = pcall(CTD.dcs.drawLabel, "farp-stock-" .. farp.name, "blue", logistics.labelPoint(farp), logistics.mapLabelText(farp), 18)
      if not ok then util.log("FARP label %s failed: %s", tostring(farp.name), tostring(err)) end
    end
  end
end

function logistics.returnCrates(farp, n)
  if logistics.hasUnlimitedCrates(farp) then return 0 end
  local space = fcfg().maxCrates - farp.crates
  local added = math.max(0, math.min(space, n))
  farp.crates = farp.crates + added
  logistics.refreshMapLabels()
  return added
end

local function airfieldHasLC(airfieldName)
  for _, farp in pairs(CTD.state.farps) do
    if farp.lc and farp.airbase == airfieldName then return true end
  end
  return false
end

-- Construction, testing rules:
--  * the first site within 1 NM of a real friendly airfield becomes that airfield's Logistics Center;
--  * helicopter pads such as HS02 are not airfields and cannot be a Logistics Center;
--  * every other site must be at least 1 mile from every FARP and every Logistics Center;
--  * a site within 1 NM of a real airfield that still has no Logistics Center is refused.
function logistics.validateFarpSite(point)
  local airfield = logistics.airfieldNear(point, fcfg().lcAirfieldRadius)
  if airfield and airfield.coalition == "red" then
    return false, airfield.name .. " is still held by REDFOR"
  end
  if airfield and not airfieldHasLC(airfield.name) then
    return true, "lc", airfield
  end

  local mile = fcfg().minSeparation
  for _, farp in pairs(CTD.state.farps) do
    local d = util.distance(farp, point)
    if d < mile then
      local what = farp.lc and "Logistics Center" or "FARP"
      return false, string.format("%.2f miles from %s %s (needs 1 mile)", d / mile, what, farp.name)
    end
  end

  for _, ab in ipairs(CTD.dcs.airbases()) do
    if ab.kind == "airdrome" and ab.logistics ~= false and util.distance(ab.point, point) < fcfg().minDistanceFarp and not airfieldHasLC(ab.name) then
      return false, "within 1 NM of " .. ab.name .. ", which has no Logistics Center yet"
    end
  end
  return true, "farp"
end

function logistics.nextFarpName(kind, airfield)
  if kind == "lc" then return "LC " .. airfield.name end
  local picked = logistics.pickFarpName()
  if picked then return picked end
  local n = 1
  while logistics.farpNameInUse("FARP " .. n) do n = n + 1 end
  return "FARP " .. n
end

-- Marks the site. DCS cannot stand up a working FARP in the running mission, so it appears on the next restart.
function logistics.buildFarp(point, builtBy)
  local ok, kind, airfield = logistics.validateFarpSite(point)
  if not ok then return nil, kind end
  local name = logistics.nextFarpName(kind, airfield)
  local farp = logistics.register(name, point, {
    lc = kind == "lc",
    built = false,
    pending = true,
    airbase = airfield and airfield.name,
    crates = kind == "lc" and -1 or 0,
    label = kind == "lc" and nil or name,
  })
  CTD.dcs.drawCircle("pending-" .. name, "blue", farp, 600, { 0, 0.7, 1, 1 }, { 0, 0.7, 1, 0.15 }, name .. " (next restart)")
  CTD.dcs.smoke(farp, CTD.config.markers.smokeColors.green)
  local note
  if kind == "lc" then
    logistics.ensureCenterTent(farp)
    note = "%s marked %s. The logistics tent is at the center of the zone. Crates there are unlimited. It is not a FARP pad."
  else
    note = "%s marked %s and saved it. It is written into the next campaign file as a real FARP: pad, tent, Humvee, fuel depot, and ammo dump. It is up after the next restart."
  end
  if CTD.persistence and CTD.persistence.save then CTD.persistence.save() end
  CTD.dcs.message("blue", string.format(note, builtBy or "A pilot", name), 30)
  CTD.dcs.notify("farp_marked", { farp = name, kind = kind })
  return farp
end

-- Spawn every FARP that was marked on an earlier run. Fuel and ammo come from the save, which is empty the first time.
function logistics.farpNear(point, radius)
  local best, bestDist
  for _, farp in pairs(CTD.state.farps) do
    if (farp.pending or farp.built) and not farp.lc then
      local d = util.distance(farp, point)
      if d <= radius and (not bestDist or d < bestDist) then best, bestDist = farp, d end
    end
  end
  return best
end

function logistics.pieceNames(farpName)
  local names = { [farpName] = true }
  for _, piece in ipairs(fcfg().services or {}) do
    names[farpName .. " " .. piece.label] = true
  end
  return names
end

-- A pad or tent already in the mission, ignoring pieces this farp would spawn itself.
function logistics.editorSiteAt(point, ignoreNames, radius)
  radius = radius or 400
  ignoreNames = ignoreNames or {}
  if not CTD.dcs.staticObjects then return nil end
  for _, static in ipairs(CTD.dcs.staticObjects()) do
    if not ignoreNames[static.name or ""] then
      local kind = static.typeName or ""
      local display = string.lower(kind .. " " .. (static.display or ""))
      local pad = kind == "FARP" or kind == "Invisible FARP" or kind == "SINGLE_HELIPAD"
      local tent = string.find(display, "farp tent", 1, true) or string.find(display, "palatka", 1, true)
      if (pad or tent) and static.side ~= "red" and util.distance(static, point) <= radius then
        return static
      end
    end
  end
end

-- FARP 01 was marked on top of the editor FARP, then spawned again at the next start.
-- Drop that copy. The editor pad keeps the crate count.
function logistics.dropStackedFarps()
  local dropped = {}
  for name, farp in pairs(CTD.state.farps) do
    if (farp.pending or farp.built) and not farp.lc and not farp.editor then
      if logistics.editorSiteAt(farp, logistics.pieceNames(name), 400) then
        dropped[#dropped + 1] = name
      end
    end
  end
  table.sort(dropped)
  for _, name in ipairs(dropped) do
    local pieces = logistics.pieceNames(name)
    CTD.state.farps[name] = nil
    local saved = CTD.state.world
    if saved and saved.objects then
      local kept = {}
      for _, obj in ipairs(saved.objects) do
        if not pieces[obj.name] then kept[#kept + 1] = obj end
      end
      saved.objects = kept
    end
    if CTD.dcs.destroyNamed then
      for pieceName in pairs(pieces) do CTD.dcs.destroyNamed(pieceName) end
    end
    if CTD.dcs.removeDrawing then
      CTD.dcs.removeDrawing("farp-stock-" .. name)
      CTD.dcs.removeDrawing("pending-" .. name)
    end
  end
  if #dropped > 0 and CTD.persistence and CTD.persistence.save then CTD.persistence.save() end
  return dropped
end

-- How close the helicopter is to this FARP, counting a landing next to its tent.
function logistics.farpReach(farp, point)
  local best = util.distance(farp, point)
  if not CTD.dcs.staticObjects then return best end
  for _, static in ipairs(CTD.dcs.staticObjects()) do
    local kind = static.typeName or ""
    local tent = kind == "FARP Tent" or string.find(string.lower(kind .. " " .. (static.display or "")), "farp tent", 1, true)
    if tent and util.distance(static, farp) <= 200 then
      local d = util.distance(static, point)
      if d < best then best = d end
    end
  end
  return best
end

-- A built or marked FARP the player can pack. A logistics center stays.
function logistics.nearestPackableFarp(point, radius)
  radius = radius or fcfg().packRadius or 150
  local best, bestDist
  for _, farp in pairs(CTD.state.farps or {}) do
    if type(farp) == "table" and not farp.lc and (farp.built or farp.pending or farp.editor) then
      local d = logistics.farpReach(farp, point)
      if d <= radius and (not bestDist or d < bestDist) then best, bestDist = farp, d end
    end
  end
  return best, bestDist
end

function logistics.nearestLogisticsCenter(point, radius)
  radius = radius or fcfg().packRadius or 150
  local best, bestDist
  for _, farp in pairs(CTD.state.farps or {}) do
    if type(farp) == "table" and farp.lc then
      local d = logistics.farpReach(farp, point)
      if d <= radius and (not bestDist or d < bestDist) then best, bestDist = farp, d end
    end
  end
  return best, bestDist
end

local function forgetPiece(saved, name)
  if saved and saved.objects then
    local kept = {}
    for _, obj in ipairs(saved.objects) do
      if obj.name ~= name then kept[#kept + 1] = obj end
    end
    saved.objects = kept
  end
  if saved and saved.baseline then saved.baseline[name] = nil end
  if saved and saved.seen then saved.seen[name] = true end
end

local function serviceBeside(farp, pieces)
  local extra = {}
  if not CTD.dcs.staticObjects then return extra end
  for _, static in ipairs(CTD.dcs.staticObjects()) do
    local kind = static.typeName or ""
    local service = kind == "FARP Tent" or kind == "FARP Fuel Depot" or kind == "FARP Ammo Dump Coating" or kind == "Windsock"
    if service and static.name and not pieces[static.name] and util.distance(static, farp) <= 120 then
      extra[#extra + 1] = static.name
    end
  end
  table.sort(extra)
  return extra
end

-- The service Humvee is a vehicle, so the static scan never sees it. A script-built one is named
-- after the FARP. An editor one keeps its own name, and that is the M1025 left at OUTCAST.
local function humveesBeside(farp, pieces)
  local extra = {}
  if not CTD.dcs.groundUnitsInRadius then return extra end
  for _, unit in ipairs(CTD.dcs.groundUnitsInRadius("blue", farp, 150) or {}) do
    if unit.name and not pieces[unit.name] and logistics.isServiceHumvee(unit) then
      extra[#extra + 1] = unit.name
    end
  end
  table.sort(extra)
  return extra
end

-- An editor FARP found through its tent sits on the tent, about 70 m from the pad.
local function padsNear(farp)
  local found = {}
  for _, pad in ipairs(logistics.livePads()) do
    if pad.side ~= "red" and util.distance(pad, farp) <= 120 then found[#found + 1] = pad.name end
  end
  table.sort(found)
  return found
end

-- Take the FARP out of the campaign and delete its pad and service pieces. The crate is CTLD's job.
-- The pad model stays in this mission. Its name is reserved so the next campaign file leaves it out.
function logistics.decommissionFarp(name)
  local farp = CTD.state.farps and CTD.state.farps[name]
  if not farp or farp.lc then return nil end
  local pieces = logistics.pieceNames(name)
  if farp.label then pieces[farp.label] = true end
  for _, padName in ipairs(padsNear(farp)) do pieces[padName] = true end
  for _, extra in ipairs(serviceBeside(farp, pieces)) do pieces[extra] = true end
  for _, humvee in ipairs(humveesBeside(farp, pieces)) do pieces[humvee] = true end
  CTD.state.farps[name] = nil
  if CTD.state.padStock then CTD.state.padStock[name] = nil end
  local saved = CTD.state.world
  for pieceName in pairs(pieces) do forgetPiece(saved, pieceName) end
  for pieceName in pairs(pieces) do logistics.retirePadName(pieceName) end
  for pieceName in pairs(pieces) do
    if CTD.dcs.silenceFarp then CTD.dcs.silenceFarp(pieceName) end
    if CTD.dcs.destroyNamed then CTD.dcs.destroyNamed(pieceName) end
    if CTD.dcs.destroyUnit then CTD.dcs.destroyUnit(pieceName) end
    if CTD.dcs.destroyStatic then CTD.dcs.destroyStatic(pieceName) end
  end
  if CTD.dcs.removeDrawing then
    CTD.dcs.removeDrawing("farp-stock-" .. name)
    CTD.dcs.removeDrawing("pending-" .. name)
  end
  if CTD.persistence and CTD.persistence.save then CTD.persistence.save() end
  return farp
end

-- In a save copy every built FARP is already a pad in the file. One that is missing was deleted in the editor.
-- A marked FARP with no pad still spawns, so a crash before the next export does not lose it.
-- A logistics center has no pad. Its tent is the object in the file (LC Akrotiri Tent, 2026-12-07).
function logistics.dropDeletedFarps()
  if not (CTD.world and CTD.world.hostingSaveCopy) or not CTD.dcs.objectExists then return {} end
  local removed = {}
  local where = {}
  for _, static in ipairs(CTD.dcs.staticObjects and CTD.dcs.staticObjects() or {}) do
    if static.name then where[static.name] = static end
  end
  for name, farp in pairs(CTD.state.farps) do
    if farp.built and not farp.pending and not farp.editor then
      local tent = farp.lc and logistics.lcTentName(farp) or nil
      if not CTD.dcs.objectExists(name) and not (tent and CTD.dcs.objectExists(tent)) then
        removed[#removed + 1] = name
      elseif not farp.lc and where[name] and where[name].x and where[name].y then
        -- A pad moved in the editor takes its load zone and map label with it.
        farp.x, farp.y = where[name].x, where[name].y
      end
    end
  end
  table.sort(removed)
  logistics.removedPieces = logistics.removedPieces or {}
  for _, name in ipairs(removed) do
    CTD.state.farps[name] = nil
    if CTD.state.padStock then CTD.state.padStock[name] = nil end
    for pieceName in pairs(logistics.pieceNames(name)) do
      -- The static list can still hold a destroyed tent this session (FARP OUTLAW Tent, 2026-12-04).
      logistics.removedPieces[pieceName] = true
      if pieceName ~= name and CTD.dcs.destroyNamed then CTD.dcs.destroyNamed(pieceName) end
    end
    if CTD.dcs.removeDrawing then CTD.dcs.removeDrawing("farp-stock-" .. name) end
    util.log("%s was removed in the Mission Editor, so it is no longer a FARP", name)
  end
  return removed
end

-- An editor FARP is registered under its pad or tent. When that object is gone and no pad or tent
-- stands at the site, the record is a ghost: it keeps a map label and respawns "<name> Humvee" each
-- launch. A removed FARP's tent was registered that way once (FARP OUTLAW Tent, 2026-12-04).
function logistics.dropGhostEditorFarps()
  if not (CTD.world and CTD.world.hostingSaveCopy) or not CTD.dcs.objectExists then return {} end
  local exists = CTD.dcs.padExists or CTD.dcs.objectExists
  local removed = {}
  for name, farp in pairs(CTD.state.farps) do
    if type(farp) == "table" and farp.editor and not farp.lc and farp.x and farp.y
      and not CTD.dcs.objectExists(name) and not exists(name) and not logistics.tentNear(farp, 100) then
      local padNear = false
      for _, pad in ipairs(logistics.livePads()) do
        if util.distance(pad, farp) <= 200 then padNear = true break end
      end
      if not padNear then removed[#removed + 1] = name end
    end
  end
  table.sort(removed)
  for _, name in ipairs(removed) do
    CTD.state.farps[name] = nil
    if CTD.state.padStock then CTD.state.padStock[name] = nil end
    for pieceName in pairs(logistics.pieceNames(name)) do
      if pieceName ~= name and CTD.dcs.destroyNamed then CTD.dcs.destroyNamed(pieceName) end
    end
    if CTD.dcs.removeDrawing then CTD.dcs.removeDrawing("farp-stock-" .. name) end
    util.log("%s has no pad or tent left, so it is no longer a FARP", name)
  end
  return removed
end

function logistics.spawnBuilt()
  logistics.sessionSpawned = {}
  local marked = {}
  for _, farp in pairs(CTD.state.farps) do
    if farp.pending or farp.built then table.insert(marked, farp) end
  end
  if #marked == 0 then
    CTD.dcs.message("blue", "No marked FARP in the save.", 20)
    return
  end
  for _, farp in ipairs(marked) do
    if farp.lc then logistics.ensureCenterTent(farp) end
    local ok, err = true, nil
    if not farp.lc then ok, err = pcall(CTD.dcs.spawnFarp, farp) end
    if ok then
      logistics.sessionSpawned[farp.name] = true
      farp.pending = false
      farp.built = true
      CTD.dcs.removeDrawing("pending-" .. farp.name)
      local stock = logistics.hasWarehouseStock(farp) and "Fuel and ammo restored from the save." or "No fuel or ammo yet."
      local text = farp.lc and (farp.name .. " is a logistics center. The tent is at the zone center. Crates are unlimited.")
        or (farp.name .. " is up. Dynamic spawn. " .. stock)
      CTD.dcs.message("blue", text, 25)
    else
      util.log("spawn %s failed: %s", farp.name, tostring(err))
      CTD.dcs.message("blue", string.format("%s is in the save but did not spawn: %s", farp.name, tostring(err)), 30)
    end
  end
end

function logistics.captureStocks()
  for _, name in ipairs(logistics.limitedPads()) do
    if logistics.padHold[name] == nil then logistics.writeLimitedStock(name) end
  end
  logistics.capturePads()
end

-- Fuel and air-to-ground missiles are the only warehouse counts that carry across a restart.
-- A logistics center is left on the mission's unlimited warehouse.
logistics.padHold = {}

function logistics.padIsLimited(name)
  local farp = CTD.state.farps and CTD.state.farps[name]
  if farp and farp.lc then return false end
  return true
end

function logistics.ensurePadStock(name)
  CTD.state.padStock = CTD.state.padStock or {}
  local saved = CTD.state.padStock[name]
  if type(saved) == "table" and saved.granted and type(saved.fuelKg) == "number" and type(saved.missiles) == "table" then
    return saved, false
  end
  local farp = CTD.state.farps and CTD.state.farps[name]
  if farp and type(farp.liquids) == "table" then
    local fuel = farp.liquids[0] or farp.liquids["0"]
    if type(fuel) == "number" and fuel >= 0 and fuel < 1000000 then
      local stock = { fuelKg = fuel, missiles = farp.ammoItems or {}, granted = true }
      CTD.state.padStock[name] = stock
      return stock, false
    end
  end
  local stock = { fuelKg = 0, missiles = {}, granted = true }
  CTD.state.padStock[name] = stock
  return stock, true
end

function logistics.stockToWrite(name)
  local stock = logistics.ensurePadStock(name)
  local missiles = {}
  for item, amount in pairs(stock.missiles or {}) do missiles[item] = amount end
  if type(CTD.state.warehouseWipe) == "table" then
    for item, amount in pairs(CTD.state.warehouseWipe) do
      if missiles[item] == nil then missiles[item] = amount end
    end
  end
  return { fuelKg = stock.fuelKg, missiles = missiles }
end

-- One launch clears every saved FARP tank. Later deliveries stay, including across the next restart.
function logistics.clearCarriedStock()
  if CTD.state.warehouseReset == 1 then
    -- An empty weapon list in the campaign file made DCS report 100 of every weapon, and that 100 was saved as a delivery.
    if CTD.state.a2gDefaultCleared then return end
    for _, saved in pairs(CTD.state.padStock or {}) do
      if type(saved) == "table" then saved.missiles = {} end
    end
    for _, farp in pairs(CTD.state.farps or {}) do
      if type(farp) == "table" and not farp.lc then farp.ammoItems = nil end
    end
    CTD.state.a2gDefaultCleared = true
    return
  end
  local wipe = {
    ["weapons.missiles.AGM_114K"] = 0,
    ["weapons.missiles.AGM_114L"] = 0,
    ["weapons.missiles.Vikhr_M"] = 0,
  }
  for _, saved in pairs(CTD.state.padStock or {}) do
    if type(saved) == "table" and type(saved.missiles) == "table" then
      for item in pairs(saved.missiles) do wipe[item] = 0 end
    end
  end
  for _, farp in pairs(CTD.state.farps or {}) do
    if type(farp) == "table" and not farp.lc then
      if type(farp.ammoItems) == "table" then
        for item in pairs(farp.ammoItems) do wipe[item] = 0 end
      end
      farp.liquids = nil
      farp.ammoItems = nil
    end
  end
  CTD.state.padStock = {}
  CTD.state.warehouseWipe = wipe
  CTD.state.warehouseReset = 1
  CTD.state.a2gDefaultCleared = true
end

function logistics.writeLimitedStock(name)
  if not logistics.padIsLimited(name) or not CTD.dcs.writePadStock then return end
  local stock = logistics.stockToWrite(name)
  local wrote = CTD.dcs.writePadStock(name, stock)
  if CTD.dcs.restockPad then CTD.dcs.restockPad(name, stock) end
  -- Nothing is read back until this write has had time to replace the default 100s.
  if wrote and logistics.padHold[name] == nil then logistics.padHold[name] = CTD.dcs.now() + 25 end
end

-- Pads whose fuel and air-to-ground missiles are written at launch and read back while flying.
-- A player FARP pad has the same name as its campaign record. DCS lists a FARP pad as an airbase
-- and coalition.getStaticObjects does not return it, so the static list alone missed every player
-- pad: nothing was read, and a delivery never reached the save. Editor FARPs are registered under
-- their tent's name and are written by equipEditorFarps instead.
function logistics.limitedPads()
  local names, seen = {}, {}
  local retired = CTD.state.retiredPads or {}
  local function add(name)
    if type(name) == "string" and name ~= "" and not seen[name] and not retired[name] then
      seen[name] = true
      names[#names + 1] = name
    end
  end
  for _, name in ipairs(CTD.dcs.farpPads and CTD.dcs.farpPads() or {}) do add(name) end
  for name, farp in pairs(CTD.state.farps or {}) do
    if type(farp) == "table" and farp.built and not farp.pending and not farp.editor and not farp.lc then add(name) end
  end
  table.sort(names)
  return names
end


-- A named credit lands once. Spending it is kept. Raising its id in config grants that FARP again.
function logistics.applyCredits()
  CTD.state.farpCredits = CTD.state.farpCredits or {}
  for name, credit in pairs(fcfg().credits or {}) do
    if type(credit) == "table" and CTD.state.farpCredits[name] ~= credit.id then
      local farp = CTD.state.farps and CTD.state.farps[name]
      if farp and not farp.lc then
        local room = (fcfg().maxCrates or 80) - (farp.crates or 0)
        local crates = math.max(0, math.min(room, math.floor(credit.crates or 0)))
        farp.crates = (farp.crates or 0) + crates
        local stock = logistics.ensurePadStock(name)
        stock.fuelKg = math.min(999999, (stock.fuelKg or 0) + math.max(0, credit.fuelKg or 0))
        CTD.state.farpCredits[name] = credit.id
        util.log("%s credited %d kg of fuel and %d crates", name, credit.fuelKg or 0, crates)
      end
    end
  end
end

function logistics.syncPads()
  for _, name in ipairs(logistics.limitedPads()) do
    logistics.writeLimitedStock(name)
  end
end

function logistics.storePadReading(name, live)
  live.missiles = live.missiles or {}
  live.granted = true
  CTD.state.padStock = CTD.state.padStock or {}
  CTD.state.padStock[name] = live
  local farp = CTD.state.farps and CTD.state.farps[name]
  if farp and not farp.lc then
    farp.liquids = { [0] = live.fuelKg }
    farp.ammoItems = live.missiles
  end
end

function logistics.capturePads()
  if not CTD.dcs.readPadStock then return end
  local names = {}
  for name in pairs(CTD.state.padStock or {}) do names[name] = true end
  for name in pairs(logistics.sessionSpawned or {}) do names[name] = true end
  for _, name in ipairs(logistics.limitedPads()) do names[name] = true end
  for name in pairs(names) do
    local hold = logistics.padHold[name]
    local ready = hold ~= nil and CTD.dcs.now() >= hold
    if logistics.padIsLimited(name) and ready then
      local saved = CTD.state.padStock and CTD.state.padStock[name]
      local tracked = saved and saved.missiles
      if not tracked and CTD.state.farps[name] then tracked = CTD.state.farps[name].ammoItems end
      local live = CTD.dcs.readPadStock(name, tracked)
      if live then logistics.storePadReading(name, live) end
    end
  end
end

-- Aircraft air-to-air only. Anything else in the missile list is air-to-ground, a decoy, or a SAM.
local airToAir = {
  ["weapons.missiles.9M39_IGLA"] = true,
  ["weapons.missiles.AIM-7E"] = true,
  ["weapons.missiles.AIM-7E-2"] = true,
  ["weapons.missiles.AIM-7F"] = true,
  ["weapons.missiles.AIM-7MH"] = true,
  ["weapons.missiles.AIM-7P"] = true,
  ["weapons.missiles.AIM-9E"] = true,
  ["weapons.missiles.AIM-9J"] = true,
  ["weapons.missiles.AIM-9JULI"] = true,
  ["weapons.missiles.AIM-9L"] = true,
  ["weapons.missiles.AIM-9P"] = true,
  ["weapons.missiles.AIM-9P3"] = true,
  ["weapons.missiles.AIM-9P5"] = true,
  ["weapons.missiles.AIM_120"] = true,
  ["weapons.missiles.AIM_120C"] = true,
  ["weapons.missiles.AIM_54"] = true,
  ["weapons.missiles.AIM_54A_Mk47"] = true,
  ["weapons.missiles.AIM_54A_Mk60"] = true,
  ["weapons.missiles.AIM_54C_Mk47"] = true,
  ["weapons.missiles.AIM_54C_Mk60"] = true,
  ["weapons.missiles.AIM_7"] = true,
  ["weapons.missiles.AIM_9"] = true,
  ["weapons.missiles.AIM_9X"] = true,
  ["weapons.missiles.CATM_9M"] = true,
  ["weapons.missiles.CHAP_AIM92"] = true,
  ["weapons.missiles.FIM_92C"] = true,
  ["weapons.missiles.GAR-8"] = true,
  ["weapons.missiles.HB-AIM-7E"] = true,
  ["weapons.missiles.HB-AIM-7E-2"] = true,
  ["weapons.missiles.Igla_1E"] = true,
  ["weapons.missiles.Igla_S"] = true,
  ["weapons.missiles.MICA_R"] = true,
  ["weapons.missiles.MICA_T"] = true,
  ["weapons.missiles.MMagicII"] = true,
  ["weapons.missiles.Matra Super 530D"] = true,
  ["weapons.missiles.Mistral"] = true,
  ["weapons.missiles.OH58D_FIM_92"] = true,
  ["weapons.missiles.PL-12"] = true,
  ["weapons.missiles.PL-5EII"] = true,
  ["weapons.missiles.PL-8A"] = true,
  ["weapons.missiles.PL-8B"] = true,
  ["weapons.missiles.P_24R"] = true,
  ["weapons.missiles.P_24T"] = true,
  ["weapons.missiles.P_27P"] = true,
  ["weapons.missiles.P_27PE"] = true,
  ["weapons.missiles.P_27T"] = true,
  ["weapons.missiles.P_27TE"] = true,
  ["weapons.missiles.P_33E"] = true,
  ["weapons.missiles.P_40R"] = true,
  ["weapons.missiles.P_40T"] = true,
  ["weapons.missiles.P_60"] = true,
  ["weapons.missiles.P_73"] = true,
  ["weapons.missiles.P_77"] = true,
  ["weapons.missiles.R-13M"] = true,
  ["weapons.missiles.R-13M1"] = true,
  ["weapons.missiles.R-3R"] = true,
  ["weapons.missiles.R-3S"] = true,
  ["weapons.missiles.R-55"] = true,
  ["weapons.missiles.R-60"] = true,
  ["weapons.missiles.RS2US"] = true,
  ["weapons.missiles.R_530F_EM"] = true,
  ["weapons.missiles.R_530F_IR"] = true,
  ["weapons.missiles.R_550"] = true,
  ["weapons.missiles.R_550_M1"] = true,
  ["weapons.missiles.Rb 24"] = true,
  ["weapons.missiles.Rb 24J"] = true,
  ["weapons.missiles.Rb 74"] = true,
  ["weapons.missiles.SD-10"] = true,
  ["weapons.missiles.Strela-2"] = true,
  ["weapons.missiles.Strela-2M"] = true,
  ["weapons.missiles.Strela-3"] = true,
  ["weapons.missiles.Super_530D"] = true,
  ["weapons.missiles.Super_530F"] = true,
}

function logistics.isAirToAirMissile(item)
  return airToAir[item] == true
end

-- Guns, rounds, rockets, pylons, pods, bombs, tanks, and air-to-air missiles are on the shelf.
-- Every other missile stays off it. APKs and Hercules gear stay off it too.
function logistics.farpSupplyCount(category, item)
  if type(item) ~= "string" then return nil end
  local upper = string.upper(item)
  if string.find(upper, "APK", 1, true) or string.find(upper, "C130", 1, true) then return nil end
  if category == "missiles" or string.find(item, "weapons.missiles.", 1, true) then
    if not logistics.isAirToAirMissile(item) then return nil end
  end
  local supply = fcfg().supply or {}
  return supply[category]
end

-- Hauled air-to-ground missiles, APKWS included, are the only weapon counts worth saving.
-- Bombs, torpedoes, and everything else stay stocked.
function logistics.keepHauledWeapon(item)
  if type(item) ~= "string" then return false end
  if string.find(string.upper(item), "APK", 1, true) then return false end
  if string.find(item, "weapons.missiles.", 1, true) then
    return not logistics.isAirToAirMissile(item)
  end
  return false
end

-- Helicopters are restocked. Fixed wing is cleared so it cannot dynamic-spawn at a FARP.
function logistics.farpAirframeCount(typeName)
  local info = (CTD.config.airframes or {})[typeName]
  if type(info) ~= "table" or info.fixedWing then return 0 end
  return fcfg().airframes or 999
end

function logistics.hasWarehouseStock(farp)
  for _, n in pairs(farp.liquids or {}) do
    if type(n) == "number" and n > 0 then return true end
  end
  for _, n in pairs(farp.ammoItems or {}) do
    if type(n) == "number" and n > 0 then return true end
  end
  return false
end

function logistics.stockText(farp)
  if farp.pending then return "marked, builds on next restart with no fuel or ammo" end
  if not farp.built then
    return (logistics.hasUnlimitedCrates(farp) and "unlimited" or tostring(farp.crates)) .. " crates"
  end
  local fuel = 0
  for _, n in pairs(farp.liquids or {}) do
    if type(n) == "number" and n > fuel then fuel = n end
  end
  local ammo = 0
  for _, n in pairs(farp.ammoItems or {}) do ammo = ammo + n end
  return string.format("fuel %d, ammo %d", fuel, ammo)
end

function logistics.showFarpCircles()
  local ids = {}
  for _, farp in pairs(CTD.state.farps) do
    local id = "farp?-" .. farp.name
    local radius = fcfg().minSeparation
    CTD.dcs.drawCircle(id, "blue", farp, radius, { 0, 0.4, 1, 1 }, { 0, 0.4, 1, 0.12 }, farp.name)
    table.insert(ids, id)
  end
  CTD.after(fcfg().displayCirclesFor, function()
    for _, id in ipairs(ids) do CTD.dcs.removeDrawing(id) end
  end)
  return #ids
end

-- Blue zones ------------------------------------------------------------------

function logistics.blueZones()
  local zones = {}
  for _, z in ipairs(CTD.dcs.zonesWithPrefix(CTD.config.prefixes.blueZone)) do
    table.insert(zones, { name = z.name, point = z.point, radius = z.radius })
  end
  if CTD.outposts then
    for _, o in ipairs(CTD.outposts.list) do
      if CTD.outposts.status(o) == "captured" then
        table.insert(zones, { name = o.name, point = o.point, radius = CTD.config.outpost.contestedRadius * 2 })
      end
    end
  end
  local edge = logistics.blueOutpostEdge()
  for name, bo in pairs(CTD.state.blueOutposts or {}) do
    table.insert(zones, { name = name, point = { x = bo.x, y = bo.y }, radius = edge, outpost = true })
  end
  return zones
end

function logistics.inBlueZone(point)
  for _, z in ipairs(logistics.blueZones()) do
    if not z.outpost and util.distance(z.point, point) <= z.radius then return true end
  end
  return logistics.insideBlueWeb(point)
end

-- Player blue outposts --------------------------------------------------------
-- The line does not exist until the first tent. That tent gets a circle of radius
-- 4 statute miles. Each later tent has to sit inside the line. The line is one
-- outline, 4 miles outside the outer tents: an arc around each outer tent and a
-- straight run 4 miles out from the edge between them. A tent in the middle does
-- not move the line. The logistics center is not part of the shape.

function logistics.blueOutpostEdge()
  local cfg = CTD.config.blueOutpost or {}
  local mile = cfg.mile or 1609.344
  local edge = mile * (cfg.edgeMiles or 4)
  local maxCount = cfg.maxPerArea or 5
  return edge, mile, maxCount
end

function logistics.blueOutpostReasons()
  local _, _, maxCount = logistics.blueOutpostEdge()
  return {
    outside = "Outside the blue line.",
    close = "Too close to another outpost.",
    limit = string.format("The limit of %d outposts in this area has been reached.", maxCount),
    pack = "Packing this outpost would leave another outpost outside the blue line.",
    crates = "Outpost crates can only be taken from a logistics center or a FARP tent.",
  }
end

function logistics.logisticsCenters()
  local list = {}
  for _, farp in pairs(CTD.state.farps or {}) do
    if farp.lc and farp.x and farp.y then list[#list + 1] = farp end
  end
  return list
end

function logistics.isBlueOutpostName(name)
  return type(name) == "string" and name:sub(1, #"Blue Outpost ") == "Blue Outpost "
end

-- The kit copy CTLD just spawned, and the name we give it on the next launch.
-- The template group itself stays in the mission. A MASH tent does not match this.
function logistics.isBlueOutpostObject(name)
  if logistics.isBlueOutpostName(name) then return true end
  if type(name) ~= "string" then return false end
  local template = CTD.config.kits and CTD.config.kits.outpost and CTD.config.kits.outpost.template
  if template and name:sub(1, #template) == template and name ~= template then return true end
  for _, bo in pairs(CTD.state.blueOutposts or {}) do
    if bo.objectName == name then return true end
  end
  return false
end

function logistics.blueOutpostPoints(exceptName)
  local list = {}
  for name, bo in pairs(CTD.state.blueOutposts or {}) do
    if name ~= exceptName and bo.x and bo.y then
      list[#list + 1] = { x = bo.x, y = bo.y, name = name }
    end
  end
  return list
end

local function cross(o, a, b)
  return (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x)
end

-- Counter-clockwise hull. A point on an edge is left off, so a tent between two others does not add a corner.
function logistics.blueOutpostHull(points)
  if #points <= 1 then return points end
  local pts = {}
  for i = 1, #points do pts[i] = { x = points[i].x, y = points[i].y, name = points[i].name } end
  table.sort(pts, function(a, b)
    if a.x == b.x then return a.y < b.y end
    return a.x < b.x
  end)
  local function build(from, to, step)
    local h = {}
    for i = from, to, step do
      while #h >= 2 and cross(h[#h - 1], h[#h], pts[i]) <= 0 do h[#h] = nil end
      h[#h + 1] = pts[i]
    end
    return h
  end
  local lower = build(1, #pts, 1)
  local upper = build(#pts, 1, -1)
  lower[#lower] = nil
  upper[#upper] = nil
  for i = 1, #upper do lower[#lower + 1] = upper[i] end
  if #lower == 0 then return { pts[1] } end
  return lower
end

local function distanceToSegment(p, a, b)
  local dx, dy = b.x - a.x, b.y - a.y
  local len2 = dx * dx + dy * dy
  if len2 <= 0 then return util.distance(p, a) end
  local t = ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2
  if t < 0 then t = 0 elseif t > 1 then t = 1 end
  local ex = p.x - (a.x + t * dx)
  local ey = p.y - (a.y + t * dy)
  return math.sqrt(ex * ex + ey * ey)
end

local function pointInConvex(point, hull)
  local slack = 0.05
  for i = 1, #hull do
    local a = hull[i]
    local b = hull[(i % #hull) + 1]
    if cross(a, b, point) < -slack then return false end
  end
  return true
end

-- Inclusive. A point on the outline is inside. Slack covers a 4 mile placement that float leaves a hair short.
function logistics.insideBlueWeb(point, points)
  if not point or point.x == nil then return false end
  points = points or logistics.blueOutpostPoints()
  local edge = logistics.blueOutpostEdge()
  local hull = logistics.blueOutpostHull(points)
  if #hull == 0 then return false end
  local limit = edge + 0.05
  if #hull == 1 then return util.distance(point, hull[1]) <= limit end
  if #hull == 2 then return distanceToSegment(point, hull[1], hull[2]) <= limit end
  if pointInConvex(point, hull) then return true end
  local best = math.huge
  for i = 1, #hull do
    local d = distanceToSegment(point, hull[i], hull[(i % #hull) + 1])
    if d < best then best = d end
  end
  return best <= limit
end

-- Samples of the outline. Arcs are every 10 degrees around an outer tent. The gap between arcs is the straight side.
function logistics.blueOutpostOutline(points, edge)
  local hull = logistics.blueOutpostHull(points)
  if #hull < 2 then return hull end
  edge = edge or logistics.blueOutpostEdge()
  local n = #hull
  local function wrap(i)
    return ((i - 1) % n) + 1
  end
  local function outward(a, b)
    local dx, dy = b.x - a.x, b.y - a.y
    local len = math.sqrt(dx * dx + dy * dy)
    if len < 1e-6 then return { x = 1, y = 0 } end
    return { x = dy / len, y = -dx / len }
  end
  local outline = {}
  local step = math.pi / 18
  for i = 1, n do
    local cur = hull[i]
    local nIn = outward(hull[wrap(i - 1)], cur)
    local nOut = outward(cur, hull[wrap(i + 1)])
    local a0 = math.atan2(nIn.y, nIn.x)
    local sweep = math.atan2(nOut.y, nOut.x) - a0
    while sweep <= 1e-9 do sweep = sweep + math.pi * 2 end
    if sweep > math.pi + 1e-4 then sweep = sweep - math.pi * 2 end
    local steps = math.max(1, math.ceil(math.abs(sweep) / step))
    for s = 0, steps do
      local a = a0 + sweep * (s / steps)
      outline[#outline + 1] = { x = cur.x + edge * math.cos(a), y = cur.y + edge * math.sin(a) }
    end
  end
  return outline
end

function logistics.validateBlueOutpost(point)
  local _, mile, maxCount = logistics.blueOutpostEdge()
  local reasons = logistics.blueOutpostReasons()
  local existing = logistics.blueOutpostPoints()
  if #existing > 0 and not logistics.insideBlueWeb(point, existing) then
    return false, reasons.outside
  end
  -- A few centimeters of slack keeps a point that is 1 mile out from failing on float error.
  local function nearerThanMile(other)
    return util.distance(other, point) < mile - 0.05
  end
  for _, bo in pairs(CTD.state.blueOutposts or {}) do
    if nearerThanMile(bo) then return false, reasons.close end
  end
  if #existing >= maxCount then return false, reasons.limit end
  return true
end

function logistics.nextBlueOutpostName()
  local n = 1
  while CTD.state.blueOutposts[string.format("Blue Outpost %02d", n)] do n = n + 1 end
  return string.format("Blue Outpost %02d", n)
end

local BLUE_LINE = { 0, 0.4, 1, 1 }
local BLUE_FILL = { 0, 0.4, 1, 0.08 }

local BLUE_LINE_ID = "blueoutpost-line"

function logistics.drawBlueLines()
  if CTD.dcs.removeDrawing then
    CTD.dcs.removeDrawing(BLUE_LINE_ID)
    for _, hub in ipairs(logistics.logisticsCenters()) do
      CTD.dcs.removeDrawing("blueoutpost-hub-" .. hub.name)
    end
    for name in pairs(CTD.state.blueOutposts or {}) do
      CTD.dcs.removeDrawing("blueoutpost-" .. name)
    end
  end
  local points = logistics.blueOutpostPoints()
  if #points == 0 then return end
  local edge = logistics.blueOutpostEdge()
  if #points == 1 then
    if CTD.dcs.drawCircle then
      CTD.dcs.drawCircle(BLUE_LINE_ID, "blue", points[1], edge, BLUE_LINE, BLUE_FILL, nil, 2)
    end
    return
  end
  if CTD.dcs.drawPolyline then
    CTD.dcs.drawPolyline(BLUE_LINE_ID, "blue", logistics.blueOutpostOutline(points, edge), BLUE_LINE, true)
  end
end

-- Where an outpost kit may be picked up. A logistics center is unlimited.
-- A FARP tent has to have the crates. Anywhere else is refused.
function logistics.outpostCrateSource(point)
  if not point or point.x == nil then return nil end
  local tentRadius = fcfg().loadRadius or 150
  local lcRadius = fcfg().lcLoadRadius or 500
  local tent = logistics.nearestTent(point, tentRadius)
  local bestUnlimited, bestUnlimitedDist
  local bestLimited, bestLimitedDist
  for _, farp in pairs(CTD.state.farps or {}) do
    if farp.x and farp.y then
      local unlimited = logistics.hasUnlimitedCrates(farp)
      local radius = unlimited and lcRadius or tentRadius
      local covered = util.distance(farp, point) <= radius
      if not covered then
        for _, lp in ipairs(farp.loadPoints or {}) do
          if util.distance(lp, point) <= radius then covered = true break end
        end
      end
      if not covered and not unlimited and tent and util.distance(tent, farp) <= 1000 then
        covered = true
      end
      if covered then
        local d = util.distance(farp, point)
        if unlimited then
          if not bestUnlimitedDist or d < bestUnlimitedDist then bestUnlimited, bestUnlimitedDist = farp, d end
        elseif not bestLimitedDist or d < bestLimitedDist then
          bestLimited, bestLimitedDist = farp, d
        end
      end
    end
  end
  return bestUnlimited or bestLimited
end

function logistics.buildBlueOutpost(point, builtBy, objectName)
  local ok, reason = logistics.validateBlueOutpost(point)
  if not ok then return nil, reason end
  local name = logistics.nextBlueOutpostName()
  local edge = logistics.blueOutpostEdge()
  local record = { x = point.x, y = point.y, edge = edge }
  if type(objectName) == "string" and objectName ~= "" then record.objectName = objectName end
  CTD.state.blueOutposts[name] = record
  -- CTLD already spawned the outpost unit. Keep it. A saved outpost has no live unit yet.
  if not record.objectName and CTD.dcs.spawnOutpost then
    CTD.dcs.spawnOutpost(name, point)
    record.objectName = name
  end
  logistics.drawBlueLines()
  CTD.dcs.message("blue", string.format("%s established %s. The blue line has grown.", builtBy or "A pilot", name), 15)
  return name
end

function logistics.canPackBlueOutpost(name)
  local bo = CTD.state.blueOutposts and CTD.state.blueOutposts[name]
  if not bo then return false, "No blue outpost here." end
  local remaining = logistics.blueOutpostPoints(name)
  if #remaining <= 1 then return true end
  for i = 1, #remaining do
    local cover = {}
    for j = 1, #remaining do
      if j ~= i then cover[#cover + 1] = remaining[j] end
    end
    if not logistics.insideBlueWeb(remaining[i], cover) then
      return false, logistics.blueOutpostReasons().pack
    end
  end
  return true
end

function logistics.nearestBlueOutpost(point, radius)
  local cfg = CTD.config.blueOutpost or {}
  radius = radius or cfg.packRadius or 100
  local bestName, best, bestDist
  for name, bo in pairs(CTD.state.blueOutposts or {}) do
    local d = util.distance(bo, point)
    if d <= radius and (not bestDist or d < bestDist) then
      bestName, best, bestDist = name, bo, d
    end
  end
  return bestName, best, bestDist
end

function logistics.forgetBlueOutpostObject(name, bo)
  bo = bo or (CTD.state.blueOutposts and CTD.state.blueOutposts[name])
  local objectName = bo and bo.objectName
  local saved = CTD.state.world
  if saved and saved.objects then
    local objects = {}
    for _, obj in ipairs(saved.objects) do
      if obj.name ~= name and obj.name ~= objectName then objects[#objects + 1] = obj end
    end
    saved.objects = objects
  end
  if saved and saved.baseline then
    saved.baseline[name] = nil
    if objectName then saved.baseline[objectName] = nil end
  end
  local function gone(object)
    if not object then return end
    if CTD.dcs.removeObject then CTD.dcs.removeObject(object) else
      if CTD.dcs.destroyStatic then CTD.dcs.destroyStatic(object) end
    end
  end
  gone(objectName)
  if objectName ~= name then gone(name) end
  if CTD.dcs.removeDrawing then CTD.dcs.removeDrawing("blueoutpost-" .. name) end
end

-- Take one player outpost out of the campaign. The crates are CTLD's job.
function logistics.packBlueOutpost(name)
  local ok, reason = logistics.canPackBlueOutpost(name)
  if not ok then return nil, reason end
  local bo = CTD.state.blueOutposts[name]
  CTD.state.blueOutposts[name] = nil
  logistics.forgetBlueOutpostObject(name, bo)
  logistics.drawBlueLines()
  return bo
end

function logistics.spawnBlueOutposts()
  local saved = CTD.state.world
  if saved and saved.objects then
    local objects = {}
    for _, obj in ipairs(saved.objects) do
      if not logistics.isBlueOutpostObject(obj.name) then objects[#objects + 1] = obj end
    end
    saved.objects = objects
  end
  if saved and saved.baseline then
    for objName in pairs(saved.baseline) do
      if logistics.isBlueOutpostObject(objName) then saved.baseline[objName] = nil end
    end
  end
  if CTD.dcs.staticObjects and CTD.dcs.destroyStatic then
    for _, static in ipairs(CTD.dcs.staticObjects()) do
      if logistics.isBlueOutpostObject(static.name) then
        if CTD.dcs.removeObject then CTD.dcs.removeObject(static.name) else CTD.dcs.destroyStatic(static.name) end
      end
    end
  end
  for name, bo in pairs(CTD.state.blueOutposts or {}) do
    if bo.objectName and bo.objectName ~= name and CTD.dcs.removeObject then CTD.dcs.removeObject(bo.objectName) end
    if CTD.dcs.spawnOutpost then CTD.dcs.spawnOutpost(name, bo) end
    bo.objectName = name
  end
  logistics.drawBlueLines()
end

-- MASH ------------------------------------------------------------------------

-- Script hospital tents are named "MASH … tent" and use the M92 Tent04. The logistics tent is a FARP tent.
function logistics.isMashTent(static)
  local name = string.lower((static and static.name) or "")
  if string.find(name, "mash", 1, true) then return true end
  local kind = string.lower(((static and static.typeName) or "") .. " " .. ((static and static.display) or ""))
  local hospital = string.find(kind, "tent04", 1, true) or string.find(kind, "m92", 1, true)
  return hospital and string.sub(name, -5) == " tent"
end

function logistics.mashSiteNear(point)
  local reach = mcfg().nearSite or 500
  local function close(pos)
    return pos and pos.x ~= nil and util.distance(pos, point) <= reach
  end
  for _, farp in pairs(CTD.state.farps or {}) do
    if close(farp) then return farp end
    for _, spot in ipairs(farp.loadPoints or {}) do
      if close(spot) then return farp end
    end
  end
end

function logistics.validateMashSite(point)
  if logistics.mashSiteNear(point) then return true end
  local reach = mcfg().nearSite or 500
  return false, string.format("You are not within %d m of a FARP or Logistics Center.", reach)
end

function logistics.registerMash(name, point, playerBuilt)
  local existing = CTD.state.mashes[name]
  if existing then
    existing.x, existing.y = point.x, point.y
    if playerBuilt then existing.player = true end
    return existing
  end
  CTD.state.mashes[name] = { x = point.x, y = point.y, patients = 0, player = playerBuilt and true or nil }
  return CTD.state.mashes[name]
end

function logistics.buildMash(point, builtBy)
  local ok, reason = logistics.validateMashSite(point)
  if not ok then return nil, reason end
  local name = string.format("MASH %02d", util.count(CTD.state.mashes) + 1)
  local mash = logistics.registerMash(name, point, true)
  CTD.dcs.spawnMash(name, point)
  logistics.refreshMashLabels()
  CTD.dcs.message("blue", string.format("%s built %s.", builtBy or "A pilot", logistics.mashCallsign(mash)), 15)
  return name
end

function logistics.nearestPlayerMash(point, radius)
  radius = radius or mcfg().packRadius or 100
  local bestName, best, bestDist
  for name, mash in pairs(CTD.state.mashes or {}) do
    if mash.player then
      local d = util.distance(mash, point)
      if d <= radius and (not bestDist or d < bestDist) then
        bestName, best, bestDist = name, mash, d
      end
    end
  end
  return bestName, best, bestDist
end

-- Take one player MASH out of the campaign and delete its hospital tent. The crates are CTLD's job.
function logistics.packMash(name)
  local mash = CTD.state.mashes and CTD.state.mashes[name]
  if not mash or not mash.player then return nil end
  local tentName = name .. " tent"
  CTD.state.mashes[name] = nil
  local saved = CTD.state.world
  if saved and saved.objects then
    local objects = {}
    for _, obj in ipairs(saved.objects) do
      if obj.name ~= tentName then objects[#objects + 1] = obj end
    end
    saved.objects = objects
  end
  if saved and saved.baseline then saved.baseline[tentName] = nil end
  if CTD.dcs.staticObjects and CTD.dcs.destroyStatic then
    for _, static in ipairs(CTD.dcs.staticObjects()) do
      local sameTent = static.name == tentName
      local leftover = logistics.isMashTent(static) and util.distance(static, mash) <= 30
      if sameTent or leftover then CTD.dcs.destroyStatic(static.name) end
    end
  elseif CTD.dcs.destroyStatic then
    CTD.dcs.destroyStatic(tentName)
  end
  if CTD.dcs.removeDrawing then CTD.dcs.removeDrawing("mash-" .. name) end
  return mash
end

function logistics.mashCallsign(mash)
  if not mash then return "MASH" end
  local grid = mash.grid
  if not grid and CTD.dcs.mgrsGrid then grid = CTD.dcs.mgrsGrid(mash) end
  if type(grid) == "string" and grid ~= "" then return "MASH " .. grid end
  return "MASH"
end

function logistics.mashLabelPoint(mash)
  return util.offset(mash, math.pi / 2, 12)
end

function logistics.refreshMashLabels()
  if not CTD.dcs.drawLabel then return end
  for name, mash in pairs(CTD.state.mashes or {}) do
    if mash.player and mash.x then
      local ok, err = pcall(CTD.dcs.drawLabel, "mash-" .. name, "blue", logistics.mashLabelPoint(mash), "MASH", 16, nil, { 0.25, 0.62, 1, 1 })
      if not ok then util.log("MASH label %s failed: %s", tostring(name), tostring(err)) end
    end
  end
end

-- Editor zones and the save from the old MASH tent are not hospitals. Only a player build is.
function logistics.spawnPlayerMashes()
  local keep = {}
  for name, mash in pairs(CTD.state.mashes or {}) do
    if mash.player then keep[name] = mash end
  end
  CTD.state.mashes = keep
  local saved = CTD.state.world
  if saved and saved.objects then
    local objects = {}
    for _, obj in ipairs(saved.objects) do
      if not logistics.isMashTent(obj) then objects[#objects + 1] = obj end
    end
    saved.objects = objects
  end
  if saved and saved.baseline then
    for objName in pairs(saved.baseline) do
      if logistics.isMashTent({ name = objName }) then saved.baseline[objName] = nil end
    end
  end
  if CTD.dcs.staticObjects and CTD.dcs.destroyStatic then
    for _, static in ipairs(CTD.dcs.staticObjects()) do
      if logistics.isMashTent(static) then CTD.dcs.destroyStatic(static.name) end
    end
  end
  for name, mash in pairs(CTD.state.mashes) do
    CTD.dcs.spawnMash(name, mash)
  end
  logistics.refreshMashLabels()
end

function logistics.mashAt(point, radius)
  for name, m in pairs(CTD.state.mashes) do
    if util.distance(m, point) <= (radius or 500) then return name, m end
  end
end

-- Adds patients to a MASH up to capacity. Returns how many were admitted.
function logistics.admitPatients(mashName, count)
  local m = CTD.state.mashes[mashName]
  if not m then return 0 end
  local admitted = math.max(0, math.min(count, mcfg().capacity - m.patients))
  m.patients = m.patients + admitted
  return admitted
end

function logistics.mashFull(mashName)
  local m = CTD.state.mashes[mashName]
  if not m then return false end
  return m.patients >= mcfg().capacity
end

function logistics.mashStatus(from)
  local rows = {}
  local cap = mcfg().capacity
  for _, m in pairs(CTD.state.mashes or {}) do
    table.insert(rows, { mash = m, distance = from and util.distance(from, m) or nil })
  end
  table.sort(rows, function(a, b)
    if a.distance and b.distance and a.distance ~= b.distance then return a.distance < b.distance end
    return logistics.mashCallsign(a.mash) < logistics.mashCallsign(b.mash)
  end)
  if #rows == 0 then return "No MASH has been built yet." end
  local lines = {}
  for _, row in ipairs(rows) do
    local call = logistics.mashCallsign(row.mash)
    local count = string.format("%d/%d pilots", row.mash.patients or 0, cap)
    if row.distance then
      table.insert(lines, string.format("%s - %.1f km - %s", call, row.distance / 1000, count))
    else
      table.insert(lines, string.format("%s - %s", call, count))
    end
  end
  return table.concat(lines, "\n")
end

-- Transport task: load patients from a MASH and fly them to an airfield to free capacity.
logistics.transports = {}

function logistics.startTransport(unitName, mashName, capacity)
  local m = CTD.state.mashes[mashName]
  if not m or m.patients == 0 then return 0 end
  local onboard = logistics.transports[unitName] or 0
  local take = math.min(m.patients, capacity - onboard)
  if take <= 0 then return 0 end
  m.patients = m.patients - take
  logistics.transports[unitName] = onboard + take
  return take
end

function logistics.completeTransport(unitName)
  local n = logistics.transports[unitName] or 0
  logistics.transports[unitName] = nil
  return n
end

-- Once a launch no longer contains the pad, its name can be used again.
function logistics.releaseRetiredPads()
  local retired = CTD.state.retiredPads
  local exists = CTD.dcs.padExists or CTD.dcs.objectExists
  if type(retired) ~= "table" or not exists then return end
  for name in pairs(retired) do
    if not exists(name) then retired[name] = nil end
  end
end

-- A pad that still exists after decommission has no tent. Drop the campaign record too,
-- including one that an earlier launch adopted again, so the next file does not write the pad back.
-- A blue pad with no tent, away from an airfield. Fat Cow pads have no tent by design.
-- Neutral helipads that ship with the map are in the airbase list too, so only blue counts.
local function barePad(pad)
  if pad.side ~= "blue" or pad.name:sub(1, 8) == "Fat Cow " then return false end
  if logistics.tentNear(pad, 100) then return false end
  return logistics.airfieldNear(pad, fcfg().lcAirfieldRadius) == nil
end

-- A service Humvee whose tent is already gone. Decommission of an editor FARP used to leave that M1025.
function logistics.dropOrphanHumvees()
  if not CTD.dcs.groundUnitsInRadius then return {} end
  local removed = {}
  for _, unit in ipairs(CTD.dcs.groundUnitsInRadius("blue") or {}) do
    local pos = unit.pos or unit
    if unit.name and logistics.isServiceHumvee(unit) and not logistics.tentNear(pos, 150) then
      removed[#removed + 1] = unit.name
      local saved = CTD.state.world
      forgetPiece(saved, unit.name)
      logistics.retirePadName(unit.name)
      if CTD.dcs.destroyNamed then CTD.dcs.destroyNamed(unit.name) end
      if CTD.dcs.destroyUnit then CTD.dcs.destroyUnit(unit.name) end
    end
  end
  table.sort(removed)
  if #removed > 0 and CTD.persistence and CTD.persistence.save then CTD.persistence.save() end
  return removed
end

function logistics.dropBarePads()
  local dropped = {}
  for _, static in ipairs(logistics.livePads()) do
    local farp = CTD.state.farps and CTD.state.farps[static.name]
    if barePad(static) and (not farp or (farp.editor and not farp.lc)) then
      if farp then CTD.state.farps[static.name] = nil end
      if CTD.state.padStock then CTD.state.padStock[static.name] = nil end
      logistics.retirePadName(static.name)
      if CTD.dcs.silenceFarp then CTD.dcs.silenceFarp(static.name) end
      dropped[#dropped + 1] = static.name
    end
  end
  table.sort(dropped)
  if #dropped > 0 and CTD.persistence and CTD.persistence.save then CTD.persistence.save() end
  return dropped
end

-- A pad left behind by an earlier decommission is not one of the FARPs in the save.
-- Remember it so the campaign file being written leaves it out.
function logistics.retireOrphanPads()
  local retired = {}
  for _, static in ipairs(logistics.livePads()) do
    if barePad(static) and not logistics.padIsTracked(static.name) and not logistics.farpAt(static, 150) then
      logistics.retirePadName(static.name)
      if CTD.dcs.silenceFarp then CTD.dcs.silenceFarp(static.name) end
      retired[#retired + 1] = static.name
    end
  end
  table.sort(retired)
  if #retired > 0 and CTD.persistence and CTD.persistence.save then CTD.persistence.save() end
  return retired
end

-- Take the parked repair-kit tent off the map and out of the next campaign file.
-- The Fat Cow build uses a copied vehicle template, not this static.
function logistics.hideRepairKit()
  local names = {}
  local kit = CTD.config.kits and CTD.config.kits.uhRepair
  if kit and type(kit.template) == "string" and kit.template ~= "" then
    names[kit.template] = true
    names[kit.template .. "-1"] = true
  end
  for name in pairs(CTD.state.farps or {}) do
    if logistics.isRepairKit(name) then names[name] = true end
  end
  for _, static in ipairs(CTD.dcs.staticObjects and CTD.dcs.staticObjects() or {}) do
    if logistics.isRepairKit(static.name) then names[static.name] = true end
  end
  local saved = CTD.state.world
  for name in pairs(names) do
    if CTD.state.farps then CTD.state.farps[name] = nil end
    if CTD.state.padStock then CTD.state.padStock[name] = nil end
    if saved and saved.objects then
      local kept = {}
      for _, obj in ipairs(saved.objects) do
        if obj.name ~= name then kept[#kept + 1] = obj end
      end
      saved.objects = kept
    end
    if saved and saved.baseline then saved.baseline[name] = nil end
    if saved then
      saved.seen = saved.seen or {}
      saved.seen[name] = true
    end
    if CTD.dcs.removeDrawing then CTD.dcs.removeDrawing("farp-stock-" .. name) end
    if CTD.dcs.destroyNamed then CTD.dcs.destroyNamed(name) end
    if CTD.dcs.destroyStatic then CTD.dcs.destroyStatic(name) end
  end
end

-- A Fat Cow adopted on an earlier launch has a crate label, a load zone, and a service Humvee
-- named "<tent> Humvee" (the M1025). Remove the record and every live piece.
function logistics.dropFatCowSites()
  local names = {}
  local function add(name)
    if logistics.isFatCow(name) then names[name] = true end
  end
  for name, farp in pairs(CTD.state.farps or {}) do
    if logistics.isFatCow(name) or (type(farp) == "table" and logistics.isFatCow(farp.label)) then
      add(name)
      add(name .. " Humvee")
      CTD.state.farps[name] = nil
      if CTD.state.padStock then CTD.state.padStock[name] = nil end
    end
  end
  if CTD.dcs.staticObjects then
    for _, static in ipairs(CTD.dcs.staticObjects()) do add(static.name) end
  end
  if CTD.dcs.snapshotGround then
    for _, obj in ipairs(CTD.dcs.snapshotGround() or {}) do
      add(obj.name)
      for _, unit in ipairs(obj.units or {}) do add(unit.name) end
    end
  end
  local saved = CTD.state.world
  if saved and type(saved.objects) == "table" then
    local kept = {}
    for _, obj in ipairs(saved.objects) do
      local fat = logistics.isFatCow(obj.name)
      for _, unit in ipairs(obj.units or {}) do
        if logistics.isFatCow(unit.name) then
          fat = true
          add(unit.name)
        end
      end
      if fat then add(obj.name) else kept[#kept + 1] = obj end
    end
    saved.objects = kept
  end
  local dropped = {}
  for name in pairs(names) do
    dropped[#dropped + 1] = name
    if CTD.dcs.destroyNamed then CTD.dcs.destroyNamed(name) end
    if CTD.dcs.destroyUnit then CTD.dcs.destroyUnit(name) end
    if CTD.dcs.destroyStatic then CTD.dcs.destroyStatic(name) end
    if CTD.dcs.removeDrawing then
      CTD.dcs.removeDrawing("farp-stock-" .. name)
      CTD.dcs.removeDrawing("pending-" .. name)
    end
    if CTD.state.padStock then CTD.state.padStock[name] = nil end
    if saved then
      saved.seen = saved.seen or {}
      saved.seen[name] = true
      if saved.baseline then saved.baseline[name] = nil end
    end
  end
  table.sort(dropped)
  if #dropped > 0 and CTD.persistence and CTD.persistence.save then CTD.persistence.save() end
  return dropped
end

function logistics.start()
  logistics.hideRepairKit()
  if CTD.ctld and CTD.ctld.removeSavedWarehouseCargo then CTD.ctld.removeSavedWarehouseCargo() end
  logistics.dropFatCowSites()
  logistics.discoverPlaced()
  -- Before the tents are put back, so a tent deleted in the editor still retires its logistics center.
  logistics.dropDeletedFarps()
  logistics.ensureLcTents()
  logistics.dropStackedFarps()
  logistics.dropRedFarps()
  logistics.discoverEditorPads()
  logistics.dropGhostEditorFarps()
  logistics.dropOrphanHumvees()
  logistics.releaseRetiredPads()
  logistics.retireOrphanPads()
  logistics.assignFarpNames()
  logistics.clearCarriedStock()
  logistics.spawnPlayerMashes()
  logistics.spawnBuilt()
  logistics.dropBarePads()
  logistics.equipEditorFarps()
  logistics.trimHumvees()
  logistics.clearPads()
  logistics.applyCredits()
  logistics.syncPads()
  if CTD.after then
    local function catchLatePads()
      logistics.dropBarePads()
      logistics.discoverEditorPads()
      logistics.ensureLcTents()
      logistics.equipEditorFarps()
      logistics.trimHumvees()
      logistics.clearPads()
      logistics.syncPads()
      logistics.refreshMapLabels()
      logistics.refreshMashLabels()
      logistics.drawBlueLines()
      if CTD.ctld and CTD.ctld.refreshZones then CTD.ctld.refreshZones() end
    end
    CTD.after(2, catchLatePads)
    CTD.after(10, catchLatePads)
    CTD.after(20, function() CTD.state.warehouseWipe = nil end)
  end
  logistics.refreshMapLabels()
  logistics.refreshMashLabels()
  CTD.every(30, function()
    logistics.refreshMapLabels()
    logistics.refreshMashLabels()
  end)
  -- Fuel and ammo change while people are flying. Write them down often, not only every five minutes.
  CTD.every(30, function()
    if CTD.persistence and CTD.persistence.save then CTD.persistence.save() end
  end)
  logistics.spawnBlueOutposts()
end

return logistics
