-- views/pocket_actions.lua
-- Pocket "Actions" page: factory actions defined on the main computer
-- (services/actions.lua there). Select one, then Run.
--   touch: tap to select, tap the selected row again (or [Run]) to run
--   keys:  Up/Down select, Enter run; actions with confirm need a second press
-- Runs can be queued back to back; each row shows its live state (queued,
-- sending with progress, done, failed) from the send bar (views/pocket_runs.lua).

local util = require("core.util")
local List = require("ui.list")

local CONFIRM_SECONDS = 4
local WATCH_SECONDS = 150   -- keep refreshing this long after a run at most
local POLL_SECONDS = 2      -- min gap between list refreshes while watching

-- lastState from the main computer -> status line level and row mark
local STATE_LEVEL = { queued = "info", sending = "warn", done = "ok", failed = "error" }
local STATE_MARK = { queued = " .", sending = " *", done = " +", failed = " x" }

local ActionsTab = {}
ActionsTab.__index = ActionsTab

ActionsTab.title = "Actions"

function ActionsTab.new(ctx)
  return setmetatable({
    ctx = ctx,
    list = List.new({ id = "act" }),
    builtFor = nil,
    armed = nil,       -- { id, until } when waiting for a confirming press
    watchUntil = nil,  -- os.clock() until which results are polled
    lastPoll = nil,
    polling = false,
  }, ActionsTab)
end

function ActionsTab:rebuild()
  local data = self.ctx.data.actions
  local rows, group = {}, nil
  for _, a in ipairs(data or {}) do
    if a.group ~= group then
      group = a.group
      rows[#rows + 1] = { header = true, label = group }
    end
    a.key = a.id
    rows[#rows + 1] = a
  end
  self.list:setRows(rows)
  self.builtFor = data
end

--- Is anything still sending or showing a fresh result?
function ActionsTab:active()
  for _, a in ipairs(self.ctx.data.actions or {}) do
    if STATE_LEVEL[a.lastState or "idle"] then return true end
  end
  return self.watchUntil ~= nil and os.clock() < self.watchUntil
end

--- Called on every stock push (~5s): while a send is in progress, re-read the
-- action list so its sending/done state updates and then clears.
function ActionsTab:onData()
  self:rebuild()
  if self.ctx.runs:live() then return end   -- states are pushed; no polling
  if self:active() and not self.polling
      and (not self.lastPoll or os.clock() - self.lastPoll >= POLL_SECONDS) then
    self:refresh()
  elseif not self:active() then
    self.watchUntil = nil
  end
end

function ActionsTab:available()
  return self.ctx.client:supports("actions.list")
end

--- Ask the main computer for the action list.
function ActionsTab:refresh()
  if not self:available() then return end
  self.polling, self.lastPoll = true, os.clock()
  self.ctx.client:request("actions.list", {}, function(ok, data)
    self.polling = false
    if ok and type(data) == "table" then
      self.ctx.data.actions = data.actions or {}
      self:rebuild()
    else
      self.ctx.toast("Actions: " .. tostring(data), "error")
    end
    self.ctx.invalidate()
  end)
end

--- "Label: message" when it fits the status line, else just the message.
function ActionsTab:resultText(a, msg)
  local text = a.label .. ": " .. tostring(msg)
  local w = term.current().getSize()
  if #text > w - 1 then text = tostring(msg) end
  return text
end

--- Run the selected action (or arm it when it needs confirming).
function ActionsTab:runSelected()
  local a = self.list:selectedRow()
  if not a then
    self.list:move(1)
    return
  end
  local now = os.clock()
  if a.confirm and not (self.armed and self.armed.id == a.id and now <= self.armed.untilAt) then
    self.armed = { id = a.id, untilAt = now + CONFIRM_SECONDS }
    self.ctx.toast("Press Run again: " .. a.label, "warn", CONFIRM_SECONDS)
    return
  end
  self.armed = nil
  local runs = self.ctx.runs
  local token = runs:begin(a.label)
  runs:setKey(token, a.id)
  self.ctx.toast("Running " .. a.label .. "...", "info", 10)
  self.ctx.client:request("actions.run", { id = a.id }, function(ok, data)
    local msg = ok and type(data) == "table" and data.message or nil
    runs:resolve(token, ok, a.id, msg or ("sending " .. a.label),
      { sent = type(data) == "table" and data.sent or nil })
    if ok then
      msg = msg or "Done"
      a.lastResult, a.lastState = msg, "sending"
      self.ctx.toast(self:resultText(a, msg), "ok")
      self.watchUntil = os.clock() + WATCH_SECONDS
      if not runs:live() then self:refresh() end
    else
      a.lastResult, a.lastState = "Failed: " .. tostring(data), "failed"
      self.ctx.toast(self:resultText(a, "Failed: " .. tostring(data)), "error", 6)
    end
    self.ctx.invalidate()
  end)
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------

--- Live state of an action's latest run: queued | sending | done | failed | idle.
function ActionsTab:stateOf(row)
  local run = self.ctx.runs:forId(row.id)
  if run and run.state and run.state ~= "idle" then return run.state, run end
  if self.ctx.runs:live() then return "idle" end
  return row.lastState or "idle"
end

--- Four-character tag for the right edge: "wait", "50%", "send", "ok", "fail".
function ActionsTab:stateTag(row, state)
  local _, run = self:stateOf(row)
  if state == "queued" then return "wait", "muted" end
  if state == "sending" then
    if run and run.sent and run.sent > 0 and (run.left or 0) > 0 then
      return math.floor(run.left * 100 / run.sent) .. "%", "warn"
    end
    return "send", "warn"
  end
  if state == "done" then return "ok", "up" end
  if state == "failed" then return "fail", "down" end
  return ""
end

function ActionsTab:paintRow(s, row, x, y, w, selected)
  local t = s.theme
  if row.header then
    s:fill(x, y, w, 1, t.bg)
    s:text(x, y, util.truncate(row.label, w), t.accent, t.bg)
    return
  end
  local bg = selected and t.selectedBg or t.bg
  local fg = selected and t.selectedFg or t.fg
  local state = self:stateOf(row)
  local mark = "  "
  if self.armed and self.armed.id == row.id then
    mark = " !"
  elseif STATE_MARK[state] then
    mark = STATE_MARK[state]
  end
  s:text(x, y, util.padRight(mark .. row.label, w - 5), fg, bg)
  -- right-hand Run button on the selected row: one tap target for offhand use;
  -- other rows show their live state there
  if selected then
    s:text(x + w - 5, y, " Run ", t.buttonFg, t.up)
  else
    local tag, colour = self:stateTag(row, state)
    s:text(x + w - 5, y, util.padLeft(tag, 4) .. " ", colour and t[colour] or fg, bg)
  end
end

function ActionsTab:count()
  local count = 0
  for _, row in ipairs(self.list.rows) do if not row.header then count = count + 1 end end
  return count
end

--- Header note: how many actions there are.
function ActionsTab:subtitle()
  return self.ctx.data.actions and tostring(self:count()) or nil
end

--- Opening the page loads the list the first time.
function ActionsTab:onShow()
  if not self.ctx.data.actions then self:refresh() end
end

function ActionsTab:draw(s, top, height)
  if self.ctx.data.actions ~= self.builtFor then self:rebuild() end
  local t = s.theme
  local count = self:count()
  local listTop, listH = top, height
  local function centre(msg, colour)
    s:textCenter(listTop + math.floor(listH / 2) - 1, util.truncate(msg[1], s.w), colour or t.muted)
    if msg[2] then s:textCenter(listTop + math.floor(listH / 2), util.truncate(msg[2], s.w), t.dim) end
  end

  if self.ctx.client.state ~= "online" then
    centre({ "Waiting for main computer" })
  elseif not self:available() then
    centre({ "No actions on the", "main computer yet" })
  elseif not self.ctx.data.actions then
    centre({ "Loading actions..." })
  elseif count == 0 then
    centre({ "No actions defined", "Add them on computer 1" })
  else
    self.list:draw(s, 1, listTop, s.w, listH, function(...) self:paintRow(...) end)
  end
end

function ActionsTab:status()
  local a = self.list:selectedRow()
  if not a then return nil end
  local state, run = self:stateOf(a)
  local level = STATE_LEVEL[state]
  if level and run and run.text then return run.text, level end
  if level and a.lastResult then return a.lastResult, level end
  return a.description or a.id
end

---------------------------------------------------------------------------
-- Input
---------------------------------------------------------------------------

function ActionsTab:touch(id)
  local index = self.list:touch(id)
  if index then
    if self.list.selected == index then
      self:runSelected()
    else
      self.list:select(index)
      self.armed = nil
    end
    return true
  end
  return false
end

function ActionsTab:capturesText() return false end

function ActionsTab:char(ch)
  if ch == " " then
    self:runSelected()
    return true
  end
  return false
end

function ActionsTab:key(code)
  if code == keys.enter then
    self:runSelected()
    return true
  end
  local used = self.list:key(code)
  if used then self.armed = nil end
  return used
end

return ActionsTab
