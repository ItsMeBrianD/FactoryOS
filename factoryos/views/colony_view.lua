-- views/colony_view.lua
-- Monitor "Colony" page (MineColonies, services/colony.lua): requests against
-- factory stock, construction and what it still needs, citizens in trouble,
-- and a red bar during a raid. Read-only.
--
--   ColonyView.new({ colony = fn -> services/colony.lua instance | nil })

local colonyRows = require("ui.colony_rows")
local util = require("core.util")

local ColonyView = {}
ColonyView.__index = ColonyView

function ColonyView.new(opts)
  return setmetatable({ colony = opts.colony, page = 1 }, ColonyView)
end

function ColonyView:draw(s)
  local t = s.theme
  s:header("FactoryOS", "Colony")
  local service = self.colony and self.colony()
  local rows = colonyRows.build(service and service:info())
  local top, bottom = s:body()
  if #rows == 0 then
    s:pair(top, { "Waiting for the Colony Integrator...", "Waiting..." }, t.muted)
    return
  end
  local perPage = math.max(1, bottom - top + 1)
  local pages = math.ceil(#rows / perPage)
  self.page = math.max(1, math.min(self.page, pages))
  local first = (self.page - 1) * perPage
  for i = 1, perPage do
    local row = rows[first + i]
    if not row then break end
    local y = top + i - 1
    local colour = colonyRows.colour(t, row.level)
    if row.header then
      s:fill(1, y, s.w, 1, t.headerBg)
      s:pair(y, row.left, t.accent, row.right, row.level and colour or t.muted, t.headerBg, { keep = "left" })
    elseif row.right == "" then
      if row.level == "bad" then
        s:fill(1, y, s.w, 1, t.down)
        s:text(2, y, util.truncate(row.left, s.w - 2), colors.white, t.down)
      else
        s:text(2, y, util.truncate(row.left, s.w - 2), colour)
      end
    else
      -- Always keep the answer on the right; cut the name instead.
      local text = s.w < 24 and row.rightShort or row.right
      local right = util.truncate(text, math.floor(s.w / 2))
      local room = s.w - 3 - #right
      s:text(2, y, util.fit({ row.left, row.short or row.left }, room), t.fg)
      s:textRight(s.w - 1, y, right, colour)
    end
  end
  s:pager({ prev = "colony:prev", next = "colony:next", page = self.page, pages = pages, hideSingle = true })
end

function ColonyView:touch(id)
  if id == "colony:prev" then self.page = self.page - 1 return true end
  if id == "colony:next" then self.page = self.page + 1 return true end
  return false
end

return ColonyView
