-- services/health.lua
-- Machine health: polls Create's Stressometers and Speedometers (and lists
-- Packagers/Frogports) and reports when a line stalls, slows down or is
-- overstressed. Knows nothing about sound or drawing; apps decide what an
-- event does (main.lua beeps and sends a notice to pocket controllers).
--
-- Settings: /factoryos/config/health.cfg (re-read when the file changes;
-- every gauge found is added with its peripheral name as the label)
--   enabled          false = no alerts (gauges still shown)
--   pollSeconds      how often gauges are read
--   warnPercent      stress at/above this % of capacity = warning
--   graceSeconds     a problem must last this long before it alerts
--   remindMinutes    repeat a problem alert while it lasts; 0 = once
--   announceRecovery send an event when a line is running again
--   invertDirection  false = positive RPM is clockwise (CW); true = flip
--                    CW/CCW if the shown direction is backwards
--   gauges           { ["Create_Stressometer_0"] = { label = "Crusher line",
--                      ignore = false,   -- show, never alert
--                      alwaysOn = false, -- stopped counts as a problem even
--                                        -- if it hasn't run since boot
--                      minRpm = 0,       -- speedometers: alert below this
--                      pair = false },   -- name of the gauge on the same
--                                        -- network (Speedometer + Stressometer
--                                        -- shown and alerted as one line).
--                                        -- Giving the two the same label
--                                        -- links them too.
--                    ... }
--
-- Statuses (severity): ok/idle/ignored/missing (0), high (1),
--   over/stopped/slow/lost/error (2)
-- A "line" is one gauge, or a linked Speedometer + Stressometer pair; rows,
-- statuses and alerts are per line (a pair stalling alerts once).
-- Events: { kind = "problem"|"warn"|"recovered", gauge = row, reminder }

local log = require("core.log")
local util = require("core.util")

local Health = {}
Health.__index = Health

local DEFAULTS = {
  enabled = true,
  pollSeconds = 2,
  warnPercent = 90,
  graceSeconds = 6,
  remindMinutes = 10,
  announceRecovery = true,
  invertDirection = false,
  gauges = {},
}

local SEVERITY = {
  ok = 0, idle = 0, ignored = 0, missing = 0,
  high = 1,
  over = 2, stopped = 2, slow = 2, lost = 2, error = 2,
}
Health.SEVERITY = SEVERITY

local HYSTERESIS = 5   -- % below warnPercent before a warning clears

local function modified(path)
  if fs.attributes then
    local ok, attr = pcall(fs.attributes, path)
    if ok and attr then return attr.modified end
  end
  return nil
end

--- opts.config: core.config; opts.name: config name (default "health");
--- opts.onEvent(event); opts.clock(): ms (default os.epoch("utc"))
function Health.new(opts)
  local self = setmetatable({
    config = opts.config,
    name = opts.name or "health",
    onEvent = opts.onEvent or function() end,
    clock = opts.clock or function() return os.epoch("utc") end,
    gauges = {},      -- name -> state (see poll)
    lines = {},       -- line key -> alert state { status, since, alerted, alertedAt }
    order = {},       -- names, sorted for display
    logistics = {},   -- { {name, label, type, address, adapter}, ... }
    updatedAt = nil,
    changed = false,  -- something visible changed in the last poll
    mtime = nil,
  }, Health)
  self:load()
  return self
end

function Health:load()
  self.cfg = self.config.load(self.name, DEFAULTS)
  if type(self.cfg.gauges) ~= "table" then self.cfg.gauges = {} end
  self.mtime = modified(self.config.path(self.name))
end

function Health:save()
  self.config.save(self.name, self.cfg)
  self.mtime = modified(self.config.path(self.name))
end

function Health:reloadIfChanged()
  local m = modified(self.config.path(self.name))
  if m and m ~= self.mtime then
    log.info("health: config changed, reloading")
    self:load()
    self:sortOrder()
    self.changed = true
  end
end

function Health:isEnabled() return self.cfg.enabled ~= false end
function Health:pollSeconds() return math.max(1, tonumber(self.cfg.pollSeconds) or 2) end

--- Settings for one gauge (always a table).
function Health:gaugeCfg(name, kind)
  local g = self.cfg.gauges[name]
  if type(g) ~= "table" then
    g = { label = name, ignore = false, alwaysOn = false, minRpm = 0, pair = false, kind = kind }
    self.cfg.gauges[name] = g
  end
  return g
end

function Health:label(name)
  local g = self.cfg.gauges[name]
  return type(g) == "table" and g.label and tostring(g.label) ~= "" and tostring(g.label) or name
end

function Health:sortOrder()
  local names = {}
  for name in pairs(self.gauges) do names[#names + 1] = name end
  table.sort(names, function(a, b)
    local la, lb = self:label(a):lower(), self:label(b):lower()
    if la ~= lb then return la < lb end
    return a < b
  end)
  self.order = names
end

--- Hand over the attached gauges and logistics blocks (adapters/kinetic.lua
--- instances). New gauges are added to health.cfg; gauges that vanish after
--- being seen are kept and reported as "lost" (cable cut, chunk unloaded).
function Health:setDevices(gauges, logistics)
  local seen, added = {}, false
  for _, adapter in ipairs(gauges or {}) do
    seen[adapter.name] = true
    if type(self.cfg.gauges[adapter.name]) ~= "table" then
      self:gaugeCfg(adapter.name, adapter.kind)
      added = true
      log.info("health: new %s gauge %s", adapter.kind, adapter.name)
    end
    local st = self.gauges[adapter.name]
    if not st then
      st = { name = adapter.name, status = "idle" }
      self.gauges[adapter.name] = st
    end
    st.adapter, st.kind, st.wasSeen = adapter, adapter.kind, true
    local g = self.cfg.gauges[adapter.name]
    if g.kind ~= adapter.kind then g.kind = adapter.kind; added = true end
  end
  for name, st in pairs(self.gauges) do
    if not seen[name] then st.adapter = nil end
  end
  -- Configured gauges never seen this boot: list them as missing.
  for name, g in pairs(self.cfg.gauges) do
    if not self.gauges[name] and type(g) == "table" then
      self.gauges[name] = { name = name, status = "missing", kind = g.kind }
    end
  end
  if added then self:save() end

  self.logistics = {}
  for _, adapter in ipairs(logistics or {}) do
    self.logistics[#self.logistics + 1] = {
      name = adapter.name, adapter = adapter,
      type = adapter.typeLabel or adapter.name,
    }
  end
  table.sort(self.logistics, function(a, b) return a.name < b.name end)
  self:sortOrder()
  self.changed = true
end

--- Work out a gauge's status from its latest reading. `expectRunning`:
--- the line has run since boot (or is marked always on).
function Health:classify(st, g, expectRunning)
  if g.ignore then return "ignored" end
  if not st.adapter then
    return st.wasSeen and "lost" or "missing"
  end
  if st.error then return "error" end
  expectRunning = expectRunning or st.everRan or g.alwaysOn

  if st.kind == "stress" then
    local stress, cap = st.stress or 0, st.capacity or 0
    if cap <= 0 then
      if stress > 0 then return "over" end
      return expectRunning and "stopped" or "idle"
    end
    if stress > cap then return "over" end
    local pct = stress / cap * 100
    local warn = tonumber(self.cfg.warnPercent) or 90
    if pct >= warn or (st.status == "high" and pct >= warn - HYSTERESIS) then return "high" end
    return "ok"
  end

  local rpm = math.abs(st.speed or 0)
  if rpm == 0 then return expectRunning and "stopped" or "idle" end
  local minRpm = tonumber(g.minRpm) or 0
  if minRpm > 0 and rpm < minRpm then return "slow" end
  return "ok"
end

-- Which member status a line shows when both gauges report something.
local PRIORITY = { over = 9, slow = 8, stopped = 7, lost = 6, error = 5, high = 4,
  ok = 3, idle = 2, missing = 1, ignored = 0 }

--- One-line human description of a line's state: "High stress: Crusher 93%".
function Health.describe(row)
  local label = row.label or row.name
  local s = row.status
  if s == "over" then
    if (row.capacity or 0) <= 0 then return ("Overstressed: %s (no power)"):format(label) end
    return ("Overstressed: %s %d/%d SU"):format(label, row.stress or 0, row.capacity or 0)
  elseif s == "high" then
    return ("High stress: %s %d%%"):format(label, row.percent or 0)
  elseif s == "stopped" then
    if row.speed == nil then return ("Stopped: %s (no power)"):format(label) end
    return ("Stopped: %s (0 RPM)"):format(label)
  elseif s == "slow" then
    return ("Slow: %s %s (min %d RPM)"):format(label, util.formatRpm(row.speed, row.direction), row.minRpm or 0)
  elseif s == "lost" then
    return ("Disconnected: %s"):format(label)
  elseif s == "error" then
    return ("Can't read %s: %s"):format(label, tostring(row.error))
  elseif s == "recovered" then
    return ("Running again: %s"):format(label)
  end
  return label
end

--- The partner a gauge is linked with, if both exist and the link is mutual
--- or one-sided (either side's `pair` counts).
function Health:partner(name)
  local g = self.cfg.gauges[name]
  local other = type(g) == "table" and g.pair or nil
  if type(other) == "string" and other ~= name and self.gauges[other] then return other end
  for n, og in pairs(self.cfg.gauges) do
    if n ~= name and type(og) == "table" and og.pair == name and self.gauges[n] then return n end
  end
  -- Same name = same line: a Speedometer and a Stressometer given the same
  -- label (and no explicit pair) are linked, if exactly one such match exists.
  if type(g) ~= "table" or g.pair then return nil end
  local myKind = self.gauges[name] and self.gauges[name].kind or g.kind
  local label = self:label(name)
  if label == name then return nil end
  local match
  for n, og in pairs(self.cfg.gauges) do
    local st = self.gauges[n]
    local kind = st and st.kind or (type(og) == "table" and og.kind)
    if n ~= name and st and type(og) == "table" and not og.pair and kind ~= myKind
        and self:label(n) == label then
      if match then return nil end
      match = n
    end
  end
  if match then
    -- only if the match doesn't have several same-label candidates itself
    local count = 0
    for n, og in pairs(self.cfg.gauges) do
      local st = self.gauges[n]
      if n ~= match and st and type(og) == "table" and not og.pair
          and (st.kind or og.kind) == myKind and self:label(n) == label then
        count = count + 1
      end
    end
    if count == 1 then return match end
  end
  return nil
end

--- Lines: { {key, members = {names}} }, a member appears once. Pair members
--- are ordered speed first, then stress.
function Health:lineList()
  local out, used = {}, {}
  for _, name in ipairs(self.order) do
    if not used[name] then
      used[name] = true
      local other = self:partner(name)
      if other and not used[other] then
        used[other] = true
        local a, b = name, other
        if (self.gauges[a].kind or "") == "stress" and (self.gauges[b].kind or "") ~= "stress" then a, b = b, a end
        out[#out + 1] = { key = a .. "+" .. b, members = { a, b } }
      else
        out[#out + 1] = { key = name, members = { name } }
      end
    end
  end
  return out
end

local function lineOf(self, name)
  for _, line in ipairs(self:lineList()) do
    for _, m in ipairs(line.members) do if m == name then return line end end
  end
end

--- Short reading for logs: "128 RPM CW, 1000/2048 SU".
function Health.readingText(row)
  local parts = {}
  if row.speed ~= nil then parts[#parts + 1] = util.formatRpm(row.speed, row.direction) end
  if row.stress ~= nil then parts[#parts + 1] = ("%d/%d SU"):format(row.stress, row.capacity or 0) end
  if row.error then parts[#parts + 1] = tostring(row.error) end
  return #parts > 0 and table.concat(parts, ", ") or "no reading"
end

--- Network/view-safe row for a line (one gauge or a linked pair).
function Health:lineRow(line)
  local first = line.members[1]
  local row = {
    key = line.key, name = first, label = self:label(first),
    members = {}, minRpm = 0,
  }
  local best, kinds = nil, {}
  for _, name in ipairs(line.members) do
    local st = self.gauges[name]
    local g = self.cfg.gauges[name]
    g = type(g) == "table" and g or {}
    row.members[#row.members + 1] = name
    kinds[#kinds + 1] = st.kind or g.kind or "?"
    if st.kind == "stress" or g.kind == "stress" then
      row.stress, row.capacity = st.stress, st.capacity
      if (st.capacity or 0) > 0 then
        row.percent = math.floor((st.stress or 0) / st.capacity * 100 + 0.5)
      end
    else
      row.speed = st.speed
      row.direction = self:direction(st.speed)
      row.minRpm = tonumber(g.minRpm) or 0
    end
    if st.error then row.error = st.error end
    if not best or (PRIORITY[st.status] or 0) > (PRIORITY[best] or 0) then best = st.status end
  end
  row.kind = #line.members > 1 and "line" or kinds[1]
  local ls = self.lines[line.key]
  row.status = best or "idle"
  row.severity = SEVERITY[row.status] or 0
  row.since = ls and ls.since and math.floor((self.clock() - ls.since) / 1000) or nil
  row.text = Health.describe(row)
  return row
end

--- "CW", "CCW" or nil (stopped / no reading) for a signed RPM reading.
function Health:direction(speed)
  speed = tonumber(speed)
  if not speed or math.floor(math.abs(speed) + 0.5) == 0 then return nil end
  local cw = speed > 0
  if self.cfg.invertDirection then cw = not cw end
  return cw and "CW" or "CCW"
end

--- Row for the line holding gauge `name` (compat with single-gauge callers).
function Health:row(name)
  local line = lineOf(self, name)
  return line and self:lineRow(line) or nil
end

--- All lines, worst first, then by label.
function Health:list()
  local out = {}
  for _, line in ipairs(self:lineList()) do out[#out + 1] = self:lineRow(line) end
  table.sort(out, function(a, b)
    if a.severity ~= b.severity then return a.severity > b.severity end
    if a.label:lower() ~= b.label:lower() then return a.label:lower() < b.label:lower() end
    return a.key < b.key
  end)
  return out
end

--- { total, ok, warn, bad } counted per line.
function Health:summary()
  local s = { total = 0, ok = 0, warn = 0, bad = 0 }
  for _, row in ipairs(self:list()) do
    s.total = s.total + 1
    if row.severity >= 2 then s.bad = s.bad + 1
    elseif row.severity == 1 then s.warn = s.warn + 1
    else s.ok = s.ok + 1 end
  end
  return s
end

function Health:logisticsList()
  local out = {}
  for _, l in ipairs(self.logistics) do
    out[#out + 1] = { name = l.name, type = l.type, address = l.address, error = l.error }
  end
  return out
end

local function recoveredEvent(self, line)
  local row = self:lineRow(line)
  row.status = "recovered"
  row.text = Health.describe(row)
  self.onEvent({ kind = "recovered", gauge = row })
end

--- Read every gauge, update statuses and fire events (one per line).
--- Returns true when anything visible changed.
function Health:poll()
  local now = self.clock()
  local grace = (tonumber(self.cfg.graceSeconds) or 0) * 1000
  local remindMs = (tonumber(self.cfg.remindMinutes) or 0) * 60000
  local alerts = self:isEnabled()
  local changed = self.changed
  self.changed = false

  -- 1. Read every gauge.
  for _, name in ipairs(self.order) do
    local st = self.gauges[name]
    st.before = { st.speed, st.stress, st.capacity, st.status }
    if st.adapter then
      local reading, err = st.adapter:read()
      st.error = reading == nil and tostring(err or "no reading") or nil
      if reading then
        st.speed, st.stress, st.capacity = reading.speed, reading.stress, reading.capacity
      end
    end
  end

  -- 2. Classify per line (a pair shares "has run since boot") and alert.
  local liveKeys = {}
  for _, line in ipairs(self:lineList()) do
    liveKeys[line.key] = true
    local ran, ignored = false, true
    for _, name in ipairs(line.members) do
      local g = self.cfg.gauges[name]
      if self.gauges[name].everRan then ran = true end
      if not (type(g) == "table" and g.ignore) then ignored = false end
    end
    for _, name in ipairs(line.members) do
      local st = self.gauges[name]
      local g = self.cfg.gauges[name]
      g = type(g) == "table" and g or {}
      local status = self:classify(st, g, ran)
      if status == "ok" or status == "high" then st.everRan = true end
      st.status = status
      local b = st.before
      if b[1] ~= st.speed or b[2] ~= st.stress or b[3] ~= st.capacity or b[4] ~= st.status then
        changed = true
      end
    end

    local ls = self.lines[line.key]
    if not ls then
      ls = { since = now }
      self.lines[line.key] = ls
    end
    local row = self:lineRow(line)
    local sev = row.severity
    if ls.status ~= row.status then ls.since = now end
    if ls.status ~= row.status then
      log.info("health: %s -> %s (%s)", row.label, row.status, Health.readingText(row))
    end
    ls.status = row.status
    local lasted = now - ls.since

    if alerts and not ignored then
      if sev >= 1 and lasted >= grace then
        if not ls.alerted or ls.alerted < sev or (sev >= 2 and ls.alertedStatus ~= row.status) then
          ls.alerted, ls.alertedAt, ls.alertedStatus = sev, now, row.status
          self.onEvent({ kind = sev >= 2 and "problem" or "warn", gauge = self:lineRow(line) })
        elseif sev >= 2 and remindMs > 0 and now - ls.alertedAt >= remindMs then
          ls.alertedAt = now
          self.onEvent({ kind = "problem", gauge = self:lineRow(line), reminder = true })
        end
      elseif sev == 0 and ls.alerted then
        local wasProblem = ls.alerted >= 2
        ls.alerted, ls.alertedAt = nil, nil
        if wasProblem and self.cfg.announceRecovery ~= false then recoveredEvent(self, line) end
      elseif sev == 1 and ls.alerted and ls.alerted > 1 then
        -- Problem eased to a warning (e.g. no longer overstressed, still busy).
        ls.alerted = 1
        if self.cfg.announceRecovery ~= false then recoveredEvent(self, line) end
      end
    else
      ls.alerted, ls.alertedAt = nil, nil
    end
  end
  for key in pairs(self.lines) do
    if not liveKeys[key] then self.lines[key] = nil end
  end

  for _, l in ipairs(self.logistics) do
    local reading, err = l.adapter:read()
    local addr = reading and reading.address or nil
    if addr ~= l.address then changed = true end
    l.address, l.error = addr, reading == nil and tostring(err) or nil
  end

  self.updatedAt = now
  return changed
end

--- Rename / configure a gauge from an editor. fields: label, ignore,
--- alwaysOn, minRpm, pair. Returns true.
function Health:configure(name, fields)
  local g = self:gaugeCfg(name)
  for k, v in pairs(fields) do g[k] = v end
  self:save()
  self:sortOrder()
  self.changed = true
  return true
end

--- Link two gauges on the same kinetic network into one line (both keep
--- `pair` pointing at each other; the line takes `label`, default the first
--- gauge's label). Returns true or false, err.
function Health:link(a, b, label)
  if a == b or not self.gauges[a] or not self.gauges[b] then return false, "pick two different gauges" end
  for _, name in ipairs({ a, b }) do
    local other = self:partner(name)
    if other then self:unlink(name) end
  end
  label = label or self:label(a)
  local ga, gb = self:gaugeCfg(a), self:gaugeCfg(b)
  ga.pair, gb.pair = b, a
  ga.label, gb.label = label, label
  self:save()
  self:sortOrder()
  self.changed = true
  return true
end

--- Undo a link (either member's name).
function Health:unlink(name)
  local other = self:partner(name)
  self:gaugeCfg(name).pair = false
  if other then self:gaugeCfg(other).pair = false end
  self:save()
  self:sortOrder()
  self.changed = true
end

--- Unlinked Speedometer + Stressometer when exactly one of each is free:
--- the obvious pair to suggest. Returns speedName, stressName or nil.
function Health:suggestPair()
  local speed, stress = {}, {}
  for name, st in pairs(self.gauges) do
    if st.adapter and not self:partner(name) then
      if st.kind == "speed" then speed[#speed + 1] = name
      elseif st.kind == "stress" then stress[#stress + 1] = name end
    end
  end
  if #speed == 1 and #stress == 1 then return speed[1], stress[1] end
  return nil
end

--- Drop a gauge from health.cfg (and from the list if it isn't attached).
function Health:forget(name)
  if self:partner(name) then self:unlink(name) end
  self.cfg.gauges[name] = nil
  local st = self.gauges[name]
  if st and not st.adapter then self.gauges[name] = nil
  elseif st then self:gaugeCfg(name, st.kind) end
  self:save()
  self:sortOrder()
  self.changed = true
end

--- Network payload (health.list op and "health" topic).
function Health:payload()
  return {
    enabled = self:isEnabled(),
    summary = self:summary(),
    gauges = self:list(),
    logistics = self:logisticsList(),
    updatedAt = self.updatedAt,
  }
end

return Health
