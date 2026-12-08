-- services/building.lua
-- What a building node knows about its own building, gathered from the
-- peripherals it can reach (directly or over wired modem):
--   * kinetic gauges (Stressometer / Speedometer) -> raw readings for main's
--     machine health page (main does the alerting, services/health.lua)
--   * a Stock Ticker -> the building's own stock
--   * Packagers -> what comes in and goes out, from Create's package events
--     (services/flow.lua): package_received = in, package_created = out.
--     Events arrive as (event, attachmentName, package[, count]) and also
--     come over wired modems.
--
--   local building = Building.new({ root = ROOT })
--   building:attach()                     -- after peripheral changes
--   app:on("package_created", function(...) building:onPackage("out", ...) end)
--   app:on("package_received", function(...) building:onPackage("in", ...) end)

local devices = require("core.devices")
local Kinetic = require("adapters.kinetic")
local StockTicker = require("adapters.stock_ticker")
local Stock = require("services.stock")
local Flow = require("services.flow")
local log = require("core.log")

local Building = {}
Building.__index = Building

Building.MAX_STOCK_ITEMS = 200   -- per report, most plentiful first

--- opts.root: FactoryOS root (flow counts are kept in <root>/data/flow.dat)
--- opts.clock: seconds clock for flow buckets (tests)
function Building.new(opts)
  opts = opts or {}
  return setmetatable({
    gauges = {},          -- Kinetic adapters
    packagers = {},       -- { {name, type, address}, ... }
    tickerName = nil,
    stock = Stock.new({ trendWindow = 60 }),
    flow = Flow.new({
      path = opts.root and fs.combine(opts.root, "data/flow.dat") or nil,
      clock = opts.clock,
    }),
  }, Building)
end

local function isPackager(name)
  local label = devices.typeLabel(name):lower()
  return label:find("packager", 1, true) ~= nil
end

--- Find gauges, Stock Ticker and Packagers again.
function Building:attach()
  self.gauges = {}
  for _, kind in ipairs({ "stressometer", "speedometer" }) do
    for _, found in ipairs(devices.findAll(kind)) do
      local adapter = Kinetic.new(found.device, found.name, kind == "stressometer" and "stress" or "speed")
      adapter.typeLabel = devices.typeLabel(found.name)
      self.gauges[#self.gauges + 1] = adapter
    end
  end

  self.packagers = {}
  for _, found in ipairs(devices.findAll("logistics")) do
    if isPackager(found.name) and not devices.typeLabel(found.name):lower():find("repackager", 1, true) then
      local adapter = Kinetic.new(found.device, found.name, "logistics")
      local reading = adapter:read() or {}
      self.packagers[#self.packagers + 1] = {
        name = found.name, type = devices.typeLabel(found.name), address = reading.address,
      }
    end
  end

  local ticker, tickerName = devices.find("stock_ticker")
  self.tickerName = tickerName
  self.stock:setAdapter(ticker and StockTicker.new(ticker, tickerName))
end

--- Raw gauge readings: { {name, kind, type, speed, stress, capacity, error}, ... }
function Building:readGauges()
  local out = {}
  for _, g in ipairs(self.gauges) do
    local reading, err = g:read()
    local row = { name = g.name, kind = g.kind, type = g.typeLabel }
    if reading then
      row.speed, row.stress, row.capacity = reading.speed, reading.stress, reading.capacity
    else
      row.error = tostring(err or "no reading")
    end
    out[#out + 1] = row
  end
  return out
end

--- Refresh the local Stock Ticker (if any). Returns true when there is one.
function Building:refreshStock()
  if not self.stock.adapter then return false end
  self.stock:refresh()
  return true
end

--- Stock for the report: nil without a Stock Ticker.
function Building:stockPayload()
  if not self.stock.adapter then return nil end
  local items = {}
  for _, item in ipairs(self.stock:sorted("count")) do
    items[#items + 1] = { key = item.key, name = item.name, displayName = item.displayName,
      count = item.count, delta = item.delta or 0 }
    if #items >= Building.MAX_STOCK_ITEMS then break end
  end
  local kinds, total = self.stock:totals()
  return { items = items, kinds = kinds, total = total, error = self.stock.error,
    ticker = self.tickerName }
end

--- Items in a package object: { {name, count}, ... } (merged by name).
function Building.packageItems(pkg)
  if type(pkg) ~= "table" then return {}, nil end
  local raw
  if type(pkg.list) == "function" then
    local ok, result = pcall(pkg.list)
    if ok then raw = result end
  end
  if type(raw) ~= "table" and type(pkg.contents) == "table" then raw = pkg.contents end
  local byName, out = {}, {}
  for _, item in pairs(raw or {}) do
    if type(item) == "table" and item.name then
      local n = tonumber(item.count) or 0
      if not byName[item.name] then
        byName[item.name] = { name = item.name, count = 0 }
        out[#out + 1] = byName[item.name]
      end
      byName[item.name].count = byName[item.name].count + n
    end
  end
  local address
  if type(pkg.getAddress) == "function" then
    local ok, a = pcall(pkg.getAddress)
    if ok then address = a end
  end
  if address == nil and type(pkg.address) == "string" then address = pkg.address end
  return out, address
end

--- A package event: direction "in" (package_received) or "out"
--- (package_created). Only Packagers count (Re-packagers re-pack items that
--- were already counted). Returns the number of items counted.
function Building:onPackage(direction, source, pkg)
  if type(source) == "table" and pkg == nil then source, pkg = nil, source end
  if type(source) == "string" and peripheral.isPresent(source) then
    local label = devices.typeLabel(source):lower()
    if label:find("repackager", 1, true) or label:find("re packager", 1, true) then return 0 end
  end
  local items, address = Building.packageItems(pkg)
  local via = source
  local n, looped = self.flow:record(direction, items, address, via)
  if looped then
    log.warn("flow: loop-back: box to %s packed here came back in via %s (not counted)",
      tostring(address), tostring(source))
    return 0
  end
  log.info("flow: %s %d item(s)%s via %s", direction, n,
    address and address ~= "" and (" to " .. address) or "", tostring(source))
  return n
end

--- Flow for the report: last 10 and 60 minutes plus a per-minute series.
function Building:flowPayload()
  return {
    m10 = self.flow:summary(10),
    m60 = self.flow:summary(60),
    series = self.flow:series(60),
  }
end

return Building
