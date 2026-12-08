-- services/stock.lua
-- Holds the latest stock snapshot and tracks how counts are trending.
-- Knows nothing about drawing; views read from it.

local Stock = {}
Stock.__index = Stock

--- opts.trendWindow: seconds between trend baselines (default 60)
function Stock.new(opts)
  opts = opts or {}
  return setmetatable({
    adapter = nil,
    items = {},
    byKey = {},
    updatedAt = nil,      -- os.epoch("utc") of last good refresh
    error = nil,          -- string when the last refresh failed
    trendWindow = (opts.trendWindow or 60) * 1000,
    baseline = nil,       -- key -> count at baselineAt
    baselineAt = nil,
  }, Stock)
end

function Stock:setAdapter(adapter)
  self.adapter = adapter
end

function Stock:refresh()
  if not self.adapter then
    self.error = "No Stock Ticker found"
    return false
  end

  local list, err = self.adapter:getStock()
  if not list then
    self.error = tostring(err)
    return false
  end

  local now = os.epoch("utc")
  if not self.baseline or now - self.baselineAt >= self.trendWindow then
    -- Roll the baseline forward to the previous snapshot so trends stay
    -- visible for a whole window instead of flashing for one refresh.
    local base = {}
    if self.baseline then
      for key, item in pairs(self.byKey) do base[key] = item.count end
    else
      for _, item in ipairs(list) do base[item.key] = item.count end
    end
    self.baseline, self.baselineAt = base, now
  end

  local byKey = {}
  for _, item in ipairs(list) do
    local before = self.baseline[item.key]
    item.delta = before and (item.count - before) or 0
    byKey[item.key] = item
  end

  self.items, self.byKey = list, byKey
  self.updatedAt, self.error = now, nil
  return true
end

local SORTS = {
  count = function(a, b)
    if a.count ~= b.count then return a.count > b.count end
    return a.displayName < b.displayName
  end,
  name = function(a, b)
    return a.displayName:lower() < b.displayName:lower()
  end,
}

Stock.SORT_MODES = { "count", "name" }

function Stock:sorted(mode)
  local out = {}
  for i, item in ipairs(self.items) do out[i] = item end
  table.sort(out, SORTS[mode] or SORTS.count)
  return out
end

function Stock:totals()
  local total = 0
  for _, item in ipairs(self.items) do total = total + item.count end
  return #self.items, total
end

return Stock
