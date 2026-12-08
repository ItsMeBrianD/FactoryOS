-- views/pocket_net.lua
-- Pocket "Net" page: this pocket's link, speaker and version, and
-- the main computer's devices, speaker, alerts and version (system.info op,
-- see core/protocol.lua). Mute buttons work on either computer's speaker.

local util = require("core.util")

local NetTab = {}
NetTab.__index = NetTab

NetTab.title = "Info"

local POLL_SECONDS = 5

function NetTab.new(ctx)
  return setmetatable({ ctx = ctx, info = nil, infoAt = nil, pending = false }, NetTab)
end

--- Ask the main computer for its status (at most every POLL_SECONDS).
function NetTab:poll(force)
  local c = self.ctx.client
  if c.state ~= "online" or self.pending or not c:supports("system.info") then return end
  if not force and self.infoAt and os.clock() - self.infoAt < POLL_SECONDS then return end
  self.pending = true
  c:request("system.info", {}, function(ok, data)
    self.pending = false
    self.infoAt = os.clock()
    if ok and type(data) == "table" then self.info = data end
    self.ctx.invalidate()
  end)
end

function NetTab:onData() end

local STATE_TEXT = { online = "Online", searching = "Searching...", offline = "Offline" }

-- State first so it survives truncation next to the mute button.
local function speakerText(name, muted)
  if not name then return "none" end
  return (muted and "muted " or "on ") .. name
end

function NetTab:draw(s, top, height)
  self:poll()
  local t = s.theme
  local c = self.ctx.client
  local bottom = top + height - 2   -- last row is the button bar
  local y = top

  local function heading(text, version)
    if y > bottom then return end
    s:fill(1, y, s.w, 1, t.headerBg)
    s:text(1, y, text, t.accent, t.headerBg)
    if version then
      local v = util.truncate("v" .. version, s.w - #text - 2)
      s:text(s.w - #v + 1, y, v, t.headerFg, t.headerBg)
    end
    y = y + 1
  end

  -- `button` = { id, label } drawn at the right edge of the row
  local function line(label, value, colour, button)
    if y > bottom then return end
    local room = s.w - 10
    if button then room = room - #button[2] - 3 end
    s:text(2, y, util.padRight(label, 8), t.muted)
    s:text(10, y, util.truncate(tostring(value), room), colour or t.fg)
    if button then s:button(button[1], s.w - #button[2] - 1, y, button[2]) end
    y = y + 1
  end

  -- This pocket
  local version = self.ctx.version and self.ctx.version()
  heading("Pocket #" .. os.getComputerID(), version or "?")
  local stateColour = c.state == "online" and t.up or (c.state == "searching" and t.warn or t.down)
  local link = STATE_TEXT[c.state] or c.state
  if c.state == "online" and c.latency then
    link = link .. " " .. math.floor(c.latency * 1000 + 0.5) .. "ms"
  end
  line("Link", link, stateColour)
  line("Modem", c.modem or "none", c.modem and t.fg or t.down)
  local sound = self.ctx.sound
  if sound then
    local name = sound.speaker and sound.speaker.name
    line("Speaker", speakerText(name, sound:isMuted()),
      name and (sound:isMuted() and t.warn or t.up) or t.dim,
      name and { "info:mute:pocket", sound:isMuted() and "Unmute" or "Mute" } or nil)
  end

  -- Main computer
  local info = self.info
  if c.state ~= "online" then
    heading("Main computer")
    line("", "not connected", t.dim)
  elseif not info then
    heading("Main #" .. tostring(c.server))
    line("", c:supports("system.info") and "loading..." or "update main computer", t.dim)
  else
    heading("Main #" .. tostring(info.id or c.server), info.version or "?")
    if version and info.version and version ~= info.version then
      line("", "versions differ", t.warn)
    end
    local gh = info.github   -- main's GitHub updates (services/github.lua)
    if gh and gh.text then
      line("Updates", (gh.installed and (gh.installed:sub(1, 7) .. " ") or "") .. gh.text,
        gh.ok == false and t.warn or t.fg)
    end
    local snd = info.sound
    if snd then
      line("Speaker", speakerText(snd.speaker, snd.muted),
        snd.speaker and (snd.muted and t.warn or t.up) or t.dim,
        snd.speaker and { "info:mute:main", snd.muted and "Unmute" or "Mute" } or nil)
    end
    for _, d in ipairs(info.devices or {}) do
      line(d.label, d.text, d.ok and t.fg or t.down)
    end
    local a = info.alerts
    if a then
      local text = a.enabled == false and "off"
        or (a.total == 0 and "none set" or ("%d low of %d"):format(a.low, a.total))
      line("Alerts", text, (a.low or 0) > 0 and t.warn or t.fg)
    end
    if info.uptime then line("Uptime", util.formatAge(info.uptime)) end
  end

  local x = 2
  x = x + s:button("net:reconnect", x, top + height - 1, "Reconnect") + 1
  if info and info.sound and info.sound.speaker then
    s:button("info:test", x, top + height - 1, "Test main")
  end
end

function NetTab:status()
  local c = self.ctx.client
  if c.state ~= "online" then
    return c.modem and "Looking for main computer" or "No wireless modem!", "warn"
  end
  return nil
end

function NetTab:touch(id)
  local ctx = self.ctx
  if id == "net:reconnect" then
    ctx.reconnect()
    return true
  elseif id == "info:mute:pocket" and ctx.sound then
    ctx.sound:setMuted(not ctx.sound:isMuted())
    return true
  elseif id == "info:mute:main" and self.info and self.info.sound then
    ctx.client:request("sound.mute", { muted = not self.info.sound.muted }, function(ok, data)
      if ok and type(data) == "table" then
        self.info.sound = data
        ctx.toast(data.muted and "Main speaker muted" or "Main speaker on", "info", 2)
      else
        ctx.toast("Mute failed: " .. tostring(data), "error")
      end
      self:poll(true)
    end)
    return true
  elseif id == "info:test" then
    ctx.client:request("sound.test", {}, function(ok, data)
      if not (ok and data and data.played) then ctx.toast("Main speaker didn't play", "warn") end
    end)
    ctx.toast("Playing test tune on main", "info", 2)
    return true
  end
  return false
end

function NetTab:capturesText() return false end
function NetTab:char() return false end
function NetTab:key(code)
  if code == keys.enter then
    self.ctx.reconnect()
    return true
  end
  return false
end

return NetTab
