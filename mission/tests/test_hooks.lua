-- The server hook runs outside the mission. These stubs stand in for DCS, net, and lfs.
local function loadHook(files, mission, opts)
  opts = opts or {}
  local hook
  local state = { loaded = nil, chats = {}, toMission = {}, mission = mission, time = 0 }
  net = {
    log = function() end,
    send_chat = function(text) state.chats[#state.chats + 1] = text end,
    send_chat_to = function() end,
    load_mission = function(path) state.loaded = path end,
    dostring_in = function(_, code) state.toMission[#state.toMission + 1] = code end,
    get_player_list = function() return {} end,
  }
  DCS = {
    setUserCallbacks = function(t) hook = t end,
    getMissionFilename = function() return state.mission end,
    getModelTime = function() return state.time end,
    getRealTime = function() return 1000 + state.time end,
    isServer = function() return opts.client ~= true end,
    isMultiplayer = function() return opts.singlePlayer ~= true end,
  }
  lfs = {
    attributes = function(path) return files[path] and { modification = files[path] } or nil end,
    currentdir = function() return "C:\\DCS" end,
    writedir = function() return "C:\\Saved\\" end,
    mkdir = function() end,
  }
  local realOpen = REAL_IO_OPEN or io.open
  REAL_IO_OPEN = realOpen
  -- Paths like C:\\Saved stay off the disk for every hook callback, not only while the file loads.
  io.open = function(path, mode)
    if type(path) == "string" and path:match("^%a:") then
      state.writes = state.writes or {}
      state.writes[#state.writes + 1] = path
      return nil
    end
    return realOpen(path, mode)
  end
  dofile("../server/Hooks/ctd_hooks.lua")
  return hook, state
end

local DIR = "C:\\Saved\\Missions"
local A, B = DIR .. "\\td_syria_a.miz", DIR .. "\\td_syria_b.miz"
local MANUAL = DIR .. "\\td_syria_start.miz"

T.test("hosting campaign A writes B, and hosting B writes A", function()
  local hook = loadHook({ [A] = 100, [B] = 50 }, A)
  T.eq(hook.slotTarget(A), B)
  T.eq(hook.slotTarget(B), A)
end)

T.test("hosting td_syria_start.miz writes the older campaign slot", function()
  local hook = loadHook({ [MANUAL] = 1, [A] = 100, [B] = 50 }, MANUAL)
  T.eq(hook.slotTarget(MANUAL), B)
  hook = loadHook({ [MANUAL] = 1 }, MANUAL)
  T.eq(hook.slotTarget(MANUAL), A)
  hook = loadHook({ [MANUAL] = 1, [A] = 100 }, MANUAL)
  T.eq(hook.slotTarget(MANUAL), B)
end)

T.test("hosting the older campaign slot switches to the newer one before the campaign loads", function()
  local hook, state = loadHook({ [A] = 100, [B] = 200 }, A)
  hook.onSimulationStart()
  hook.onSimulationFrame()
  T.eq(state.loaded, B)
  T.eq(#state.toMission, 0, "nothing is saved from the old file")
end)

T.test("hosting the newest slot, or td_syria_start.miz, does not switch", function()
  local hook, state = loadHook({ [A] = 300, [B] = 200 }, A)
  hook.onSimulationStart()
  hook.onSimulationFrame()
  T.eq(state.loaded, nil)
  hook, state = loadHook({ [MANUAL] = 1, [A] = 300, [B] = 200 }, MANUAL)
  hook.onSimulationStart()
  hook.onSimulationFrame()
  T.eq(state.loaded, nil)
end)

T.test("a mission run from a temp copy still writes the campaign file into Saved Games Missions", function()
  local temp = "C:\\Users\\Hill\\AppData\\Local\\Temp\\DCS\\td_syria_a.miz"
  local hook = loadHook({ [temp] = 100, [A] = 100, [B] = 200 }, temp)
  T.eq(hook.campaignDir(temp), DIR)
  T.eq(hook.slotTarget(temp, hook.campaignDir(temp)), B)
  T.eq(hook.newerSlot(temp, hook.campaignDir(temp)), B, "the newer B in Missions wins over the temp copy of A")
end)

local WORLD = "C:\\Saved\\thunderdome\\world.lua"

local function exportsAfterFrame(hook, state)
  hook.onSimulationStart()
  state.time = 40
  hook.onSimulationFrame()
  return #state.toMission > 0
end

T.test("a client on someone else's server never saves or switches the campaign files", function()
  local hook, state = loadHook({ [MANUAL] = 1, [A] = 100, [B] = 200, [WORLD] = os.time() }, "C:\\Temp\\their_server.trk", { client = true })
  T.eq(hook.isClient(), true)
  T.eq(exportsAfterFrame(hook, state), false, "no save is asked of their mission")
  T.eq(state.loaded, nil, "no campaign file is loaded")
  hook.onSimulationStop()
  T.eq(#state.toMission, 1, "only the shutdown call, no export")
end)

T.test("a mission without Thunderdome leaves the campaign files alone", function()
  local other = DIR .. "\\Vietnam_Huey_Extraction.miz"
  local hook, state = loadHook({ [other] = 1, [MANUAL] = 1, [A] = 100, [B] = 200, [WORLD] = os.time() - 3600 }, other)
  T.eq(hook.worldIsFresh(), false)
  hook, state = loadHook({ [other] = 1, [WORLD] = os.time() - 3600 }, other, { singlePlayer = true })
  T.eq(hook.isClient(), false)
  T.eq(hook.worldIsFresh(), false)
end)

T.test("hosting Thunderdome still builds the next campaign file", function()
  local hook, state = loadHook({ [A] = 300, [B] = 200, [WORLD] = os.time() }, A)
  T.eq(hook.isClient(), false)
  T.eq(hook.worldIsFresh(), true)
  T.eq(exportsAfterFrame(hook, state), true, "the save is asked for before the file is built")
end)

T.test("the hook leaves hook_status.txt so the host can see it loaded", function()
  local _, state = loadHook({}, MANUAL)
  T.eq(state.writes and state.writes[1], "C:\\Saved\\Missions\\Thunderdome\\hook_status.txt")
end)
