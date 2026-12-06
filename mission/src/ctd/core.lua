CTD = CTD or {}

local util = CTD.util

-- Persistent campaign state. Everything under CTD.state is written to the save file.
CTD.state = CTD.state or {
  version = 1,
  factories = {},
  outposts = {},
  roadblocks = {},
  areas = {},
  farps = {},
  padStock = {},
  mashes = {},
  blueOutposts = {},
  lives = {},
  stats = { restarts = 0 },
}

-- Event bus -----------------------------------------------------------------

local events = { handlers = {} }
CTD.events = events

function events.on(id, fn)
  events.handlers[id] = events.handlers[id] or {}
  table.insert(events.handlers[id], fn)
end

function events.dispatch(event)
  local list = events.handlers[event.id]
  if not list then return end
  for _, fn in ipairs(list) do
    local ok, err = pcall(fn, event)
    if not ok then util.log("event %s handler error: %s", tostring(event.id), tostring(err)) end
  end
end

-- The adapter translates raw DCS events into plain tables with string ids ("dead", "birth", "shot", ...).
function events.install()
  CTD.dcs.installEventHandler(events.dispatch)
end

-- Repeating jobs --------------------------------------------------------------

function CTD.every(interval, fn, firstDelay)
  local function tick()
    local ok, err = pcall(fn)
    if not ok then util.log("scheduled job error: %s", tostring(err)) end
    return CTD.dcs.now() + interval
  end
  CTD.dcs.schedule(tick, firstDelay or interval)
end

function CTD.after(delay, fn)
  CTD.dcs.schedule(function()
    local ok, err = pcall(fn)
    if not ok then util.log("delayed job error: %s", tostring(err)) end
    return nil
  end, delay)
end

-- Persistence -----------------------------------------------------------------

local persistence = {}
CTD.persistence = persistence

function persistence.path(file)
  return CTD.dcs.savePath(file)
end

function persistence.load()
  local raw = CTD.dcs.readFile(persistence.path("campaign.lua"))
  if not raw then
    util.log("no campaign save found, starting a fresh campaign")
    return false
  end
  local data, err = util.deserialize(raw)
  if type(data) ~= "table" then
    util.log("campaign save unreadable (%s), starting fresh", tostring(err))
    return false
  end
  for k, v in pairs(data) do CTD.state[k] = v end
  CTD.state.stats = CTD.state.stats or { restarts = 0 }
  CTD.state.stats.restarts = (CTD.state.stats.restarts or 0) + 1
  util.log("campaign save loaded (restart #%d)", CTD.state.stats.restarts)
  return true
end

function persistence.save()
  -- Pad fuel is read first so the world save, and the mission file built from it, carry the latest tank.
  if CTD.logistics and CTD.logistics.captureStocks then CTD.logistics.captureStocks() end
  if CTD.world and CTD.world.capture then CTD.world.capture() end
  CTD.state.savedAt = CTD.dcs.wallclock()
  local ok = CTD.dcs.writeFile(persistence.path("campaign.lua"), util.serialize(CTD.state))
  if CTD.ctld and CTD.ctld.instance and CTD.ctld.instance.__Save then
    local inst = CTD.ctld.instance
    inst:__Save(1, inst.filepath, inst.filename)
  end
  if ok then util.log("campaign saved") end
  return ok
end

function persistence.start()
  CTD.every(CTD.config.saveInterval, persistence.save)
end

return CTD
