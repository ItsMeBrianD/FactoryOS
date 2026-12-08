-- adapters/kinetic.lua
-- Reads Create's kinetic gauges (Stressometer, Speedometer) and logistics
-- blocks (Packager, Frogport, Postbox) through CC: Tweaked.
--
-- Every call into a real peripheral goes through METHODS below, each with a
-- list of names to try, so a Create update that renames something is a
-- one-line fix. Run `/factoryos/tools/probe` in-game to see the real names.
-- All calls are protected: a missing or failing method gives nil, err.

local METHODS = {
  speed    = { "getSpeed" },                       -- Speedometer: RPM, signed
  stress   = { "getStress" },                      -- Stressometer: SU in use
  capacity = { "getStressCapacity", "getCapacity" }, -- Stressometer: SU available
  address  = { "getAddress" },                     -- Packager / Frogport / Postbox
}

local Kinetic = {}
Kinetic.__index = Kinetic
Kinetic.METHODS = METHODS

--- kind: "stress" | "speed" | "logistics"
function Kinetic.new(p, name, kind)
  return setmetatable({ p = p, name = name, kind = kind }, Kinetic)
end

--- Which real method name answers logical `method`, or nil.
function Kinetic:method(method)
  if not self.p then return nil end
  for _, real in ipairs(METHODS[method] or { method }) do
    if type(self.p[real]) == "function" then return real end
  end
  return nil
end

function Kinetic:supports(method) return self:method(method) ~= nil end

--- Protected call by logical name. Returns value or nil, err.
function Kinetic:call(method, ...)
  local real = self:method(method)
  if not real then return nil, "no method " .. tostring((METHODS[method] or {})[1] or method) end
  local ok, result = pcall(self.p[real], ...)
  if not ok then return nil, tostring(result) end
  return result
end

local function number(v, err)
  if v == nil then return nil, err end
  local n = tonumber(v)
  if not n then return nil, "not a number: " .. tostring(v) end
  return n
end

--- One reading: { speed = rpm } or { stress = su, capacity = su }
--- or { address = "..." }. Returns nil, err when the gauge can't be read.
function Kinetic:read()
  if self.kind == "speed" then
    local speed, err = number(self:call("speed"))
    if not speed then return nil, err end
    return { speed = speed }
  elseif self.kind == "stress" then
    local stress, err = number(self:call("stress"))
    if not stress then return nil, err end
    local capacity, err2 = number(self:call("capacity"))
    if not capacity then return nil, err2 end
    return { stress = stress, capacity = capacity }
  end
  local out = {}
  if self:supports("address") then
    local addr = self:call("address")
    if addr ~= nil and addr ~= "" then out.address = tostring(addr) end
  end
  return out
end

return Kinetic
