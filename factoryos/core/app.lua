-- core/app.lua
-- A tiny event-loop runtime so programs are built from handlers instead of
-- hand-rolled `while true do os.pullEvent() end` loops.
--
--   local app = App.new()
--   app:on("monitor_touch", function(side, x, y) ... end)
--   app:every(5, refresh, true)
--   app:setRenderer(draw)     -- called after any event that invalidated
--   app:run()
--
-- Handler errors are logged instead of crashing the whole program.

local log = require("core.log")
local util = require("core.util")

local App = {}
App.__index = App

function App.new()
  return setmetatable({
    handlers = {},   -- event name -> { fn, ... }
    timers = {},     -- timer id -> { fn = ..., interval = seconds|nil }
    running = false,
    dirty = true,
    renderer = nil,
  }, App)
end

local function safeCall(label, fn, ...)
  local ok, err = pcall(fn, ...)
  if not ok then log.error("%s: %s", label, tostring(err)) end
  return ok
end

function App:on(event, fn)
  local list = self.handlers[event]
  if not list then
    list = {}
    self.handlers[event] = list
  end
  list[#list + 1] = fn
end

--- Run `fn` once after `seconds`.
function App:after(seconds, fn)
  self:arm({ fn = fn, delay = seconds })
end

-- Start (or restart) the OS timer for a timer record and note when it's due.
function App:arm(timer)
  local seconds = timer.interval or timer.delay
  timer.dueAt = os.clock() + seconds
  timer.id = os.startTimer(seconds)
  self.timers[timer.id] = timer
end

local function fire(self, timer)
  self.timers[timer.id] = nil
  safeCall("timer", timer.fn)
  if timer.interval then self:arm(timer) end
end

-- Timer events can be swallowed by code that calls os.pullEvent itself
-- (rednet.host, some peripheral calls, sleep). Without this, a lost event
-- would stop an `every` loop for good, so run anything well overdue.
function App:catchUp()
  local now = os.clock()
  local late = {}
  for _, timer in pairs(self.timers) do
    local seconds = timer.interval or timer.delay or 0
    if timer.dueAt and now > timer.dueAt + math.max(1, seconds) then late[#late + 1] = timer end
  end
  for _, timer in ipairs(late) do
    if self.timers[timer.id] == timer then
      os.cancelTimer(timer.id)
      fire(self, timer)
    end
  end
end

--- Run `fn` every `seconds`. Runs immediately as well when `now` is true.
function App:every(seconds, fn, now)
  self:arm({ fn = fn, interval = seconds })
  if now then safeCall("every", fn) end
end

function App:setRenderer(fn)
  self.renderer = fn
end

--- Ask for a redraw after the current event is handled.
function App:invalidate()
  self.dirty = true
end

function App:stop()
  self.running = false
end

function App:dispatch(event, ...)
  if event == "timer" then
    local id = ...
    local timer = self.timers[id]
    if timer then fire(self, timer) end
  end

  local list = self.handlers[event]
  if list then
    for _, fn in ipairs(list) do safeCall(event, fn, ...) end
  end
end

function App:render()
  if self.dirty and self.renderer then
    self.dirty = false
    safeCall("render", self.renderer)
  end
end

function App:run()
  self.running = true
  self:render()
  while self.running do
    local ev = table.pack(os.pullEventRaw())
    if ev[1] == "terminate" then
      self:dispatch("terminate")
      break
    end
    self:dispatch(util.unpack(ev, 1, ev.n))
    self:catchUp()
    self:render()
  end
  self.running = false
end

return App
