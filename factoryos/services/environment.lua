-- services/environment.lua
-- Advanced Peripherals Environment Detector: weather, daylight, moon phase,
-- biome and dimension where the detector sits. Shown on the "World" pages.
--
-- Started by addons/advancedperipherals.lua when an Environment Detector is
-- attached to main (feature "ap.environment").
--
-- AP 1.21.1 API (docs.advanced-peripherals.de/0.7/peripherals/environment_detector):
--   isRaining(), isThunder(), getDayLightLevel() 0-15, getMoonName(),
--   getBiome(), getDimension(). Each read is protected: a method missing on
--   some version just leaves its field out. 0.8 has getMoon() -> phase, name
--   instead of getMoonName().

local Environment = {}
Environment.__index = Environment

Environment.POLL_SECONDS = 10

function Environment.new(env)
  local self = setmetatable({ env = env, data = nil, wait = 0, error = nil }, Environment)
  self:poll()
  return self
end

local function read(det, method)
  if type(det[method]) ~= "function" then return nil end
  local ok, v = pcall(det[method])
  if ok then return v end
  return nil
end

function Environment:poll()
  local det = self.env.caps:first("environment_detector")
  if not det then self.error = "no Environment Detector"; return false end
  local thunder, rain = read(det, "isThunder"), read(det, "isRaining")
  local moon
  if type(det.getMoon) == "function" then
    local ok, _, name = pcall(det.getMoon)
    if ok and type(name) == "string" then moon = name end
  end
  local biome = read(det, "getBiome")
  self.data = {
    weather = thunder and "thunder" or (rain and "rain") or (rain == false and "clear") or nil,
    daylight = tonumber(read(det, "getDayLightLevel")),
    moon = read(det, "getMoonName") or moon,
    biome = biome and tostring(biome):gsub("^[%w_]+:", "") or nil,
    dimension = read(det, "getDimension"),
  }
  self.error = nil
  return true
end

function Environment:tick()
  self.wait = self.wait - 1
  if self.wait > 0 then return end
  self.wait = Environment.POLL_SECONDS
  self:poll()
end

function Environment:snapshot()
  return self.data
end

--- "Rain, day (12)" style one-liner.
function Environment.describe(d)
  if type(d) ~= "table" then return "?" end
  local parts = {}
  if d.weather then parts[#parts + 1] = d.weather:sub(1, 1):upper() .. d.weather:sub(2) end
  if d.daylight then parts[#parts + 1] = (d.daylight >= 8 and "day" or "night") .. " (" .. d.daylight .. ")" end
  return table.concat(parts, ", ")
end

return Environment
