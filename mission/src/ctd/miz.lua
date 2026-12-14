-- Reads a .miz, puts the saved ground war into its mission table, and writes a new .miz.
-- The original mission file is never modified. inflate.lua sits in the same folder as this file.
-- A DCS hook runs in its own environment, so a global set by the hook is not visible here.

local miz = {}

local function findInflate()
  local function usable(mod)
    return type(mod) == "table" and type(mod.inflate) == "function"
  end
  if usable(CTD_INFLATE) then return CTD_INFLATE end
  if _G and usable(_G.CTD_INFLATE) then return _G.CTD_INFLATE end
  local src = ""
  if debug and debug.getinfo then
    local info = debug.getinfo(1, "S")
    src = info and info.source or ""
  end
  src = src:gsub("^@", "")
  local dir = src:match("^(.*)[/\\][^/\\]+$")
  if not dir or not loadfile then return nil end
  local sep = dir:find("\\", 1, true) and "\\" or "/"
  local chunk = loadfile(dir .. sep .. "inflate.lua")
  if not chunk then return nil end
  local ok, mod = pcall(chunk)
  if ok and usable(mod) then return mod end
  return nil
end

local inflate = nil

function miz.use(mod)
  if type(mod) == "table" and type(mod.inflate) == "function" then inflate = mod end
end

local function inflater()
  if inflate and type(inflate.inflate) == "function" then return inflate end
  inflate = findInflate()
  return inflate
end

local function le16(n)
  n = math.floor(n) % 65536
  return string.char(n % 256, math.floor(n / 256))
end

local function le32(n)
  n = math.floor(n) % 4294967296
  local b1 = n % 256
  local b2 = math.floor(n / 256) % 256
  local b3 = math.floor(n / 65536) % 256
  local b4 = math.floor(n / 16777216) % 256
  return string.char(b1, b2, b3, b4)
end

local function u16(s, i)
  local a, b = s:byte(i, i + 1)
  return a + b * 256
end

local function u32(s, i)
  local a, b, c, d = s:byte(i, i + 3)
  return a + b * 256 + c * 65536 + d * 16777216
end

local function bxor(a, b)
  local r, bit = 0, 1
  for _ = 1, 32 do
    local aa, bb = a % 2, b % 2
    if aa ~= bb then r = r + bit end
    a = math.floor(a / 2)
    b = math.floor(b / 2)
    bit = bit * 2
  end
  return r
end

local crcTable = {}
do
  for n = 0, 255 do
    local c = n
    for _ = 1, 8 do
      if c % 2 == 1 then c = bxor(math.floor(c / 2), 0xEDB88320) else c = math.floor(c / 2) end
    end
    crcTable[n] = c
  end
end

-- Lua 5.1 has no bit operators. The checksum runs a byte at a time through an 8-bit xor table,
-- so a 400 KB mission takes a fraction of a second instead of stalling the host.
local xor8, crcBytes
local function crcTables()
  if xor8 then return end
  xor8 = {}
  for a = 0, 255 do
    for b = 0, 255 do xor8[a * 256 + b] = bxor(a, b) end
  end
  crcBytes = { {}, {}, {}, {} }
  for n = 0, 255 do
    local c = crcTable[n]
    crcBytes[1][n] = c % 256
    crcBytes[2][n] = math.floor(c / 256) % 256
    crcBytes[3][n] = math.floor(c / 65536) % 256
    crcBytes[4][n] = math.floor(c / 16777216) % 256
  end
end

function miz.crc32(s)
  crcTables()
  local x, c0, c1, c2, c3 = xor8, crcBytes[1], crcBytes[2], crcBytes[3], crcBytes[4]
  local r0, r1, r2, r3 = 255, 255, 255, 255
  local byte = string.byte
  for i = 1, #s do
    local idx = x[r0 * 256 + byte(s, i)]
    r0 = x[c0[idx] * 256 + r1]
    r1 = x[c1[idx] * 256 + r2]
    r2 = x[c2[idx] * 256 + r3]
    r3 = c3[idx]
  end
  return (255 - r0) + (255 - r1) * 256 + (255 - r2) * 65536 + (255 - r3) * 16777216
end

local function inflateRaw(data)
  local out = {}
  local lib = inflater()
  if not lib then return nil, "inflate.lua was not loaded" end
  lib.inflate{ input = data, output = function(b) out[#out + 1] = string.char(b) end }
  return table.concat(out)
end

-- One zip entry. record is the original local-file bytes, including a data descriptor when present.
local function readZip(bytes)
  local eocd
  local from = math.max(1, #bytes - 65557)
  for i = #bytes - 21, from, -1 do
    if bytes:byte(i) == 0x50 and bytes:byte(i + 1) == 0x4b and bytes:byte(i + 2) == 0x05 and bytes:byte(i + 3) == 0x06 then
      eocd = i
      break
    end
  end
  if not eocd then return nil, "not a zip file" end
  local count = u16(bytes, eocd + 10)
  local cdOffset = u32(bytes, eocd + 16) + 1
  local entries = {}
  local p = cdOffset
  for _ = 1, count do
    if bytes:sub(p, p + 3) ~= "PK\001\002" then return nil, "bad central directory" end
    local method = u16(bytes, p + 10)
    local crc = u32(bytes, p + 16)
    local compSize = u32(bytes, p + 20)
    local uncompSize = u32(bytes, p + 24)
    local nameLen = u16(bytes, p + 28)
    local extraLen = u16(bytes, p + 30)
    local commentLen = u16(bytes, p + 32)
    local localOff = u32(bytes, p + 42) + 1
    local name = bytes:sub(p + 46, p + 45 + nameLen)
    if bytes:sub(localOff, localOff + 3) ~= "PK\003\004" then return nil, "bad local header for " .. name end
    local flag = u16(bytes, localOff + 6)
    local localMethod = u16(bytes, localOff + 8)
    local localNameLen = u16(bytes, localOff + 26)
    local localExtraLen = u16(bytes, localOff + 28)
    local dataStart = localOff + 30 + localNameLen + localExtraLen
    local dataEnd = dataStart + compSize - 1
    local recordEnd = dataEnd
    if flag % 16 >= 8 then
      local sig = bytes:sub(dataEnd + 1, dataEnd + 4)
      if sig == "PK\007\008" then recordEnd = dataEnd + 16 else recordEnd = dataEnd + 12 end
    end
    local data = bytes:sub(dataStart, dataEnd)
    entries[#entries + 1] = {
      name = name,
      method = localMethod ~= 0 and localMethod or method,
      crc = crc,
      compSize = compSize,
      uncompSize = uncompSize,
      record = bytes:sub(localOff, recordEnd),
      data = data,
    }
    p = p + 46 + nameLen + extraLen + commentLen
  end
  return entries
end

local function writeZip(entries)
  local parts = {}
  local central = {}
  local offset = 0
  for _, e in ipairs(entries) do
    parts[#parts + 1] = e.record
    local nameLen = #e.name
    central[#central + 1] = "PK\001\002"
      .. le16(20) .. le16(20) .. le16(0) .. le16(e.method)
      .. le16(0) .. le16(0)
      .. le32(e.crc) .. le32(e.compSize) .. le32(e.uncompSize)
      .. le16(nameLen) .. le16(0) .. le16(0)
      .. le16(0) .. le16(0) .. le32(0)
      .. le32(offset) .. e.name
    offset = offset + #e.record
  end
  local cd = table.concat(central)
  parts[#parts + 1] = cd
  parts[#parts + 1] = "PK\005\006" .. le16(0) .. le16(0) .. le16(#entries) .. le16(#entries)
    .. le32(#cd) .. le32(offset) .. le16(0)
  return table.concat(parts)
end

local function storedRecord(name, data)
  local crc = miz.crc32(data)
  local header = "PK\003\004" .. le16(20) .. le16(0) .. le16(0) .. le16(0) .. le16(0)
    .. le32(crc) .. le32(#data) .. le32(#data) .. le16(#name) .. le16(0) .. name
  return {
    name = name,
    method = 0,
    crc = crc,
    compSize = #data,
    uncompSize = #data,
    record = header .. data,
  }
end

function miz.entryText(entry)
  if entry.method == 0 then return entry.data end
  if entry.method == 8 then return inflateRaw(entry.data) end
  return nil, "unsupported zip method " .. tostring(entry.method) .. " for " .. entry.name
end

-- Lua-literal serializer. Every numeric key is written as [n], the way the Mission Editor saves,
-- so a table with gaps (warehouse ids, airport ids) reads back with the same keys.
local function serialize(value, indent)
  indent = indent or ""
  local t = type(value)
  if t == "number" then
    if value ~= value or value == math.huge or value == -math.huge then return "0" end
    if value == math.floor(value) and math.abs(value) < 1e15 then return string.format("%d", value) end
    return string.format("%.6f", value)
  elseif t == "boolean" then
    return tostring(value)
  elseif t == "string" then
    return string.format("%q", value)
  elseif t == "table" then
    local nextIndent = indent .. "  "
    local parts = {}
    local keys = {}
    for k in pairs(value) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b)
      local na, nb = type(a) == "number", type(b) == "number"
      if na and nb then return a < b end
      if na ~= nb then return na end
      return tostring(a) < tostring(b)
    end)
    for _, k in ipairs(keys) do
      local key = (type(k) == "string" and k:match("^[%a_][%w_]*$")) and k or ("[" .. serialize(k) .. "]")
      parts[#parts + 1] = nextIndent .. key .. " = " .. serialize(value[k], nextIndent)
    end
    if #parts == 0 then return "{}" end
    return "{\n" .. table.concat(parts, ",\n") .. "\n" .. indent .. "}"
  end
  return "nil"
end

function miz.loadTable(text, varName)
  if type(text) ~= "string" then return nil, varName .. " text missing" end
  if text:byte(1) == 239 and text:byte(2) == 187 and text:byte(3) == 191 then text = text:sub(4) end
  local fn, err = loadstring(text)
  if not fn then return nil, err end
  local env = {}
  if setfenv then setfenv(fn, env) end
  local ok, err2 = pcall(fn)
  if not ok then return nil, err2 end
  if type(env[varName]) ~= "table" then return nil, varName .. " table not found" end
  return env[varName]
end

function miz.loadMission(text)
  return miz.loadTable(text, "mission")
end

local function coalitionName(name)
  if name == "neutral" then return "neutrals" end
  return name or "blue"
end

local function bucketName(kind)
  if kind == "ship" then return "ship" end
  if kind == "static" then return "static" end
  return "vehicle"
end

local function walkCountries(mission, fn)
  local coal = mission.coalition or {}
  for _, side in ipairs({ "blue", "red", "neutrals" }) do
    local block = coal[side]
    local countries = block and block.country
    if type(countries) == "table" then
      for _, country in pairs(countries) do
        if type(country) == "table" then fn(side, country) end
      end
    end
  end
end

local function groupLabel(group)
  if type(group) ~= "table" then return nil end
  if type(group.name) == "string" then return group.name end
  local units = group.units
  local unit = units and (units[1] or units["1"])
  return unit and unit.name
end

local function maxId(mission)
  local max = 1000
  local function see(n)
    if type(n) == "number" and n > max then max = n end
  end
  walkCountries(mission, function(_, country)
    for _, bucket in ipairs({ "vehicle", "ship", "static", "plane", "helicopter" }) do
      local groups = country[bucket] and country[bucket].group
      if type(groups) == "table" then
        for _, group in pairs(groups) do
          if type(group) == "table" then
            see(group.groupId)
            if type(group.units) == "table" then
              for _, unit in pairs(group.units) do
                if type(unit) == "table" then see(unit.unitId) end
              end
            end
          end
        end
      end
    end
  end)
  return max
end

-- DCS numbers dynamic-slot aircraft groups from 1000000 up. A mission group with an id in that
-- range shares it with a later respawn, and DCS then names the helicopter's group after the
-- mission group, so CTLD and CSAR never see the player. Returns old unit id -> new unit id.
miz.DYNAMIC_ID_START = 1000000

local function lowIds(mission)
  local idMap = {}
  local max = 1000
  local function see(n)
    if type(n) == "number" and n < miz.DYNAMIC_ID_START and n > max then max = n end
  end
  local function each(fn)
    walkCountries(mission, function(_, country)
      for _, bucket in ipairs({ "vehicle", "ship", "static", "plane", "helicopter" }) do
        local groups = country[bucket] and country[bucket].group
        for _, group in pairs(type(groups) == "table" and groups or {}) do
          if type(group) == "table" then fn(group) end
        end
      end
    end)
  end
  each(function(group)
    see(group.groupId)
    for _, unit in pairs(type(group.units) == "table" and group.units or {}) do
      if type(unit) == "table" then see(unit.unitId) end
    end
  end)
  each(function(group)
    if type(group.groupId) == "number" and group.groupId >= miz.DYNAMIC_ID_START then
      max = max + 1
      group.groupId = max
    end
    for _, unit in pairs(type(group.units) == "table" and group.units or {}) do
      if type(unit) == "table" and type(unit.unitId) == "number" and unit.unitId >= miz.DYNAMIC_ID_START then
        max = max + 1
        idMap[unit.unitId] = max
        unit.unitId = max
      end
    end
  end)
  return idMap
end

local function denseGroups(groups, drop, droppedIds)
  local kept = {}
  for _, group in pairs(groups or {}) do
    local name = groupLabel(group)
    if type(group) == "table" then
      if not (name and drop[name]) then
        kept[#kept + 1] = group
      elseif droppedIds and type(group.units) == "table" then
        for _, unit in pairs(group.units) do
          if type(unit) == "table" and type(unit.unitId) == "number" then droppedIds[#droppedIds + 1] = unit.unitId end
        end
      end
    end
  end
  table.sort(kept, function(a, b) return tostring(groupLabel(a)) < tostring(groupLabel(b)) end)
  return kept
end

local function nextId(state)
  state.n = state.n + 1
  return state.n
end

-- Groups are written with every field the Mission Editor writes. The editor stops loading on a group that lacks them.
local function routePoint(x, y, action, speed, speedLocked, etaLocked)
  return {
    -- Ground waypoints are always a Turning Point. "On Road" is the action. A type of "On Road"
    -- is not a waypoint type the editor can open.
    alt = 0, alt_type = "BARO", type = "Turning Point", action = action,
    formation_template = "", ETA = 0, ETA_locked = etaLocked, speed = speed, speed_locked = speedLocked, x = x, y = y,
    task = { id = "ComboTask", params = { tasks = {} } },
  }
end

local function vehicleRoute(x, y, dest)
  if type(dest) == "table" and dest.x and dest.y and not dest.hold then
    local action = dest.onRoad and "On Road" or "Off Road"
    local kmh = tonumber(dest.speed) or (dest.onRoad and 80 or 20)
    if kmh > 80 then kmh = 80 end
    if kmh < 10 then kmh = 10 end
    local speed = kmh / 3.6
    return {
      spans = {},
      routeRelativeTOT = true,
      -- Clicking the unit opens the route panel, and that panel errors out of me_route.lua when
      -- the first waypoint has its speed unlocked: "waypoint 1 with both unlocked speed and TOT".
      -- The last waypoint also has to lock its speed, or the save dialog rejects it. Mission start
      -- tasks the vehicle again with the speed unlocked, so it still runs at its own top speed.
      points = {
        routePoint(x, y, action, speed, true, true),
        routePoint(dest.x, dest.y, action, speed, true, false),
      },
    }
  end
  return {
    spans = {},
    routeRelativeTOT = true,
    points = { routePoint(x, y, "Off Road", 0, true, true) },
  }
end

local function staticRoute(x, y)
  return { points = { { alt = 0, type = "", name = "", action = "", speed = 0, formation_template = "", x = x, y = y } } }
end

local function vehicleUnit(unit, obj, ids)
  return {
    name = unit.name or obj.name,
    type = unit.type or obj.type or "Hummer",
    x = unit.x or obj.x or 0,
    y = unit.y or obj.y or 0,
    heading = unit.heading or obj.heading or 0,
    skill = unit.skill or "Average",
    unitId = nextId(ids),
    playerCanDrive = false,
    coldAtStart = false,
  }
end

local function vehicleGroup(obj, ids)
  local units = {}
  for i, unit in ipairs(obj.units or {}) do units[i] = vehicleUnit(unit, obj, ids) end
  if #units == 0 then units[1] = vehicleUnit({}, obj, ids) end
  local x, y = units[1].x, units[1].y
  local red = obj.coalition == "red"
  return {
    name = obj.name,
    task = "Ground Nothing",
    taskSelected = true,
    tasks = {},
    x = x,
    y = y,
    visible = false,
    hidden = red,
    lateActivation = false,
    uncontrollable = false,
    probability = 1,
    start_time = 0,
    groupId = nextId(ids),
    route = vehicleRoute(x, y, obj.route),
    units = units,
  }
end

local function isCargoType(typeName)
  local t = string.lower(tostring(typeName or ""))
  return t:find("cargo", 1, true) ~= nil or t:find("crate", 1, true) ~= nil
end

local function staticGroup(obj, ids)
  local x, y = obj.x or 0, obj.y or 0
  local unit = {
    name = obj.name,
    type = obj.type or "FARP Tent",
    x = x,
    y = y,
    heading = obj.heading or 0,
    category = obj.category or "Fortifications",
    unitId = nextId(ids),
  }
  if obj.shape then unit.shape_name = obj.shape end
  if obj.farp then
    unit.category = "Heliports"
    unit.heliport_frequency = tonumber(obj.freq) or 127.5
    unit.heliport_modulation = 0
    unit.heliport_callsign_id = 1
    unit.dynamicSpawn = true
    unit.allowHotStart = true
  elseif unit.category == "Cargos" or isCargoType(unit.type) then
    unit.category = "Cargos"
    unit.mass = tonumber(obj.mass) or 1000
    unit.canCargo = true
  else
    unit.rate = 50
    unit.tasks = {}
  end
  return {
    name = obj.name,
    heading = obj.heading or 0,
    x = x,
    y = y,
    dead = false,
    groupId = nextId(ids),
    route = staticRoute(x, y),
    units = { unit },
  }
end

local function denseCountries(mission, side)
  mission.coalition = mission.coalition or {}
  mission.coalition[side] = mission.coalition[side] or { country = {} }
  local block = mission.coalition[side]
  local dense = {}
  for _, country in pairs(type(block.country) == "table" and block.country or {}) do
    if type(country) == "table" then dense[#dense + 1] = country end
  end
  block.country = dense
  return dense
end

-- A country the editor did not write has no name, and the editor cannot load it. Units go into a
-- country already in the file: the same id on that side, else that id on another side, else the side's first country.
local function ensureCountry(mission, side, countryId)
  for _, country in ipairs(denseCountries(mission, side)) do
    if country.id == countryId then return country end
  end
  for _, other in ipairs({ "blue", "red", "neutrals" }) do
    for _, country in ipairs(denseCountries(mission, other)) do
      if country.id == countryId and type(country.name) == "string" then return country end
    end
  end
  for _, try in ipairs({ side, "blue", "red" }) do
    local first = denseCountries(mission, try)[1]
    if first and type(first.name) == "string" then return first end
  end
  return nil
end

local function updateGroup(group, obj)
  if obj.x then group.x = obj.x end
  if obj.y then group.y = obj.y end
  if obj.heading then group.heading = obj.heading end
  if type(group.units) ~= "table" then return end
  if obj.kind == "static" then
    for _, unit in pairs(group.units) do
      if type(unit) == "table" then
        if obj.x then unit.x = obj.x end
        if obj.y then unit.y = obj.y end
        if obj.heading then unit.heading = obj.heading end
      end
    end
    return
  end
  local byName = {}
  for _, unit in ipairs(obj.units or {}) do
    if unit.name then byName[unit.name] = unit end
  end
  local list = {}
  for _, unit in pairs(group.units) do
    if type(unit) == "table" then list[#list + 1] = unit end
  end
  local kept = {}
  for _, unit in ipairs(list) do
    local src = byName[unit.name]
    if not src and #list == 1 and #(obj.units or {}) == 1 then src = obj.units[1] end
    if src then
      if src.x then unit.x = src.x end
      if src.y then unit.y = src.y end
      if src.heading then unit.heading = src.heading end
      kept[#kept + 1] = unit
    end
  end
  -- A unit killed inside a living group stays out. A save with no matching names leaves the group alone.
  if #kept > 0 then group.units = kept end
  -- A column keeps the waypoint it has not reached. The first point is where it is now.
  if type(obj.route) == "table" then
    local ux, uy = group.x, group.y
    if kept[1] then ux, uy = kept[1].x or ux, kept[1].y or uy end
    group.route = vehicleRoute(ux, uy, obj.route)
  end
end

local function findGroup(mission, name)
  local found
  walkCountries(mission, function(_, country)
    if found then return end
    for _, bucket in ipairs({ "vehicle", "ship", "static" }) do
      local groups = country[bucket] and country[bucket].group
      if type(groups) == "table" then
        for _, group in pairs(groups) do
          if groupLabel(group) == name then found = group return end
        end
      end
    end
  end)
  return found
end

local function addGroup(mission, obj, ids)
  if obj.kind == "ship" then return nil end
  local side = coalitionName(obj.coalition)
  local country = ensureCountry(mission, side, obj.country or 2)
  if not country then return nil end
  local bucket = bucketName(obj.kind)
  country[bucket] = country[bucket] or { group = {} }
  if type(country[bucket].group) ~= "table" then country[bucket].group = {} end
  local entry = obj.kind == "static" and staticGroup(obj, ids) or vehicleGroup(obj, ids)
  local groups = country[bucket].group
  groups[#groups + 1] = entry
  return entry
end

-- Bearing 0 is north (+x), 90 is east (+y), the same as COORDINATE:Translate in the running mission.
local function offset(point, dist, bearingDeg)
  local rad = math.rad(bearingDeg or 0)
  return point.x + math.cos(rad) * (dist or 0), point.y + math.sin(rad) * (dist or 0)
end

miz.SAVE_MARKER = "CTD_SAVE_COPY"

-- The running campaign checks for this zone. Its presence means the file is a save, so the units in it are the war.
local function ensureMarker(mission, at, savedAt)
  mission.triggers = mission.triggers or {}
  mission.triggers.zones = mission.triggers.zones or {}
  local zones = mission.triggers.zones
  local properties = { { key = "savedAt", value = tostring(savedAt or 0) } }
  local maxZone = 0
  for _, zone in pairs(zones) do
    if type(zone) == "table" then
      if zone.name == miz.SAVE_MARKER then
        zone.properties = properties
        return
      end
      if type(zone.zoneId) == "number" and zone.zoneId > maxZone then maxZone = zone.zoneId end
    end
  end
  local list = {}
  for _, zone in pairs(zones) do
    if type(zone) == "table" then list[#list + 1] = zone end
  end
  list[#list + 1] = {
    name = miz.SAVE_MARKER,
    x = at and at.x or 0,
    y = at and at.y or 0,
    radius = 50,
    heading = 0,
    zoneId = maxZone + 1,
    hidden = true,
    type = 0,
    color = { 1, 1, 1, 0.15 },
    properties = properties,
  }
  mission.triggers.zones = list
end

local DEFAULT_HELICOPTERS = {
  "Mi-8MTV2", "Mi-8MT", "Mi-24P", "UH-1H", "UH-60L", "CH-47Fbl1",
  "SA342M", "SA342L", "SA342Mistral", "SA342Minigun", "OH58D", "OH-6A",
  "AH-64D_BLK_II", "Ka-50", "Ka-50_3",
}

-- A limited FARP holds this many of every weapon that is not an air-to-ground missile. It stays below
-- the 1000000 that scripting reports for an unlimited item, and each launch starts from it again.
miz.FARP_STOCK = 10000

-- The weapon and aircraft lists the Mission Editor wrote for a FARP on the owner's DCS build.
-- Used only when the file has no editor-written FARP list to copy. The fourth wsType number can
-- change between DCS versions, so a list from the file being exported is preferred.
local FALLBACK = {
  weapons = table.concat({
    "1,3,43,10;1,3,43,103;1,3,43,1056;1,3,43,107;1,3,43,11;1,3,43,12;1,3,43,13;1,3,43,14;1,3,43,1469;1,3,43,1470;",
    "1,3,43,15;1,3,43,152;1,3,43,1551;1,3,43,1552;1,3,43,1553;1,3,43,1554;1,3,43,1555;1,3,43,1556;1,3,43,1572;",
    "1,3,43,1573;1,3,43,16;1,3,43,1640;1,3,43,1641;1,3,43,1642;1,3,43,17;1,3,43,1715;1,3,43,1716;1,3,43,2144;",
    "1,3,43,2145;1,3,43,2146;1,3,43,2380;1,3,43,2381;1,3,43,2382;1,3,43,2383;1,3,43,263;1,3,43,264;1,3,43,265;",
    "1,3,43,266;1,3,43,267;1,3,43,274;1,3,43,275;1,3,43,2770;1,3,43,2771;1,3,43,2772;1,3,43,2894;1,3,43,2915;",
    "1,3,43,294;1,3,43,2947;1,3,43,2951;1,3,43,2952;1,3,43,3050;1,3,43,3057;1,3,43,3058;1,3,43,3095;1,3,43,3096;",
    "1,3,43,3097;1,3,43,3098;1,3,43,3099;1,3,43,3100;1,3,43,3200;1,3,43,3201;1,3,43,3202;1,3,43,3203;1,3,43,3204;",
    "1,3,43,3205;1,3,43,3206;1,3,43,3207;1,3,43,36;1,3,43,38;1,3,43,39;1,3,43,41;1,3,43,42;1,3,43,465;1,3,43,466;",
    "1,3,43,468;1,3,43,469;1,3,43,484;1,3,43,485;1,3,43,5;1,3,43,53;1,3,43,54;1,3,43,55;1,3,43,56;1,3,43,587;",
    "1,3,43,589;1,3,43,590;1,3,43,593;1,3,43,603;1,3,43,604;1,3,43,605;1,3,43,609;1,3,43,61;1,3,43,610;1,3,43,611;",
    "1,3,43,616;1,3,43,617;1,3,43,662;1,3,43,663;1,3,43,664;1,3,43,782;1,3,43,783;1,3,43,855;1,3,43,928;1,3,43,929;",
    "4,15,44,101;4,15,44,1548;4,15,44,1717;4,15,44,1718;4,15,44,1719;4,15,44,1720;4,15,44,1721;4,15,44,19;",
    "4,15,44,2114;4,15,44,2138;4,15,44,2139;4,15,44,2140;4,15,44,2141;4,15,44,2142;4,15,44,2148;4,15,44,2149;",
    "4,15,44,2286;4,15,44,2287;4,15,44,26;4,15,44,2723;4,15,44,2724;4,15,44,28;4,15,44,3199;4,15,44,424;",
    "4,15,44,425;4,15,44,426;4,15,44,461;4,15,44,463;4,15,44,486;4,15,44,59;4,15,44,62;4,15,44,63;4,15,44,64;",
    "4,15,44,65;4,15,44,74;4,15,44,78;4,15,44,808;4,15,44,95;4,15,45,142;4,15,45,173;4,15,45,1762;4,15,45,1763;",
    "4,15,45,2288;4,15,45,25;4,15,45,29;4,15,45,295;4,15,45,296;4,15,45,30;4,15,45,301;4,15,45,3086;4,15,45,3087;",
    "4,15,45,37;4,15,45,462;4,15,45,665;4,15,45,681;4,15,45,94;4,15,45,968;4,15,46,1057;4,15,46,1294;4,15,46,1295;",
    "4,15,46,145;4,15,46,1544;4,15,46,1545;4,15,46,1546;4,15,46,1547;4,15,46,160;4,15,46,161;4,15,46,170;",
    "4,15,46,171;4,15,46,174;4,15,46,175;4,15,46,176;4,15,46,1764;4,15,46,1765;4,15,46,1766;4,15,46,1767;",
    "4,15,46,1768;4,15,46,1769;4,15,46,177;4,15,46,1770;4,15,46,1771;4,15,46,18;4,15,46,1813;4,15,46,183;",
    "4,15,46,184;4,15,46,1919;4,15,46,20;4,15,46,2143;4,15,46,2488;4,15,46,2489;4,15,46,2490;4,15,46,2491;",
    "4,15,46,2492;4,15,46,2493;4,15,46,2494;4,15,46,2495;4,15,46,2496;4,15,46,2607;4,15,46,2608;4,15,46,2609;",
    "4,15,46,2610;4,15,46,2611;4,15,46,286;4,15,46,2914;4,15,46,300;4,15,46,3059;4,15,46,3060;4,15,46,3106;",
    "4,15,46,3107;4,15,46,3108;4,15,46,3197;4,15,46,3198;4,15,46,3208;4,15,46,3209;4,15,46,3210;4,15,46,3211;",
    "4,15,46,3212;4,15,46,3213;4,15,46,3214;4,15,46,3215;4,15,46,3216;4,15,46,428;4,15,46,429;4,15,46,588;",
    "4,15,46,596;4,15,46,824;4,15,46,825;4,15,47,104;4,15,47,108;4,15,47,1100;4,15,47,1549;4,15,47,3092;",
    "4,15,47,3093;4,15,47,3094;4,15,47,4;4,15,47,679;4,15,47,680;4,15,48,1168;4,15,48,1169;4,15,48,1170;",
    "4,15,48,1171;4,15,48,1172;4,15,48,1173;4,15,48,1174;4,15,48,297;4,15,48,58;4,15,48,608;4,15,48,666;",
    "4,15,48,765;4,15,48,766;4,15,50,1550;4,15,50,172;4,15,50,268;4,15,50,269;4,15,50,270;4,15,50,271;4,15,50,272;",
    "4,15,50,273;4,15,50,2777;4,15,50,298;4,15,50,427;4,15,50,467;4,15,50,470;4,15,50,66;4,15,50,667;4,15,50,668;",
    "4,15,50,67;4,15,50,82;4,15,50,83;4,15,50,84;4,15,50,85;4,15,50,86;4,15,50,87;4,15,50,88;4,15,50,89;4,15,50,90;",
    "4,15,50,91;4,15,51,446;4,15,51,472;4,4,100,143;4,4,101,140;4,4,101,141;4,4,101,142;4,4,101,154;4,4,32,2919;",
    "4,4,32,3040;4,4,34,291;4,4,34,91;4,4,7,1;4,4,7,10;4,4,7,106;4,4,7,11;4,4,7,11037;4,4,7,11038;4,4,7,11039;",
    "4,4,7,13;4,4,7,135;4,4,7,136;4,4,7,14;4,4,7,15;4,4,7,16;4,4,7,18;4,4,7,19;4,4,7,2;4,4,7,21;4,4,7,22;4,4,7,23;",
    "4,4,7,24;4,4,7,26;4,4,7,265;4,4,7,266;4,4,7,267;4,4,7,268;4,4,7,269;4,4,7,27;4,4,7,270;4,4,7,3;4,4,7,306;",
    "4,4,7,307;4,4,7,308;4,4,7,309;4,4,7,310;4,4,7,320;4,4,7,321;4,4,7,322;4,4,7,327;4,4,7,333;4,4,7,334;4,4,7,335;",
    "4,4,7,336;4,4,7,337;4,4,7,338;4,4,7,339;4,4,7,368;4,4,7,371;4,4,7,372;4,4,7,395;4,4,7,396;4,4,7,397;4,4,7,4;",
    "4,4,7,403;4,4,7,405;4,4,7,409;4,4,7,410;4,4,7,412;4,4,7,425;4,4,7,426;4,4,7,429;4,4,7,449;4,4,7,470;4,4,7,7;",
    "4,4,7,9;4,4,8,11031;4,4,8,11035;4,4,8,11040;4,4,8,11050;4,4,8,11051;4,4,8,11052;4,4,8,11053;4,4,8,11054;",
    "4,4,8,11092;4,4,8,11093;4,4,8,130;4,4,8,132;4,4,8,133;4,4,8,138;4,4,8,139;4,4,8,263;4,4,8,264;4,4,8,271;",
    "4,4,8,272;4,4,8,273;4,4,8,274;4,4,8,278;4,4,8,279;4,4,8,280;4,4,8,281;4,4,8,282;4,4,8,283;4,4,8,284;4,4,8,287;",
    "4,4,8,289;4,4,8,290;4,4,8,292;4,4,8,293;4,4,8,295;4,4,8,296;4,4,8,297;4,4,8,298;4,4,8,303;4,4,8,304;4,4,8,305;",
    "4,4,8,311;4,4,8,332;4,4,8,352;4,4,8,353;4,4,8,354;4,4,8,355;4,4,8,362;4,4,8,363;4,4,8,373;4,4,8,39;4,4,8,40;",
    "4,4,8,407;4,4,8,41;4,4,8,415;4,4,8,416;4,4,8,422;4,4,8,423;4,4,8,430;4,4,8,431;4,4,8,432;4,4,8,433;4,4,8,434;",
    "4,4,8,435;4,4,8,436;4,4,8,437;4,4,8,44;4,4,8,443;4,4,8,445;4,4,8,447;4,4,8,448;4,4,8,45;4,4,8,46;4,4,8,460;",
    "4,4,8,461;4,4,8,462;4,4,8,468;4,4,8,47;4,4,8,471;4,4,8,473;4,4,8,48;4,4,8,49;4,4,8,51;4,4,8,53;4,4,8,54;",
    "4,4,8,55;4,4,8,56;4,4,8,58;4,4,8,59;4,4,8,60;4,4,8,61;4,4,8,62;4,4,8,63;4,4,8,64;4,4,8,65;4,4,8,66;4,4,8,68;",
    "4,4,8,70;4,4,8,71;4,4,8,72;4,4,8,73;4,4,8,74;4,4,8,75;4,4,8,76;4,4,8,77;4,4,8,78;4,5,32,1009;4,5,32,2986;",
    "4,5,32,2988;4,5,32,3002;4,5,32,3004;4,5,32,3183;4,5,32,3184;4,5,32,3185;4,5,32,3186;4,5,32,3187;4,5,32,3188;",
    "4,5,32,94;4,5,32,95;4,5,36,11;4,5,36,12;4,5,36,14;4,5,36,287;4,5,36,288;4,5,36,289;4,5,36,290;4,5,36,291;",
    "4,5,36,292;4,5,36,293;4,5,36,351;4,5,36,36;4,5,36,38;4,5,36,39;4,5,36,41;4,5,36,42;4,5,36,43;4,5,36,459;",
    "4,5,36,469;4,5,36,47;4,5,36,478;4,5,36,479;4,5,36,48;4,5,36,480;4,5,36,514;4,5,36,524;4,5,36,528;4,5,36,72;",
    "4,5,36,85;4,5,36,86;4,5,36,92;4,5,37,3;4,5,37,330;4,5,37,347;4,5,37,384;4,5,37,4;4,5,37,437;4,5,37,62;",
    "4,5,38,18;4,5,38,20;4,5,38,23;4,5,38,263;4,5,38,265;4,5,38,267;4,5,38,295;4,5,38,299;4,5,38,301;4,5,38,302;",
    "4,5,38,324;4,5,38,35;4,5,38,361;4,5,38,362;4,5,38,45;4,5,38,472;4,5,38,484;4,5,38,485;4,5,38,486;4,5,38,516;",
    "4,5,38,521;4,5,38,522;4,5,38,523;4,5,38,77;4,5,38,87;4,5,38,88;4,5,38,91;4,5,38,93;4,5,49,11086;4,5,49,11087;",
    "4,5,49,11088;4,5,49,11089;4,5,49,427;4,5,49,63;4,5,49,64;4,5,9,11033;4,5,9,11034;4,5,9,255;4,5,9,256;",
    "4,5,9,257;4,5,9,258;4,5,9,259;4,5,9,260;4,5,9,261;4,5,9,268;4,5,9,269;4,5,9,270;4,5,9,271;4,5,9,272;4,5,9,273;",
    "4,5,9,274;4,5,9,275;4,5,9,276;4,5,9,277;4,5,9,278;4,5,9,279;4,5,9,280;4,5,9,281;4,5,9,282;4,5,9,283;4,5,9,284;",
    "4,5,9,285;4,5,9,30;4,5,9,31;4,5,9,312;4,5,9,313;4,5,9,314;4,5,9,315;4,5,9,316;4,5,9,317;4,5,9,318;4,5,9,32;",
    "4,5,9,321;4,5,9,322;4,5,9,323;4,5,9,325;4,5,9,326;4,5,9,327;4,5,9,328;4,5,9,329;4,5,9,33;4,5,9,331;4,5,9,332;",
    "4,5,9,333;4,5,9,334;4,5,9,335;4,5,9,336;4,5,9,337;4,5,9,338;4,5,9,339;4,5,9,34;4,5,9,363;4,5,9,364;4,5,9,374;",
    "4,5,9,385;4,5,9,386;4,5,9,387;4,5,9,388;4,5,9,389;4,5,9,390;4,5,9,391;4,5,9,392;4,5,9,412;4,5,9,413;4,5,9,449;",
    "4,5,9,487;4,5,9,488;4,5,9,489;4,5,9,490;4,5,9,491;4,5,9,492;4,5,9,5;4,5,9,503;4,5,9,517;4,5,9,529;4,5,9,6;",
    "4,5,9,69;4,5,9,7;4,5,9,70;4,5,9,71;4,5,9,72;4,5,9,75;4,5,9,79;4,5,9,9;4,5,9,90;4,7,32,11048;4,7,32,11056;",
    "4,7,32,11090;4,7,32,3169;4,7,32,3171;4,7,33,11044;4,7,33,11049;4,7,33,11091;4,7,33,144;4,7,33,145;4,7,33,146;",
    "4,7,33,147;4,7,33,148;4,7,33,149;4,7,33,150;4,7,33,151;4,7,33,155;4,7,33,158;4,7,33,159;4,7,33,181;4,7,33,182;",
    "4,7,33,183;4,7,33,184;4,7,33,185;4,7,33,186;4,7,33,256;4,7,33,257;4,7,33,258;4,7,33,275;4,7,33,276;4,7,33,277;",
    "4,7,33,30;4,7,33,31;4,7,33,32;4,7,33,326;4,7,33,329;4,7,33,33;4,7,33,330;4,7,33,34;4,7,33,340;4,7,33,341;",
    "4,7,33,342;4,7,33,35;4,7,33,350;4,7,33,359;4,7,33,360;4,7,33,361;4,7,33,364;4,7,33,365;4,7,33,366;4,7,33,367;",
    "4,7,33,37;4,7,33,374;4,7,33,375;4,7,33,376;4,7,33,377;4,7,33,378;4,7,33,379;4,7,33,380;4,7,33,381;4,7,33,382;",
    "4,7,33,383;4,7,33,384;4,7,33,385;4,7,33,386;4,7,33,387;4,7,33,388;4,7,33,389;4,7,33,390;4,7,33,391;4,7,33,392;",
    "4,7,33,393;4,7,33,401;4,7,33,402;4,7,33,440;4,7,33,441;4,7,33,442;4,7,33,466;4,7,33,467;4,7,33,469;4,8,10,255;",
    "4,8,10,406;4,8,11,319;4,8,11,347;4,8,11,398;",
  }),
  planes = table.concat({
    "A-10A=1,1,6,17;A-10C=1,1,6,58;A-10C_2=1,1,6,264;A-20G=1,1,4,263;A-50=1,1,5,26;A6E=1,1,6,345;AJS37=1,1,1,265;",
    "AV8BNA=1,1,1,266;An-26B=1,1,5,39;An-30M=1,1,5,40;B-17G=1,1,4,294;B-1B=1,1,2,19;B-52H=1,1,4,23;",
    "Bf-109K-4=1,1,1,257;C-101CC=1,1,6,270;C-101EB=1,1,6,269;C-130=1,1,5,31;C-130J-30=1,1,5,346;C-17A=1,1,5,47;",
    "C-47=1,1,5,299;Christen Eagle II=1,1,1,274;E-2C=1,1,5,41;E-3A=1,1,5,27;F-100D=1,1,1,347;F-117A=1,1,6,37;",
    "F-14A=1,1,1,5;F-14A-135-GR=1,1,1,279;F-14A-135-GR-Early=1,1,1,350;F-14A-95-GR=1,1,1,349;F-14B=1,1,1,278;",
    "F-14BU=1,1,1,351;F-15C=1,1,1,6;F-15E=1,1,1,59;F-15ESE=1,1,1,327;F-16A=1,1,1,52;F-16A MLU=1,1,1,52;",
    "F-16C bl.50=1,1,1,7;F-16C bl.52d=1,1,1,7;F-16C_50=1,1,1,275;F-4E=1,1,1,45;F-4E-45MC=1,1,1,328;F-5E=1,1,1,46;",
    "F-5E-3=1,1,1,276;F-5E-3_FC=1,1,1,331;F-86F Sabre=1,1,1,277;F-86F_FC=1,1,1,332;F/A-18A=1,1,1,14;",
    "F/A-18C=1,1,1,53;F4U-1D=1,1,1,339;F4U-1D_CW=1,1,1,340;FA-18C_hornet=1,1,1,280;FW-190A8=1,1,1,256;",
    "FW-190D9=1,1,1,255;Falcon_Gyrocopter=1,1,6,330;H-6J=1,1,2,298;Hawk=1,1,1,281;I-16=1,1,1,282;IL-76MD=1,1,5,30;",
    "IL-78M=1,1,5,28;J-11A=1,1,1,66;JF-17=1,1,1,271;Ju-88A4=1,1,4,295;KC-135=1,1,5,60;KC130=1,1,5,267;",
    "KC130J=1,1,5,355;KC135MPRS=1,1,5,268;KJ-2000=1,1,5,272;L-39C=1,1,6,283;L-39ZA=1,1,6,61;La-7=1,1,1,352;",
    "M-2000C=1,1,1,284;MB-339A=1,1,1,324;MB-339APAN=1,1,1,325;MQ-9 Reaper=1,1,1,285;MiG-15bis=1,1,1,286;",
    "MiG-15bis_FC=1,1,1,333;MiG-19P=1,1,1,287;MiG-21Bis=1,1,1,288;MiG-23MLD=1,1,1,1;MiG-25PD=1,1,3,24;",
    "MiG-25RBT=1,1,3,8;MiG-27K=1,1,1,11;MiG-29 Fulcrum=1,1,1,343;MiG-29A=1,1,1,2;MiG-29G=1,1,1,49;MiG-29S=1,1,1,50;",
    "MiG-31=1,1,3,9;Mirage 2000-5=1,1,1,34;Mirage-F1AD=1,1,1,334;Mirage-F1AZ=1,1,1,335;Mirage-F1B=1,1,1,319;",
    "Mirage-F1BD=1,1,1,322;Mirage-F1BE=1,1,1,320;Mirage-F1BQ=1,1,1,321;Mirage-F1C=1,1,1,301;",
    "Mirage-F1C-200=1,1,1,306;Mirage-F1CE=1,1,1,302;Mirage-F1CG=1,1,1,310;Mirage-F1CH=1,1,1,308;",
    "Mirage-F1CJ=1,1,1,312;Mirage-F1CK=1,1,1,313;Mirage-F1CR=1,1,1,317;Mirage-F1CT=1,1,1,318;Mirage-F1CZ=1,1,1,311;",
    "Mirage-F1DDA=1,1,1,323;Mirage-F1ED=1,1,1,315;Mirage-F1EDA=1,1,1,316;Mirage-F1EE=1,1,1,303;",
    "Mirage-F1EH=1,1,1,307;Mirage-F1EQ=1,1,1,314;Mirage-F1JA=1,1,1,309;Mirage-F1M-CE=1,1,1,305;",
    "Mirage-F1M-EE=1,1,1,304;MosquitoFBMkVI=1,1,6,297;P-47D-30=1,1,1,260;P-47D-30bl1=1,1,1,261;P-47D-40=1,1,1,262;",
    "P-51D=1,1,1,63;P-51D-30-NA=1,1,1,64;QF-4E=1,1,1,348;RQ-1A Predator=1,1,6,55;S-3B=1,1,5,42;",
    "S-3B Tanker=1,1,5,33;SpitfireLFMkIX=1,1,1,258;SpitfireLFMkIXCW=1,1,1,259;Su-17M4=1,1,1,48;Su-24M=1,1,1,12;",
    "Su-24MR=1,1,1,51;Su-25=1,1,6,16;Su-25T=1,1,6,54;Su-25TM=1,1,6,38;Su-27=1,1,1,3;Su-30=1,1,1,13;Su-33=1,1,1,4;",
    "Su-34=1,1,1,20;TF-51D=1,1,1,65;Tornado GR4=1,1,1,10;Tornado IDS=1,1,1,56;Tu-142=1,1,4,22;Tu-160=1,1,2,18;",
    "Tu-22M3=1,1,2,25;Tu-95MS=1,1,2,342;WingLoong-I=1,1,6,273;Yak-40=1,1,5,57;Yak-52=1,1,5,293;",
  }),
  helicopters = table.concat({
    "AH-1W=1,2,6,163;AH-64A=1,2,6,157;AH-64D=1,2,6,158;AH-64D_BLK_II=1,2,6,300;CH-47D=1,2,25,159;",
    "CH-47Fbl1=1,2,5,329;CH-53E=1,2,25,160;CHAP_TigerUHT=1,2,6,344;Ka-27=1,2,25,154;Ka-50=1,2,6,155;",
    "Ka-50_3=1,2,6,326;Mi-24P=1,2,6,296;Mi-24V=1,2,6,152;Mi-26=1,2,25,153;Mi-28N=1,2,6,341;Mi-8MT=1,2,6,151;",
    "OH-58D=1,2,6,168;OH58D=1,2,6,336;SA342L=1,2,6,290;SA342M=1,2,6,289;SA342Minigun=1,2,6,292;",
    "SA342Mistral=1,2,6,291;SH-3W=1,2,25,164;SH-60B=1,2,6,161;UH-1H=1,2,6,166;UH-60A=1,2,25,162;UH-60L=1,2,5,354;",
    "UH-60L_DAP=1,2,6,353;",
  }),
}

local function wsKey(ws)
  if type(ws) ~= "table" then return nil end
  local a, b, c, d = ws[1], ws[2], ws[3], ws[4]
  if type(a) ~= "number" or type(b) ~= "number" or type(c) ~= "number" or type(d) ~= "number" then return nil end
  return a .. "," .. b .. "," .. c .. "," .. d
end

local function parseWs(text)
  local a, b, c, d = text:match("^(%d+),(%d+),(%d+),(%d+)$")
  if not a then return nil end
  return { tonumber(a), tonumber(b), tonumber(c), tonumber(d) }
end

local function fallbackTemplate()
  local weapons, planes, helicopters = {}, {}, {}
  for item in FALLBACK.weapons:gmatch("[^;]+") do
    local ws = parseWs(item)
    if ws then weapons[#weapons + 1] = { wsType = ws, initialAmount = 0 } end
  end
  local function airframes(text, out)
    for item in text:gmatch("[^;]+") do
      local name, ws = item:match("^(.-)=(.+)$")
      ws = ws and parseWs(ws)
      if name and ws then out[name] = { wsType = ws, initialAmount = 0, unlimited = false, linkDynTempl = 0 } end
    end
  end
  airframes(FALLBACK.planes, planes)
  airframes(FALLBACK.helicopters, helicopters)
  return { weapons = weapons, planes = planes, helicopters = helicopters }
end

-- Weapon level 4, missile level 4, and class 8 (air-to-surface) or 101 (air-to-surface training).
-- Hellfire, Vikhr, Shturm, Kh-23L, and APKWS are in class 8. Rockets, guns, bombs, pods, and
-- air-to-air missiles are other classes.
function miz.isAirToGround(ws)
  return type(ws) == "table" and ws[1] == 4 and ws[2] == 4 and (ws[3] == 8 or ws[3] == 101)
end

local function weaponCount(list)
  local n = 0
  for _, w in pairs(type(list) == "table" and list or {}) do
    if type(w) == "table" and wsKey(w.wsType) then n = n + 1 end
  end
  return n
end

-- The longest editor-written weapon list among the pads, lowest id on a tie, so every export picks the same one.
local function fileTemplate(list)
  local bestId, best, bestN
  for id, entry in pairs(list) do
    if type(entry) == "table" and type(id) == "number" then
      local n = weaponCount(entry.weapons)
      if n > 0 and (not bestN or n > bestN or (n == bestN and id < bestId)) then bestId, best, bestN = id, entry, n end
    end
  end
  if not best then return nil end
  local air = type(best.aircrafts) == "table" and best.aircrafts or {}
  local template = { weapons = {}, planes = {}, helicopters = {} }
  for _, w in pairs(best.weapons) do
    if type(w) == "table" and wsKey(w.wsType) then template.weapons[#template.weapons + 1] = w end
  end
  for name, a in pairs(type(air.planes) == "table" and air.planes or {}) do
    if type(a) == "table" and wsKey(a.wsType) then template.planes[name] = a end
  end
  for name, a in pairs(type(air.helicopters) == "table" and air.helicopters or {}) do
    if type(a) == "table" and wsKey(a.wsType) then template.helicopters[name] = a end
  end
  return template
end

local function copyWs(ws)
  return { ws[1], ws[2], ws[3], ws[4] }
end

-- Fuel and air-to-ground missiles start at 0 and the mission script writes the saved amounts.
-- Every other weapon and every helicopter is stocked; fixed wing is 0 so it cannot spawn at a FARP.
-- An editor save keeps explicit numbers, so this layout survives it. A weapon or aircraft the
-- editor added at its default of 100 is reset on the next export.
function miz.normalizeFarp(entry, template, opts)
  opts = opts or {}
  entry.unlimitedMunitions = false
  entry.unlimitedAircrafts = false
  entry.unlimitedFuel = false
  entry.dynamicSpawn = true
  entry.allowHotStart = true
  entry.jet_fuel = type(entry.jet_fuel) == "table" and entry.jet_fuel or {}
  if type(opts.fuelKg) == "number" then entry.jet_fuel.InitFuel = opts.fuelKg / 1000 end
  if type(entry.jet_fuel.InitFuel) ~= "number" then entry.jet_fuel.InitFuel = 0 end

  local weapons, seen = {}, {}
  local function addWeapon(w)
    local key = type(w) == "table" and wsKey(w.wsType)
    if not key or seen[key] then return end
    seen[key] = true
    weapons[#weapons + 1] = {
      wsType = copyWs(w.wsType),
      initialAmount = miz.isAirToGround(w.wsType) and 0 or miz.FARP_STOCK,
    }
  end
  local existing = {}
  for k, w in pairs(type(entry.weapons) == "table" and entry.weapons or {}) do
    if type(k) == "number" then existing[#existing + 1] = { k = k, w = w } end
  end
  table.sort(existing, function(a, b) return a.k < b.k end)
  for _, e in ipairs(existing) do addWeapon(e.w) end
  for _, w in ipairs(template and template.weapons or {}) do addWeapon(w) end
  entry.weapons = weapons

  local air = type(entry.aircrafts) == "table" and entry.aircrafts or {}
  local helis = type(air.helicopters) == "table" and air.helicopters or {}
  local planes = type(air.planes) == "table" and air.planes or {}
  for name, a in pairs(template and template.helicopters or {}) do
    if helis[name] == nil then helis[name] = { wsType = copyWs(a.wsType), linkDynTempl = 0 } end
  end
  if next(helis) == nil then
    for _, name in ipairs(opts.helicopters or DEFAULT_HELICOPTERS) do helis[name] = {} end
  end
  for name, a in pairs(template and template.planes or {}) do
    if planes[name] == nil then planes[name] = { wsType = copyWs(a.wsType), linkDynTempl = 0 } end
  end
  for _, a in pairs(helis) do
    if type(a) == "table" then
      a.initialAmount = opts.airframes or 999
      a.unlimited = false
    end
  end
  for _, a in pairs(planes) do
    if type(a) == "table" then
      a.initialAmount = 0
      a.unlimited = false
    end
  end
  air.helicopters = helis
  air.planes = planes
  entry.aircrafts = air
  return entry
end

-- The same entry the Mission Editor writes for a pad with Dynamic Spawn on. A logistics center is
-- unlimited. Any other pad gets the limited FARP layout from miz.normalizeFarp.
function miz.warehouseEntry(pad, helicopters, template)
  local limited = not pad.lc
  local full = limited and 0 or 100
  local entry = {
    allowHotStart = true,
    dynamicSpawn = true,
    dynamicCargo = true,
    unlimitedMunitions = not limited,
    unlimitedAircrafts = not limited,
    unlimitedFuel = not limited,
    coalition = pad.coalition or "blue",
    jet_fuel = { InitFuel = limited and (pad.fuelKg or 0) / 1000 or 100 },
    gasoline = { InitFuel = full },
    diesel = { InitFuel = full },
    methanol_mixture = { InitFuel = full },
    aircrafts = {},
    weapons = {},
    OperatingLevel_Air = 10,
    OperatingLevel_Eqp = 10,
    OperatingLevel_Fuel = 10,
    periodicity = 30,
    size = 100,
    speed = 16.666666,
    suppliers = {},
  }
  if limited then
    miz.normalizeFarp(entry, template or fallbackTemplate(), { airframes = pad.airframes, helicopters = helicopters })
  end
  return entry
end

local function padUnit(group)
  local units = type(group) == "table" and group.units
  local unit = units and (units[1] or units["1"])
  if type(unit) == "table" and unit.category == "Heliports" then return unit end
  return nil
end

miz.TENT_REACH = 100

local function isTentUnit(unit)
  if type(unit) ~= "table" then return false end
  local kind = string.lower(tostring(unit.type or "") .. " " .. tostring(unit.shape_name or ""))
  if string.find(kind, "tent04", 1, true) or string.find(kind, "m92", 1, true) then return false end
  return string.find(kind, "farp tent", 1, true) ~= nil or string.find(kind, "palatka", 1, true) ~= nil
end

-- Blue and neutral heliports in the file with no FARP tent within TENT_REACH and no campaign record.
-- Names already in drop do not count as tents.
function miz.barePads(mission, drop, farpByName)
  drop = drop or {}
  farpByName = farpByName or {}
  local tents, pads = {}, {}
  walkCountries(mission, function(side, country)
    for _, group in pairs(country.static and type(country.static.group) == "table" and country.static.group or {}) do
      if type(group) == "table" and not drop[groupLabel(group) or ""] then
        for _, unit in pairs(type(group.units) == "table" and group.units or {}) do
          if isTentUnit(unit) and type(unit.x) == "number" and type(unit.y) == "number" then
            tents[#tents + 1] = unit
          end
        end
        local pad = padUnit(group)
        local name = groupLabel(group)
        if pad and side ~= "red" and type(name) == "string" and not farpByName[name] and type(pad.x) == "number" and type(pad.y) == "number" then
          pads[#pads + 1] = { name = name, x = pad.x, y = pad.y }
        end
      end
    end
  end)
  local bare = {}
  for _, pad in ipairs(pads) do
    local covered = false
    for _, tent in ipairs(tents) do
      local dx, dy = tent.x - pad.x, tent.y - pad.y
      if dx * dx + dy * dy <= miz.TENT_REACH * miz.TENT_REACH then covered = true break end
    end
    if not covered then bare[#bare + 1] = pad.name end
  end
  table.sort(bare)
  return bare
end

local function timeLocked(point)
  return type(point) == "table" and point.ETA_locked == true
end

-- A waypoint with both the speed and the time unlocked is only legal between two waypoints that
-- have a locked time. The last point of a column route never is, which is the save dialog.
local function surroundedByLockedTime(points, index)
  local before, after = false, false
  for i = 1, index - 1 do
    if timeLocked(points[i]) then before = true end
  end
  for i = index + 1, #points do
    if timeLocked(points[i]) then after = true end
  end
  return before and after
end

-- The slot screen draws every vehicle whose group is visible. Hidden keeps it off that map and
-- off F10 until DCS spots it. Airfields are not groups, so their icons stay.
function miz.hideRedGround(mission)
  local red = mission.coalition and mission.coalition.red
  local countries = red and red.country
  if type(countries) ~= "table" then return end
  for _, country in pairs(countries) do
    if type(country) == "table" then
      local groups = country.vehicle and country.vehicle.group
      if type(groups) == "table" then
        for _, group in pairs(groups) do
          if type(group) == "table" then
            group.hidden = true
            group.visible = false
          end
        end
      end
    end
  end
end

-- Rewrites only the mission entry, so a fresh-war file hides red ground before the first export.
function miz.hideRedBytes(mizBytes)
  return miz.rewriteBytes(mizBytes, function(name) return name == "mission" end, function(_, text)
    local mission, err = miz.loadMission(text)
    if not mission then return nil, err end
    miz.hideRedGround(mission)
    return "mission = " .. serialize(mission) .. "\n"
  end)
end

-- The editor opens a file that is missing these, then refuses to save. The dialog lists every
-- ground group whose probability is not a number, and every last waypoint whose speed and time
-- are both unlocked.
local function repairEditorGroups(mission)
  walkCountries(mission, function(_, country)
    local groups = country.vehicle and country.vehicle.group
    if type(groups) ~= "table" then return end
    for _, group in pairs(groups) do
      if type(group) == "table" then
        if type(group.probability) ~= "number" then group.probability = 1 end
        local points = group.route and group.route.points
        if type(points) == "table" and type(points[1]) == "table" then
          local locked = false
          for _, point in ipairs(points) do
            if timeLocked(point) then locked = true end
          end
          if not locked then points[1].ETA_locked = true end
          for i, point in ipairs(points) do
            if type(point) == "table" then
              if point.type == "On Road" or point.type == nil or point.type == "" then point.type = "Turning Point" end
              -- A first waypoint with an unlocked speed cannot be selected. The panel dies in
              -- me_route.lua before the group opens. Lock the speed unless the point sits between
              -- two locked times, which is the one place an unlocked speed is legal.
              if not point.speed_locked and not surroundedByLockedTime(points, i) then point.speed_locked = true end
            end
          end
        end
      end
    end
  end)
end

-- Returns what the warehouses file needs: unit ids that left the mission and pads that joined it.
function miz.patch(mission, world)
  -- Everything the campaign has ever saved and is no longer alive leaves the file, so a
  -- destroyed unit does not come back. Living groups already in the file are moved in place,
  -- which keeps their ids, routes, loadouts, and warehouse settings.
  local result = { droppedIds = {}, newPads = {} }
  local alive = {}
  for _, obj in ipairs(world.objects or {}) do
    if type(obj.name) == "string" then alive[obj.name] = obj end
  end
  local farpByName, playerPad = {}, {}
  for _, rec in ipairs(world.farps or {}) do
    if type(rec.name) == "string" then
      farpByName[rec.name] = rec
      if not rec.editor then playerPad[rec.name] = true end
    end
  end
  -- A FARP pad is never in the live snapshot, because DCS lists it as an airbase. A pad name stays
  -- in seen after decommission, and the name bank hands it to the next FARP. The campaign record
  -- decides whether that pad is written, so a reused name is not dropped as a dead object.
  -- Editor records are named after their tent, which can die, so they are not exempt.
  local drop = {}
  -- A Fat Cow is a temporary repair point. It is not written back as a FARP or a logistics tent.
  walkCountries(mission, function(_, country)
    for _, bucket in ipairs({ "vehicle", "ship", "static" }) do
      for _, group in pairs(country[bucket] and type(country[bucket].group) == "table" and country[bucket].group or {}) do
        local label = groupLabel(group)
        local fat = type(label) == "string" and string.find(string.lower(label), "fat cow", 1, true)
        if not fat and type(group) == "table" and type(group.units) == "table" then
          for _, unit in pairs(group.units) do
            if type(unit) == "table" and type(unit.name) == "string" and string.find(string.lower(unit.name), "fat cow", 1, true) then
              fat = true
            end
          end
        end
        if fat and type(label) == "string" then drop[label] = true end
      end
    end
  end)
  for name in pairs(world.baseline or {}) do
    if not alive[name] and not playerPad[name] then drop[name] = true end
  end
  for name in pairs(world.seen or {}) do
    if not alive[name] and not playerPad[name] then drop[name] = true end
  end
  -- A FARP pad cannot be deleted in a running mission, so it is still in the live snapshot.
  -- Drop it anyway. A new FARP of the same name is written further down, at its new point.
  for _, name in ipairs(world.retired or {}) do
    if type(name) == "string" and name ~= "" then drop[name] = true end
  end
  for name, on in pairs(world.retired or {}) do
    if on == true and type(name) == "string" then drop[name] = true end
  end
  -- A pad with no campaign record is the one decommission left behind. DCS will not delete it
  -- in the running mission, and the live snapshot still lists it, so the file has to leave it out.
  local function sparePad(name, unit)
    if type(name) ~= "string" or name == "" or farpByName[name] then return false end
    if type(unit) ~= "table" then return false end
    if unit.category == "Heliports" then return true end
    local kind = unit.type or ""
    return kind == "FARP" or kind == "Invisible FARP" or kind == "SINGLE_HELIPAD" or kind == "FARP_SINGLE_01"
  end
  -- Only a pad the live mission still has, and the save does not. Editor pads that are in the
  -- save stay. A pad that is already gone from the snapshot is handled by seen and retired.
  for _, obj in ipairs(world.objects or {}) do
    if obj.coalition ~= "red" and (obj.farp or sparePad(obj.name, { category = obj.category, type = obj.type })) then
      if not farpByName[obj.name] then drop[obj.name] = true end
    end
  end
  -- DCS lists a FARP pad as an airbase, not a static object, so the live snapshot never has it.
  -- Decommission deletes the tent, and the tent leaves the file. A blue pad in the file with no
  -- tent beside it and no campaign record is that pad.
  for _, name in ipairs(miz.barePads(mission, drop, farpByName)) do drop[name] = true end
  walkCountries(mission, function(_, country)
    for _, bucket in ipairs({ "vehicle", "ship", "static" }) do
      if country[bucket] and type(country[bucket].group) == "table" then
        country[bucket].group = denseGroups(country[bucket].group, drop, result.droppedIds)
      end
    end
  end)
  result.idMap = lowIds(mission)

  local function notePad(entry, name, coalition)
    local unit = padUnit(entry)
    if not unit then return end
    local rec = farpByName[name] or {}
    result.newPads[#result.newPads + 1] = {
      unitId = unit.unitId,
      name = name,
      lc = rec.lc == true,
      coalition = coalitionName(coalition) == "red" and "red" or "blue",
      fuelKg = (world.pads or {})[name] or rec.fuelKg or 0,
    }
  end

  local ids = { n = maxId(mission) }
  local taken = {}
  walkCountries(mission, function(_, country)
    for _, bucket in ipairs({ "vehicle", "ship", "static", "plane", "helicopter" }) do
      for _, group in pairs(country[bucket] and type(country[bucket].group) == "table" and country[bucket].group or {}) do
        if type(group) == "table" then
          if group.name then taken[group.name] = true end
          for _, unit in pairs(type(group.units) == "table" and group.units or {}) do
            if type(unit) == "table" and unit.name then taken[unit.name] = true end
          end
        end
      end
    end
  end)
  -- Two units with one name keep the editor from loading. A group that would repeat a name stays out.
  local function nameFree(obj)
    if taken[obj.name] then return false end
    for _, unit in ipairs(obj.units or {}) do
      if unit.name and unit.name ~= obj.name and taken[unit.name] then return false end
    end
    return true
  end
  local function claim(obj)
    taken[obj.name] = true
    for _, unit in ipairs(obj.units or {}) do if unit.name then taken[unit.name] = true end end
  end
  for _, obj in ipairs(world.objects or {}) do
    if type(obj.name) == "string" and not drop[obj.name] then
      local group = findGroup(mission, obj.name)
      if group then
        updateGroup(group, obj)
      elseif nameFree(obj) then
        local entry = addGroup(mission, obj, ids)
        if entry then claim(obj) end
        if obj.farp then notePad(entry, obj.name, obj.coalition) end
      end
    end
  end

  -- A FARP marked this session has no pad yet. Writing it here makes it a pad DCS loads with the mission.
  -- A logistics center is not a pad. Its tent is written on the zone center.
  for _, rec in ipairs(world.farps or {}) do
    if type(rec.name) == "string" and not drop[rec.name] and not rec.editor and rec.x and rec.y and rec.lc then
      local tentName = rec.name .. " Tent"
      if not findGroup(mission, tentName) then
        local heading = math.rad(90)
        addGroup(mission, {
          name = tentName, kind = "static", coalition = "blue", country = rec.country or 2, type = "FARP Tent",
          shape = "PalatkaB", category = "Fortifications", x = rec.x, y = rec.y, heading = heading,
        }, ids)
      end
    elseif type(rec.name) == "string" and not drop[rec.name] and not rec.editor and rec.x and rec.y and not findGroup(mission, rec.name) then
      local pad = {
        name = rec.name, kind = "static", type = "FARP", category = "Heliports", shape = "FARPS", farp = true,
        freq = rec.freq, x = rec.x, y = rec.y, heading = 0, coalition = "blue", country = rec.country or 2,
      }
      notePad(addGroup(mission, pad, ids), rec.name, "blue")
      for _, piece in ipairs(world.farpServices or {}) do
        local pieceName = rec.name .. " " .. tostring(piece.label)
        if not findGroup(mission, pieceName) then
          local px, py = offset(rec, piece.dist or 40, piece.bearing or 0)
          local heading = math.rad(piece.heading or 0)
          if piece.kind == "vehicle" then
            addGroup(mission, {
              name = pieceName, kind = "vehicle", coalition = "blue", country = rec.country or 2, x = px, y = py, heading = heading,
              units = { { name = pieceName, type = piece.typeName or "Hummer", x = px, y = py, heading = heading } },
            }, ids)
          else
            addGroup(mission, {
              name = pieceName, kind = "static", coalition = "blue", country = rec.country or 2, type = piece.typeName,
              shape = piece.shape, category = piece.category or "Fortifications", x = px, y = py, heading = heading,
            }, ids)
          end
        end
      end
    end
  end

  -- Pads already in the file keep their warehouse. Their saved jet fuel is shown in the editor.
  result.padFuel = {}
  for name, fuelKg in pairs(world.pads or {}) do
    local unit = padUnit(findGroup(mission, name))
    if unit and type(unit.unitId) == "number" and type(fuelKg) == "number" then result.padFuel[unit.unitId] = fuelKg end
  end
  -- Read after every id change, so the warehouse entries can be matched to the pads they belong to.
  result.padIds = {}
  walkCountries(mission, function(_, country)
    for _, group in pairs(country.static and type(country.static.group) == "table" and country.static.group or {}) do
      local unit = padUnit(group)
      if unit and type(unit.unitId) == "number" then result.padIds[unit.unitId] = group.name or unit.name or true end
    end
  end)

  local first = (world.farps or {})[1]
  ensureMarker(mission, first and { x = first.x, y = first.y } or nil, world.savedAt)
  repairEditorGroups(mission)
  miz.hideRedGround(mission)
  return mission, result
end

function miz.patchWarehouses(warehouses, result, world)
  warehouses = warehouses or {}
  warehouses.warehouses = warehouses.warehouses or {}
  warehouses.airports = warehouses.airports or {}
  local list = warehouses.warehouses
  for _, id in ipairs(result.droppedIds or {}) do list[id] = nil end
  local moved = {}
  for old, new in pairs(result.idMap or {}) do
    if list[old] ~= nil then moved[new] = list[old]; list[old] = nil end
  end
  for new, entry in pairs(moved) do list[new] = entry end
  local template = fileTemplate(list) or fallbackTemplate()
  local airframes = world and world.airframes
  for _, pad in ipairs(result.newPads or {}) do
    if type(pad.unitId) == "number" then
      pad.airframes = airframes
      list[pad.unitId] = miz.warehouseEntry(pad, world and world.helicopters, template)
    end
  end
  -- Every limited FARP is rewritten, so an editor save that put 100 back is undone here.
  -- Logistics centers and other unlimited pads are left as they are.
  for id, entry in pairs(list) do
    if type(entry) == "table" and entry.unlimitedFuel == false and result.padIds and result.padIds[id] then
      miz.normalizeFarp(entry, template, {
        fuelKg = (result.padFuel or {})[id],
        airframes = airframes,
        helicopters = world and world.helicopters,
      })
    end
  end
  -- A captured airfield changes owner in the next file. Dynamic spawn and hot start stay as the mission
  -- editor set them. The starting field keeps its slots. A captured field does not gain any.
  for _, field in ipairs(world and world.airfields or {}) do
    local entry = type(field.id) == "number" and warehouses.airports[field.id] or nil
    local side = field.side == "blue" and "BLUE" or (field.side == "red" and "RED" or nil)
    if type(entry) == "table" and side and entry.coalition ~= side then entry.coalition = side end
  end
  for id, fuelKg in pairs(result.padFuel or {}) do
    local entry = list[id]
    if type(entry) == "table" and entry.unlimitedFuel == false then
      entry.jet_fuel = entry.jet_fuel or {}
      entry.jet_fuel.InitFuel = fuelKg / 1000
    end
  end
  return warehouses
end

function miz.exportBytes(mizBytes, world)
  local entries, err = readZip(mizBytes)
  if not entries then return nil, err end
  local missionText, missionErr, warehouseText, warehouseErr
  local out = {}
  for _, entry in ipairs(entries) do
    if entry.name == "mission" then
      missionText, missionErr = miz.entryText(entry)
    elseif entry.name == "warehouses" then
      warehouseText, warehouseErr = miz.entryText(entry)
      if not warehouseText then return nil, warehouseErr end
    elseif entry.name:sub(1, 12) ~= "persistence/" then
      -- Esc, Save Mission leaves a hidden unit copy under persistence/. Loading it put deleted vehicles back.
      out[#out + 1] = entry
    end
  end
  if not missionText then return nil, missionErr or "mission entry not found" end
  local mission, loadErr = miz.loadMission(missionText)
  if not mission then return nil, loadErr end
  local _, result = miz.patch(mission, world)
  local warehouses
  if warehouseText then
    local loaded, whErr = miz.loadTable(warehouseText, "warehouses")
    if not loaded then return nil, whErr end
    warehouses = loaded
  end
  if warehouses or #result.newPads > 0 then
    warehouses = miz.patchWarehouses(warehouses, result, world)
    table.insert(out, 1, storedRecord("warehouses", "warehouses = " .. serialize(warehouses) .. "\n"))
  end
  table.insert(out, 1, storedRecord("mission", "mission = " .. serialize(mission) .. "\n"))
  return writeZip(out)
end

-- Rewrites text entries of a .miz. Only entries where wants(name) is true are unpacked, and
-- edit(name, text) returns the new text. persistence/ is dropped, as in exportBytes.
function miz.rewriteBytes(mizBytes, wants, edit)
  local entries, err = readZip(mizBytes)
  if not entries then return nil, err end
  local out = {}
  for _, entry in ipairs(entries) do
    if entry.name:sub(1, 12) ~= "persistence/" then
      local text, textErr
      if wants(entry.name) then
        text, textErr = miz.entryText(entry)
        if not text then return nil, textErr end
      end
      local changed = text and edit(entry.name, text)
      if type(changed) == "string" and changed ~= text then
        out[#out + 1] = storedRecord(entry.name, changed)
      else
        out[#out + 1] = entry
      end
    end
  end
  return writeZip(out)
end

function miz.exportText(missionPath, worldText, destPath)
  local f = io.open(missionPath, "rb")
  if not f then return nil, "cannot read " .. tostring(missionPath) end
  local mizBytes = f:read("*a")
  f:close()
  if not mizBytes or mizBytes == "" then return nil, "cannot read " .. tostring(missionPath) end
  local fn, err = loadstring("return " .. worldText)
  if not fn then return nil, err end
  if setfenv then setfenv(fn, {}) end
  local ok, world = pcall(fn)
  if not ok or type(world) ~= "table" then return nil, "world save unreadable" end
  local bytes, exportErr = miz.exportBytes(mizBytes, world)
  if not bytes then return nil, exportErr end
  local canRename = os and os.rename and os.remove
  local tmp = canRename and destPath .. ".tmp" or destPath
  local out = io.open(tmp, "wb")
  if not out then return nil, "cannot write " .. tmp end
  out:write(bytes)
  out:close()
  if canRename then
    os.remove(destPath)
    if os.rename(tmp, destPath) == nil then return nil, "cannot replace " .. destPath end
  end
  return true
end

function miz.exportFile(missionPath, worldPath, destPath)
  local f = io.open(worldPath, "rb")
  if not f then return nil, "cannot read " .. tostring(worldPath) end
  local worldText = f:read("*a")
  f:close()
  if not worldText then return nil, "cannot read " .. tostring(worldPath) end
  return miz.exportText(missionPath, worldText, destPath)
end

if CTD then CTD.miz = miz end
return miz
