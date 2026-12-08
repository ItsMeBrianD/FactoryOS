-- services/bridge.lua
-- Advanced Peripherals ME Bridge (Applied Energistics 2) / RS Bridge
-- (Refined Storage): what is in that storage system, shown on the monitor's
-- "Storage" page with the same grid (and trends) as Create stock.
--
-- Started by addons/advancedperipherals.lua when an ME or RS Bridge is
-- attached to main (feature "ap.storage"). ME wins when both are attached.
--
-- AP 1.21.1 API (docs.advanced-peripherals.de/0.7/peripherals/me_bridge, rs_bridge):
--   listItems() -> { { name, amount, displayName, nbt?, fingerprint?, ... } }
--   ME: getUsedItemStorage(), getTotalItemStorage(), getEnergyUsage()
--   RS: getMaxItemDiskStorage(), getEnergyUsage()
-- Newer builds may call it getItems() / count: both are accepted.

local Stock = require("services.stock")
local util = require("core.util")

local Bridge = {}
Bridge.__index = Bridge

Bridge.REFRESH_SECONDS = 5

--- Adapter with the same getStock() as adapters/stock_ticker.lua.
local Adapter = {}
Adapter.__index = Adapter
Bridge.Adapter = Adapter

function Adapter.new(p, name)
  return setmetatable({ p = p, name = name }, Adapter)
end

function Adapter:getStock()
  local fn = self.p.listItems or self.p.getItems
  if type(fn) ~= "function" then return nil, "bridge has no listItems()" end
  local ok, raw, err = pcall(fn)
  if not ok then return nil, tostring(raw) end
  if type(raw) ~= "table" then return nil, tostring(err or "listItems() failed (not connected?)") end
  local byKey, list = {}, {}
  for _, item in pairs(raw) do
    if type(item) == "table" and item.name then
      local key = item.name .. (item.nbt and ("#" .. tostring(item.nbt)) or "")
      local e = byKey[key]
      if not e then
        local dn = item.displayName
        if type(dn) == "string" then dn = dn:gsub("^%[(.*)%]$", "%1") end
        e = { key = key, name = item.name, displayName = dn or util.prettyName(item.name), count = 0 }
        byKey[key] = e
        list[#list + 1] = e
      end
      e.count = e.count + (tonumber(item.amount) or tonumber(item.count) or 0)
    end
  end
  return list
end

local function call(p, method)
  if type(p[method]) ~= "function" then return nil end
  local ok, v = pcall(p[method])
  return ok and tonumber(v) or nil
end

function Adapter:stats()
  local p = self.p
  return {
    used = call(p, "getUsedItemStorage"),
    total = call(p, "getTotalItemStorage") or call(p, "getMaxItemDiskStorage"),
    energy = call(p, "getEnergyUsage"),
  }
end

--- env: { caps } (+ env.onItems(list) to spot mod items)
function Bridge.new(env)
  local self = setmetatable({ env = env, stock = Stock.new({}), wait = 0, stats = {} }, Bridge)
  self:setDevices()
  return self
end

function Bridge:setDevices()
  local caps = self.env.caps
  local p, name = caps:first("me_bridge")
  self.kind = "ME"
  if not p then p, name = caps:first("rs_bridge"); self.kind = "RS" end
  self.adapter = p and Adapter.new(p, name) or nil
  self.stock:setAdapter(self.adapter)
  self.wait = 0
end

function Bridge:title() return (self.kind or "") .. " storage" end

function Bridge:refresh()
  local ok = self.stock:refresh()
  if self.adapter then self.stats = self.adapter:stats() end
  if ok and self.env.onItems then pcall(self.env.onItems, self.stock.items) end
  return ok
end

function Bridge:tick()
  self.wait = self.wait - 1
  if self.wait > 0 then return end
  self.wait = Bridge.REFRESH_SECONDS
  self:refresh()
end

--- "1.2k types, 45% full" for status rows.
function Bridge:statusText()
  if self.stock.error then return self.stock.error end
  local kinds = #self.stock.items
  local s = self.stats or {}
  if s.used and s.total and s.total > 0 then
    return ("%d kinds, %d%% full"):format(kinds, math.floor(s.used / s.total * 100 + 0.5))
  end
  return ("%d kinds"):format(kinds)
end

return Bridge
