-- core/devices.lua
-- Peripheral auto-detection.
--
-- Every kind of device FactoryOS cares about is registered here with a
-- `match(name)` function that returns a score (higher = better fit) or nil.
-- `devices.find(kind)` picks the best-scoring attached peripheral, so code
-- never hard-codes sides or names. A config value can still pin a specific
-- peripheral name when there are several candidates.
--
--   local mon, monName = devices.find("monitor", cfg.monitor)

local devices = {}

local kinds = {}

--- Does peripheral `name` report `wanted` as one of its types?
local function hasType(name, wanted)
  if peripheral.hasType then
    return peripheral.hasType(name, wanted) == true
  end
  for _, t in ipairs({ peripheral.getType(name) }) do
    if t == wanted then return true end
  end
  return false
end

--- All of a peripheral's types, lower-cased and squashed to [a-z0-9].
local function normalisedTypes(name)
  local out = {}
  for _, t in ipairs({ peripheral.getType(name) }) do
    out[#out + 1] = tostring(t):lower():gsub("[^%w]", "")
  end
  return out
end

local function hasMethods(name, methods)
  local available = {}
  for _, m in ipairs(peripheral.getMethods(name) or {}) do available[m] = true end
  for _, m in ipairs(methods) do
    if not available[m] then return false end
  end
  return true
end

devices.hasType = hasType
devices.hasMethods = hasMethods

--- Register a device kind.
-- spec.match(name) -> score|nil
-- spec.describe(name) -> string (optional, for status output)
function devices.register(kind, spec)
  assert(type(spec.match) == "function", "device kind needs a match function")
  kinds[kind] = spec
end

--- Find every attached peripheral of `kind`, best first.
-- Returns a list of { name = ..., score = ..., device = wrapped }.
function devices.findAll(kind)
  local spec = assert(kinds[kind], "unknown device kind: " .. tostring(kind))
  local found = {}
  for _, name in ipairs(peripheral.getNames()) do
    local ok, score = pcall(spec.match, name)
    if ok and score then
      found[#found + 1] = { name = name, score = score }
    end
  end
  table.sort(found, function(a, b)
    if a.score ~= b.score then return a.score > b.score end
    return a.name < b.name
  end)
  for _, entry in ipairs(found) do entry.device = peripheral.wrap(entry.name) end
  return found
end

--- Find the best peripheral of `kind`.
-- If `preferred` names an attached peripheral that matches, it wins.
-- Returns wrapped, name  (or nil when nothing matches).
function devices.find(kind, preferred)
  local spec = assert(kinds[kind], "unknown device kind: " .. tostring(kind))
  if preferred and peripheral.isPresent(preferred) then
    local ok, score = pcall(spec.match, preferred)
    if ok and score then return peripheral.wrap(preferred), preferred end
  end
  local best = devices.findAll(kind)[1]
  if best then return best.device, best.name end
  return nil
end

function devices.describe(kind, name)
  local spec = kinds[kind]
  if spec and spec.describe then
    local ok, text = pcall(spec.describe, name)
    if ok then return text end
  end
  return name
end

--- True for events that mean the set of peripherals may have changed.
function devices.isChangeEvent(event)
  return event == "peripheral" or event == "peripheral_detach"
end

---------------------------------------------------------------------------
-- Built-in kinds
---------------------------------------------------------------------------

-- Monitors: advanced (colour) first, then biggest.
devices.register("monitor", {
  match = function(name)
    if not hasType(name, "monitor") then return nil end
    local mon = peripheral.wrap(name)
    local w, h = mon.getSize()
    local colour = mon.isColour and mon.isColour()
    return (colour and 1000000 or 0) + w * h
  end,
  describe = function(name)
    local mon = peripheral.wrap(name)
    local w, h = mon.getSize()
    return ("%s (%dx%d, %s)"):format(name, w, h,
      mon.isColour() and "advanced" or "basic")
  end,
})

-- Modems: wireless/ender first (ender modems report isWireless() == true).
devices.register("modem", {
  match = function(name)
    if not hasType(name, "modem") then return nil end
    local modem = peripheral.wrap(name)
    return (modem.isWireless and modem.isWireless()) and 2 or 1
  end,
  describe = function(name)
    local modem = peripheral.wrap(name)
    return ("%s (%s)"):format(name, modem.isWireless() and "wireless" or "wired")
  end,
})

-- Create Stock Ticker. Matched by type name first ("Create_StockTicker" or
-- similar), falling back to "has a stock() method" in case the type changes.
devices.register("stock_ticker", {
  match = function(name)
    for _, t in ipairs(normalisedTypes(name)) do
      if t:find("stockticker", 1, true) then return 2 end
    end
    if hasMethods(name, { "stock" }) then return 1 end
    return nil
  end,
  describe = function(name)
    return ("%s (%s)"):format(name, table.concat({ peripheral.getType(name) }, ", "))
  end,
})

-- Create Redstone Requester. Same idea: type name first, then methods.
devices.register("redstone_requester", {
  match = function(name)
    for _, t in ipairs(normalisedTypes(name)) do
      if t:find("redstonerequester", 1, true) then return 2 end
    end
    if hasMethods(name, { "setRequest", "setAddress", "request" }) then return 1 end
    return nil
  end,
  describe = function(name)
    return ("%s (%s)"):format(name, table.concat({ peripheral.getType(name) }, ", "))
  end,
})

-- Speakers (the block, or a pocket computer's speaker upgrade).
devices.register("speaker", {
  match = function(name)
    if hasType(name, "speaker") then return 2 end
    if hasMethods(name, { "playNote", "playSound" }) then return 1 end
    return nil
  end,
})

-- Any inventory (chests, barrels, ...). Used to look for clipboards.
devices.register("inventory", {
  match = function(name)
    if hasType(name, "inventory") then return 2 end
    if hasMethods(name, { "list", "getItemDetail" }) then return 1 end
    return nil
  end,
})

-- Create kinetic gauges (usually on a wired modem network). Type name first,
-- then "has the methods" in case a Create update renames the type.
devices.register("stressometer", {
  match = function(name)
    for _, t in ipairs(normalisedTypes(name)) do
      if t:find("stressometer", 1, true) then return 2 end
    end
    if hasMethods(name, { "getStress", "getStressCapacity" }) then return 1 end
    return nil
  end,
})

devices.register("speedometer", {
  match = function(name)
    for _, t in ipairs(normalisedTypes(name)) do
      if t:find("speedometer", 1, true) then return 2 end
      if t:find("stressometer", 1, true) then return nil end
    end
    if hasMethods(name, { "getSpeed" }) and not hasMethods(name, { "getStress" }) then return 1 end
    return nil
  end,
})

-- Create 6 logistics blocks with a package address (Packager, Frogport,
-- Postbox). Shown on the Health page with their address.
devices.register("logistics", {
  match = function(name)
    for _, t in ipairs(normalisedTypes(name)) do
      if t:find("packager", 1, true) or t:find("frogport", 1, true)
          or t:find("postbox", 1, true) or t:find("packageport", 1, true) then
        return 2
      end
    end
    return nil
  end,
})

-- Disk drives (installer disks for building nodes, services/provision.lua).
devices.register("drive", {
  match = function(name)
    if hasType(name, "drive") then return 2 end
    if hasMethods(name, { "isDiskPresent", "getMountPath" }) then return 1 end
    return nil
  end,
})

--- First type of a peripheral, prettified: "Create_Stressometer" -> "Stressometer".
function devices.typeLabel(name)
  local t = tostring((peripheral.getType(name)))
  return (t:gsub("^[Cc]reate_", ""):gsub("_", " "))
end

return devices
