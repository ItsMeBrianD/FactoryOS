-- services/gps.lua
-- Main computer side of the GPS network: which GPS hosts (apps/gps_host.lua)
-- are alive, and whether a computer here can actually get a position.
--
-- * Hosts send gps.heartbeat every 10 s ({ label, x, y, z, served, uptime,
--   version }); the first one registers them. Known hosts are saved in
--   config/gps.cfg, so one that never comes back stays listed as offline
--   until it is removed (gps.forget, or G on main's terminal).
-- * Every 15 s main pings the GPS channel itself, like gps.locate() does, but
--   without blocking: startLocate() sends the ping, onModemMessage() collects
--   the answers and finishLocate() (2 s later) works out the position. That
--   tells us how many hosts really answered and lets us spot a host whose
--   saved coordinates disagree with the others.
--
-- Status (status()):
--   ok    a fix, >= 4 hosts heartbeating and they're not all on one plane
--   warn  a fix, but < 4 hosts heartbeating, the hosts are on one plane
--         (computers elsewhere may get no fix), or a host's coords are off
--   bad   no fix (two locates in a row failed), or no wireless modem
--   none  no hosts known and nothing answers (GPS not set up: no alerts)
--   pending  before the first locate
-- onEvent(kind, info): kind = "status" (info = { status, previous, text }),
--   "joined" | "online" | "offline" | "moved" (info = host).
--
-- Ops (Gps.install):
--   gps.heartbeat { label, x, y, z, served, uptime, version } -> { heartbeatSeconds }
--   gps.status  -> payload() (see below)
--   gps.forget  { id } -> true

local log = require("core.log")

local Gps = {}
Gps.__index = Gps

Gps.CHANNEL = 65534            -- gps.CHANNEL_GPS
Gps.HEARTBEAT_SECONDS = 10
Gps.OFFLINE_AFTER = 30         -- seconds without a heartbeat
Gps.LOCATE_SECONDS = 15
Gps.LISTEN_SECONDS = 2         -- same wait as gps.locate(2)
Gps.MIN_HOSTS = 4
Gps.TOLERANCE = 0.5            -- blocks; distances that agree within this match

Gps.SEVERITY = { none = -1, pending = -1, ok = 0, warn = 1, bad = 2 }
Gps.BADGES = { ok = "OK", warn = "WARN", bad = "CRIT", none = "OFF", pending = "..." }

---------------------------------------------------------------------------
-- Vector maths + trilateration (pure, no CC APIs)
---------------------------------------------------------------------------

local function sub(a, b) return { a[1] - b[1], a[2] - b[2], a[3] - b[3] } end
local function add(a, b) return { a[1] + b[1], a[2] + b[2], a[3] + b[3] } end
local function mul(a, k) return { a[1] * k, a[2] * k, a[3] * k } end
local function dot(a, b) return a[1] * b[1] + a[2] * b[2] + a[3] * b[3] end
local function cross(a, b)
  return { a[2] * b[3] - a[3] * b[2], a[3] * b[1] - a[1] * b[3], a[1] * b[2] - a[2] * b[1] }
end
local function len(a) return math.sqrt(dot(a, a)) end
local function norm(a) local l = len(a); return { a[1] / l, a[2] / l, a[3] / l } end

Gps.distance = function(a, b) return len(sub(a, b)) end

--- Position(s) `d1/d2/d3` away from points A, B, C ({ pos = {x,y,z}, d }).
--- Returns p1, p2 (two mirror images), p1 alone, or nil (collinear / no
--- solution).
function Gps.trilaterate(A, B, C)
  local a2b, a2c = sub(B.pos, A.pos), sub(C.pos, A.pos)
  if len(a2b) == 0 or len(a2c) == 0 then return nil end
  if math.abs(dot(norm(a2b), norm(a2c))) > 0.999 then return nil end
  local d = len(a2b)
  local ex = norm(a2b)
  local i = dot(ex, a2c)
  local ey = norm(sub(a2c, mul(ex, i)))
  local j = dot(ey, a2c)
  local ez = cross(ex, ey)
  local r1, r2, r3 = A.d, B.d, C.d
  local x = (r1 * r1 - r2 * r2 + d * d) / (2 * d)
  local y = (r1 * r1 - r3 * r3 - x * x + (x - i) ^ 2 + j * j) / (2 * j)
  local base = add(A.pos, add(mul(ex, x), mul(ey, y)))
  local zSq = r1 * r1 - x * x - y * y
  if zSq > 0.01 then
    local z = math.sqrt(zSq)
    return add(base, mul(ez, z)), sub(base, mul(ez, z))
  elseif zSq > -1 then
    return base
  end
  return nil
end

local function fits(p, fix) return math.abs(Gps.distance(p, fix.pos) - fix.d) <= Gps.TOLERANCE end

--- Work out a position from replies { {pos = {x,y,z}, d = distance}, ... }.
--- Returns pos or nil, reason: "few" (< 3 answers), "collinear",
--- "ambiguous" (every answer fits two mirror positions: hosts on one plane),
--- "inconsistent" (the answers disagree, e.g. a host with wrong coords).
function Gps.solve(fixes)
  if #fixes < 3 then return nil, "few" end
  local n = #fixes
  for a = 1, n - 2 do
    for b = a + 1, n - 1 do
      for c = b + 1, n do
        local p1, p2 = Gps.trilaterate(fixes[a], fixes[b], fixes[c])
        if p1 then
          local candidates = { p1, p2 }
          for k = 1, n do
            if k ~= a and k ~= b and k ~= c then
              local keep = {}
              for _, p in ipairs(candidates) do
                if fits(p, fixes[k]) then keep[#keep + 1] = p end
              end
              candidates = keep
              if #candidates == 0 then return nil, "inconsistent" end
            end
          end
          if #candidates == 2 then return nil, "ambiguous" end
          local p = candidates[1]
          return { math.floor(p[1] * 100 + 0.5) / 100, math.floor(p[2] * 100 + 0.5) / 100,
                   math.floor(p[3] * 100 + 0.5) / 100 }
        end
      end
    end
  end
  return nil, "collinear"
end

--- Like solve, but when the answers disagree, tries leaving each host out.
--- Returns pos, reason, badIndex (the reply that had to be left out).
function Gps.solveRobust(fixes)
  local pos, reason = Gps.solve(fixes)
  if pos or reason ~= "inconsistent" or #fixes < 5 then return pos, reason end
  local found, foundAt
  for skip = 1, #fixes do
    local rest = {}
    for k, f in ipairs(fixes) do if k ~= skip then rest[#rest + 1] = f end end
    local p = Gps.solve(rest)
    if p then
      if found then return nil, "inconsistent" end   -- more than one way out: unsure
      found, foundAt = p, skip
    end
  end
  if found then return found, "outlier", foundAt end
  return nil, "inconsistent"
end

--- True when every point lies on one plane (or a line). Points: { {x,y,z}, ... }.
function Gps.coplanar(points)
  if #points < 4 then return true end
  local o = points[1]
  for b = 2, #points do
    for c = b + 1, #points do
      local normal = cross(sub(points[b], o), sub(points[c], o))
      if len(normal) > 1e-6 then
        normal = norm(normal)
        for _, p in ipairs(points) do
          if math.abs(dot(sub(p, o), normal)) > 0.5 then return false end
        end
        return true
      end
    end
  end
  return true   -- all on one line
end

--- Status from plain facts (pure, unit-tested):
--- s = { total, online, coplanar, checked, modem, fix (bool), reason,
---       answered, offCoords }
--- Returns status, text.
function Gps.statusOf(s)
  local total, online = s.total or 0, s.online or 0
  local answered = s.answered or 0
  if total == 0 and answered == 0 and not s.fix then return "none", "no GPS hosts set up" end
  if not s.checked then return "pending", "checking..." end
  if not s.modem then return "bad", "no wireless modem on main" end
  local hosts = ("%d/%d hosts"):format(online, math.max(total, Gps.MIN_HOSTS))
  if not s.fix then
    if s.reason == "ambiguous" or (online >= Gps.MIN_HOSTS and s.coplanar) then
      return "bad", "no fix, hosts on one plane"
    end
    if s.reason == "inconsistent" then return "bad", "no fix, host coords disagree" end
    return "bad", ("no fix, %d answered"):format(answered)
  end
  if (s.offCoords or 0) > 0 then return "warn", "fix OK, host coords off" end
  if online < Gps.MIN_HOSTS then return "warn", "fix OK, " .. hosts end
  if s.coplanar then return "warn", "fix OK, hosts on one plane" end
  return "ok", "fix OK " .. hosts
end

---------------------------------------------------------------------------
-- Service
---------------------------------------------------------------------------

--- opts.config: core/config (optional); opts.clock: seconds (default os.clock);
--- opts.onEvent(kind, info)
function Gps.new(opts)
  opts = opts or {}
  local self = setmetatable({
    config = opts.config,
    clock = opts.clock or os.clock,
    onEvent = opts.onEvent,
    offlineAfter = opts.offlineAfter or Gps.OFFLINE_AFTER,
    hosts = {},        -- id -> host
    modem = nil, modemName = nil,
    locating = nil,    -- { replies = { key -> fix }, opened }
    last = nil,        -- last locate: { ok, pos, reason, answered, at }
    fixPos = nil,      -- last good position
    fails = 0,         -- locates in a row without a fix
    state = "pending",
    text = "checking...",
  }, Gps)
  if self.config then
    local saved = self.config.load("gps", { hosts = {} })
    for id, h in pairs(saved.hosts or {}) do
      id = tonumber(id)
      if id and type(h) == "table" then
        self.hosts[id] = { id = id, label = h.label, x = tonumber(h.x), y = tonumber(h.y),
          z = tonumber(h.z), online = false }
      end
    end
  end
  self:update(true)
  return self
end

function Gps:save()
  if not self.config then return end
  local out = {}
  for id, h in pairs(self.hosts) do out[id] = { label = h.label, x = h.x, y = h.y, z = h.z } end
  self.config.save("gps", { hosts = out })
end

function Gps:emit(kind, info)
  if self.onEvent then
    local ok, err = pcall(self.onEvent, kind, info)
    if not ok then log.warn("gps: onEvent: %s", tostring(err)) end
  end
end

function Gps.hostName(h)
  return h.label and h.label ~= "" and h.label or ("GPS #" .. h.id)
end

local function coordText(h)
  if not h.x then return "(?)" end
  return ("(%d,%d,%d)"):format(h.x, h.y, h.z)
end
Gps.coordText = coordText

--- A heartbeat from computer `id`. Returns the host.
function Gps:heartbeat(id, args)
  args = type(args) == "table" and args or {}
  local x, y, z = tonumber(args.x), tonumber(args.y), tonumber(args.z)
  local h = self.hosts[id]
  local kind
  if not h then
    h = { id = id }
    self.hosts[id] = h
    kind = "joined"
  elseif x and (h.x ~= x or h.y ~= y or h.z ~= z) then
    kind = "moved"
  elseif not h.online then
    kind = "online"
  end
  local label = type(args.label) == "string" and args.label ~= "" and args.label or nil
  local relabel = label ~= h.label
  h.label = label
  if x and y and z then h.x, h.y, h.z = x, y, z end
  h.online = true
  h.lastSeen = self.clock()
  h.served = tonumber(args.served)
  h.uptime = tonumber(args.uptime)
  h.version = args.version
  if kind == "joined" or kind == "moved" or relabel then self:save() end
  if kind then
    log.info("gps: host #%d %s %s: %s", id, Gps.hostName(h), coordText(h), kind)
    self:emit(kind, h)
    self:update()
  end
  return h
end

--- Mark hosts that stopped sending heartbeats as offline. Call every few seconds.
function Gps:tick()
  local now, changed = self.clock(), false
  for _, h in pairs(self.hosts) do
    if h.online and (not h.lastSeen or now - h.lastSeen > self.offlineAfter) then
      h.online = false
      changed = true
      log.info("gps: host #%d %s: offline", h.id, Gps.hostName(h))
      self:emit("offline", h)
    end
  end
  if changed then self:update() end
  return changed
end

function Gps:forget(id)
  if not self.hosts[id] then return false end
  log.info("gps: forgot host #%d", id)
  self.hosts[id] = nil
  self:save()
  self:update()
  return true
end

--- Use this (wireless/ender) modem for locating. Wired modems are ignored.
function Gps:setModem(modem, name)
  if modem and not (modem.isWireless and modem.isWireless()) then modem, name = nil, nil end
  if self.locating and self.modemName ~= name then self.locating = nil end
  self.modem, self.modemName = modem, name
end

--- Send a ping (non-blocking). Call finishLocate() LISTEN_SECONDS later.
--- Returns false when there's no modem (recorded as a failed locate).
function Gps:startLocate()
  if self.locating then return false end
  if not self.modem then
    self:record(nil, "no modem", {})
    return false
  end
  local opened = false
  if not self.modem.isOpen(Gps.CHANNEL) then
    self.modem.open(Gps.CHANNEL)
    opened = true
  end
  self.locating = { replies = {}, opened = opened }
  self.modem.transmit(Gps.CHANNEL, Gps.CHANNEL, "PING")
  return true
end

--- Feed modem_message events here. Returns true when it was a GPS answer.
function Gps:onModemMessage(side, channel, _, message, distance)
  local l = self.locating
  if not l or side ~= self.modemName or channel ~= Gps.CHANNEL then return false end
  if type(message) ~= "table" or type(distance) ~= "number" then return false end
  local x, y, z = tonumber(message[1]), tonumber(message[2]), tonumber(message[3])
  if not (x and y and z) then return false end
  l.replies[("%s,%s,%s"):format(x, y, z)] = { pos = { x, y, z }, d = distance }
  return true
end

function Gps:finishLocate()
  local l = self.locating
  if not l then return end
  self.locating = nil
  if l.opened and self.modem then pcall(self.modem.close, Gps.CHANNEL) end
  local fixes = {}
  for _, f in pairs(l.replies) do fixes[#fixes + 1] = f end
  table.sort(fixes, function(a, b)
    if a.pos[1] ~= b.pos[1] then return a.pos[1] < b.pos[1] end
    if a.pos[2] ~= b.pos[2] then return a.pos[2] < b.pos[2] end
    return a.pos[3] < b.pos[3]
  end)
  local pos, reason, bad = Gps.solveRobust(fixes)
  self:record(pos, reason, fixes, bad)
end

local function sameSpot(h, pos)
  return h.x == pos[1] and h.y == pos[2] and h.z == pos[3]
end

--- Store a locate result and update each host's "answered" / "coordsOff".
function Gps:record(pos, reason, fixes, badIndex)
  self.last = { ok = pos ~= nil, pos = pos, reason = reason, answered = #fixes, at = self.clock() }
  if pos then
    self.fixPos, self.fails = pos, 0
  else
    self.fails = self.fails + 1
  end
  for _, h in pairs(self.hosts) do
    h.answered, h.coordsOff = false, false
    for k, f in ipairs(fixes) do
      if sameSpot(h, f.pos) then
        h.answered = true
        if k == badIndex then h.coordsOff = true end
        -- Off by more than a block from the position everyone else agrees on.
        if pos and math.abs(Gps.distance(pos, f.pos) - f.d) > 1.5 then h.coordsOff = true end
      end
    end
  end
  if badIndex and fixes[badIndex] then
    local p = fixes[badIndex].pos
    log.warn("gps: host at (%s,%s,%s) disagrees with the others; check its coords", p[1], p[2], p[3])
  end
  self:update()
end

--- Facts for Gps.statusOf.
function Gps:facts()
  local total, online, points, off = 0, 0, {}, 0
  for _, h in pairs(self.hosts) do
    total = total + 1
    if h.online then
      online = online + 1
      if h.x then points[#points + 1] = { h.x, h.y, h.z } end
    end
    if h.coordsOff then off = off + 1 end
  end
  local last = self.last
  -- One missed locate keeps the last fix (a chunk loading, a slow answer);
  -- two in a row count.
  local fix = last ~= nil and (last.ok or (self.fails < 2 and self.fixPos ~= nil))
  return {
    total = total, online = online, coplanar = online >= 3 and Gps.coplanar(points),
    checked = last ~= nil, modem = self.modem ~= nil, fix = fix,
    reason = last and last.reason, answered = last and last.answered or 0, offCoords = off,
  }
end

--- Recompute the status; emits a "status" event when it changes between
--- ok / warn / bad (not on the first result if that is ok).
function Gps:update(silent)
  local status, text = Gps.statusOf(self:facts())
  local before = self.state
  self.state, self.text = status, text
  if silent or status == before then return false end
  log.info("gps: %s (%s)", status, text)
  local sev, was = Gps.SEVERITY[status], Gps.SEVERITY[before] or -1
  if sev >= 0 and not (was < 0 and status == "ok") then
    self:emit("status", { status = status, previous = before, text = text })
  end
  return true
end

function Gps:status()
  return self.state, self.text
end

--- { total, online }
function Gps:counts()
  local f = self:facts()
  return f.total, f.online
end

--- Network-safe payload (gps.status op; also sent as `gps` in health.list).
function Gps:payload()
  local now = self.clock()
  local hosts = {}
  for _, h in pairs(self.hosts) do
    hosts[#hosts + 1] = {
      id = h.id, label = Gps.hostName(h), x = h.x, y = h.y, z = h.z,
      online = h.online and true or false,
      ageSeconds = h.lastSeen and math.floor(now - h.lastSeen) or nil,
      served = h.served, uptime = h.uptime, version = h.version,
      answered = h.answered, coordsOff = h.coordsOff or nil,
    }
  end
  table.sort(hosts, function(a, b) return a.id < b.id end)
  local f = self:facts()
  local last = self.last
  return {
    status = self.state, text = self.text,
    severity = Gps.SEVERITY[self.state],
    total = f.total, online = f.online, answered = f.answered,
    fix = self.fixPos and f.fix and { x = self.fixPos[1], y = self.fixPos[2], z = self.fixPos[3] } or nil,
    checkedAgo = last and math.floor(now - last.at) or nil,
    hosts = hosts,
  }
end

--- Short one-line text for a host: "online 3s" / "offline 5m" / "never seen".
function Gps.hostState(h)
  local util = require("core.util")
  if h.online then return "online " .. util.formatAge(h.ageSeconds or 0) end
  if h.ageSeconds then return "offline " .. util.formatAge(h.ageSeconds) end
  return "offline"
end

function Gps.install(server, gps)
  server:handle("gps.heartbeat", function(args, ctx)
    gps:heartbeat(ctx.sender, args)
    return { heartbeatSeconds = Gps.HEARTBEAT_SECONDS }
  end)
  server:handle("gps.status", function()
    return gps:payload()
  end)
  server:handle("gps.forget", function(args)
    local id = tonumber(args.id)
    if not id or not gps:forget(id) then return nil, "unknown GPS host" end
    return true
  end)
end

return Gps
