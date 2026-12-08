-- views/pocket_runlist.lua
-- Pocket "Runs" page: every send the send bar would show (views/pocket_runs.lua:
-- queued, sending, done and failed action runs and orders), one per row with
-- its progress on the right. Tap a row (or Up/Down) for its full text on the
-- status line. Tapping the send bar on any page opens this page.

local util = require("core.util")
local List = require("ui.list")
local Runs = require("views.pocket_runs")

local RunList = {}
RunList.__index = RunList

function RunList.new(ctx)
  return setmetatable({ ctx = ctx, list = List.new({ id = "rl" }) }, RunList)
end

function RunList:rebuild()
  local rows = {}
  for i, r in ipairs(self.ctx.runs:visible()) do
    rows[#rows + 1] = { key = r.id or ("t" .. tostring(r.token or i)), run = r }
  end
  self.list:setRows(rows)
end

--- The send bar would repeat this page's rows: hide it here.
function RunList:hidesRunBar() return true end

function RunList:subtitle()
  local n = #self.list.rows
  return n > 0 and tostring(n) or nil
end

--- Right-hand progress: "320/640", "128", "ok", "fail", "wait", "send".
local function progress(r)
  if r.state == "sending" and (r.sent or 0) > 0 and (r.left or 0) > 0 then
    return util.formatCount(r.sent - r.left) .. "/" .. util.formatCount(r.sent)
  end
  if r.state == "done" then return (r.sent or 0) > 0 and util.formatCount(r.sent) or "ok" end
  if r.state == "failed" then return "fail" end
  if r.state == "queued" then return "wait" end
  return "send"
end

function RunList:draw(s, top, height)
  self:rebuild()
  local t = s.theme
  if #self.list.rows == 0 then
    s:textCenter(top + 1, "Nothing sending", t.muted)
    s:textCenter(top + 2, "Run an action or order", t.dim)
    return
  end
  self.list:draw(s, 1, top, s.w, height, function(s2, row, x, y, w, selected)
    local r = row.run
    local bg = selected and t.selectedBg or t.bg
    local fg = selected and t.selectedFg or t.fg
    local colour = selected and fg or (t[Runs.COLOUR[r.state]] or t.fg)
    local right = progress(r)
    s2:fill(x, y, w, 1, bg)
    s2:text(x, y, Runs.MARK[r.state] or " ", colour, bg)
    local name = r.label or util.prettyName(r.item or "?")
    s2:text(x + 2, y, util.truncate(name, w - #right - 3), fg, bg)
    s2:text(x + w - #right, y, right, colour, bg)
  end)
end

function RunList:status()
  local row = self.list:selectedRow()
  if row then return row.run.text or row.run.label, Runs.LEVEL[row.run.state] end
  return nil
end

function RunList:touch(id)
  local index = self.list:touch(id)
  if not index then return false end
  self.list:select(index)
  return true
end

function RunList:capturesText() return false end
function RunList:char() return false end
function RunList:key(code) return self.list:key(code) end

return RunList
