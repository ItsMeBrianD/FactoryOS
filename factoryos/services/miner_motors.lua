-- services/miner_motors.lua
-- What turns a miner's tracks and drill (services/miner_drive.lua). Each is
-- described by a spec, kept in config/miner.cfg (`controllers`):
--   { name =, invert = }               a Rotation Speed Controller
--   { gearshift =, brake =, invert =, rpm = }
--                                      a Directional Gearshift for the direction
--                                      and one flanged cogwheel of the track
--                                      (Bits 'n' Tracks CE), whose brake sets
--                                      the speed. rpm: the speed that comes in.
--   { gearshift =, invert =, rpm = }   only on, off and reverse: a drill
--   { clutch =, rpm = }                only on and off: a drill
--   { transmission =, cog =, rpm = }   off and 15 speeds, one way round: a drill
--                                      cog = true: the engine turns its cogwheel
--                                      and the drill is on its shaft
--
-- A brake slows its whole track to 0/15 to 15/15 of the speed that comes in.
-- `fine` switches between the two nearest steps so that the average is right;
-- the hull's weight smooths that out. Tunnel hold needs it.
-- An Analog Transmission slows the drill down when the engine turns its shaft,
-- and speeds it up when the engine turns its cogwheel (Motors.speeds).
-- Gearshift, clutch and transmission ignore redstone while a computer sets them, and stay as
-- they were when the computer stops. The brake lets go when the computer shuts down.
--
--   local m = Motors.new(spec, maxRpm)
--   m:top()             -- fastest it can turn, or nil when that isn't known yet
--   m:set(rpm, fine)    -- true, or false + the part that didn't take it
--   m.rpm               -- what it was last set to

local log = require("core.log")
local util = require("core.util")

local Motors = {}
Motors.__index = Motors

Motors.CONTROLLER = "Create_RotationSpeedController"
Motors.GEARSHIFT = "directional_gearshift"
Motors.CLUTCH = "create:clutch"
Motors.INVERTED_CLUTCH = "create_connected:inverted_clutch"   -- Avionics can't set these
Motors.TRANSMISSION = "analog_transmission"
Motors.COGWHEEL = "flanged_cogwheel"
Motors.STEPS = 15

--- Names of every part of a peripheral type that the computer can reach.
function Motors.find(kind)
  local out = {}
  for _, name in ipairs(peripheral.getNames()) do
    if peripheral.hasType(name, kind) then out[#out + 1] = name end
  end
  table.sort(out)
  return out
end

--- The block that starts and stops it: its name, or nil when a spec is no use.
function Motors.block(spec)
  if type(spec) ~= "table" then return nil end
  return spec.name or spec.gearshift or spec.clutch or spec.transmission
end

--- Can it turn both ways at any speed? Tracks have to.
function Motors.canDrive(spec)
  return Motors.block(spec) ~= nil and (spec.name or spec.brake) ~= nil
end

function Motors.new(spec, maxRpm)
  return setmetatable({ spec = spec, max = maxRpm, rpm = 0, sent = {}, rest = 0, input = tonumber(spec.rpm) }, Motors)
end

local function speedOf(name, method)
  local ok, v = pcall(peripheral.call, name, method or "getSpeed")
  return ok and type(v) == "number" and math.abs(v) or 0
end

--- The speed that comes in. (A transmission's getSpeed is its shaft, getOutputSpeed its cogwheel.)
local function inputOf(spec)
  return speedOf(Motors.block(spec), spec.cog and "getOutputSpeed" or nil)
end

--- What a transmission makes of `input` rpm: { [signal 0..14] = rpm }. Signal 15 lets go.
function Motors.speeds(spec, input)
  local out = {}
  for signal = 0, 14 do
    local ratio = signal == 0 and 1 or (15 - signal) / 16
    out[signal] = spec.cog and input / ratio or input * ratio
  end
  return out
end

--- The fastest of those up to `rpm`, or the slowest there is: signal, rpm.
--- Never over `most`: the transmission lets go above the server's limit.
local function pick(spec, input, rpm, most)
  local signal, best = 15, 0
  for s, v in pairs(Motors.speeds(spec, input)) do
    local better = best == 0 or (v <= rpm + 0.01 and (v > best or best > rpm + 0.01)) or (v > rpm and v < best)
    if v <= most + 0.01 and better then signal, best = s, v end
  end
  return signal, best
end

--- Send everything again next time, whatever was sent before.
function Motors:forget() self.sent, self.rest = {}, 0 end

function Motors:top()
  if self.spec.name then return self.max end
  local v = inputOf(self.spec)
  if v > 0 then self.input = v end   -- (0 when the engine is off or overstressed)
  return self.input and math.min(self.input, self.max)
end

-- (calling a peripheral that's gone returns nil, not an error)
local function send(name, method, value)
  local ok, err = peripheral.isPresent(name), "not found"
  if ok then ok, err = pcall(peripheral.call, name, method, value) end
  if not ok then log.warn("%s: %s", name, tostring(err)) end
  return ok
end

--- Send a value unless it's what this part has already (and it's still there).
function Motors:change(name, method, value)
  if self.sent[name] == value and peripheral.isPresent(name) then return true end
  local ok = send(name, method, value)
  if ok then self.sent[name] = value else self.sent[name] = nil end
  return ok, name
end

function Motors:set(rpm, fine)
  local s = self.spec
  rpm = math.max(-self.max, math.min(self.max, rpm))
  local want = s.invert and -rpm or rpm
  if s.name then
    want = math.floor(want + 0.5)
    self.rpm = s.invert and -want or want
    return self:change(s.name, "setTargetSpeed", want)
  end

  self:top()
  local input = self.input or 0
  if s.clutch then
    self.rpm = rpm ~= 0 and input or 0
    return self:change(s.clutch, "setEngaged", rpm ~= 0)
  end
  if s.transmission then
    local signal = 15
    self.rpm = 0
    if rpm ~= 0 and input > 0 then signal, self.rpm = pick(s, input, math.abs(rpm), self.max) end
    return self:change(s.transmission, "setSignal", signal)
  end
  local steps = input > 0 and math.min(1, math.abs(want) / input) * Motors.STEPS or 0
  local mode = want < 0 and "reverse" or "forward"
  if mode ~= self.mode then
    self.rest = 0
    -- Hardly moving: not worth throwing the gearshift over for.
    if steps < 0.5 then steps, mode = 0, self.mode or mode end
  end
  local n = steps > 0 and Motors.STEPS or 0
  if s.brake then
    fine = fine and steps > 0
    local goal = steps + (fine and self.rest or 0)
    n = math.max(0, math.min(Motors.STEPS, math.floor(goal + 0.5)))
    self.rest = fine and math.max(-1, math.min(1, goal - n)) or 0
  end
  self.mode = mode
  self.rpm = (fine and s.brake and steps or n) / Motors.STEPS * input * (rpm < 0 and -1 or 1)
  -- Both, whatever happens to the other: either one alone can stop it. The
  -- brake every time: it lets go when the block was out of reach for a moment.
  local braked = not s.brake or send(s.brake, "setBrake", Motors.STEPS - n)
  local ok, name = self:change(s.gearshift, "setMode", self.rpm == 0 and "stop" or mode)
  if not braked then return false, s.brake end
  return ok, name
end

---------------------------------------------------------------------------
-- Finding out what a part is (ui/miner_setup.lua)
---------------------------------------------------------------------------

local SETTLE = 0.3   -- seconds for a change to get through to the cogwheels
local NO_ROTATION = "No rotation reaches %s. Is the engine on, and not overstressed?"
local OLD = "%s can't be set. Create: Avionics 0.8.2 or newer is needed."

--- Everything that could turn a track or a drill, without moving anything:
--- { { name =, kind = Motors.GEARSHIFT, ... } }, tracks' parts first.
function Motors.list()
  local out = {}
  for _, kind in ipairs({ Motors.GEARSHIFT, Motors.CONTROLLER, Motors.TRANSMISSION, Motors.CLUTCH, Motors.INVERTED_CLUTCH }) do
    for _, name in ipairs(Motors.find(kind)) do out[#out + 1] = { name = name, kind = kind } end
  end
  return out
end

-- Which track runs on this gearshift: turns it for a moment.
local function probeGearshift(g)
  if not send(g, "setMode", "stop") then return nil, OLD:format(g) end
  local cogs = Motors.find(Motors.COGWHEEL)
  for _, c in ipairs(cogs) do send(c, "setBrake", 0) end
  sleep(SETTLE)
  local input = speedOf(g)
  if input == 0 then return nil, NO_ROTATION:format(g) end
  local idle = {}
  for _, c in ipairs(cogs) do idle[c] = speedOf(c) == 0 end
  -- Cogwheels in a track that turn now and didn't with the gearshift at a stop.
  local function moving()
    local out = {}
    for _, c in ipairs(cogs) do
      if idle[c] and speedOf(c) > 0 then
        local ok, inTrack = pcall(peripheral.call, c, "isInTrack")
        if ok and inTrack then out[#out + 1] = c end
      end
    end
    return out
  end
  local brake, shared
  local ok, err = pcall(function()
    send(g, "setMode", "forward")
    sleep(SETTLE)
    brake = moving()[1]
    if brake then
      -- A brake stops its whole track: what still turns is another one.
      send(brake, "setBrake", Motors.STEPS)
      sleep(SETTLE)
      shared = #moving() > 0
    end
  end)
  send(g, "setMode", "stop")   -- also after Ctrl+T
  if not ok then error(err, 0) end
  if brake then send(brake, "setBrake", 0) end
  sleep(SETTLE)
  if shared then
    return nil, ("%s turns more than one track. Each track needs its own Directional Gearshift."):format(g)
  end
  return { gearshift = g, brake = brake, rpm = input }
end

--- The spec of one part of Motors.list(), or nil and what's wrong with it.
--- May move it for a moment, needs the engine on for all but speed
--- controllers, and leaves it at a stop. The other parts should stand still;
--- brakes are let go. bound: specs that are in use.
function Motors.probe(part, bound)
  local name = part.name
  if part.kind == Motors.CONTROLLER then return { name = name } end
  if part.kind == Motors.GEARSHIFT then return probeGearshift(name) end
  if part.kind == Motors.INVERTED_CLUTCH then
    return nil, ("%s only follows redstone. Use Create's own Clutch instead of an inverted one."):format(name)
  end
  local spec, method, stopped = { transmission = name }, "setSignal", 15
  if part.kind == Motors.CLUTCH then spec, method, stopped = { clutch = name }, "setEngaged", false end

  -- In front of other parts it would cut them off: they have to keep turning.
  local fed, seen = {}, { [name] = true }
  local function note(other)
    local block = Motors.block(other)
    if block and not seen[block] then
      seen[block] = true
      if inputOf(other) > 0 then fed[#fed + 1] = other end
    end
  end
  for _, other in pairs(bound or {}) do note(other) end
  for _, g in ipairs(Motors.find(Motors.GEARSHIFT)) do note({ gearshift = g }) end
  for _, c in ipairs(Motors.find(Motors.CONTROLLER)) do note({ name = c }) end

  if not send(name, method, stopped) then return nil, OLD:format(name) end
  sleep(SETTLE)
  -- With a transmission at a stop, only the side the engine turns still moves.
  if spec.transmission then spec.cog = speedOf(name) == 0 end
  spec.rpm = inputOf(spec)
  for _, other in ipairs(fed) do
    if inputOf(other) == 0 then return nil, ("%s cuts off the other parts too, so it can't be used."):format(name) end
  end
  if spec.rpm == 0 then return nil, NO_ROTATION:format(name) end
  return spec
end

--- What a part does now, for Motors.restore: only a speed controller keeps a
--- speed of its own.
function Motors.before(spec)
  if not spec.name then return nil end
  local ok, v = pcall(peripheral.call, spec.name, "getTargetSpeed")
  return ok and v or nil
end

--- It's not part of the miner: back to its own speed, or to redstone.
function Motors.restore(spec, before)
  if not spec.name then
    pcall(peripheral.call, Motors.block(spec), "releaseSignal")
    if spec.brake then pcall(peripheral.call, spec.brake, "setBrake", 0) end
  elseif type(before) == "number" then
    pcall(peripheral.call, spec.name, "setTargetSpeed", before)
  end
end

return Motors
