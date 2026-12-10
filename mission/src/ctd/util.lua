CTD = CTD or {}

local util = {}
CTD.util = util

util.NM = 1852

function util.log(fmt, ...)
  local msg = "[CTD] " .. string.format(fmt, ...)
  if env and env.info then
    env.info(msg)
  else
    print(msg)
  end
end

-- Accepts either Vec2 {x, y} or Vec3 {x, y, z}; a Vec3 is projected to the ground plane.
function util.toVec2(p)
  if p.z ~= nil then
    return { x = p.x, y = p.z }
  end
  return { x = p.x, y = p.y }
end

-- YE72 is the 100 km square plus the first easting digit and the first northing digit.
function util.mgrsSquare(mgrs)
  if type(mgrs) ~= "table" or type(mgrs.MGRSDigraph) ~= "string" or mgrs.MGRSDigraph == "" then return nil end
  local function digit(value)
    if type(value) == "number" then
      local meters = math.floor(value)
      if meters < 0 then meters = 0 end
      if meters >= 100000 then meters = meters % 100000 end
      return string.sub(string.format("%05d", meters), 1, 1)
    end
    local text = tostring(value or "")
    if text == "" then return nil end
    return string.sub(text, 1, 1)
  end
  local east, north = digit(mgrs.Easting), digit(mgrs.Northing)
  if not east or not north then return nil end
  return mgrs.MGRSDigraph .. east .. north
end

function util.mgrsText(m)
  if type(m) ~= "table" or type(m.MGRSDigraph) ~= "string" then return nil end
  local function five(v) return string.format("%05d", math.floor(tonumber(v) or 0) % 100000) end
  return string.format("%s %s %s %s", m.UTMZone or "", m.MGRSDigraph, five(m.Easting), five(m.Northing))
end

function util.distance(a, b)
  local p, q = util.toVec2(a), util.toVec2(b)
  local dx, dy = p.x - q.x, p.y - q.y
  return math.sqrt(dx * dx + dy * dy)
end

function util.offset(p, bearingRad, meters)
  local v = util.toVec2(p)
  return { x = v.x + math.cos(bearingRad) * meters, y = v.y + math.sin(bearingRad) * meters }
end

function util.randomPointInCircle(center, radius, rnd)
  rnd = rnd or math.random
  local r = radius * math.sqrt(rnd())
  local a = rnd() * 2 * math.pi
  return util.offset(center, a, r)
end

-- The next draw is random, and it is not the same template as the one just drawn.
function util.nextTemplate(pool)
  if type(pool) ~= "table" or #pool == 0 then return nil end
  local pick = pool[math.random(#pool)]
  if #pool > 1 then
    local guard = 0
    while pick == util.lastTemplate and guard < 12 do
      pick = pool[math.random(#pool)]
      guard = guard + 1
    end
  end
  util.lastTemplate = pick
  return pick
end

function util.mixTemplates(pool, n)
  local bag = {}
  for i, name in ipairs(pool) do bag[i] = name end
  for i = #bag, 2, -1 do
    local j = math.random(i)
    bag[i], bag[j] = bag[j], bag[i]
  end
  local out = {}
  for i = 1, n do
    local pick = bag[((i - 1) % #bag) + 1]
    if pick == out[#out] and #bag > 1 then pick = bag[(i % #bag) + 1] end
    out[i] = pick
    util.lastTemplate = pick
  end
  return out
end

-- Spread repeated templates so two of the same kind are not next to each other.
function util.spreadCopies(items)
  local counts, order = {}, {}
  for _, name in ipairs(items) do
    if not counts[name] then order[#order + 1] = name end
    counts[name] = (counts[name] or 0) + 1
  end
  table.sort(order, function(a, b)
    if counts[a] ~= counts[b] then return counts[a] > counts[b] end
    return tostring(a) < tostring(b)
  end)
  local slots = {}
  for i = 1, #items do slots[i] = false end
  for _, name in ipairs(order) do
    local need, placed = counts[name], 0
    local start = math.random(#slots)
    for step = 0, #slots - 1 do
      if placed >= need then break end
      local i = ((start + step - 1) % #slots) + 1
      if not slots[i] then
        local prev = i > 1 and slots[i - 1] or nil
        local nxt = i < #slots and slots[i + 1] or nil
        if prev ~= name and nxt ~= name then
          slots[i] = name
          placed = placed + 1
        end
      end
    end
    for i = 1, #slots do
      if placed >= need then break end
      if not slots[i] then
        slots[i] = name
        placed = placed + 1
      end
    end
  end
  if slots[#slots] then util.lastTemplate = slots[#slots] end
  return slots
end

function util.startsWith(s, prefix)
  return type(s) == "string" and s:sub(1, #prefix) == prefix
end

function util.trim(s)
  return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

function util.keys(t)
  local out = {}
  for k in pairs(t) do out[#out + 1] = k end
  table.sort(out, function(a, b) return tostring(a) < tostring(b) end)
  return out
end

function util.count(t)
  local n = 0
  for _ in pairs(t) do n = n + 1 end
  return n
end

function util.contains(list, value)
  for _, v in ipairs(list) do
    if v == value then return true end
  end
  return false
end

function util.shallowCopy(t)
  local out = {}
  for k, v in pairs(t) do out[k] = v end
  return out
end

-- Lua-literal serializer used for save files. Output can be read back with loadstring("return " .. s).
function util.serialize(value, indent)
  indent = indent or ""
  local t = type(value)
  if t == "number" then
    if value ~= value or value == math.huge or value == -math.huge then return "0" end
    if value == math.floor(value) and math.abs(value) < 1e15 then
      return string.format("%d", value)
    end
    return string.format("%.6f", value)
  elseif t == "boolean" then
    return tostring(value)
  elseif t == "string" then
    return string.format("%q", value)
  elseif t == "table" then
    local nextIndent = indent .. "  "
    local parts = {}
    local n = #value
    for i = 1, n do
      parts[#parts + 1] = nextIndent .. util.serialize(value[i], nextIndent)
    end
    for _, k in ipairs(util.keys(value)) do
      local isArrayKey = type(k) == "number" and k >= 1 and k <= n and k == math.floor(k)
      if not isArrayKey then
        local key
        if type(k) == "string" and k:match("^[%a_][%w_]*$") then
          key = k
        else
          key = "[" .. util.serialize(k) .. "]"
        end
        parts[#parts + 1] = nextIndent .. key .. " = " .. util.serialize(value[k], nextIndent)
      end
    end
    if #parts == 0 then return "{}" end
    return "{\n" .. table.concat(parts, ",\n") .. "\n" .. indent .. "}"
  end
  return "nil"
end

function util.deserialize(s)
  if not s or s == "" then return nil end
  local chunk, err = loadstring("return " .. s)
  if not chunk then return nil, err end
  if setfenv then setfenv(chunk, {}) end
  local ok, result = pcall(chunk)
  if not ok then return nil, result end
  return result
end

local function jsonEscape(s)
  return (s:gsub('[%c"\\]', function(c)
    local map = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }
    return map[c] or string.format("\\u%04x", c:byte())
  end))
end

local function isArray(t)
  local n = #t
  if n == 0 then return next(t) == nil end
  for k in pairs(t) do
    if type(k) ~= "number" or k < 1 or k > n or k ~= math.floor(k) then return false end
  end
  return true
end

-- Minimal JSON encoder for the live map export. Empty tables encode as [].
function util.toJSON(value)
  local t = type(value)
  if t == "nil" then return "null" end
  if t == "boolean" then return tostring(value) end
  if t == "number" then
    if value ~= value or value == math.huge or value == -math.huge then return "null" end
    if value == math.floor(value) and math.abs(value) < 1e15 then return string.format("%d", value) end
    return string.format("%.6f", value)
  end
  if t == "string" then return '"' .. jsonEscape(value) .. '"' end
  if t == "table" then
    local parts = {}
    if isArray(value) then
      for i = 1, #value do parts[i] = util.toJSON(value[i]) end
      return "[" .. table.concat(parts, ",") .. "]"
    end
    for _, k in ipairs(util.keys(value)) do
      parts[#parts + 1] = '"' .. jsonEscape(tostring(k)) .. '":' .. util.toJSON(value[k])
    end
    return "{" .. table.concat(parts, ",") .. "}"
  end
  return "null"
end

local function jsonUtf8(code)
  if code < 0 then return nil end
  if code < 0x80 then return string.char(code) end
  if code < 0x800 then
    return string.char(0xC0 + math.floor(code / 0x40), 0x80 + (code % 0x40))
  end
  if code < 0x10000 then
    return string.char(0xE0 + math.floor(code / 0x1000), 0x80 + (math.floor(code / 0x40) % 0x40), 0x80 + (code % 0x40))
  end
  return nil
end

-- One JSON value. Used for the Discord inbox, which is one object per line.
function util.fromJSON(s)
  if type(s) ~= "string" then return nil end
  local i, n = 1, #s
  local function peek() return s:sub(i, i) end
  local function skip()
    while i <= n and s:sub(i, i):match("%s") do i = i + 1 end
  end
  local parseValue
  local function parseString()
    if peek() ~= '"' then return nil, false end
    i = i + 1
    local out = {}
    while i <= n do
      local c = peek()
      if c == '"' then i = i + 1 return table.concat(out), true end
      if c == "\\" then
        local e = s:sub(i + 1, i + 1)
        local map = { ['"'] = '"', ["\\"] = "\\", ["/"] = "/", n = "\n", r = "\r", t = "\t" }
        if map[e] then
          out[#out + 1] = map[e]
          i = i + 2
        elseif e == "u" then
          local hex = s:sub(i + 2, i + 5)
          local code = hex:match("^%x%x%x%x$") and tonumber(hex, 16)
          local ch = code and jsonUtf8(code)
          if not ch then return nil, false end
          out[#out + 1] = ch
          i = i + 6
        else
          return nil, false
        end
      else
        out[#out + 1] = c
        i = i + 1
      end
    end
    return nil, false
  end
  local function parseNumber()
    local start = i
    if peek() == "-" then i = i + 1 end
    if not peek():match("%d") then return nil, false end
    while peek():match("%d") do i = i + 1 end
    if peek() == "." then
      i = i + 1
      if not peek():match("%d") then return nil, false end
      while peek():match("%d") do i = i + 1 end
    end
    local v = tonumber(s:sub(start, i - 1))
    if not v then return nil, false end
    return v, true
  end
  function parseValue()
    skip()
    local c = peek()
    if c == '"' then return parseString() end
    if c == "{" then
      i = i + 1
      local obj = {}
      skip()
      if peek() == "}" then i = i + 1 return obj, true end
      while true do
        skip()
        local key, okKey = parseString()
        if not okKey then return nil, false end
        skip()
        if peek() ~= ":" then return nil, false end
        i = i + 1
        local val, okVal = parseValue()
        if not okVal then return nil, false end
        obj[key] = val
        skip()
        local sep = peek()
        if sep == "," then i = i + 1
        elseif sep == "}" then i = i + 1 return obj, true
        else return nil, false end
      end
    end
    if c == "[" then
      i = i + 1
      local arr = {}
      skip()
      if peek() == "]" then i = i + 1 return arr, true end
      while true do
        local val, okVal = parseValue()
        if not okVal then return nil, false end
        arr[#arr + 1] = val
        skip()
        local sep = peek()
        if sep == "," then i = i + 1
        elseif sep == "]" then i = i + 1 return arr, true
        else return nil, false end
      end
    end
    if s:sub(i, i + 3) == "true" then i = i + 4 return true, true end
    if s:sub(i, i + 4) == "false" then i = i + 5 return false, true end
    if s:sub(i, i + 3) == "null" then i = i + 4 return nil, true end
    if c == "-" or c:match("%d") then return parseNumber() end
    return nil, false
  end
  local value, ok = parseValue()
  skip()
  if not ok or i <= n then return nil end
  return value
end

return util
