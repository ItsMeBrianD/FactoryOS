-- views/pocket_alerts.lua
-- Pocket "Alerts" page: low-stock alerts from the main computer
-- (alerts.list op, services/alerts.lua). Firing alerts come first with how
-- many are left vs the threshold and how long they've been low; items that
-- are fine are listed below in grey. Thresholds are set on the main
-- computer (press L on its terminal).

local util = require("core.util")
local List = require("ui.list")

local AlertsTab = {}
AlertsTab.__index = AlertsTab

AlertsTab.title = "Alerts"
AlertsTab.short = "Alr"

local POLL_SECONDS = 5

function AlertsTab.new(ctx)
  return setmetatable({
    ctx = ctx,
    list = List.new({ id = "alr" }),
    data = nil,       -- last alerts.list reply
    dataAt = nil,     -- os.clock() when it arrived
    pending = false,
  }, AlertsTab)
end

function AlertsTab:available()
  return self.ctx.client:supports("alerts.list")
end

function AlertsTab:refresh(force)
  local c = self.ctx.client
  if c.state ~= "online" or self.pending or not self:available() then return end
  if not force and self.dataAt and os.clock() - self.dataAt < POLL_SECONDS then return end
  self.pending = true
  c:request("alerts.list", {}, function(ok, data)
    self.pending = false
    self.dataAt = os.clock()
    if ok and type(data) == "table" then
      self.data = data
      self:rebuild()
    end
    self.ctx.invalidate()
  end)
end

function AlertsTab:firing()
  local n = 0
  for _, e in ipairs(self.data and self.data.items or {}) do
    if e.low then n = n + 1 end
  end
  return n
end

--- Menu "!" (and the header's "!n"): true while anything is low.
function AlertsTab:attention() return self:firing() > 0 end

function AlertsTab:rebuild()
  local rows = {}
  local items = self.data and self.data.items or {}
  local firing = self:firing()
  if firing > 0 then rows[#rows + 1] = { header = true, label = "Low (" .. firing .. ")" } end
  local quietHeader = false
  for _, e in ipairs(items) do
    if not e.low and not quietHeader then
      rows[#rows + 1] = { header = true, label = "OK" }
      quietHeader = true
    end
    rows[#rows + 1] = { key = e.item, entry = e }
  end
  self.list:setRows(rows)
end

-- Stock pushes arrive every few seconds; piggyback on them so the tab
-- bar hint stays fresh even when this tab isn't open.
function AlertsTab:onData() self:refresh() end

function AlertsTab:paintRow(s, row, x, y, w, selected)
  local t = s.theme
  if row.header then
    s:text(x, y, util.padRight(row.label, w), t.accent, t.bg)
    return
  end
  local e = row.entry
  local bg = selected and t.selectedBg or t.bg
  local fg = selected and t.selectedFg or (e.low and t.warn or t.dim)
  local have = e.count and util.formatCount(e.count) or "?"
  local right = have .. "/" .. util.formatCount(e.threshold)
  if e.low and e.lowSeconds then
    local age = e.lowSeconds + (self.dataAt and (os.clock() - self.dataAt) or 0)
    right = right .. " " .. util.formatAge(age)
  end
  local nameW = w - #right - 1
  s:text(x, y, util.padRight(util.truncate(e.label, nameW), nameW + 1) .. right, fg, bg)
end

--- Header note: "3 low" / "ok".
function AlertsTab:subtitle()
  if not self.data then return nil end
  local firing = self:firing()
  if firing > 0 then return firing .. " low", colors.orange end
  return "ok"
end

function AlertsTab:draw(s, top, height)
  self:refresh()
  local t = s.theme
  local listTop, listH = top, height
  local function centre(a, b)
    s:textCenter(listTop + math.floor(listH / 2) - 1, util.truncate(a, s.w), t.muted)
    if b then s:textCenter(listTop + math.floor(listH / 2), util.truncate(b, s.w), t.dim) end
  end

  if self.ctx.client.state ~= "online" then
    centre("Waiting for main computer")
  elseif not self:available() then
    centre("Main computer needs", "an update for alerts")
  elseif not self.data then
    centre("Loading alerts...")
  elseif self.data.enabled == false then
    centre("Alerts are off", "enabled = false in alerts.cfg")
  elseif #self.data.items == 0 then
    centre("No alerts set up", "Press L on the main computer")
  else
    self.list:draw(s, 1, listTop, s.w, listH, function(...) self:paintRow(...) end)
  end
end

function AlertsTab:status()
  local row = self.list:selectedRow()
  if row and row.entry then
    local e = row.entry
    return ("%s: %s of %s"):format(e.label, e.count and util.formatCount(e.count) or "?",
      util.formatCount(e.threshold)), e.low and "warn" or "info"
  end
  return nil
end

function AlertsTab:touch(id)
  local index = self.list:touch(id)
  if index then
    self.list:select(index)
    return true
  end
  return false
end

function AlertsTab:capturesText() return false end
function AlertsTab:char() return false end
function AlertsTab:key(code)
  if code == keys.enter then
    self:refresh(true)
    return true
  end
  return self.list:key(code)
end

return AlertsTab
