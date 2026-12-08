-- services/alerts.lua
-- Low-stock alerts. Each threshold says "warn me when the network holds fewer
-- than N of this item". After every stock refresh, `alerts:check(stock)`
-- compares counts against thresholds and calls `onEvent` when an item goes
-- low, stays low long enough to deserve a reminder, or is restocked.
-- Knows nothing about sound or drawing; apps decide what an event does.
--
-- Settings: /factoryos/config/alerts.cfg (re-read when the file changes)
--   enabled          false = no alerts
--   thresholds       { ["minecraft:iron_ingot"] = 64, ... }
--   remindMinutes    repeat the alert while still low; 0 = alert once
--   announceRestock  also send an event when a low item is back above its threshold
--
-- Events: { kind = "low"|"restocked", item, label, count, threshold, reminder }

local util = require("core.util")
local log = require("core.log")

local Alerts = {}
Alerts.__index = Alerts

local DEFAULTS = {
  enabled = true,
  thresholds = {},
  remindMinutes = 10,
  announceRestock = true,
}

local function modified(path)
  if fs.attributes then
    local ok, attr = pcall(fs.attributes, path)
    if ok and attr then return attr.modified end
  end
  return nil
end

--- opts.config: core.config; opts.name: config name (default "alerts");
--- opts.onEvent(event): called for each alert event
function Alerts.new(opts)
  local self = setmetatable({
    config = opts.config,
    name = opts.name or "alerts",
    onEvent = opts.onEvent or function() end,
    low = {},        -- item -> { since = ms, alertedAt = ms }
    counts = {},     -- item -> count at the last check
    labels = {},     -- item -> display name seen in stock
    mtime = nil,
  }, Alerts)
  self:load()
  return self
end

function Alerts:load()
  self.cfg = self.config.load(self.name, DEFAULTS)
  if type(self.cfg.thresholds) ~= "table" then self.cfg.thresholds = {} end
  self.mtime = modified(self.config.path(self.name))
end

function Alerts:save()
  self.config.save(self.name, self.cfg)
  self.mtime = modified(self.config.path(self.name))
end

function Alerts:reloadIfChanged()
  local m = modified(self.config.path(self.name))
  if m and m ~= self.mtime then
    log.info("alerts: config changed, reloading")
    self:load()
  end
end

function Alerts:isEnabled() return self.cfg.enabled ~= false end

--- Set (or with n <= 0 / nil, remove) the threshold for an item id.
function Alerts:setThreshold(item, n)
  item = tostring(item or ""):gsub("^%s+", ""):gsub("%s+$", "")
  if item == "" then return false end
  if not item:find(":", 1, true) then item = "minecraft:" .. item end
  n = math.floor(tonumber(n) or 0)
  self.cfg.thresholds[item] = n > 0 and n or nil
  if n <= 0 then self.low[item] = nil end
  self:save()
  return true, item
end

--- Thresholds as a sorted list:
--- { { item, label, threshold, count, low, since = epoch ms|nil }, ... }
function Alerts:list()
  local out = {}
  for item, threshold in pairs(self.cfg.thresholds) do
    local state = self.low[item]
    out[#out + 1] = {
      item = item, label = self.labels[item] or util.prettyName(item),
      threshold = threshold, count = self.counts[item],
      low = state ~= nil, since = state and state.since or nil,
    }
  end
  table.sort(out, function(a, b) return a.item < b.item end)
  return out
end

--- Items currently below their threshold (same shape as list()).
function Alerts:lowItems()
  local out = {}
  for _, entry in ipairs(self:list()) do
    if entry.low then out[#out + 1] = entry end
  end
  return out
end

local function totalsByItem(stock)
  local totals, labels = {}, {}
  for _, entry in ipairs(stock.items or {}) do
    totals[entry.name] = (totals[entry.name] or 0) + (entry.count or 0)
    labels[entry.name] = labels[entry.name] or entry.displayName
  end
  return totals, labels
end

--- Compare the latest snapshot to the thresholds. Call after a good refresh.
function Alerts:check(stock, now)
  if not self:isEnabled() or not stock or not stock.updatedAt then return end
  now = now or os.epoch("utc")
  local totals, labels = totalsByItem(stock)
  local remindMs = (tonumber(self.cfg.remindMinutes) or 0) * 60000

  for item, threshold in pairs(self.cfg.thresholds) do
    threshold = tonumber(threshold) or 0
    local count = totals[item] or 0
    self.counts[item] = count
    if labels[item] then self.labels[item] = labels[item] end
    local event = {
      item = item, label = labels[item] or util.prettyName(item),
      count = count, threshold = threshold,
    }
    local state = self.low[item]
    if count < threshold then
      if not state then
        self.low[item] = { since = now, alertedAt = now }
        event.kind = "low"
        self.onEvent(event)
      elseif remindMs > 0 and now - state.alertedAt >= remindMs then
        state.alertedAt = now
        event.kind, event.reminder = "low", true
        self.onEvent(event)
      end
    elseif state then
      self.low[item] = nil
      if self.cfg.announceRestock ~= false then
        event.kind = "restocked"
        self.onEvent(event)
      end
    end
  end

  -- Forget items whose thresholds were removed by hand.
  for item in pairs(self.low) do
    if not self.cfg.thresholds[item] then self.low[item] = nil end
  end
end

--- Short human text for an event: "Low: Iron Ingot 12/64".
function Alerts.describe(event)
  local prefix = event.kind == "restocked" and "Restocked" or "Low"
  return ("%s: %s %s/%s"):format(prefix, event.label,
    util.formatCount(event.count), util.formatCount(event.threshold))
end

return Alerts
