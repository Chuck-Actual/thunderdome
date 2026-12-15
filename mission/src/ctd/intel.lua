CTD = CTD or {}

local util = CTD.util

-- A dotted black ring on the blue map once a blue ground unit has seen a factory Shelter, an
-- outpost building, a roadblock vehicle, or an SA-5 vehicle. Planes and helicopters do not locate a site: from
-- above the hills they can see into every valley inside the range. The ring is not centred on
-- the site, so it gives the area and not the spot. A factory or outpost ring is saved and drawn
-- again on every launch until blue captures that site. A destroyed building or a red rebuild
-- does not clear it. A roadblock or an SA-5 ring comes off when that site is cleared.
local intel = {}
CTD.intel = intel

local function cfg() return CTD.config.intel end

local NAMES = { factory = "Factory", outpost = "Outpost", roadblock = "Roadblock", sa5 = "SA-5" }

function intel.saved()
  CTD.state.intel = CTD.state.intel or {}
  return CTD.state.intel
end

local function roadblockCleared(name)
  local st = CTD.state.roadblocks and CTD.state.roadblocks[name]
  return st ~= nil and st.cleared == true
end

-- Other builds keep the zone size as radius or zoneRadius, so read either.
local function radiusOf(t, fallback)
  local r = tonumber(t.zoneRadius) or tonumber(t.radius) or 0
  if r > 0 then return r end
  return fallback
end

function intel.sites()
  local out = {}
  -- gone: the building is down. captured: blue owns it, so the ring and the square come off.
  for _, f in ipairs(CTD.factories and CTD.factories.list or {}) do
    local status = CTD.factories.status(f)
    out[#out + 1] = { name = f.name, point = f.point, radius = radiusOf(f, 500), kind = "factory",
      gone = status ~= "active", captured = status == "captured" }
  end
  for _, o in ipairs(CTD.outposts and CTD.outposts.list or {}) do
    local status = CTD.outposts.status(o)
    out[#out + 1] = { name = o.name, point = o.point, radius = radiusOf(o, 500), kind = "outpost",
      gone = status ~= "intact", captured = status == "captured" }
  end
  for _, rb in ipairs(CTD.outposts and CTD.outposts.roadblocks or {}) do
    local cleared = roadblockCleared(rb.name)
    out[#out + 1] = { name = rb.name, point = rb.point, radius = radiusOf(rb, 200), kind = "roadblock",
      gone = cleared, captured = cleared }
  end
  for _, site in ipairs(CTD.sa5 and CTD.sa5.list or {}) do
    local st = CTD.state.sa5 and CTD.state.sa5[site.name]
    local cleared = st ~= nil and st.cleared == true
    out[#out + 1] = { name = site.name, point = site.point, radius = radiusOf(site, 250), kind = "sa5",
      gone = cleared, captured = cleared }
  end
  local valid = {}
  for _, site in ipairs(out) do
    if type(site.name) == "string" and type(site.point) == "table" then valid[#valid + 1] = site end
  end
  return valid
end

local function above(point, height)
  local p = util.toVec2(point)
  return { x = p.x, y = CTD.dcs.terrainHeight(p) + height, z = p.y }
end

-- What has to be seen: the building at the centre and any red static in the zone for a factory
-- or an outpost, and the vehicles for a roadblock, which has no building.
function intel.targets(site, statics)
  local out = {}
  if site.kind == "roadblock" or site.kind == "sa5" then
    for _, r in ipairs(CTD.dcs.groundUnitsInRadius("red", site.point, site.radius)) do
      out[#out + 1] = r.pos3 or r.pos
    end
    return out
  end
  out[1] = above(site.point, cfg().buildingHeight)
  for _, s in ipairs(statics) do
    local p = { x = s.x, y = s.y }
    if util.distance(p, site.point) <= site.radius then out[#out + 1] = above(p, cfg().buildingHeight) end
  end
  return out
end

function intel.spotted(site, statics, blue)
  local near = {}
  for _, u in ipairs(blue) do
    if util.distance(u.pos, site.point) <= cfg().spotRange then near[#near + 1] = u end
  end
  if #near == 0 then return false end
  for _, t in ipairs(intel.targets(site, statics)) do
    for _, u in ipairs(near) do
      if CTD.dcs.lineOfSight(u.pos3 or u.pos, t) then return true end
    end
  end
  return false
end

function intel.text(site)
  local grid = CTD.dcs.mgrsGrid and CTD.dcs.mgrsGrid(site.point) or nil
  local text = NAMES[site.kind] .. " Located"
  if type(grid) == "string" and grid ~= "" then text = text .. " " .. grid end
  return text
end

function intel.draw(site, rec)
  local p = util.toVec2(site.point)
  local center = { x = p.x + rec.dx, y = p.y + rec.dy }
  CTD.dcs.drawIntelRing("intel-" .. site.name, "blue", center, cfg().ringRadius, intel.text(site))
end

local drawn = {}
local drawnExact = {}

function intel.locate(site, source)
  local angle = math.random() * 2 * math.pi
  local dist = math.random() * cfg().offset * cfg().ringRadius
  local rec = { dx = math.cos(angle) * dist, dy = math.sin(angle) * dist }
  intel.saved()[site.name] = rec
  intel.draw(site, rec)
  drawn[site.name] = true
  CTD.dcs.message("blue", (source or "Intel") .. ": " .. intel.text(site) .. ". The dotted ring on the F10 map is its rough area.", 15)
  util.log("intel: %s located", site.name)
end

function intel.exactSaved()
  CTD.state.intelExact = CTD.state.intelExact or {}
  return CTD.state.intelExact
end

-- The building itself: the factory Shelter, or the road outpost, which is a unit of type "outpost".
function intel.objectPoint(site)
  local want = site.kind == "factory" and CTD.config.factory.hallType or CTD.config.outpost.structureType
  for _, s in ipairs(CTD.dcs.staticObjects()) do
    local p = { x = s.x, y = s.y }
    if s.side == "red" and s.typeName == want and util.distance(p, site.point) <= site.radius then return p end
  end
  if site.kind == "outpost" then
    for _, u in ipairs(CTD.dcs.groundUnitsInRadius("red", site.point, site.radius)) do
      if u.typeName == want then return util.toVec2(u.pos) end
    end
  end
  return util.toVec2(site.point)
end

function intel.exactText(site, point)
  local grid = CTD.dcs.mgrsFull and CTD.dcs.mgrsFull(point) or nil
  local text = NAMES[site.kind]
  if type(grid) == "string" and grid ~= "" then text = text .. " " .. grid end
  return text
end

function intel.drawExact(site, rec)
  CTD.dcs.drawIntelSquare("intel-exact-" .. site.name, "blue", rec, cfg().squareHalf, intel.exactText(site, rec))
end

function intel.pinpoint(site, source)
  if site.kind ~= "factory" and site.kind ~= "outpost" then return end
  local p = intel.objectPoint(site)
  local rec = { x = p.x, y = p.y }
  intel.exactSaved()[site.name] = rec
  intel.drawExact(site, rec)
  drawnExact[site.name] = true
  CTD.dcs.message("blue", string.format("%s: %s exact location %s. The black square on the F10 map is on it.",
    source or "Intel", NAMES[site.kind], intel.exactText(site, rec):sub(#NAMES[site.kind] + 2)), 20)
  util.log("intel: %s pinpointed", site.name)
end

-- A factory and the outposts it feeds. An outpost no factory feeds is a set of its own.
function intel.sets()
  local sets, byFactory = {}, {}
  for _, site in ipairs(intel.sites()) do
    if site.kind == "factory" then
      local set = { factory = site, sites = { site } }
      byFactory[site.name] = set
      sets[#sets + 1] = set
    end
  end
  for _, site in ipairs(intel.sites()) do
    if site.kind == "outpost" then
      local f = CTD.factories and CTD.factories.forOutpost and CTD.factories.forOutpost(site.name)
      local set = f and byFactory[f.name]
      if set then
        set.sites[#set.sites + 1] = site
      else
        sets[#sets + 1] = { sites = { site } }
      end
    end
  end
  return sets
end

function intel.blueBases()
  local out = {}
  for _, farp in ipairs(CTD.logistics and CTD.logistics.farps and CTD.logistics.farps() or {}) do
    if type(farp.x) == "number" and type(farp.y) == "number" then out[#out + 1] = { x = farp.x, y = farp.y } end
  end
  for _, ab in ipairs(CTD.dcs.airbases and CTD.dcs.airbases() or {}) do
    if ab.coalition == "blue" and ab.kind == "airdrome" and ab.logistics ~= false then out[#out + 1] = ab.point end
  end
  return out
end

local function baseDistance(point, bases)
  local best
  for _, b in ipairs(bases) do
    local d = util.distance(point, b)
    if not best or d < best then best = d end
  end
  return best or 0
end

local function pick(list)
  if #list == 0 then return nil end
  return list[math.random(#list)]
end

-- One prisoner or document case. The closest set to a blue FARP or airfield gives a ring for a
-- site that has none, then the exact spot of each outpost, then the exact spot of its factory.
-- A set with nothing left passes to the next closest.
function intel.nextFromPrisoner(source)
  local bases = intel.blueBases()
  local ranked = {}
  for _, set in ipairs(intel.sets()) do
    local live, nearest = {}, nil
    for _, site in ipairs(set.sites) do
      if not site.gone then
        live[#live + 1] = site
        local d = baseDistance(site.point, bases)
        if not nearest or d < nearest then nearest = d end
      end
    end
    if #live > 0 then ranked[#ranked + 1] = { sites = live, distance = nearest } end
  end
  table.sort(ranked, function(a, b) return a.distance < b.distance end)
  local rings, exact = intel.saved(), intel.exactSaved()
  for _, set in ipairs(ranked) do
    local unringed, outposts, factory = {}, {}, nil
    for _, site in ipairs(set.sites) do
      if not rings[site.name] then
        unringed[#unringed + 1] = site
      elseif not exact[site.name] then
        if site.kind == "outpost" then outposts[#outposts + 1] = site else factory = site end
      end
    end
    local site = pick(unringed)
    if site then
      intel.locate(site, source)
      return site, "ring"
    end
    site = pick(outposts) or factory
    if site then
      intel.pinpoint(site, source)
      return site, "exact"
    end
  end
  CTD.dcs.message("blue", (source or "Intel") .. ": nothing new. Every factory and outpost still standing is already marked.", 15)
  return nil
end

function intel.uncovered(site, step)
  if step == "ring" and site then
    return intel.text(site) .. ". The dotted ring on the blue map is its rough area."
  end
  if step == "exact" and site then
    local point = intel.exactSaved()[site.name] or site.point
    return intel.exactText(site, point) .. ". The black square on the blue map is on it."
  end
  return "Nothing new. Every factory and outpost still standing is already marked."
end

-- The intel bot posts each new line of intel_replies.jsonl. A handover uses that same file.
function intel.reportReturn(player, cargo, site, step)
  local who = type(player) == "string" and player ~= "" and player or "A pilot"
  local brought = cargo == "documents" and "a document case" or "a prisoner"
  local text = who .. " brought back " .. brought .. ". " .. intel.uncovered(site, step)
  util.log("intel: return %s %s %s", who, cargo == "documents" and "documents" or "prisoner", step or "none")
  if not CTD.persistence or not CTD.persistence.path or not CTD.dcs.writeFile then return text end
  local path = CTD.persistence.path("intel_replies.jsonl")
  if not path then return text end
  local prev = CTD.dcs.readFile and CTD.dcs.readFile(path) or ""
  if type(prev) ~= "string" then prev = "" end
  if prev ~= "" and prev:sub(-1) ~= "\n" then prev = prev .. "\n" end
  CTD.dcs.writeFile(path, prev .. util.toJSON({ text = text }) .. "\n")
  return text
end

local REPLIES = {
  hit = "Marked. The black square stays on the blue map until blue captures that factory.",
  hitOutpost = "Marked. The black square stays on the blue map until blue captures that outpost.",
  already = "That factory is already marked.",
  alreadyOutpost = "That outpost is already marked.",
  miss = "No factory or outpost there.",
  bad = "Send one MGRS grid or one latitude and longitude.",
  wait = "Wait before the next grid.",
}

local function replyText(kind, site)
  if kind == "hit" and site and site.kind == "outpost" then return REPLIES.hitOutpost end
  if kind == "already" and site and site.kind == "outpost" then return REPLIES.alreadyOutpost end
  return REPLIES[kind]
end
local LOG_KIND = { hit = "hit", already = "hit", miss = "miss", bad = "miss", wait = "cooldown" }

local function zoneLetter(c)
  c = c:upper()
  if c:match("^[C-HJ-NP-X]$") then return c end
  return nil
end

local function digraphOk(s)
  s = s:upper()
  if s:match("^[A-HJ-NP-Z][A-HJ-NP-Z]$") then return s end
  return nil
end

-- 3, 4, or 5 digits are 100 m, 10 m, and 1 m. The number handed to MGRStoLL is meters.
local function meters(digits)
  local n = #digits
  if n < 3 or n > 5 or not digits:match("^%d+$") then return nil end
  local v = tonumber(digits)
  if n == 3 then return v * 100 end
  if n == 4 then return v * 10 end
  return v
end

local function cover(used, a, b)
  for i = a, b do if used[i] then return false end end
  for i = a, b do used[i] = true end
  return true
end

-- One grid, or nil when the text has none or more than one. Extra words around a single grid stay.
function intel.parseGrid(text)
  if type(text) ~= "string" or text == "" then return nil end
  local found, used = {}, {}
  local function add(a, b, item)
    if cover(used, a, b) then found[#found + 1] = item end
  end

  local i = 1
  while true do
    local s, e, zn, zl, dg, d1, d2 = text:find("(%d%d)%s*([A-Za-z])%s*([A-Za-z][A-Za-z])%s*(%d+)%s*(%d*)", i)
    if not s then break end
    local east, north
    if d2 ~= "" and #d1 == #d2 then east, north = meters(d1), meters(d2)
    elseif d2 == "" and (#d1 == 6 or #d1 == 8 or #d1 == 10) then
      local h = #d1 / 2
      east, north = meters(d1:sub(1, h)), meters(d1:sub(h + 1))
    end
    local letter, digraph = zoneLetter(zl), digraphOk(dg)
    local prev = s > 1 and text:sub(s - 1, s - 1) or ""
    local nxt = text:sub(e + 1, e + 1)
    if east and north and letter and digraph and not prev:match("%d") and not nxt:match("%d") then
      add(s, e, { kind = "mgrs", zone = zn .. letter, digraph = digraph, easting = east, northing = north })
      i = e + 1
    else
      i = s + 1
    end
  end

  i = 1
  while true do
    local s, e, dg, d1, d2 = text:find("([A-Za-z][A-Za-z])%s+(%d%d%d%d?%d?)%s+(%d%d%d%d?%d?)", i)
    if not s then break end
    local digraph = digraphOk(dg)
    local prev = s > 1 and text:sub(s - 1, s - 1) or ""
    local nxt = text:sub(e + 1, e + 1)
    if digraph and #d1 == #d2 and not prev:match("[%w]") and not nxt:match("%d") then
      add(s, e, { kind = "mgrs", digraph = digraph, easting = meters(d1), northing = meters(d2) })
      i = e + 1
    else
      i = s + 1
    end
  end

  i = 1
  while true do
    local s, e, ns, latDeg, latMin, ew, lonDeg, lonMin =
      text:find("([NnSs])%s+(%d%d?)%s+(%d+%.%d+)%s+([EeWw])%s+(%d%d?%d?)%s+(%d+%.%d+)", i)
    if not s then break end
    local latD, lonD = tonumber(latDeg), tonumber(lonDeg)
    local latM, lonM = tonumber(latMin), tonumber(lonMin)
    if latD and lonD and latM and lonM and latD <= 90 and lonD <= 180 and latM < 60 and lonM < 60 then
      local lat = latD + latM / 60
      local lon = lonD + lonM / 60
      if ns:upper() == "S" then lat = -lat end
      if ew:upper() == "W" then lon = -lon end
      add(s, e, { kind = "ll", lat = lat, lon = lon })
      i = e + 1
    else
      i = s + 1
    end
  end

  i = 1
  while true do
    local s, e, lat, lon = text:find("(-?%d+%.%d+)%s*,?%s*(-?%d+%.%d+)", i)
    if not s then break end
    local prev = s > 1 and text:sub(s - 1, s - 1) or ""
    local nxt = text:sub(e + 1, e + 1)
    local la, lo = tonumber(lat), tonumber(lon)
    if la and lo and not prev:match("[%d%.]") and not nxt:match("[%d%.]") and math.abs(la) <= 90 and math.abs(lo) <= 180 then
      add(s, e, { kind = "ll", lat = la, lon = lo })
      i = e + 1
    else
      i = s + 1
    end
  end

  if #found ~= 1 then return nil end
  return found[1]
end

-- A grid with no zone is tried as 37S, then 36S. The first one that lands on the map is kept.
function intel.pointOf(parsed)
  if parsed.kind == "ll" then return CTD.dcs.pointFromLatLon(parsed.lat, parsed.lon) end
  if parsed.zone then return CTD.dcs.pointFromMGRS(parsed.zone, parsed.digraph, parsed.easting, parsed.northing) end
  local first = CTD.dcs.pointFromMGRS("37S", parsed.digraph, parsed.easting, parsed.northing)
  if first then return first end
  return CTD.dcs.pointFromMGRS("36S", parsed.digraph, parsed.easting, parsed.northing)
end

function intel.judge(entry)
  local user = type(entry.user) == "string" and entry.user or ""
  local now = CTD.dcs.now()
  intel.guessAt = intel.guessAt or {}
  if user ~= "" and intel.guessAt[user] and now - intel.guessAt[user] < cfg().guessCooldown then return "wait" end
  if user ~= "" then intel.guessAt[user] = now end
  local parsed = intel.parseGrid(entry.text or "")
  if not parsed then return "bad" end
  local point = intel.pointOf(parsed)
  if not point then return "miss" end
  local best, bestDist
  for _, site in ipairs(intel.sites()) do
    local live = not site.gone or intel.exactSaved()[site.name] ~= nil
    if (site.kind == "factory" or site.kind == "outpost") and live and not site.captured then
      local d = util.distance(point, site.point)
      if d <= cfg().guessRadius and (not bestDist or d < bestDist) then best, bestDist = site, d end
    end
  end
  if not best then return "miss" end
  if intel.exactSaved()[best.name] then return "already", best end
  intel.pinpoint(best, "Discord intel")
  return "hit", best
end

local function inboxLines(raw)
  local lines = {}
  if type(raw) ~= "string" or raw == "" then return lines end
  for line in (raw .. "\n"):gmatch("([^\r\n]*)\r?\n") do
    if line ~= "" then lines[#lines + 1] = line end
  end
  return lines
end

-- Read the Discord inbox. A missing file means the bot is not running, which is normal.
function intel.readInbox()
  local path = CTD.persistence.path("intel_inbox.jsonl")
  if not path or not CTD.dcs.readFile then return end
  local raw = CTD.dcs.readFile(path)
  if not raw or raw == "" then return end
  local handled, drop, replies = {}, {}, {}
  for _, line in ipairs(inboxLines(raw)) do
    local entry = util.fromJSON(line)
    if type(entry) == "table" and type(entry.id) == "string" and entry.id ~= "" then
      local kind, site = intel.judge(entry)
      handled[entry.id] = true
      replies[#replies + 1] = util.toJSON({ id = entry.id, text = replyText(kind, site) })
      util.log("intel: guess %s %s", entry.id, LOG_KIND[kind])
    else
      drop[line] = true
    end
  end
  if not next(handled) and not next(drop) then return end
  local keep = {}
  for _, line in ipairs(inboxLines(CTD.dcs.readFile(path))) do
    local entry = util.fromJSON(line)
    local id = type(entry) == "table" and entry.id
    if not drop[line] and not (id and handled[id]) then keep[#keep + 1] = line end
  end
  local body = #keep > 0 and (table.concat(keep, "\n") .. "\n") or ""
  CTD.dcs.writeFile(path, body)
  if #replies == 0 then return end
  local replyPath = CTD.persistence.path("intel_replies.jsonl")
  local prev = CTD.dcs.readFile(replyPath) or ""
  if prev ~= "" and prev:sub(-1) ~= "\n" then prev = prev .. "\n" end
  CTD.dcs.writeFile(replyPath, prev .. table.concat(replies, "\n") .. "\n")
end

function intel.tick()
  local saved = intel.saved()
  local exact = intel.exactSaved()
  local statics, blue
  for _, site in ipairs(intel.sites()) do
    local rec = saved[site.name]
    if site.kind ~= "factory" and site.kind ~= "outpost" then exact[site.name] = nil end
    -- A factory or outpost keeps its ring and its square through a destroyed building, a red
    -- rebuild, and a restart. Blue capture clears both. A cleared roadblock or SA-5 counts as captured.
    if site.captured then
      if drawn[site.name] then CTD.dcs.removeDrawing("intel-" .. site.name) end
      if drawnExact[site.name] then CTD.dcs.removeDrawing("intel-exact-" .. site.name) end
      drawn[site.name], saved[site.name] = nil, nil
      drawnExact[site.name], exact[site.name] = nil, nil
    else
      if rec and not drawn[site.name] then
        intel.draw(site, rec)
        drawn[site.name] = true
      end
      if exact[site.name] and not drawnExact[site.name] then
        intel.drawExact(site, exact[site.name])
        drawnExact[site.name] = true
      end
    end
    if not site.gone then
      if not rec and not exact[site.name] then
        if not statics then
          statics = {}
          for _, s in ipairs(CTD.dcs.staticObjects()) do
            if s.side == "red" then statics[#statics + 1] = s end
          end
          blue = CTD.dcs.groundUnitsInRadius("blue", nil, nil)
        end
        if intel.spotted(site, statics, blue) then intel.locate(site) end
      end
    end
  end
end

function intel.report()
  local sites, located = 0, 0
  for _, site in ipairs(intel.sites()) do
    sites = sites + 1
    if intel.saved()[site.name] then located = located + 1 end
  end
  util.log("intel: watching %d factories, outposts, roadblocks, and SA-5 sites, %d already located", sites, located)
end

-- A failure here must not stop the rest of the campaign from starting.
function intel.start()
  drawn, drawnExact, intel.guessAt = {}, {}, {}
  local ok, err = pcall(function()
    intel.tick()
    intel.report()
    intel.readInbox()
  end)
  if not ok then util.log("intel: first check failed: %s", tostring(err)) end
  CTD.every(cfg().interval, intel.tick, cfg().interval)
  CTD.every(cfg().guessInterval, intel.readInbox, cfg().guessInterval)
end

return intel
