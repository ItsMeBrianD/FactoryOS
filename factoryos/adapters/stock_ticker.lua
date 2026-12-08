-- adapters/stock_ticker.lua
-- Wraps Create's Stock Ticker peripheral and normalises what it returns.
--
-- Every call into the real peripheral goes through METHODS below. If a Create
-- update renames something (or the names turn out different on your version),
-- this table is the only place that needs to change. Run
-- `/factoryos/tools/probe` in-game to see the real method names.

local util = require("core.util")

local METHODS = {
  stock = "stock",                    -- stock([detailed]) -> { {name=, count=, ...}, ... }
  request = "requestFiltered",        -- requestFiltered(address, filter...) -> count
}

local StockTicker = {}
StockTicker.__index = StockTicker

StockTicker.METHODS = METHODS

function StockTicker.new(peripheralHandle, name)
  return setmetatable({
    p = peripheralHandle,
    name = name,
    detailed = true,  -- ask for display names; dropped automatically if unsupported
  }, StockTicker)
end

function StockTicker:supports(method)
  local real = METHODS[method] or method
  return self.p ~= nil and type(self.p[real]) == "function"
end

--- Call a peripheral method by its logical name, protected.
-- Returns ok, result...
function StockTicker:call(method, ...)
  local real = METHODS[method] or method
  local fn = self.p and self.p[real]
  if type(fn) ~= "function" then
    return false, ("stock ticker has no method '%s'"):format(real)
  end
  return pcall(fn, ...)
end

--- Pull the raw item list, preferring detailed output.
function StockTicker:rawStock()
  if self.detailed then
    local ok, result = self:call("stock", true)
    if ok and type(result) == "table" then return result end
    self.detailed = false
  end
  local ok, result = self:call("stock")
  if not ok then return nil, result end
  if type(result) ~= "table" then
    return nil, "stock() returned " .. type(result)
  end
  return result
end

--- Current network stock as a list of
--   { key = "name#nbt", name = "minecraft:iron_ingot",
--     displayName = "Iron Ingot", count = 123 }
-- Entries for the same item are merged. Returns nil, err on failure.
function StockTicker:getStock()
  local raw, err = self:rawStock()
  if not raw then return nil, err end

  local byKey, list = {}, {}
  for _, item in pairs(raw) do
    if type(item) == "table" and item.name then
      local key = item.name
      if item.nbt then key = key .. "#" .. tostring(item.nbt) end

      local entry = byKey[key]
      if not entry then
        entry = {
          key = key,
          name = item.name,
          displayName = item.displayName or util.prettyName(item.name),
          count = 0,
        }
        byKey[key] = entry
        list[#list + 1] = entry
      end
      entry.count = entry.count + (tonumber(item.count) or 0)
    end
  end
  return list
end

--- Send up to `count` of `item` from the network to `address` as packages.
-- Returns the number of items the network accepted, or nil, err.
function StockTicker:requestItem(address, item, count)
  local ok, result = self:call("request", address, { name = item, _requestCount = count })
  if not ok then return nil, tostring(result) end
  return tonumber(result) or 0
end

return StockTicker
