-- services/history.lua
-- Stock history in tiers, kept on disk so it survives reboots and chunk unloads.
--
-- Each tier samples every item's count once per `step` seconds and keeps the
-- last `keep` samples (about what a monitor chart can draw):
--     2h  : 1-minute samples       1d  : 10-minute samples
--     1w  : 1-hour samples         30d : 6-hour samples
--
-- On disk (default /factoryos/data/history):
--     keys.txt              "<id> <item key>" per line, append-only
--     <tier>/<segment>.log  one line per sample:
--         K <time> id=count,id=count,...   full snapshot (first line per file/boot)
--         D <time> id=count,...            only the counts that changed
-- A tier's files are segments of ~1/4 of its span; whole files past the span
-- are deleted, so disk use stays flat (a few KB per item in total).
--
--   local h = History.new({ dir = "/factoryos/data/history" })
--   h:load()
--   h:record(os.epoch("utc") / 1000, stock.items)   -- after each refresh
--   local times, values = h:series("minecraft:iron_ingot", "2h")
--   local perHour = h:rate("minecraft:iron_ingot")

local log = require("core.log")

local History = {}
History.__index = History

History.TIERS = {
  { name = "2h",  step = 60,    keep = 120 },
  { name = "1d",  step = 600,   keep = 144 },
  { name = "1w",  step = 3600,  keep = 168 },
  { name = "30d", step = 21600, keep = 120 },
}

local SEGMENTS = 4   -- files per tier span

--- opts.dir: storage folder; opts.minFreeBytes: stop writing below this
function History.new(opts)
  opts = opts or {}
  local self = setmetatable({
    dir = opts.dir or "/factoryos/data/history",
    minFreeBytes = opts.minFreeBytes or 32 * 1024,
    keyToId = {},
    idToKey = {},
    nextId = 1,
    tiers = {},
    byName = {},
    latest = {},        -- id -> latest count seen
    diskFull = false,
  }, History)
  for _, def in ipairs(History.TIERS) do
    local tier = {
      name = def.name, step = def.step, keep = def.keep,
      span = def.step * def.keep,
      segSpan = math.ceil(def.keep / SEGMENTS) * def.step,
      times = {}, vals = {},   -- times[n]; vals[id][n]
      first = 1, last = 0,
      bucket = nil,            -- bucket index currently being filled
      written = nil,           -- id -> count as last written to disk
      segment = nil,           -- segment index of the open file
    }
    self.tiers[#self.tiers + 1] = tier
    self.byName[def.name] = tier
  end
  return self
end

---------------------------------------------------------------------------
-- Item ids
---------------------------------------------------------------------------

function History:keysPath() return fs.combine(self.dir, "keys.txt") end

function History:idFor(key)
  local id = self.keyToId[key]
  if id then return id end
  id = self.nextId
  self.nextId = id + 1
  self.keyToId[key], self.idToKey[id] = id, key
  if self:canWrite() then
    local h = fs.open(self:keysPath(), "a")
    if h then
      h.write(id .. " " .. key .. "\n")
      h.close()
    end
  end
  return id
end

---------------------------------------------------------------------------
-- In-memory tiers
---------------------------------------------------------------------------

local function push(tier, t, state)
  local n = tier.last + 1
  tier.last = n
  tier.times[n] = t
  for id, count in pairs(state) do
    local col = tier.vals[id]
    if not col then col = {}; tier.vals[id] = col end
    col[n] = count
  end
  -- Drop samples that have fallen out of the window.
  local oldest = t - tier.span
  while tier.first <= tier.last and
        (tier.times[tier.first] <= oldest or tier.last - tier.first + 1 > tier.keep) do
    local i = tier.first
    tier.times[i] = nil
    for _, col in pairs(tier.vals) do col[i] = nil end
    tier.first = i + 1
  end
end

---------------------------------------------------------------------------
-- Disk
---------------------------------------------------------------------------

function History:canWrite()
  if self.diskFull then return false end
  local ok, free = pcall(fs.getFreeSpace, self.dir)
  if ok and type(free) == "number" and free < self.minFreeBytes then
    self.diskFull = true
    log.warn("history: disk nearly full (%d bytes free), not saving history", free)
    return false
  end
  return true
end

local function encode(map)
  local parts = {}
  for id, count in pairs(map) do parts[#parts + 1] = id .. "=" .. count end
  table.sort(parts)
  return table.concat(parts, ",")
end

local function decode(str, into)
  for id, count in str:gmatch("(%d+)=(%-?%d+)") do
    into[tonumber(id)] = tonumber(count)
  end
  return into
end

function History:tierDir(tier) return fs.combine(self.dir, tier.name) end

local function segmentFiles(dir)
  local out = {}
  if not fs.exists(dir) then return out end
  for _, name in ipairs(fs.list(dir)) do
    local seg = tonumber(name:match("^(%d+)%.log$"))
    if seg then out[#out + 1] = seg end
  end
  table.sort(out)
  return out
end

function History:prune(tier, now)
  local dir = self:tierDir(tier)
  for _, seg in ipairs(segmentFiles(dir)) do
    if (seg + 1) * tier.segSpan <= now - tier.span then
      fs.delete(fs.combine(dir, seg .. ".log"))
    end
  end
end

function History:write(tier, t, state)
  if not self:canWrite() then return end
  local seg = math.floor(t / tier.segSpan)
  local line
  if seg ~= tier.segment or not tier.written then
    line = "K " .. t .. " " .. encode(state)
  else
    local changed = {}
    for id, count in pairs(state) do
      if tier.written[id] ~= count then changed[id] = count end
    end
    for id in pairs(tier.written) do
      if state[id] == nil then changed[id] = 0 end
    end
    line = "D " .. t .. " " .. encode(changed)
  end

  local dir = self:tierDir(tier)
  if not fs.exists(dir) then fs.makeDir(dir) end
  local h = fs.open(fs.combine(dir, seg .. ".log"), "a")
  if not h then
    log.warn("history: could not write %s", dir)
    return
  end
  h.write(line .. "\n")
  h.close()

  local copy = {}
  for id, count in pairs(state) do copy[id] = count end
  if seg ~= tier.segment then
    tier.segment = seg
    self:prune(tier, t)
  end
  tier.written = copy
end

--- Read keys and every tier's segment files back into memory.
function History:load()
  if not fs.exists(self.dir) then fs.makeDir(self.dir) end

  if fs.exists(self:keysPath()) then
    local h = fs.open(self:keysPath(), "r")
    local text = h.readAll() or ""
    h.close()
    for id, key in text:gmatch("(%d+) ([^\n]+)") do
      id = tonumber(id)
      self.keyToId[key], self.idToKey[id] = id, key
      if id >= self.nextId then self.nextId = id + 1 end
    end
  end

  local now = os.epoch("utc") / 1000
  local samples = 0
  for _, tier in ipairs(self.tiers) do
    self:prune(tier, now)
    local dir = self:tierDir(tier)
    for _, seg in ipairs(segmentFiles(dir)) do
      local h = fs.open(fs.combine(dir, seg .. ".log"), "r")
      local text = h and h.readAll() or ""
      if h then h.close() end
      local state = nil
      for kind, t, body in text:gmatch("([KD]) (%d+) ?([^\n]*)") do
        if kind == "K" then
          state = decode(body, {})
        elseif state then
          decode(body, state)
          for id, count in pairs(state) do
            if count == 0 then state[id] = nil end
          end
        end
        t = tonumber(t)
        if state and t > now - tier.span and t > (tier.times[tier.last] or -1) then
          push(tier, t, state)
          samples = samples + 1
        end
      end
    end
    -- Resume in the current bucket so a quick reboot doesn't double-sample.
    local lastT = tier.times[tier.last]
    if lastT then tier.bucket = math.floor(lastT / tier.step) end
  end
  log.info("history: loaded %d samples for %d items", samples, self.nextId - 1)
end

---------------------------------------------------------------------------
-- Recording
---------------------------------------------------------------------------

--- Feed a fresh stock list ({ key=, count= } entries). `now` in seconds.
function History:record(now, items)
  local state = {}
  for _, item in ipairs(items) do
    if item.count and item.count ~= 0 then
      state[self:idFor(item.key)] = item.count
    end
  end
  self.latest = state

  for _, tier in ipairs(self.tiers) do
    local bucket = math.floor(now / tier.step)
    if bucket ~= tier.bucket then
      tier.bucket = bucket
      local t = math.floor(now)
      push(tier, t, state)
      self:write(tier, t, state)
    end
  end
end

---------------------------------------------------------------------------
-- Queries
---------------------------------------------------------------------------

function History:tier(name) return self.byName[name] end

--- times, values (parallel arrays, oldest first) for one item in one tier.
-- Missing samples (item absent at that time) are reported as 0.
function History:series(key, tierName)
  local tier = self.byName[tierName]
  local id = self.keyToId[key]
  local times, values = {}, {}
  if not tier then return times, values end
  local col = id and tier.vals[id]
  for i = tier.first, tier.last do
    times[#times + 1] = tier.times[i]
    values[#values + 1] = (col and col[i]) or 0
  end
  return times, values
end

--- Items per hour over roughly the last `window` seconds (default 1h), from
-- the finest tier. nil when there isn't enough history yet (< 5 minutes).
function History:rate(key, window, now)
  window = window or 3600
  local tier = self.tiers[1]
  local id = self.keyToId[key]
  if not id or tier.last < tier.first then return nil end
  now = now or tier.times[tier.last]
  local col = tier.vals[id] or {}
  local fromI
  for i = tier.first, tier.last do
    if tier.times[i] >= now - window then fromI = i; break end
  end
  if not fromI then return nil end
  local t0, t1 = tier.times[fromI], tier.times[tier.last]
  if t1 - t0 < 300 then return nil end
  local current = self.latest[id] or col[tier.last] or 0
  return (current - (col[fromI] or 0)) / (t1 - t0) * 3600
end

return History
