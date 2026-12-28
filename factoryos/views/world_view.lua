-- views/world_view.lua
-- Monitor "World" page (Advanced Peripherals): players online and near the
-- factory (services/players.lua) and weather / daylight / moon where the
-- Environment Detector sits (services/environment.lua). Read-only.
--
--   WorldView.new({ players = fn -> Players|nil, environment = fn -> Environment|nil })

local util = require("core.util")

local WorldView = {}
WorldView.__index = WorldView

function WorldView.new(opts)
  return setmetatable({ players = opts.players, environment = opts.environment }, WorldView)
end

local function nearSet(snap)
  local s = {}
  for _, n in ipairs(snap.nearby or {}) do s[n] = true end
  return s
end

function WorldView:draw(s)
  local t = s.theme
  s:header("FactoryOS", "World")
  local top, bottom = s:body()
  local y = top
  local function row(left, lfg, right, rfg)
    if y > bottom then return end
    s:pair(y, left, lfg or t.muted, right or "", rfg or t.fg)
    y = y + 1
  end

  local env = self.environment and self.environment()
  local d = env and env:snapshot()
  if d then
    if d.weather then
      row({ "Weather", "Wthr" }, nil, d.weather, d.weather == "thunder" and colors.orange or t.fg)
    end
    if d.daylight then
      row({ "Daylight", "Day" }, nil, { (d.daylight >= 8 and "day " or "night ") .. d.daylight .. "/15", tostring(d.daylight) })
    end
    if d.moon then row("Moon", nil, tostring(d.moon)) end
    if d.biome then row("Biome", nil, tostring(d.biome)) end
    if y <= bottom then y = y + 1 end
  end

  local players = self.players and self.players()
  if not players then
    if not d then row("No Player or Environment Detector.") end
    return
  end
  local snap = players:snapshot()
  if snap.error then row("Players", nil, snap.error, colors.orange) return end
  row({ ("Online (%d)"):format(#snap.online), ("On %d"):format(#snap.online) }, t.accent,
    { ("near: within %d blocks"):format(snap.range), ("near %d"):format(#snap.nearby) }, t.up)
  if #snap.online == 0 then row("Nobody online.") return end
  -- Players in columns; nearby ones in green.
  local near = nearSet(snap)
  local colW = 18
  local cols = math.max(1, math.floor((s.w - 1) / colW))
  local i = 0
  for _, name in ipairs(snap.online) do
    local col = i % cols
    if col == 0 and i > 0 then y = y + 1 end
    if y > bottom then return end
    s:text(2 + col * colW, y, util.truncate((near[name] and "* " or "  ") .. name, colW - 1),
      near[name] and t.up or t.fg)
    i = i + 1
  end
end

function WorldView:touch() return false end

return WorldView
