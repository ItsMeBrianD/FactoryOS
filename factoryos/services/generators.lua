-- services/generators.lua
-- Switches generators on and off by the stress on their network, on a building
-- node (apps/node.lua). Made for Create Diesel Generators: a full redstone
-- signal stops an engine, no signal lets it run (with the mod's analog speed
-- control on or off). Each generator has a Redstone Relay (CC: Tweaked) with
-- its front against it, on the building computer's wired network. Only the front
-- gives the signal: the other sides may touch generators next to it.
--
-- Rules, checked every second:
--   * load at or over `startPercent` of capacity for a few seconds: start the
--     next generator, top of the list first. Overstressed or standing still:
--     start it at once.
--   * the others could carry the load at `stopPercent` or less, for
--     `stopSeconds`: stop the last one.
--   * `keep` generators always stay on. 0 is for a network that something else
--     turns too: if stopping the last one leaves no power, it starts again at
--     once and stays on.
--   * no Stressometer reading: every generator runs.
-- What a generator adds is measured each time it's switched; until then it
-- counts as an equal share. One that adds nothing (no fuel) is marked, left
-- on, and the next one is started.
--
-- A relay keeps its signal while this computer is off, so stop() lets every
-- automatic generator run. After a world restart relays send nothing: all run.
-- Relays that aren't in the list are never touched.
--
-- config/generators.cfg:
--   gauge         Stressometer's peripheral name; false = the only one there is
--   startPercent, stopPercent, stopSeconds, keep
--   list          { { relay = "redstone_relay_0", name = "Generator 1",
--                     mode = "auto"|"on"|"off" }, ... }   started top to bottom
--   tanks, fuelWarn   the fuel, see services/fuel.lua
--
--   local gens = Generators.new({ cfg = cfg, gauges = function() return building.gauges end })
--   gens:step()      -- every second; true when something visible changed
--   gens:payload()   -- for the report to main and the screens, nil without generators

local log = require("core.log")

local Generators = {}
Generators.__index = Generators

Generators.DEFAULTS = { gauge = false, startPercent = 80, stopPercent = 60, stopSeconds = 30, keep = 1, list = {},
  tanks = {}, fuelWarn = 20 }   -- services/fuel.lua
Generators.RELAY = "redstone_relay"
Generators.START_SECONDS = 3    -- high load must last this long
Generators.SETTLE_SECONDS = 3   -- after switching, before the capacity is read
Generators.BLIND_SECONDS = 5    -- without a reading before everything runs
Generators.GAP = 5              -- stopPercent stays this far under startPercent

local FRONT = "front"
local OTHERS = { "top", "bottom", "left", "right", "back" }
local LEAST = 0.5               -- SU that count as power

function Generators.new(opts)
  return setmetatable({
    cfg = opts.cfg,
    gauges = opts.gauges,
    clock = opts.clock or os.clock,
    adds = {},      -- relay -> measured SU
    dead = {},      -- relay -> true: added nothing when it was last switched
    cleared = {},   -- relay -> true: nothing left on its other sides
    on = {},        -- relay -> true | false, nil = the relay is missing
  }, Generators)
end

---------------------------------------------------------------------------
-- Relays
---------------------------------------------------------------------------

--- Names of every Redstone Relay the computer can reach.
function Generators.relays()
  local out = {}
  for _, name in ipairs(peripheral.getNames()) do
    if peripheral.hasType(name, Generators.RELAY) then out[#out + 1] = name end
  end
  table.sort(out, function(a, b)
    if #a ~= #b then return #a < #b end   -- relay_2 before relay_10
    return a < b
  end)
  return out
end

--- Is the generator at this relay allowed to run? nil when the relay is gone.
function Generators.running(relay)
  if not peripheral.isPresent(relay) then return nil end
  local ok, signal = pcall(peripheral.call, relay, "getOutput", FRONT)
  if not ok or signal == nil then return nil end
  return not signal
end

local function output(relay, side, on)
  if not peripheral.isPresent(relay) then return false end
  local ok, err = pcall(peripheral.call, relay, "setOutput", side, on)
  if not ok then log.warn("generators: %s: %s", relay, tostring(err)) end
  return ok
end

function Generators.switch(relay, run) return output(relay, FRONT, not run) end

--- Take the signal off the other sides, once for each relay: relays keep it, and
--- FactoryOS used to give it on every side.
function Generators:clear(relay)
  if self.cleared[relay] then return end
  for _, side in ipairs(OTHERS) do
    if not output(relay, side, false) then return end
  end
  self.cleared[relay] = true
end

---------------------------------------------------------------------------
-- The load
---------------------------------------------------------------------------

--- The Stressometer to go by, or nil, what's wrong.
function Generators:gauge()
  local found = {}
  for _, g in ipairs(self.gauges()) do
    if g.kind == "stress" then
      if g.name == self.cfg.gauge then return g end
      found[#found + 1] = g
    end
  end
  if self.cfg.gauge then return nil, "Stressometer is missing" end
  if #found == 0 then return nil, "No Stressometer found" end
  if #found > 1 then return nil, "Pick a Stressometer" end
  return found[1]
end

function Generators:readLoad()
  local gauge, problem = self:gauge()
  local reading = gauge and gauge:read()
  if gauge and not reading then problem = "Can't read the Stressometer" end
  self.stress, self.capacity = reading and reading.stress, reading and reading.capacity
  self.problem = problem
  return reading ~= nil
end

---------------------------------------------------------------------------
-- Switching
---------------------------------------------------------------------------

function Generators:set(g, run, why)
  if not Generators.switch(g.relay, run) then return false end
  self.on[g.relay] = run
  self.highSince, self.lowSince = nil, nil
  log.info("generators: %s %s (%s)", g.name, run and "on" or "off", why)
  return true
end

--- Switch one, and measure what it adds.
function Generators:try(g, run, why)
  local before = self.capacity
  if self:set(g, run, why) then
    self.pending = { relay = g.relay, name = g.name, run = run, capacity = before, at = self.clock() }
  end
end

function Generators:measure()
  local p = self.pending
  self.pending = nil
  local adds = p.run and self.capacity - p.capacity or p.capacity - self.capacity
  if adds > LEAST then
    self.adds[p.relay], self.dead[p.relay] = adds, nil
  else
    self.adds[p.relay], self.dead[p.relay] = nil, true
    if p.run then log.warn("generators: %s adds no power (no fuel?)", p.name) end
  end
end

--- On, and as far as we know giving power.
function Generators:works(g) return self.on[g.relay] and not self.dead[g.relay] end

function Generators:nextToStart()
  local last
  for _, g in ipairs(self.cfg.list) do
    if g.mode == "auto" and self.on[g.relay] == false then
      if not self.dead[g.relay] then return g end
      last = last or g   -- one that gave nothing is tried after the others
    end
  end
  return last
end

--- What one adds that was never switched: an equal share. The very last one
--- (keep = 0) may share with other power: then what the others added.
function Generators:guess(working)
  local sum, n = 0, 0
  for _, adds in pairs(self.adds) do sum, n = sum + adds, n + 1 end
  if working == 1 and n > 0 then return sum / n end
  return self.capacity / working
end

--- The last one that's on, if the others can carry the load without it.
function Generators:nextToStop()
  local cfg, working, last = self.cfg, 0, nil
  for _, g in ipairs(cfg.list) do
    if self:works(g) then
      working = working + 1
      if g.mode == "auto" then last = g end
    end
  end
  if not last or working - 1 < cfg.keep then return nil end
  local rest = self.capacity - (self.adds[last.relay] or self:guess(working))
  local percent = math.min(cfg.stopPercent, cfg.startPercent - Generators.GAP)
  if rest > LEAST and self.stress <= rest * percent / 100 then return last end
end

function Generators:decide()
  local cfg, now = self.cfg, self.clock()
  local seen = self:readLoad()

  for _, g in ipairs(cfg.list) do
    self:clear(g.relay)
    self.on[g.relay] = Generators.running(g.relay)
    if g.mode ~= "auto" and self.on[g.relay] == (g.mode == "off") then
      self:set(g, g.mode == "on", "set by hand")
      self.pending = nil
    end
  end

  if not seen then
    self.pending, self.lastCapacity, self.highSince, self.lowSince = nil, nil, nil, nil
    self.blindSince = self.blindSince or now
    if now - self.blindSince >= Generators.BLIND_SECONDS then self:runAll(self.problem) end
    return
  end
  self.blindSince = nil

  if self.pending then
    if now - self.pending.at < Generators.SETTLE_SECONDS then return end
    self:measure()
  elseif self.lastCapacity and self.capacity > self.lastCapacity + LEAST then
    -- More power by itself: one that was out of fuel may be back.
    for _, g in ipairs(cfg.list) do if self.on[g.relay] then self.dead[g.relay] = nil end end
  end
  self.lastCapacity = self.capacity

  local working = 0
  for _, g in ipairs(cfg.list) do if self:works(g) then working = working + 1 end end
  local still, over = self.capacity <= LEAST, self.stress > self.capacity
  local high = still or over or self.stress >= self.capacity * cfg.startPercent / 100
  self.highSince = high and (self.highSince or now) or nil
  local urgent = still or over or working < cfg.keep
  if urgent or (high and now - self.highSince >= Generators.START_SECONDS) then
    local g = self:nextToStart()
    if g then
      return self:try(g, true, still and "no power" or over and "overstressed" or urgent and "one has to run"
        or ("load %d of %d SU"):format(self.stress, self.capacity))
    end
    if still and #cfg.list > 0 then self.problem = "No power: check the fuel" end
  end

  local g = not high and self:nextToStop()
  self.lowSince = g and (self.lowSince or now) or nil
  if g and now - self.lowSince >= cfg.stopSeconds then
    self:try(g, false, ("load %d of %d SU"):format(self.stress, self.capacity))
  end
end

--- One round. True when something changed that a screen shows.
function Generators:step()
  if self.testing or #self.cfg.list == 0 then return false end
  self:decide()
  local seen = { self.problem or "" }
  for _, g in ipairs(self.cfg.list) do seen[#seen + 1] = self:state(g) end
  seen = table.concat(seen, "|")
  local changed = seen ~= self.seen
  self.seen = seen
  return changed
end

--- Let every automatic generator run.
function Generators:runAll(why)
  for _, g in ipairs(self.cfg.list) do
    if g.mode == "auto" and Generators.running(g.relay) == false then self:set(g, true, why) end
  end
end

--- When the program ends: a relay would keep a generator off for good.
function Generators:stop() self:runAll("FactoryOS stopped") end

--- Switch a relay the other way for a moment (setup page). `during(run)` shows
--- it and waits. False when the relay didn't answer.
function Generators:test(relay, during)
  local was = Generators.running(relay)
  if was == nil then return false end
  self.testing, self.pending, self.highSince, self.lowSince, self.lastCapacity = true, nil, nil, nil, nil
  local taken = Generators.switch(relay, not was)
  local ok, err = pcall(during, not was)
  Generators.switch(relay, was)
  self.testing = nil
  if not ok then error(err, 0) end   -- (Ctrl+T)
  return taken
end

---------------------------------------------------------------------------
-- What the screens show
---------------------------------------------------------------------------

--- "running" | "stopped" | "no power" | "relay missing"
function Generators:state(g)
  local on = self.on[g.relay]
  if on == nil then on = Generators.running(g.relay) end   -- just added
  if on == nil then return "relay missing" end
  if not on then return "stopped" end
  return self.dead[g.relay] and "no power" or "running"
end

function Generators:percent()
  if not self.capacity or self.capacity <= LEAST then return nil end
  return math.floor(self.stress / self.capacity * 100 + 0.5)
end

--- { percent, problem, running, total, list = { { name, state, mode }, ... } }
function Generators:payload()
  if #self.cfg.list == 0 then return nil end
  local out = { percent = self:percent(), problem = self.problem, running = 0, total = #self.cfg.list, list = {} }
  for i, g in ipairs(self.cfg.list) do
    local state = self:state(g)
    if state == "running" then out.running = out.running + 1 end
    out.list[i] = { name = g.name, state = state, mode = g.mode }
  end
  return out
end

return Generators
