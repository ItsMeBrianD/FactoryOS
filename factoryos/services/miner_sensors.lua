-- services/miner_sensors.lua
-- What a miner (apps/miner.lua) knows about itself besides driving: cargo,
-- fuel, stress, tilt, tracks on the ground, speed and position. Reads the
-- parts that Create: Avionics' controller bridges to the computer and
-- Propulsion: Simulated's `ship` API; anything that isn't there is left out.
--
--   local r = Sensors.read()     -- waits for the server, so use a coroutine
--   r = { pos = {x,y,z}, heading, speed, cargo = { used, size },
--         fluids = { { name, amount }, ... }, energy = 0..1, engines = { on, total },
--         stress = 0..1, overstressed, pitch, roll,
--         tracks = { down, total }, grip, wheels = { ... } (services/suspension.lua) }
--   Sensors.warnings(r, drive:status()) -> { { text, level = "warn"|"bad" }, ... }

local util = require("core.util")
local Drive = require("services.miner_drive")

local Sensors = {}

Sensors.LIMITS = {
  roll = { 15, 30 }, pitch = { 25, 40 },    -- degrees: warn, bad
  stress = { 0.80, 0.95 },
  cargo = 0.95,
  grip = 0.6,
}

local function call(name, method)
  local ok, a, b = pcall(peripheral.call, name, method)
  if ok then return a, b end
end

local READ = {}   -- peripheral type -> function(name, r)

function READ.gimbal_sensor(name, r)
  local a = call(name, "getAngles")
  if type(a) == "table" then r.pitch, r.roll = tonumber(a[1]), tonumber(a[2]) end
end

function READ.Create_Stressometer(name, r)
  local stress, capacity = call(name, "getStress"), call(name, "getStressCapacity")
  if stress and capacity and capacity > 0 then r.stress = math.max(r.stress or 0, stress / capacity) end
  if call(name, "isOverstressed") then r.overstressed = true end
end

function READ.kinetic_provider(name, r)
  if call(name, "isOverstressed") then r.overstressed = true end
end

function READ.portable_engine(name, r)
  local lit = call(name, "isLit")
  if lit == nil then return end
  r.engines = r.engines or { on = 0, total = 0 }
  r.engines.total = r.engines.total + 1
  if lit then r.engines.on = r.engines.on + 1 end
end

function READ.wheel_mount(name, r)
  local w = { name = name, ext = call(name, "getExtension"), lifted = call(name, "isLiftedUp") == true,
    grip = call(name, "getTouchingFriction") }
  r.wheels = r.wheels or {}
  r.wheels[#r.wheels + 1] = w
  r.tracks = r.tracks or { down = 0, total = 0 }
  r.tracks.total = r.tracks.total + 1
  if not w.lifted then
    r.tracks.down = r.tracks.down + 1
    if type(w.grip) == "number" then r.grip = math.min(r.grip or w.grip, w.grip) end
  end
end

function READ.inventory(name, r)
  local size, list = call(name, "size"), call(name, "list")
  if type(size) ~= "number" or type(list) ~= "table" then return end
  r.cargo = r.cargo or { used = 0, size = 0 }
  r.cargo.size = r.cargo.size + size
  for _ in pairs(list) do r.cargo.used = r.cargo.used + 1 end
end

function READ.fluid_storage(name, r)
  local tanks = call(name, "tanks")
  for _, t in pairs(type(tanks) == "table" and tanks or {}) do
    if t.name then r.byFluid[t.name] = (r.byFluid[t.name] or 0) + (tonumber(t.amount) or 0) end
  end
end

function READ.energy_storage(name, r)
  local e, c = call(name, "getEnergy"), call(name, "getEnergyCapacity")
  if e and c and c > 0 then r.stored, r.capacity = r.stored + e, r.capacity + c end
end

-- First match wins: an engine is read as an engine, not as its fuel slot.
local ORDER = { "gimbal_sensor", "Create_Stressometer", "portable_engine", "wheel_mount", "kinetic_provider",
  "inventory", "fluid_storage", "energy_storage" }

function Sensors.read()
  local r = { byFluid = {}, stored = 0, capacity = 0 }
  local jobs = { function()
    local st = Drive.shipState()
    if not st then return end
    local p, v = st.computerPosition, st.velocity
    r.pos = { x = math.floor(p.x), y = math.floor(p.y), z = math.floor(p.z) }
    r.speed = math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
    r.heading = st.heading % 360
  end }
  for _, name in ipairs(peripheral.getNames()) do
    for _, kind in ipairs(ORDER) do
      if peripheral.hasType(name, kind) then
        jobs[#jobs + 1] = function() READ[kind](name, r) end
        break
      end
    end
  end
  parallel.waitForAll(util.unpack(jobs))   -- all at once: one server tick or two

  r.fluids = {}
  for name, amount in pairs(r.byFluid) do
    r.fluids[#r.fluids + 1] = { name = util.prettyName(name), amount = amount }
  end
  table.sort(r.fluids, function(a, b)
    if a.amount ~= b.amount then return a.amount > b.amount end
    return a.name < b.name
  end)
  if r.capacity > 0 then r.energy = r.stored / r.capacity end
  r.byFluid, r.stored, r.capacity = nil, nil, nil
  return r
end

function Sensors.warnings(r, status)
  local out, L = {}, Sensors.LIMITS
  local function add(level, text) out[#out + 1] = { level = level, text = text } end
  local function level(v, limits)
    if not v then return nil end
    return math.abs(v) >= limits[2] and "bad" or math.abs(v) >= limits[1] and "warn" or nil
  end
  if status.error then add("bad", status.error) end
  if status.hold and status.hold.lost then add("bad", "Lost the tunnel line") end
  local roll, pitch = level(r.roll, L.roll), level(r.pitch, L.pitch)
  if roll then add(roll, ("Leaning %d degrees"):format(math.floor(math.abs(r.roll) + 0.5))) end
  if pitch then add(pitch, ("Pitched %d degrees"):format(math.floor(math.abs(r.pitch) + 0.5))) end
  local stress = level(r.stress, L.stress)
  if r.overstressed then add("bad", "Overstressed")
  elseif stress then add(stress, ("Stress at %d%%"):format(math.floor(r.stress * 100))) end
  if r.cargo and r.cargo.size > 0 and r.cargo.used / r.cargo.size >= L.cargo then add("bad", "Cargo is full") end
  if status.state == "driving" or status.state == "drilling" then
    if r.engines and r.engines.on == 0 then add("bad", "Engine is off") end
    if r.tracks and r.tracks.down * 2 <= r.tracks.total then add("warn", "Tracks off the ground") end
    if r.grip and r.grip < L.grip then add("warn", "Slippery ground") end
  end
  return out
end

return Sensors
