-- views/pocket_colony.lua
-- Pocket "Colony" page (MineColonies): the same rows as the monitor's Colony
-- page, from main's colony.info op. Tap a row for its details in the status
-- line. In the page menu only while main runs the "mc.colony" feature.

local colonyRows = require("ui.colony_rows")
local util = require("core.util")
local List = require("ui.list")

local Colony = {}
Colony.__index = Colony

Colony.POLL_SECONDS = 5

function Colony.new(ctx)
  return setmetatable({ ctx = ctx, list = List.new({ id = "col" }), info = nil, infoAt = nil,
    pending = false }, Colony)
end

function Colony:poll(force)
  local c = self.ctx.client
  if not c or c.state ~= "online" or self.pending or not c:supports("colony.info") then return end
  if not force and self.infoAt and os.clock() - self.infoAt < Colony.POLL_SECONDS then return end
  self.pending = true
  c:request("colony.info", {}, function(ok, data)
    self.pending = false
    self.infoAt = os.clock()
    if ok and type(data) == "table" then self:setInfo(data) end
    self.ctx.invalidate()
  end)
end

function Colony:setInfo(data)
  self.info = data
  self.list:setRows(colonyRows.build(data))
end

function Colony:refresh() self:poll(true) end
function Colony:onShow() self.shown = true; self:poll(true) end

--- Polls only once the page was opened.
function Colony:tick() if self.shown then self:poll() end end

--- Marked "!" in the page menu during a raid (once opened).
function Colony:attention()
  for _, c in ipairs(self.info and self.info.colonies or {}) do
    if (c.raid or c.attack) and not c.stale then return true end
  end
  return false
end

function Colony:draw(s, top, height)
  local t = s.theme
  if #self.list.rows == 0 then
    s:textCenter(top + 2, self.info and "No colony data yet" or "Loading...", t.muted)
    return
  end
  self.list:draw(s, 1, top, s.w, height, function(s2, row, x, y, w, selected)
    if row.header then
      s2:fill(x, y, w, 1, t.headerBg)
      s2:text(x, y, " " .. util.truncate(row.left, w - 1), t.accent, t.headerBg)
      return
    end
    local bg = selected and t.selectedBg or t.bg
    s2:fill(x, y, w, 1, bg)
    local right = util.truncate(row.right, math.floor(w / 2))
    local room = w - 1 - #right - (right ~= "" and 1 or 0)
    local colour = selected and t.selectedFg or colonyRows.colour(t, row.level)
    s2:text(x + 1, y, util.fit({ row.left, row.short or row.left }, room),
      selected and t.selectedFg or (right == "" and colour or t.fg), bg)
    s2:text(x + w - #right, y, right, colour, bg)
  end)
end

function Colony:status()
  local row = self.list:selectedRow()
  if row then
    return row.detail or (row.left .. " " .. row.right),
      row.level == "bad" and "error" or (row.level == "warn" and "warn" or "info")
  end
  local c = self.info and self.info.colonies and self.info.colonies[1]
  if not c or not c.requests then return "Colony", nil end
  local text = colonyRows.requestSummary(c)
  return text ~= "" and text or "No open requests", nil
end

function Colony:touch(id)
  local index = self.list:touch(id)
  if not index then return false end
  if self.list.selected == index then self.list.selected = nil else self.list:select(index) end
  return true
end

function Colony:key(code) return self.list:key(code) end
function Colony:char() return false end
function Colony:capturesText() return false end

return Colony
