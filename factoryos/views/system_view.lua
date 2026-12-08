-- views/system_view.lua
-- Monitor "System" page: version, computer id, uptime and buildings.
-- Read-only: "Reset all data" is deliberately NOT on the monitor (anyone
-- walking past could tap it). It is only in main's terminal menu (Data,
-- services/reset.lua).
-- While a reset is pending this page says so.
--
--   view:draw(screen)
--   view:touch(id) -> false (nothing to touch)

local util = require("core.util")

local SystemView = {}
SystemView.__index = SystemView

--- opts.reset: services/reset.lua instance (optional, for "Resetting...")
--- opts.version(): string|nil; opts.nodes: services/nodes.lua (optional)
--- opts.id: computer id shown (default os.getComputerID())
--- opts.github: services/github.lua (optional, "Updates" row)
function SystemView.new(opts)
  return setmetatable({
    reset = opts.reset,
    version = opts.version,
    nodes = opts.nodes,
    github = opts.github,
    id = opts.id or (os.getComputerID and os.getComputerID()),
    title = opts.title or "FactoryOS",
  }, SystemView)
end

function SystemView:draw(s)
  local t = s.theme
  s:header(self.title, "System")
  if self.reset and self.reset:isPending() then
    local mid = math.floor(s.h / 2)
    s:centerLines(mid - 1, {
      { "Resetting all data...", "", "Main restarts in a moment." },
      { "Resetting...", "", "Restarting soon." },
      { "Resetting" },
    }, { colors.red, t.fg, t.fg })
    return
  end
  local top, bottom = s:body()
  local rows = {
    { { "Version", "Ver" }, tostring(self.version and self.version() or "?") },
    { { "Computer", "PC" }, "#" .. tostring(self.id or "?") },
    { { "Uptime", "Up" }, util.formatAge(os.clock()) },
  }
  if self.nodes then
    local total, online = self.nodes:counts()
    rows[#rows + 1] = { { "Buildings", "Bldg" },
      { ("%d known, %d online"):format(total, online), ("%d/%d online"):format(online, total) } }
  end
  if self.github then
    local text, ok = self.github:status()
    local commit = self.github:installed()
    rows[#rows + 1] = { { "Updates", "Upd" },
      { (commit and (commit:sub(1, 7) .. " ") or "") .. text, text, commit and commit:sub(1, 7) or "?" },
      ok and t.fg or colors.orange }
  end
  local y = top
  for _, row in ipairs(rows) do
    if y > bottom then break end
    s:pair(y, row[1], t.muted, row[2], row[3] or t.fg)
    y = y + 1
  end
end

function SystemView:touch() return false end

return SystemView
