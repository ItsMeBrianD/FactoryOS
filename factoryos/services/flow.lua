-- services/flow.lua
-- Counts what goes in and out of a building, from Create package events
-- (a Packager fires package_received when a package arrives and is unpacked,
-- package_created when it packs one to send off).
--
-- Counts go into one-minute buckets (the last `keepMinutes` are kept), so a
-- building can report items per minute over different windows:
--
--   local flow = Flow.new({ path = ROOT .. "/data/flow.dat" })
--   flow:record("in", { {name="minecraft:iron_ore", count=64} }, "smelter")
--   flow:summary(10) -> { minutes, inTotal, outTotal, packagesIn, packagesOut,
--                         items = { {name, inCount, outCount}, ... },
--                         destinations = { {address, count}, ... } }
--   flow:series(60)  -> { {minute, inCount, outCount}, ... } oldest first
--
-- Loop-backs: when one of this building's Packagers unpacks a box that another
-- of its Packagers packed moments earlier (same address, same contents), the
-- box never left. It is not counted as in, the matching out is taken back, and
-- the summary reports it under `returned` so the view can warn about it.

local Flow = {}
Flow.__index = Flow

Flow.KEEP_MINUTES = 60
Flow.LOOP_SECONDS = 60   -- an out box that comes back in within this is a loop-back

local function defaultClock() return os.epoch("utc") / 1000 end

--- opts.path: file to persist buckets (optional); opts.clock: seconds;
--- opts.keepMinutes
function Flow.new(opts)
  opts = opts or {}
  local self = setmetatable({
    path = opts.path,
    clock = opts.clock or defaultClock,
    keep = opts.keepMinutes or Flow.KEEP_MINUTES,
    buckets = {},     -- minute index -> { inItems = {name=n}, outItems = {...}, pin, pout, dest = {addr=n} }
    dirty = false,
    lastEvent = nil,  -- { direction, text, at }
    recentOut = {},   -- { {at, minute, address, sig, items, total, matched}, ... } newest last
  }, Flow)
  self:load()
  return self
end

function Flow:minute(t)
  return math.floor((t or self.clock()) / 60)
end

function Flow:bucket(m)
  local b = self.buckets[m]
  if not b then
    b = { inItems = {}, outItems = {}, pin = 0, pout = 0, dest = {}, ret = 0, retItems = 0, retVia = {} }
    self.buckets[m] = b
  end
  return b
end

function Flow:prune()
  local oldest = self:minute() - self.keep + 1
  for m in pairs(self.buckets) do
    if m < oldest then self.buckets[m] = nil end
  end
end

--- direction: "in" | "out"; items: { {name=, count=}, ... }; address: string?
--- Returns the number of items counted.
--- Contents signature: "name=count;..." sorted, so two boxes compare equal.
function Flow.signature(items)
  local byName = {}
  for _, item in ipairs(items or {}) do
    local n = tonumber(item.count) or 0
    if item.name and n > 0 then byName[item.name] = (byName[item.name] or 0) + n end
  end
  local parts = {}
  for name, n in pairs(byName) do parts[#parts + 1] = name .. "=" .. n end
  table.sort(parts)
  return table.concat(parts, ";")
end

--- An out box from the last LOOP_SECONDS with this address and contents that
--- hasn't been matched yet, or nil.
function Flow:findLoop(address, sig, now)
  if not address or address == "" or sig == "" then return nil end
  for i = #self.recentOut, 1, -1 do
    local o = self.recentOut[i]
    if now - o.at > Flow.LOOP_SECONDS then break end
    if not o.matched and o.address == address and o.sig == sig then return o end
  end
  return nil
end

--- Take a looped-back out box off the counts and note it as returned.
function Flow:undoOut(o, via)
  o.matched = true
  local ob = self.buckets[o.minute]
  if ob then
    ob.pout = math.max(0, ob.pout - 1)
    for _, item in ipairs(o.items) do
      local n = tonumber(item.count) or 0
      if item.name and ob.outItems[item.name] then
        ob.outItems[item.name] = ob.outItems[item.name] - n
        if ob.outItems[item.name] <= 0 then ob.outItems[item.name] = nil end
      end
    end
    if ob.dest[o.address] then
      ob.dest[o.address] = ob.dest[o.address] - o.total
      if ob.dest[o.address] <= 0 then ob.dest[o.address] = nil end
    end
  end
  local b = self:bucket(self:minute())
  b.ret = (b.ret or 0) + 1
  b.retItems = (b.retItems or 0) + o.total
  b.retVia = b.retVia or {}
  local key = o.address .. "|" .. tostring(via or "?")
  b.retVia[key] = (b.retVia[key] or 0) + 1
end

--- via: the Packager that fired the event (optional, used for loop-back notes).
function Flow:record(direction, items, address, via)
  local now = self.clock()
  local sig = Flow.signature(items)
  if direction == "in" then
    local o = self:findLoop(address, sig, now)
    if o then
      self:undoOut(o, via)
      self.lastEvent = { direction = "loop", total = o.total, address = address, at = now }
      self.dirty = true
      return 0, true
    end
  end
  local b = self:bucket(self:minute())
  local into = direction == "in" and b.inItems or b.outItems
  local total = 0
  for _, item in ipairs(items or {}) do
    local n = tonumber(item.count) or 0
    if item.name and n > 0 then
      into[item.name] = (into[item.name] or 0) + n
      total = total + n
    end
  end
  if direction == "in" then
    b.pin = b.pin + 1
  else
    b.pout = b.pout + 1
    if address and address ~= "" then b.dest[address] = (b.dest[address] or 0) + total end
    if total > 0 and address and address ~= "" then
      local copy = {}
      for _, item in ipairs(items or {}) do copy[#copy + 1] = { name = item.name, count = item.count } end
      self.recentOut[#self.recentOut + 1] = { at = now, minute = self:minute(now), address = address,
        sig = sig, items = copy, total = total }
      while #self.recentOut > 64 or (self.recentOut[1] and now - self.recentOut[1].at > Flow.LOOP_SECONDS) do
        table.remove(self.recentOut, 1)
      end
    end
  end
  self.lastEvent = { direction = direction, total = total, address = address, at = self.clock() }
  self.dirty = true
  self:prune()
  return total
end

--- Totals over the last `minutes` minutes (including the current one).
function Flow:summary(minutes)
  minutes = math.max(1, math.min(minutes or self.keep, self.keep))
  local now = self:minute()
  local items, dest = {}, {}
  local out = { minutes = minutes, inTotal = 0, outTotal = 0, packagesIn = 0, packagesOut = 0,
    returned = 0, returnedItems = 0 }
  local via = {}
  for m = now - minutes + 1, now do
    local b = self.buckets[m]
    if b then
      out.packagesIn = out.packagesIn + b.pin
      out.packagesOut = out.packagesOut + b.pout
      for name, n in pairs(b.inItems) do
        items[name] = items[name] or { name = name, inCount = 0, outCount = 0 }
        items[name].inCount = items[name].inCount + n
        out.inTotal = out.inTotal + n
      end
      for name, n in pairs(b.outItems) do
        items[name] = items[name] or { name = name, inCount = 0, outCount = 0 }
        items[name].outCount = items[name].outCount + n
        out.outTotal = out.outTotal + n
      end
      for addr, n in pairs(b.dest) do dest[addr] = (dest[addr] or 0) + n end
      out.returned = out.returned + (b.ret or 0)
      out.returnedItems = out.returnedItems + (b.retItems or 0)
      for key, n in pairs(b.retVia or {}) do via[key] = (via[key] or 0) + n end
    end
  end
  -- Loop-backs: { {address, via, count}, ... } most first
  out.loops = {}
  for key, n in pairs(via) do
    local addr, v = key:match("^(.-)|(.*)$")
    out.loops[#out.loops + 1] = { address = addr, via = v, count = n }
  end
  table.sort(out.loops, function(a, b) return a.count > b.count end)
  out.items = {}
  for _, e in pairs(items) do out.items[#out.items + 1] = e end
  table.sort(out.items, function(a, b)
    local ta, tb = a.inCount + a.outCount, b.inCount + b.outCount
    if ta ~= tb then return ta > tb end
    return a.name < b.name
  end)
  out.destinations = {}
  for addr, n in pairs(dest) do out.destinations[#out.destinations + 1] = { address = addr, count = n } end
  table.sort(out.destinations, function(a, b) return a.count > b.count end)
  return out
end

--- Per-minute totals, oldest first: { {minute, inCount, outCount}, ... }
function Flow:series(minutes)
  minutes = math.max(1, math.min(minutes or self.keep, self.keep))
  local now, out = self:minute(), {}
  for m = now - minutes + 1, now do
    local b, i, o = self.buckets[m], 0, 0
    if b then
      for _, n in pairs(b.inItems) do i = i + n end
      for _, n in pairs(b.outItems) do o = o + n end
    end
    out[#out + 1] = { minute = m, inCount = i, outCount = o }
  end
  return out
end

function Flow:load()
  if not self.path or not fs.exists(self.path) then return end
  local h = fs.open(self.path, "r")
  if not h then return end
  local data = textutils.unserialize(h.readAll() or "")
  h.close()
  if type(data) == "table" and type(data.buckets) == "table" then
    for m, b in pairs(data.buckets) do
      m = tonumber(m)
      if m and type(b) == "table" then
        self.buckets[m] = { inItems = b.inItems or {}, outItems = b.outItems or {},
          pin = tonumber(b.pin) or 0, pout = tonumber(b.pout) or 0, dest = b.dest or {},
          ret = tonumber(b.ret) or 0, retItems = tonumber(b.retItems) or 0, retVia = b.retVia or {} }
      end
    end
    self:prune()
  end
end

--- Write buckets to disk if anything changed. Call every minute or so.
function Flow:save()
  if not self.path or not self.dirty then return false end
  local dir = fs.getDir(self.path)
  if dir ~= "" and not fs.exists(dir) then fs.makeDir(dir) end
  local h = fs.open(self.path, "w")
  if not h then return false end
  h.write(textutils.serialize({ buckets = self.buckets }))
  h.close()
  self.dirty = false
  return true
end

return Flow
