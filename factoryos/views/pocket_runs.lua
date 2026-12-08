-- views/pocket_runs.lua
-- Live send status on the pocket: every action run and order that is queued
-- (asked for, no answer yet), sending, done or failed. Shown as a one-line
-- bar above the status line on every tab, and used by the Actions tab for
-- per-row state.
--
-- The main computer pushes the "runs" topic (services/api.lua) whenever a
-- send starts, moves, finishes or fades. Older main computers without it are
-- polled instead (orders.status for orders this pocket placed).
--
--   local token = runs:begin(label)        -- before sending the request
--   runs:resolve(token, ok, id, text)      -- from the reply
--   runs:forId(id)                         -- -> run table or nil

local util = require("core.util")

local POLL_SECONDS = 2
local QUEUED_TIMEOUT = 15     -- a queued entry with no reply is dropped
local LINK_SECONDS = 6        -- wait this long for the push after a reply
local SHOW_DONE = 10          -- fallback mode: how long results stay
local SHOW_FAILED = 30
local WATCH_SECONDS = 120     -- fallback mode: give up following after this

local Runs = {}
Runs.__index = Runs

-- state -> mark and theme colour key
Runs.MARK = { queued = "\7", sending = "\16", done = "+", failed = "x" }
Runs.COLOUR = { queued = "muted", sending = "warn", done = "up", failed = "down" }
Runs.LEVEL = { queued = "info", sending = "warn", done = "ok", failed = "error" }

function Runs.new(ctx)
  return setmetatable({
    ctx = ctx,
    server = {},      -- pushed runs, newest first
    byId = {},        -- id -> pushed run
    seen = {},        -- id -> last state seen (for done/failed toasts)
    own = {},         -- id -> true for runs started from this pocket
    entries = {},     -- local: { token, id, label, state, text, at, ... }
    nextToken = 0,
    pickIndex = 0,    -- tap the bar to step through details
  }, Runs)
end

--- Does the main computer push run status?
function Runs:live()
  return self.ctx.client:supports("runs.list")
end

local function nowClock() return os.clock() end

--- Toast when a run this pocket started finishes.
function Runs:noteState(id, state, text)
  local before = self.seen[id]
  self.seen[id] = state
  if not self.own[id] or before ~= "sending" then return end
  if state == "done" then
    self.ctx.toast(text or "Done", "ok", 6)
  elseif state == "failed" then
    self.ctx.toast("Failed: " .. tostring(text), "error", 8)
  end
end

--- New pushed list (runs topic or runs.list reply).
function Runs:setRuns(list)
  if type(list) ~= "table" then return end
  self.server, self.byId = {}, {}
  for _, r in ipairs(list) do
    if type(r) == "table" and r.id then
      r.id = tostring(r.id)
      self.server[#self.server + 1] = r
      self.byId[r.id] = r
      self:noteState(r.id, r.state, r.text)
    end
  end
  -- runs that faded out on the main computer are idle now
  for id, state in pairs(self.seen) do
    if not self.byId[id] and state ~= "idle" then self.seen[id] = "idle" end
  end
  -- local entries that the push now covers are no longer needed
  local keep = {}
  for _, e in ipairs(self.entries) do
    if not (e.id and self.byId[e.id]) then keep[#keep + 1] = e end
  end
  self.entries = keep
  self.ctx.invalidate()
end

--- Ask for the current list (on connect, or as a fallback).
function Runs:refresh()
  if not self:live() then return end
  self.ctx.client:request("runs.list", {}, function(ok, data)
    if ok and type(data) == "table" then self:setRuns(data.runs or {}) end
  end)
end

--- A send was just asked for: show it as queued until the reply.
function Runs:begin(label)
  self.nextToken = self.nextToken + 1
  table.insert(self.entries, 1, {
    token = self.nextToken, label = tostring(label), state = "queued",
    text = "queued: " .. tostring(label), at = nowClock(),
  })
  self.ctx.invalidate()
  return self.nextToken
end

function Runs:entry(token)
  for i, e in ipairs(self.entries) do
    if e.token == token then return e, i end
  end
end

--- The reply came. ok: id is the run id on the main computer (action id or
--- "order:<n>"). Failures are dropped here: the caller toasts them, and the
--- main computer's push shows them too.
function Runs:resolve(token, ok, id, text, extra)
  local e, i = self:entry(token)
  if not e then
    if not ok or not id then return end
    e = { label = text or tostring(id) }
    table.insert(self.entries, 1, e)
    i = 1
  end
  if not ok or not id then
    table.remove(self.entries, i)
    self.ctx.invalidate()
    return
  end
  id = tostring(id)
  self.own[id] = true
  local pushed = self.byId[id]
  if pushed then
    -- the push beat the reply: the pushed run is shown instead
    table.remove(self.entries, i)
    self.seen[id] = pushed.state
  else
    e.id, e.state, e.text = id, "sending", text or ("sending " .. e.label)
    e.at, e.startedAt = nowClock(), nowClock()
    e.nextPoll = nowClock() + POLL_SECONDS
    for k, v in pairs(extra or {}) do e[k] = v end
    self.seen[id] = "sending"
  end
  self.ctx.invalidate()
end

--- Pushed or local run for an id (action id or order id).
function Runs:forId(id)
  if id == nil then return nil end
  id = tostring(id)
  for _, e in ipairs(self.entries) do
    if e.id == id or (e.state == "queued" and e.key == id) then return e end
  end
  return self.byId[id]
end

--- Mark a queued entry with the action id it is for (so rows show it).
function Runs:setKey(token, key)
  local e = self:entry(token)
  if e then e.key = key end
end

--- What the bar shows: queued/local entries first, then pushed runs.
--- Automatic (timer) runs only show when this pocket started them.
function Runs:visible()
  local out = {}
  for _, e in ipairs(self.entries) do
    if e.state ~= "idle" then out[#out + 1] = e end
  end
  for _, r in ipairs(self.server) do
    if r.state ~= "idle" and (not r.auto or self.own[r.id]) then out[#out + 1] = r end
  end
  return out
end

--- Called every second: expire local entries; poll when nothing is pushed.
function Runs:tick()
  local now = nowClock()
  local live = self:live()
  local keep, changed = {}, false
  for _, e in ipairs(self.entries) do
    local drop = false
    if e.state == "queued" then
      drop = now - e.at > QUEUED_TIMEOUT
    elseif live then
      -- the push should cover it; if it never comes (already faded), drop it
      drop = now - e.at > LINK_SECONDS
    elseif e.state == "sending" then
      if now - e.startedAt > WATCH_SECONDS then
        e.state, e.text, e.doneAt = "done", "requested " .. e.label, now
        changed = true
      elseif tostring(e.id):match("^order:") then
        self:poll(e, now)
      else
        self:followAction(e, now)
      end
    else
      local hold = e.state == "failed" and SHOW_FAILED or SHOW_DONE
      drop = now - (e.doneAt or e.at) > hold
    end
    if drop then changed = true else keep[#keep + 1] = e end
  end
  self.entries = keep
  if changed then self.ctx.invalidate() end
end

--- Fallback: ask the main computer how an order is going.
function Runs:poll(e, now)
  if e.polling or now < (e.nextPoll or 0) then return end
  if not self.ctx.client:supports("orders.status") then return end
  e.polling = true
  self.ctx.client:request("orders.status", { id = e.id }, function(ok, data)
    e.polling = false
    e.nextPoll = nowClock() + POLL_SECONDS
    if not ok or type(data) ~= "table" then return end
    e.left, e.sent = data.left or e.left, data.sent or e.sent
    if data.state and data.state ~= "idle" then
      e.state, e.text = data.state, data.text or e.text
      if e.state ~= "sending" then e.doneAt = nowClock() end
      self:noteState(e.id, e.state, e.text)
    end
    self.ctx.invalidate()
  end)
end

--- Fallback: an action's state from the Actions tab's last actions.list.
function Runs:followAction(e, now)
  for _, a in ipairs(self.ctx.data.actions or {}) do
    if a.id == e.id and a.lastState and a.lastState ~= "idle" and a.lastState ~= e.state then
      e.state, e.text = a.lastState, a.lastResult or e.text
      if e.state ~= "sending" then e.doneAt = now end
      self:noteState(e.id, e.state, e.text)
      self.ctx.invalidate()
    end
  end
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------

--- "Cobble 32/64", "Gravel 128", "Sand"
function Runs.shortText(r, nameW)
  local name = r.label or util.prettyName(r.item or "?")
  nameW = nameW or 8
  if #name > nameW then
    -- short cut without ".." when space is tight
    name = nameW >= 8 and util.truncate(name, nameW) or name:sub(1, nameW)
  end
  if r.state == "sending" and (r.left or 0) > 0 and (r.sent or 0) > 0 then
    if nameW < 8 then return name .. " " .. math.floor(r.left * 100 / r.sent) .. "%" end
    return name .. " " .. util.formatCount(r.left) .. "/" .. util.formatCount(r.sent)
  elseif nameW >= 8 and (r.state == "sending" or r.state == "done") and (r.sent or 0) > 0 then
    return name .. " " .. util.formatCount(r.sent)
  end
  return name
end

function Runs:height()
  return #self:visible() > 0 and 1 or 0
end

--- One line: "\16Cobble 32/64 +Gravel 128 xSand +2"
function Runs:draw(s, y)
  local t = s.theme
  local list = self:visible()
  s:fill(1, y, s.w, 1, t.bg)
  if #list == 0 then return end
  local x = 1
  for i, r in ipairs(list) do
    local nameW = #list == 1 and s.w - 12 or (#list == 2 and 8 or 5)
    local piece = Runs.MARK[r.state] .. Runs.shortText(r, nameW)
    local more = #list - i
    local reserve = more > 0 and 3 or 0          -- room for "+N"
    if x + #piece - 1 > s.w - reserve then
      if i == 1 then
        piece = util.truncate(piece, s.w - reserve)
      else
        s:text(x, y, util.truncate("+" .. (more + 1), s.w - x + 1), t.muted, t.bg)
        break
      end
    end
    s:text(x, y, piece, t[Runs.COLOUR[r.state]] or t.fg, t.bg)
    x = x + #piece + 1
  end
  s:addHit("runs", 1, y, s.w, 1)
end

--- Tap on the bar: show the next run's full text on the status line.
function Runs:showNext()
  local list = self:visible()
  if #list == 0 then return end
  self.pickIndex = self.pickIndex % #list + 1
  local r = list[self.pickIndex]
  local text = r.text or Runs.shortText(r, 20)
  if #list > 1 then text = self.pickIndex .. "/" .. #list .. " " .. text end
  self.ctx.toast(text, Runs.LEVEL[r.state], 5, true)
end

return Runs
