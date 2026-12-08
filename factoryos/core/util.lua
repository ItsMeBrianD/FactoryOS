-- core/util.lua
-- Small, dependency-free helpers shared across FactoryOS.

local util = {}

--- "create:andesite_alloy" -> "Andesite Alloy"
function util.prettyName(id)
  local name = tostring(id):match(":(.+)$") or tostring(id)
  name = name:gsub("[_/]", " ")
  return (name:gsub("(%a)([%w']*)", function(first, rest)
    return first:upper() .. rest
  end))
end

--- 950 -> "950", 12345 -> "12.3k", 4500000 -> "4.5M"
function util.formatCount(n)
  n = tonumber(n) or 0
  local abs = math.abs(n)
  if abs < 10000 then
    return tostring(math.floor(n))
  elseif abs < 1000000 then
    return ("%.1fk"):format(n / 1000)
  elseif abs < 1000000000 then
    return ("%.1fM"):format(n / 1000000)
  end
  return ("%.1fB"):format(n / 1000000000)
end

--- Cut a string to `width` characters, marking the cut with "..".
function util.truncate(str, width)
  str = tostring(str)
  if width <= 0 then return "" end
  if #str <= width then return str end
  if width <= 2 then return str:sub(1, width) end
  return str:sub(1, width - 2) .. ".."
end

--- First of `alternatives` (a string or a list, longest first) that fits in
--- `width`; if none does, the last one truncated.
function util.fit(alternatives, width)
  if type(alternatives) ~= "table" then return util.truncate(alternatives or "", width) end
  for _, str in ipairs(alternatives) do
    if #str <= width then return str end
  end
  return util.truncate(alternatives[#alternatives] or "", width)
end

function util.padRight(str, width)
  str = util.truncate(str, width)
  return str .. (" "):rep(width - #str)
end

function util.padLeft(str, width)
  str = util.truncate(str, width)
  return (" "):rep(width - #str) .. str
end

function util.copy(tbl)
  if type(tbl) ~= "table" then return tbl end
  local out = {}
  for k, v in pairs(tbl) do out[k] = util.copy(v) end
  return out
end

--- Recursively fill missing keys of `target` from `defaults`. Returns target.
function util.applyDefaults(target, defaults)
  for k, v in pairs(defaults) do
    if target[k] == nil then
      target[k] = util.copy(v)
    elseif type(v) == "table" and type(target[k]) == "table" then
      util.applyDefaults(target[k], v)
    end
  end
  return target
end

--- Seconds as a short human string: 4 -> "4s", 125 -> "2m".
function util.formatAge(seconds)
  seconds = math.max(0, math.floor(seconds))
  if seconds < 60 then return seconds .. "s" end
  if seconds < 3600 then return math.floor(seconds / 60) .. "m" end
  return math.floor(seconds / 3600) .. "h"
end

--- Rotation as "32 RPM CW", "32 RPM CCW" or "0 RPM" instead of a signed
--- number. `direction` ("CW"/"CCW", sent by the main computer) wins over the
--- sign of `speed` (positive = clockwise). `unit` defaults to " RPM".
function util.formatRpm(speed, direction, unit)
  speed = tonumber(speed) or 0
  unit = unit or " RPM"
  local rpm = math.floor(math.abs(speed) + 0.5)
  if rpm == 0 then return "0" .. unit end
  direction = direction or (speed > 0 and "CW" or "CCW")
  return rpm .. unit .. " " .. direction
end

util.unpack = table.unpack or unpack

return util
