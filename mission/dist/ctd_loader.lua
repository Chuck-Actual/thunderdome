-- Loads the Chuck's Thunderdome campaign two seconds after the mission starts.
-- The Mission Editor trigger only needs: dofile(lfs.writedir() .. [[Missions\Thunderdome\ctd_loader.lua]])
-- Test overrides live here. Delete the CTD_CONFIG_OVERRIDES block for full campaign timings.
CTD_CONFIG_OVERRIDES = {
  factory = { reinforceInterval = 120, repairFlightInterval = 300 },
  redAir = { areaCooldown = 120, fighterCooldown = 120 },
  lives = { restoreAfter = 600 },
}

local function start()
  local ok, err = pcall(function()
    dofile(lfs.writedir() .. [[Missions\Thunderdome\thunderdome.lua]])
  end)
  if not ok then
    env.error("[CTD] failed to start: " .. tostring(err))
    trigger.action.outText("THUNDERDOME FAILED TO START: " .. tostring(err), 60)
  end
end

-- timer may not exist yet while MOOSE is still loading, so wait for it.
local function waitForTimer()
  if timer and timer.scheduleFunction and timer.getTime then
    timer.scheduleFunction(start, nil, timer.getTime() + 2)
  else
    env.error("[CTD] timer unavailable, starting immediately")
    start()
  end
end

waitForTimer()
