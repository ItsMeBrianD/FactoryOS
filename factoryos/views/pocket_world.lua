-- views/pocket_world.lua
-- Pocket "World" page (Advanced Peripherals on main): weather, daylight,
-- moon, and players online / near the factory (world.info op). Shown in the
-- page menu only while main has a Player or Environment Detector
-- (views/pocket_pages.lua checks the "caps" data from main).

local util = require("core.util")

local World = {}
World.__index = World

World.POLL_SECONDS = 5

function World.new(ctx)
  local self = setmetatable({ ctx = ctx, info = nil, infoAt = nil, pending = false }, World)
  return self
end

function World:poll(force)
  local c = self.ctx.client
  if not c or c.state ~= "online" or self.pending or not c:supports("world.info") then return end
  if not force and self.infoAt and os.clock() - self.infoAt < World.POLL_SECONDS then return end
  self.pending = true
  c:request("world.info", {}, function(ok, data)
    self.pending = false
    self.infoAt = os.clock()
    if ok and type(data) == "table" then self.info = data end
    self.ctx.invalidate()
  end)
end

function World:refresh(force) self:poll(force) end
function World:onShow() self:poll(true) end
function World:tick() self:poll() end

function World:draw(s, top, height)
  local t = s.theme
  local bottom = top + height - 1
  local y = top
  local function line(label, value, colour)
    if y > bottom then return end
    s:text(2, y, util.padRight(label, 8), t.muted)
    s:text(10, y, util.truncate(tostring(value), s.w - 10), colour or t.fg)
    y = y + 1
  end
  local info = self.info
  if not info then
    s:text(2, y, "Loading...", t.muted)
    return
  end
  local e = info.environment
  if type(e) == "table" then
    if e.weather then line("Weather", e.weather, e.weather == "thunder" and colors.orange or nil) end
    if e.daylight then line("Daylight", (e.daylight >= 8 and "day " or "night ") .. e.daylight) end
    if e.moon then line("Moon", e.moon) end
    if e.biome then line("Biome", e.biome) end
    y = y + 1
  end
  local p = info.players
  if type(p) ~= "table" then return end
  if p.error then line("Players", p.error, colors.orange) return end
  if y > bottom then return end
  s:fill(1, y, s.w, 1, t.headerBg)
  s:text(1, y, util.truncate(("Online %d, near %d (%db)"):format(#(p.online or {}), #(p.nearby or {}), p.range or 0), s.w),
    t.accent, t.headerBg)
  y = y + 1
  local near = {}
  for _, n in ipairs(p.nearby or {}) do near[n] = true end
  for _, name in ipairs(p.online or {}) do
    if y > bottom then return end
    s:text(2, y, util.truncate((near[name] and "* " or "  ") .. name, s.w - 2), near[name] and t.up or t.fg)
    y = y + 1
  end
end

function World:status()
  if not self.info then return "World", nil end
  local p = self.info.players
  if type(p) == "table" and p.online then return ("%d online, * = near"):format(#p.online), nil end
  return "World", nil
end

function World:touch() return false end
function World:key() return false end
function World:char() return false end
function World:capturesText() return false end

return World
