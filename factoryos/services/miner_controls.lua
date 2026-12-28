-- services/miner_controls.lua
-- A miner's controls (apps/miner.lua): the driver's control desk, wired with
-- Drive-By-Sable cables to channels of a Multi-Channel Cable Bus that touches
-- the miner's computer (or its Avionics Controller).
--
-- inputs (config/miner.cfg, filled in by ui/miner_setup.lua):
--   { [control] = { bus = "<peripheral>", channel = 3, toggle = true? }, ... }
-- Controls: left, right, forward, back, drill, hold. toggle = a push button:
-- press for on, press again for off.

local util = require("core.util")

local Controls = {}
Controls.__index = Controls

Controls.BUS_TYPE = "multi_channel_cable_bus"

function Controls.buses()
  local out = {}
  for _, name in ipairs(peripheral.getNames()) do
    if peripheral.hasType(name, Controls.BUS_TYPE) then out[#out + 1] = name end
  end
  table.sort(out)
  return out
end

--- Every channel of every bus: { [bus] = { [channel] = 0..15 } }. A bus that
--- can't be read is left out.
function Controls.snapshot(names)
  local out, jobs = {}, {}
  for _, name in ipairs(names or Controls.buses()) do
    jobs[#jobs + 1] = function()
      local ok, channels = pcall(peripheral.call, name, "getAllInputs")
      if ok and type(channels) == "table" then out[name] = channels end
    end
  end
  if #jobs > 0 then parallel.waitForAll(util.unpack(jobs)) end
  return out
end

--- The channel that rose most between two snapshots: bus, channel (or nil).
function Controls.risen(before, after)
  local bus, channel, best = nil, nil, 0
  for name, channels in pairs(after) do
    for c, v in pairs(channels) do
      local d = v - ((before[name] or {})[c] or 0)
      if d > best then bus, channel, best = name, c, d end
    end
  end
  return bus, channel
end

function Controls.new(inputs)
  local self = setmetatable({ inputs = {}, buses = {}, on = {}, was = {} }, Controls)
  local seen = {}
  for control, input in pairs(inputs) do
    if type(input) == "table" and input.bus then
      self.inputs[control] = input
      if not seen[input.bus] then
        seen[input.bus] = true
        self.buses[#self.buses + 1] = input.bus
      end
    end
  end
  return self
end

--- { [control] = 0..1 }, and the name of a cable bus that can't be read (or
--- nil). Then every control reads 0, so the miner stops.
function Controls:read()
  local values, snap = {}, Controls.snapshot(self.buses)
  for _, name in ipairs(self.buses) do
    if not snap[name] then
      self.on = {}   -- a drill that was toggled on must not come back by itself
      return values, name
    end
  end
  for control, input in pairs(self.inputs) do
    local v = (tonumber(snap[input.bus][input.channel]) or 0) / 15
    if input.toggle then
      local down = v > 0
      if down and not self.was[control] then self.on[control] = not self.on[control] end
      self.was[control] = down
      v = self.on[control] and 1 or 0
    end
    values[control] = v
  end
  return values, nil
end

return Controls
