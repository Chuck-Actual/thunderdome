CTD = CTD or {}

local util = CTD.util

-- Chat commands arrive from the server hook (server/Hooks/ctd_hooks.lua) via net.dostring_in.
local chat = {}
CTD.chat = chat

function chat.handle(playerName, text)
  local cmd = util.trim(text or ""):lower()
  if cmd == "-lives" then
    local left = CTD.lives.remaining(playerName)
    local msg = string.format("%s: %d of %d lives.", playerName, left, CTD.config.lives.max)
    if left < CTD.config.lives.max then
      msg = msg .. " Lives come back at the next mission restart, or when your pilot is rescued."
    end
    CTD.dcs.message("blue", msg, 15)
  elseif cmd == "-farps" then
    local lines = {}
    for _, farp in ipairs(CTD.logistics.farps()) do
      table.insert(lines, string.format("%s%s: %s", farp.name, farp.lc and " (LC)" or "", CTD.logistics.stockText(farp)))
    end
    CTD.dcs.message("blue", #lines > 0 and table.concat(lines, "\n") or "No FARPs yet.", 20)
  elseif cmd == "-mash" then
    local from
    if CTD.dcs.players then
      for _, player in ipairs(CTD.dcs.players()) do
        if player.name == playerName then from = player.pos break end
      end
    end
    CTD.dcs.message("blue", CTD.logistics.mashStatus(from), 15)
  elseif cmd == "-jtac" or cmd:sub(1, 6) == "-jtac " then
    local text = CTD.jtac and CTD.jtac.command and CTD.jtac.command(cmd) or "No JTAC is on the ground."
    CTD.dcs.message("blue", text, 20)
  elseif cmd == "-save" then
    CTD.persistence.save()
    CTD.dcs.message("all", "Campaign saved. The server writes td_syria_a.miz or td_syria_b.miz beside your mission. That file is the next launch and the one the Mission Editor opens.", 12)
  end
end

-- Called by the hook shortly before an automatic restart.
function CTD.shutdown()
  -- Each save runs on its own, so a live map error cannot stop CTLD and CSAR from saving.
  local steps = {
    { "campaign", function() CTD.persistence.save() end },
    { "live map", function() if CTD.livemap then CTD.livemap.export() end end },
    { "CTLD", function() if CTD.ctld and CTD.ctld.instance then CTD.ctld.instance:__Save(1) end end },
    { "CSAR", function() if CTD.csar and CTD.csar.instance then CTD.csar.instance:__Save(1) end end },
  }
  for _, step in ipairs(steps) do
    local ok, err = pcall(step[2])
    if not ok then util.log("shutdown %s save failed: %s", step[1], tostring(err)) end
  end
end

function CTD.start()
  util.log("starting %s", CTD.config.campaignName)
  -- math.randomseed is removed by DCS's MissionScripting.lua, and math.random works without it.
  if math.randomseed then math.randomseed(CTD.dcs.wallclock()) end
  if not CTD.dcs.filesEnabled() then
    util.log("io/lfs/os are sanitized: running WITHOUT saving. Edit Scripts\\MissionScripting.lua (see README).")
    CTD.dcs.message("all", "THUNDERDOME WARNING: MissionScripting.lua is not desanitized, so the campaign will NOT be saved. See README step 1.", 60)
  end
  CTD.persistence.load()
  -- The disk save in Saved Games\DCS\thunderdome is the only resume path. A DCS Save Mission
  -- also stores a copy inside the miz, and loading that copy put editor-deleted units back.
  if CTD.world and CTD.world.installOfficialSave then CTD.world.installOfficialSave() end
  if CTD.world and CTD.world.restore then CTD.world.restore() end
  CTD.events.install()

  CTD.logistics.start()
  CTD.outposts.start()
  CTD.factories.start()
  CTD.sa5.start()
  CTD.rearm.start()
  CTD.intel.start()
  CTD.prisoners.start()
  CTD.airfields.start()
  CTD.redair.start()
  CTD.paratroopers.spawn()
  CTD.lives.start()
  CTD.markers.start()
  CTD.convoy.start()
  if CTD.jtac and CTD.jtac.start then CTD.jtac.start() end
  CTD.ctld.create()
  CTD.csar.start()
  CTD.livemap.start()
  CTD.persistence.start()

  CTD.persistence.save()
  CTD.dcs.message("all", CTD.config.campaignName .. " is live. F10 > CSAR > Report on duty to hear downed pilots. A JTAC squad or Humvee lasers on its own out to 10 miles. Chat -jtac for the report. Chat: -lives, -farps, -mash", 30)
end

return CTD
