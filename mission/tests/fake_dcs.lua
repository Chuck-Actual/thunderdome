-- In-memory stand-in for CTD.dcs so campaign logic can be tested outside DCS.
local util = CTD.util

local fake = {}

function fake.new()
  local w = {
    t = 0, wall = 1700000000,
    zones = {}, statics = {}, groups = {}, units = {}, players = {}, airbases = {},
    messages = {}, unitMessages = {}, drawings = {}, files = {}, notifications = {}, smokes = {},
    illuminations = {}, destroyedUnits = {}, destroyedWeapons = {}, farpsSpawned = {}, mashesSpawned = {},
    outpostsSpawned = {},
    jtacAdded = {}, jtacRemoved = {}, jtacOnGround = {},
    jobs = {}, spawnCount = 0, missingTemplates = {},
  }
  local dcs = {}

  function dcs.now() return w.t end
  function dcs.absTime() return 8 * 3600 + w.t end
  function dcs.wallclock() return w.wall end
  function dcs.filesEnabled() return true end
  function dcs.theatre() return "Syria" end
  function dcs.schedule(fn, delay) table.insert(w.jobs, { at = w.t + delay, fn = fn }) end
  function dcs.installEventHandler() end
  function dcs.saveDir() return "save" end
  function dcs.savePath(file) return "save/" .. file end
  function dcs.readFile(path) return w.files[path] end
  function dcs.writeFile(path, s) w.files[path] = s return true end
  function dcs.notify(kind, data) table.insert(w.notifications, { kind = kind, data = data }) end

  function dcs.zonesWithPrefix(prefix)
    local out = {}
    for _, z in ipairs(w.zones) do
      if util.startsWith(z.name, prefix) then table.insert(out, z) end
    end
    return out
  end
  function dcs.zoneExists(name)
    for _, z in ipairs(w.zones) do if z.name == name then return true end end
    return false
  end
  function dcs.nearestZone(prefix, point)
    local best, bd
    for _, z in ipairs(dcs.zonesWithPrefix(prefix)) do
      local d = util.distance(z.point, point)
      if not bd or d < bd then best, bd = z, d end
    end
    return best
  end

  function dcs.staticObjects()
    local out = {}
    for name, s in pairs(w.statics) do
      if s.alive then
        table.insert(out, {
          name = name,
          typeName = s.typeName or "",
          display = s.display or "",
          side = s.side,
          x = s.point.x,
          y = s.point.y,
        })
      end
    end
    return out
  end
  function dcs.staticsInZone(zone, side)
    local out = {}
    for name, s in pairs(w.statics) do
      if s.side == side and util.distance(s.point, zone.point) <= (zone.radius > 0 and zone.radius or 500) then
        table.insert(out, { name = name, country = 0, data = {} })
      end
    end
    table.sort(out, function(a, b) return a.name < b.name end)
    return out
  end
  function dcs.isStaticAlive(name) return w.statics[name] ~= nil and w.statics[name].alive end
  function dcs.respawnStatic(info) w.statics[info.name].alive = true end
  function dcs.destroyStatic(name) if w.statics[name] then w.statics[name].alive = false end end
  function dcs.spawnGround(name, typeName, point, side)
    w.groups[name] = { template = typeName, alias = name, pos = util.toVec2(point), alive = 1, side = side or "red", kind = "ground" }
    return name
  end
  function dcs.unitExists(name)
    local g = w.groups[name]
    return g ~= nil and (g.alive or 0) > 0
  end
  function dcs.groupNamesWithPrefix(prefix)
    local out = {}
    for name, g in pairs(w.groups) do
      if type(name) == "string" and name:sub(1, #prefix) == prefix and (g.alive or 0) > 0 then out[#out + 1] = name end
    end
    return out
  end
  function dcs.spawnStatic(name, typeName, point)
    local vec = util.toVec2(point)
    w.statics[name] = { side = "red", point = vec, alive = true, type = typeName }
    return { name = name, country = 0, data = { type = typeName, name = name, x = vec.x, y = vec.y, heading = 0 } }
  end

  local function unitsOf(side, point, radius, groundOnly)
    local out = {}
    for _, u in ipairs(w.units) do
      if u.side == side and u.alive ~= false and (not groundOnly or u.ground)
        and (not point or util.distance(u.pos, point) <= radius) then
        table.insert(out, { name = u.name, typeName = u.typeName or "Unit", pos = u.pos, isAA = u.isAA })
      end
    end
    for name, g in pairs(w.groups) do
      if g.side == side and g.alive > 0 and g.kind ~= "prisoner" and (not groundOnly or g.kind == nil or g.kind == "ground")
        and (not point or util.distance(g.pos, point) <= radius) then
        table.insert(out, { name = name .. "-1", typeName = g.template, pos = g.pos, isAA = false })
      end
    end
    return out
  end
  function dcs.groundUnitsInRadius(side, point, radius) return unitsOf(side, point, radius, true) end
  function dcs.unitsInRadius(side, point, radius) return unitsOf(side, point, radius, false) end

  function dcs.spawnGroup(template, point, alias, headingDeg)
    if w.missingTemplates[template] then return nil end
    w.spawnCount = w.spawnCount + 1
    local name = string.format("%s#%03d", alias, w.spawnCount)
    local side = template:find("RED") and "red" or (template:find("TRUCK") and "neutral" or "blue")
    w.groups[name] = { template = template, alias = alias, pos = util.toVec2(point), heading = headingDeg, alive = 4, side = side, kind = "ground" }
    return name
  end
  function dcs.spawnBattery(alias, units)
    w.spawnCount = w.spawnCount + 1
    local name = string.format("%s#%03d", alias, w.spawnCount)
    local placed = {}
    for i, src in ipairs(units or {}) do
      placed[i] = {
        name = string.format("%s-%02d", name, i),
        type = src.type,
        point = util.toVec2(src.point),
        heading = src.heading,
        skill = src.skill,
        alive = true,
        ammo = src.ammo ~= nil and src.ammo or (src.type == "S-200_Launcher" and 1 or nil),
      }
    end
    w.groups[name] = {
      alias = alias, template = placed[1] and placed[1].type, pos = util.toVec2(units[1].point),
      heading = units[1].heading, alive = #placed, side = "red", kind = "ground", units = placed,
    }
    return name
  end
  function dcs.redGround()
    local out = {}
    for gname, g in pairs(w.groups) do
      if g.side == "red" and (g.kind == nil or g.kind == "ground") and (g.alive or 0) > 0 and g.units then
        local living = {}
        for _, u in ipairs(g.units) do
          if u.alive then living[#living + 1] = u end
        end
        for _, u in ipairs(living) do
          -- A test sets rounds per weapon, or a single ammo number for one weapon. Spent weapons drop out.
          local rounds = nil
          if type(u.rounds) == "table" then
            rounds = {}
            for k, v in pairs(u.rounds) do if v > 0 then rounds[k] = v end end
          elseif type(u.ammo) == "number" then
            rounds = u.ammo > 0 and { main = u.ammo } or {}
          end
          out[#out + 1] = {
            name = u.name, group = gname, type = u.type, point = u.point, heading = u.heading, rounds = rounds,
          }
        end
      end
    end
    return out
  end
  function dcs.groupUnits(name)
    local g = w.groups[name]
    if not g or not g.units then return {} end
    local out = {}
    for _, u in ipairs(g.units) do
      if u.alive then
        out[#out + 1] = { name = u.name, type = u.type, point = u.point, heading = u.heading, ammo = u.ammo }
      end
    end
    return out
  end
  function dcs.routeGroup(name, point) if w.groups[name] then w.groups[name].routedTo = util.toVec2(point); w.groups[name].held = false end end
  function dcs.holdGroup(name) if w.groups[name] then w.groups[name].held = true end end
  function dcs.groupAliveCount(name) return w.groups[name] and w.groups[name].alive or 0 end
  function dcs.groupPosition(name) return w.groups[name] and w.groups[name].pos end
  function dcs.groupLanded(name) return w.groups[name] and w.groups[name].landed or false end
  function dcs.destroyGroup(name)
    local g = w.groups[name]
    if not g then return end
    g.alive = 0
    for _, u in ipairs(g.units or {}) do u.alive = false end
  end
  function dcs.removeObject(name)
    dcs.destroyStatic(name)
    dcs.destroyGroup(name)
    dcs.destroyUnit(name)
    local hash = type(name) == "string" and string.find(name, "#", 1, true)
    if hash and hash > 1 then dcs.destroyGroup(name:sub(1, hash - 1)) end
  end
  function dcs.destroyUnit(name)
    table.insert(w.destroyedUnits, name)
    for _, u in ipairs(w.units) do if u.name == name then u.alive = false end end
  end
  function dcs.destroyWeapon(weapon) table.insert(w.destroyedWeapons, weapon) end

  local function spawnAir(template, from, alias, kind)
    local name = dcs.spawnGroup(template, from, alias)
    if name then w.groups[name].kind = kind; w.groups[name].side = "red" end
    return name
  end
  function dcs.spawnHeloLanding(template, from, to, alias)
    local n = spawnAir(template, from, alias, "halo")
    if n then w.groups[n].routedTo = util.toVec2(to) end
    return n
  end
  function dcs.spawnHeloHot(template, from, to, alias)
    local n = spawnAir(template, from, alias, "halo")
    if n then
      w.groups[n].routedTo = util.toVec2(to)
      w.groups[n].hot = true
      w.groups[n].pos = util.toVec2(from)
    end
    return n
  end
  function dcs.spawnRedFarp(site)
    if type(site) ~= "table" or type(site.name) ~= "string" then return nil end
    w.statics[site.name] = { side = "red", point = util.toVec2(site.point), alive = true, typeName = "FARP" }
    return site.name
  end
  function dcs.spawnAttackHelo(template, from, target, alias) return spawnAir(template, from, alias, "havoc") end
  function dcs.spawnInterceptor(template, from, target, alias) return spawnAir(template, from, alias, "fighter") end

  function dcs.players() return w.players end
  function dcs.redAircraft()
    local out = {}
    for _, g in pairs(w.groups) do
      if g.alive > 0 and (g.kind == "havoc" or g.kind == "halo" or g.kind == "fighter") then
        table.insert(out, { kind = g.kind, typeName = g.template, pos = g.pos, heading = 0 })
      end
    end
    return out
  end
  function dcs.airbases() return w.airbases end
  -- DCS lists a FARP pad as an airbase; w.airbasePads stands in for pads that the static list leaves out.
  w.airbasePads = {}
  function dcs.helipads()
    local out = {}
    for name, pad in pairs(w.airbasePads) do
      if pad.alive ~= false then
        out[#out + 1] = { name = name, x = pad.point.x, y = pad.point.y, side = pad.side or "blue", typeName = "FARP" }
      end
    end
    return out
  end
  w.silenced = {}
  function dcs.silenceFarp(name)
    w.silenced[name] = true
    if w.airbasePads[name] then w.airbasePads[name].side = "neutral" end
    dcs.destroyStatic(name)
  end
  function dcs.padExists(name)
    local static = w.statics[name]
    if static and static.alive then return true end
    return w.airbasePads[name] ~= nil and w.airbasePads[name].alive ~= false
  end
  -- Paved ground is a list of rectangles { x1, y1, x2, y2 }. A field is { bases, runways, parking }.
  w.paved = {}
  w.field = { bases = {}, runways = {}, parking = {} }
  w.objects = {}
  function dcs.isPaved(point)
    local p = util.toVec2(point)
    for _, r in ipairs(w.paved) do
      if p.x >= r[1] and p.x <= r[3] and p.y >= r[2] and p.y <= r[4] then return true end
    end
    return false
  end
  function dcs.airfieldLayout(point, reach)
    local out = { bases = {}, runways = w.field.runways, parking = w.field.parking }
    for _, b in ipairs(w.field.bases) do
      if util.distance(b.point, point) <= reach then out.bases[#out.bases + 1] = b end
    end
    return out
  end
  function dcs.objectNear(point, radius)
    for _, o in ipairs(w.objects) do if util.distance(o, point) <= radius then return true end end
    return false
  end
  function dcs.groundRise() return 0 end
  function dcs.lineOfSight(a, b) return w.lineOfSight(a, b) end
  function w.lineOfSight() return true end
  function dcs.terrainHeight() return 0 end
  function dcs.toLatLon(p) return 35 + p.x / 111000, 36 + p.y / 91000 end
  function dcs.marks() return {} end

  function dcs.smoke(point, color) table.insert(w.smokes, { point = point, color = color }) end
  function dcs.bigSmoke(point) table.insert(w.smokes, { point = point, color = "black" }) end
  function dcs.illumination(point) table.insert(w.illuminations, point) end
  function dcs.drawIntelRing(id, side, point, radius, text)
    w.drawings[id] = { kind = "intel", side = side, point = point, radius = radius, text = text }
  end
  function dcs.drawIntelSquare(id, side, point, half, text)
    w.drawings[id] = { kind = "intelSquare", side = side, point = util.toVec2(point), half = half, text = text }
  end
  function dcs.mgrsFull(p) return string.format("37S BV %05d %05d", math.floor(p.x) % 100000, math.floor(p.y) % 100000) end
  w.attributes = {}
  function dcs.unitAttributes(typeName) return w.attributes[typeName] end
  function dcs.isPrisoner(name) return type(name) == "string" and name:sub(1, 13) == "CTD Prisoner " end
  function dcs.notCombatant(name) return dcs.isPrisoner(name) end
  -- The real one replaces the group with its living units, which DCS loads full.
  w.refills = {}
  function dcs.respawnInPlace(name)
    local g = w.groups[name]
    if not g or (g.alive or 0) <= 0 then return false end
    w.refills[name] = (w.refills[name] or 0) + 1
    for _, u in ipairs(g.units or {}) do
      if u.alive then
        if u.full then
          u.rounds = {}
          for k, v in pairs(u.full) do u.rounds[k] = v end
        end
        if u.type == "S-200_Launcher" then u.ammo = 1 end
      end
    end
    return true
  end
  function dcs.weaponInFlight(weapon) return type(weapon) == "table" and weapon.flying == true end
  w.prisonersSpawned = {}
  function dcs.spawnPrisoners(name, typeName, point, count)
    w.groups[name] = { template = typeName, alias = name, pos = util.toVec2(point), alive = count, side = "red", kind = "prisoner" }
    table.insert(w.prisonersSpawned, name)
    return name
  end
  function dcs.spawnDocuments(name, point)
    w.statics[name] = { side = "red", point = util.toVec2(point), alive = true, typeName = "ammo_cargo" }
    return name
  end
  function dcs.drawCircle(id, side, point, radius, line, fill, text, lineType)
    w.drawings[id] = {
      side = side, kind = "circle", point = point, radius = radius,
      line = line, fill = fill, text = text, lineType = lineType or 1,
    }
  end
  function dcs.drawPolyline(id, side, points, color, closed)
    w.drawings[id] = { side = side, kind = "polyline", points = points, color = color, closed = closed, lineType = 2 }
  end
  function dcs.drawRect(id, side, corner, opposite, line, fill, text)
    local point = { x = (corner.x + opposite.x) / 2, y = (corner.y + opposite.y) / 2 }
    w.drawings[id] = {
      side = side, kind = "rect", corner = corner, opposite = opposite, point = point,
      edge = math.abs(opposite.x - corner.x) / 2, line = line, fill = fill, text = text,
    }
  end
  function dcs.drawLabel(id, side, point, text, fontSize, markId, color)
    local prev = w.drawings[id]
    local kept = markId or (prev and prev.markId)
    if not kept then
      dcs.nextDrawId = (dcs.nextDrawId or 70000) + 1
      kept = dcs.nextDrawId
    end
    w.drawings[id] = { side = side, point = point, text = text, fontSize = fontSize, markId = kept, color = color, kind = "label" }
  end
  function dcs.removeDrawing(id) w.drawings[id] = nil end
  function dcs.message(side, text) table.insert(w.messages, { side = side, text = text }) end
  function dcs.messageToUnit(unit, text) table.insert(w.unitMessages, { unit = unit, text = text }) end
  function dcs.spawnFarp(farp) table.insert(w.farpsSpawned, farp.name) end
  function dcs.spawnFarpTent(name, point)
    local vec = util.toVec2(point)
    w.statics[name] = { alive = true, typeName = "FARP Tent", point = vec, side = "blue", x = vec.x, y = vec.y }
    w.tentsSpawned = w.tentsSpawned or {}
    table.insert(w.tentsSpawned, name)
    return true
  end
  function dcs.spawnMash(name) table.insert(w.mashesSpawned, name) end
  function dcs.ensureJtac(cfg) w.jtacConfig = cfg return { cfg = cfg } end
  function dcs.addJtac(group, name)
    table.insert(w.jtacAdded, name)
    return true
  end
  function dcs.removeJtac(group, name) table.insert(w.jtacRemoved, name) end
  function dcs.jtacGroups() return w.jtacOnGround end
  function dcs.jtacContacts() return w.jtacContacts or {} end
  function dcs.spawnOutpost(name, point)
    table.insert(w.outpostsSpawned, name)
    w.statics[name] = {
      alive = true, typeName = "outpost", display = "outpost", point = util.toVec2(point), side = "blue",
    }
  end

  -- Test helpers -----------------------------------------------------------------

  function w.advance(seconds, step)
    step = step or 1
    local target = w.t + seconds
    while w.t < target do
      w.t = math.min(target, w.t + step)
      local due = {}
      local keep = {}
      for _, job in ipairs(w.jobs) do
        if job.at <= w.t then table.insert(due, job) else table.insert(keep, job) end
      end
      w.jobs = keep
      table.sort(due, function(a, b) return a.at < b.at end)
      for _, job in ipairs(due) do
        local nextAt = job.fn()
        if nextAt then table.insert(w.jobs, { at = nextAt, fn = job.fn }) end
      end
    end
  end

  function w.lastMessage()
    local m = w.messages[#w.messages]
    return m and m.text or ""
  end

  function w.anyMessage(pattern)
    for _, m in ipairs(w.messages) do if m.text:find(pattern) then return true end end
    for _, m in ipairs(w.unitMessages) do if m.text:find(pattern) then return true end end
    return false
  end

  function w.addUnit(side, pos, opts)
    opts = opts or {}
    local u = { name = opts.name or ("u" .. (#w.units + 1)), side = side, pos = pos, ground = opts.ground ~= false, isAA = opts.isAA, typeName = opts.typeName }
    table.insert(w.units, u)
    return u
  end

  w.dcs = dcs
  return w
end

return fake
