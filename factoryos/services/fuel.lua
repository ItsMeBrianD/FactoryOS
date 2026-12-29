-- services/fuel.lua
-- Fuel tanks of a building's generators (apps/node.lua): how full they are, how
-- long the fuel lasts, and when it gets low. Any block with fluid in it works
-- (CC: Tweaked's "fluid_storage" peripherals, on a wired modem); one modem on a
-- Create Fluid Tank reads the whole tank.
--
-- CC tells how much is in a tank but not how much fits. `full` is typed on the
-- setup page, or else the most ever seen in it counts as full.
-- "Time left" is how fast the level fell over the last 5 minutes, whatever
-- drains or fills it.
--
-- tanks() waits for the server's next tick and events get lost meanwhile, so
-- step() runs in its own coroutine, never in the app loop or in a screen.
--
-- In config/generators.cfg:
--   tanks      { { tank = "create:fluid_tank_0", name = "Fuel tank 1",
--                  full = false | mB, seen = mB }, ... }
--   fuelWarn   % under which a tank is low
--
--   local fuel = Fuel.new({ cfg = generators.cfg, save = save })
--   fuel:step()      -- true when a tank got low, empty, full enough or went missing
--   fuel:payload()   -- { { name, state, percent, amount, minutes, fluid }, ... } or nil

local log = require("core.log")

local Fuel = {}
Fuel.__index = Fuel

Fuel.TYPE = "fluid_storage"
Fuel.SECONDS = 5          -- between readings
Fuel.WINDOW = 300         -- seconds the level is followed for "time left"
Fuel.LEAST = 60           -- seconds before there is a "time left"
Fuel.CLEAR = 5            -- % over fuelWarn before a tank is fine again
Fuel.SAVE = 60            -- seconds between saves of the most seen, while a tank fills
Fuel.BUCKET = 1000

function Fuel.new(opts)
  return setmetatable({
    cfg = opts.cfg,
    save = opts.save or function() end,
    clock = opts.clock or os.clock,
    now = {},        -- peripheral name -> { amount, fluid, samples, level }
    found = {},      -- everything with fluid in it, while the setup page looks for tanks
    looking = false,
  }, Fuel)
end

--- { amount = mB, fluid = id | nil }, or nil when it can't be read. Yields.
function Fuel.read(name)
  if not peripheral.isPresent(name) then return nil end
  local ok, tanks = pcall(peripheral.call, name, "tanks")
  if not ok and tostring(tanks):find("Terminated", 1, true) then error(tanks, 0) end
  if not ok or type(tanks) ~= "table" then return nil end
  local out, most = { amount = 0 }, 0
  for _, t in pairs(tanks) do   -- (empty ones are left out)
    local n = tonumber(t.amount) or 0
    out.amount = out.amount + n
    if n > most then most, out.fluid = n, t.name end
  end
  return out
end

--- What counts as full, in mB.
function Fuel.full(t) return t.full or t.seen or 0 end

function Fuel:percent(t)
  local now, full = self.now[t.tank], Fuel.full(t)
  if not now or full <= 0 then return nil end
  return math.min(100, math.floor(now.amount / full * 100 + 0.5))
end

--- Minutes until it's empty, nil while the level doesn't fall.
function Fuel:minutes(t)
  local now = self.now[t.tank]
  local first = now and now.samples[1]
  if not first or now.at - first.at < Fuel.LEAST then return nil end
  local perSecond = (first.amount - now.amount) / (now.at - first.at)
  if perSecond <= 0 then return nil end
  return math.floor(now.amount / perSecond / 60)
end

--- "ok" | "low" | "empty" | "tank missing" | "reading" (not read yet)
function Fuel:state(t)
  local now = self.now[t.tank]
  if now then return now.level end
  return now == nil and "reading" or "tank missing"
end

local function follow(self, t, r)
  local now, at = self.now[t.tank] or { samples = {} }, self.clock()
  now.amount, now.fluid, now.at = r.amount, r.fluid or now.fluid, at
  local s = now.samples
  s[#s + 1] = { at = at, amount = r.amount }
  while at - s[1].at > Fuel.WINDOW do table.remove(s, 1) end
  self.now[t.tank] = now
  if r.amount > (t.seen or 0) then t.seen, self.unsaved = r.amount, true end
  if self.unsaved and at - (self.savedAt or -Fuel.SAVE) >= Fuel.SAVE then
    self.unsaved, self.savedAt = nil, at
    self.save()
  end
  local percent, warn = self:percent(t) or 0, self.cfg.fuelWarn
  if r.amount <= 0 then now.level = "empty"
  elseif percent < warn or (now.level and now.level ~= "ok" and percent < math.min(100, warn + Fuel.CLEAR)) then now.level = "low"
  else now.level = "ok" end
end

--- Read every tank. True when a tank's state changed. Yields.
function Fuel:step()
  local before, list = {}, {}
  for i, t in ipairs(self.cfg.tanks) do   -- (the setup page can change the list meanwhile)
    list[i], before[i] = t, self:state(t)
  end
  local changed = false
  for i, t in ipairs(list) do
    local name = t.tank
    local r = Fuel.read(name)
    if t.tank == name then
      if r then follow(self, t, r) else self.now[name] = false end
      local state = self:state(t)
      if state ~= before[i] then
        changed = true
        log.info("fuel: %s %s", t.name, state)
      end
    end
  end
  if self.looking then
    local found = {}
    for _, name in ipairs(peripheral.getNames()) do
      if peripheral.hasType(name, Fuel.TYPE) then
        local r = Fuel.read(name)
        if r then found[#found + 1] = { name = name, amount = r.amount, fluid = r.fluid } end
      end
    end
    table.sort(found, function(a, b)
      if (a.amount > 0) ~= (b.amount > 0) then return a.amount > 0 end   -- the ones with something in them first
      return a.name < b.name
    end)
    self.found, self.looked = found, true
  end
  return changed
end

--- Its own coroutine: loop(function() ... end) calls back when a state changed.
function Fuel:loop(onChange)
  while true do
    local ok, changed = pcall(self.step, self)
    if not ok then
      if tostring(changed):find("Terminated", 1, true) then error(changed, 0) end
      log.warn("fuel: %s", tostring(changed))
    elseif changed then onChange() end
    local waited = 0
    repeat sleep(1) waited = waited + 1 until waited >= Fuel.SECONDS or self.looking or self.hurry
    self.hurry = nil
  end
end

--- What the most seen counts as full is forgotten: start from what's in it now.
function Fuel:forgetSeen(t)
  t.seen = self.now[t.tank] and self.now[t.tank].amount or nil
end

--- 178400 -> "178 B", 1200 -> "1.2 B"
function Fuel.buckets(mB)
  local b = mB / Fuel.BUCKET
  return (b < 10 and b > 0 and "%.1f B" or "%d B"):format(b)
end

--- 25 -> "25 min", 90 -> "1.5 h"
function Fuel.time(minutes)
  if minutes < 60 then return minutes .. " min" end
  if minutes >= 6000 then return "100+ h" end
  return minutes < 600 and ("%.1f h"):format(minutes / 60) or math.floor(minutes / 60) .. " h"
end

--- Wordings for a payload entry, longest first: { "62%, 178 B, 45 min left", ... }
function Fuel.wordings(f)
  if f.state == "tank missing" or f.state == "reading" or f.state == "empty" then return { f.state } end
  local percent, left = ("%d%%"):format(f.percent or 0), f.minutes and Fuel.time(f.minutes)
  if not left then return { percent .. ", " .. Fuel.buckets(f.amount), percent } end
  return { percent .. ", " .. Fuel.buckets(f.amount) .. ", " .. left .. " left", percent .. ", " .. left .. " left",
    percent .. ", " .. left, percent }
end

function Fuel:entry(t)
  local now = self.now[t.tank] or nil
  return { name = t.name, state = self:state(t), percent = self:percent(t), amount = now and now.amount,
    minutes = self:minutes(t), fluid = now and now.fluid }
end

function Fuel:payload()
  if #self.cfg.tanks == 0 then return nil end
  local out = {}
  for i, t in ipairs(self.cfg.tanks) do out[i] = self:entry(t) end
  return out
end

local BADNESS = { empty = 0, ["tank missing"] = 1, low = 2, reading = 4 }

--- The payload entry to worry about most, for screens with room for one.
function Fuel.worst(list)
  local worst, score
  for _, f in ipairs(list or {}) do
    local s = (BADNESS[f.state] or 3) * 1000 + (f.percent or 0)
    if not worst or s < score then worst, score = f, s end
  end
  return worst
end

return Fuel
