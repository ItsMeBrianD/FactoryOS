-- core/position.lua
-- Where this computer is in the world, for the factory map: a GPS fix when
-- one is available, else coordinates typed in by hand (config), else unknown.
--
--   local pos = Position.new({ manual = cfg.pos, onChange = fn })
--   pos:refresh()            -- blocks up to ~2 s (gps.locate); run it in its own
--                            -- coroutine, see Position:loop()
--   local p, source = pos:get()   -- { x, y, z } (whole blocks), "gps" | "manual" | nil
--   pos:setManual({ x = 1, y = 64, z = -3 })   -- or nil to clear
--
-- Nothing here needs a modem or GPS hosts: without them get() falls back to
-- the manual position, or returns nil.
--
-- Offset: CC:Tweaked's GPS gives the position of the block the wireless
-- modem is mounted on (e.g. a wired modem block holding the ender modem),
-- not the computer. opts.offset / setOffset({ x, y, z }) is added to every
-- fix; Position.diff(real, pos.raw) works it out from a known real position.

local Position = {}
Position.__index = Position

Position.LOCATE_TIMEOUT = 2     -- seconds gps.locate waits for answers
Position.EVERY = 60             -- seconds between locates (Position:loop)
Position.EVENT = "factoryos_locate"   -- os.queueEvent(Position.EVENT) = locate now

local function round(v) return math.floor(v + 0.5) end

--- { x, y, z } with whole numbers, or nil when `p` isn't a position.
function Position.normalize(p)
  if type(p) ~= "table" then return nil end
  local x, y, z = tonumber(p.x or p[1]), tonumber(p.y or p[2]), tonumber(p.z or p[3])
  if not (x and y and z) then return nil end
  if x ~= x or y ~= y or z ~= z then return nil end   -- NaN
  return { x = round(x), y = round(y), z = round(z) }
end

--- "12 64 -30" / "12, 64, -30" -> { x, y, z }, or nil.
function Position.parse(text)
  local x, y, z = tostring(text or ""):match("^%s*(%-?%d+)[%s,]+(%-?%d+)[%s,]+(%-?%d+)%s*$")
  if not x then return nil end
  return { x = tonumber(x), y = tonumber(y), z = tonumber(z) }
end

--- a + b (positions / offsets), nil if a is nil; b may be nil.
function Position.add(a, b)
  a = Position.normalize(a)
  if not a then return nil end
  b = Position.normalize(b) or { x = 0, y = 0, z = 0 }
  return { x = a.x + b.x, y = a.y + b.y, z = a.z + b.z }
end

--- a - b, or nil.
function Position.diff(a, b)
  a, b = Position.normalize(a), Position.normalize(b)
  if not (a and b) then return nil end
  return { x = a.x - b.x, y = a.y - b.y, z = a.z - b.z }
end

--- True for nil or a zero offset.
function Position.isZero(o)
  o = Position.normalize(o)
  return not o or (o.x == 0 and o.y == 0 and o.z == 0)
end

--- What a line typed at a "set position" prompt means. `raw` is the current
--- raw GPS fix (or nil):
---   "x y z"      this computer's real position: kept as the manual position,
---                and with a GPS fix the difference (real - fix) becomes the offset
---   "o dx dy dz" just the offset (e.g. "o 0 -1 0": the modem is one block above)
---   "-"          clear both
--- Returns { manual = pos|false, offset = pos|false|nil (nil = keep) },
--- or nil for empty / unreadable text (second value "empty" or "bad").
function Position.interpret(text, raw)
  text = tostring(text or ""):match("^%s*(.-)%s*$")
  if text == "" then return nil, "empty" end
  if text == "-" then return { manual = false, offset = false } end
  local rest = text:match("^[oO]%s*(.+)$")
  if rest then
    local o = Position.parse(rest)
    if not o then return nil, "bad" end
    if Position.isZero(o) then return { offset = false } end
    return { offset = o }
  end
  local p = Position.parse(text)
  if not p then return nil, "bad" end
  local out = { manual = p }
  if raw then
    local o = Position.diff(p, raw)
    if Position.isZero(o) then out.offset = false else out.offset = o end
  end
  return out
end

--- "12 64 -30" or "?".
function Position.text(p)
  p = Position.normalize(p)
  if not p then return "?" end
  return ("%d %d %d"):format(p.x, p.y, p.z)
end

--- opts.manual: saved { x, y, z } or nil/false
--- opts.offset: { x, y, z } added to GPS fixes (modem block -> computer)
--- opts.locate(): returns x, y, z or nil (default gps.locate with a 2 s timeout)
--- opts.onChange(pos, source): called when the result changes
function Position.new(opts)
  opts = opts or {}
  return setmetatable({
    manual = Position.normalize(opts.manual),
    offset = Position.normalize(opts.offset),
    raw = nil,          -- last GPS fix as gps.locate gave it (the modem's block)
    gps = nil,          -- raw + offset
    located = false,    -- a locate has run at least once
    locate = opts.locate or function()
      if not gps or type(gps.locate) ~= "function" then return nil end
      return gps.locate(Position.LOCATE_TIMEOUT)
    end,
    onChange = opts.onChange,
  }, Position)
end

--- Best known position and where it came from: GPS beats manual.
function Position:get()
  if self.gps then return self.gps, "gps" end
  if self.manual then return self.manual, "manual" end
  return nil, nil
end

--- Network-safe { x, y, z } (or nil) and source ("gps" | "manual" | "none").
function Position:payload()
  local p, source = self:get()
  if not p then return nil, "none" end
  return { x = p.x, y = p.y, z = p.z }, source
end

local function key(p, source)
  return p and ("%d,%d,%d,%s"):format(p.x, p.y, p.z, source) or "none"
end

function Position:changed(before)
  local p, source = self:get()
  if key(p, source) ~= before and self.onChange then
    pcall(self.onChange, p, source)
  end
end

--- Try GPS once (blocks while gps.locate waits). Returns pos, source.
function Position:refresh()
  local before = key(self:get())
  local ok, x, y, z = pcall(self.locate)
  self.located = true
  if ok and tonumber(x) and tonumber(y) and tonumber(z) then
    self.raw = Position.normalize({ x = x, y = y, z = z })
  else
    self.raw = nil
  end
  self.gps = Position.add(self.raw, self.offset)
  self:changed(before)
  return self:get()
end

--- Set (or clear with nil) the hand-typed position. Returns the normalized one.
function Position:setManual(p)
  local before = key(self:get())
  self.manual = Position.normalize(p)
  self:changed(before)
  return self.manual
end

--- Locate now and then every `every` seconds, or whenever someone queues
--- Position.EVENT. Never returns; run it next to the app loop:
---   parallel.waitForAny(function() app:run() end, function() pos:loop() end)
--- Errors are logged by `onError` and the loop keeps going.
function Position:loop(every, onError)
  every = every or Position.EVERY
  while true do
    local ok, err = pcall(self.refresh, self)
    if not ok then
      if tostring(err):find("Terminated", 1, true) then return end
      if onError then pcall(onError, err) end
    end
    local timer = os.startTimer(every)
    while true do
      local ev, id = os.pullEventRaw()
      if ev == "terminate" then return end
      if (ev == "timer" and id == timer) or ev == Position.EVENT then break end
    end
  end
end

--- Set (or clear with nil) the offset added to GPS fixes.
function Position:setOffset(o)
  local before = key(self:get())
  self.offset = Position.normalize(o)
  self.gps = Position.add(self.raw, self.offset)
  self:changed(before)
  return self.offset
end

--- Ask a running loop() to locate straight away.
function Position.requestLocate()
  os.queueEvent(Position.EVENT)
end

return Position
