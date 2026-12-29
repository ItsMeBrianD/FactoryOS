-- services/nodes.lua
-- Main computer side of building nodes (apps/node.lua): who has reported in,
-- what they're called, and whether they're still online.
--
-- Nodes call nodes.report every few seconds; the first report registers them.
-- Known nodes (id -> name) are saved in config/nodes.cfg so an offline
-- building still shows up after main restarts.
--
-- Ops:
--   nodes.report { name, version, uptime, peripherals = { {name,type}, ... },
--                  gauges?, stock?, flow?, packagers?, generators?, fuel?,
--                  pos? = {x,y,z}, posSource? = "gps"|"manual"|"none" }
--                -> { reportSeconds, resetToken? }
--                pos is the building's map position (core/position.lua); "none"
--                clears it, a report without posSource (older node) keeps it
--   nodes.gauges { gauges = { {name,kind,type,speed,stress,capacity,error}, ... } }
--                gauge readings between reports (only when they change)
--   nodes.colony { colony = payload|false }  MineColonies data from a Colony
--                Integrator there (services/colony_reader.lua); false = none
--   nodes.list   -> { nodes = { summary, ... } }   sorted by name
--   nodes.detail { id } -> summary + { stock, flow, packagers, generators, fuel, gauges,
--                          peripherals }
-- A summary is { id, name, online, version, ageSeconds, uptime, kinds, total,
-- inPerMin, outPerMin, packagers, gauges, health = "ok"|"warn"|"bad"|nil,
-- pos = {x,y,z}|nil, posSource = "gps"|"manual"|nil }.
-- Names and positions are kept in config/nodes.cfg.
--
-- A building's gauges join main's machine health page as remote gauges
-- named "node<id>:<peripheral>" (gaugeAdapters()), so they alert like the
-- gauges wired to main. While a node is offline they keep their last reading
-- (the node's own "went offline" notice covers it).
--
-- onFuel(node, tank, kind) for a fuel tank there (services/fuel.lua) that got
-- "low", "empty" or is "ok" again.
-- onEvent(kind, node) for kind = "joined" | "online" | "offline" | "renamed".

local log = require("core.log")
local Position = require("core.position")

local Nodes = {}
Nodes.__index = Nodes

Nodes.REPORT_SECONDS = 10
Nodes.OFFLINE_AFTER = 35   -- seconds without a report

--- opts.config: core/config (optional, for persistence)
--- opts.clock: seconds clock (default os.clock); opts.onEvent(kind, node)
function Nodes.new(opts)
  opts = opts or {}
  local self = setmetatable({
    config = opts.config,
    clock = opts.clock or os.clock,
    onEvent = opts.onEvent,
    onFuel = opts.onFuel,
    healthOf = opts.healthOf,   -- function(gaugeName) -> "ok"|"warn"|"bad"|nil
    offlineAfter = opts.offlineAfter or Nodes.OFFLINE_AFTER,
    nodes = {},   -- id -> node
  }, Nodes)
  if self.config then
    local saved = self.config.load("nodes", { known = {} })
    for id, entry in pairs(saved.known or {}) do
      id = tonumber(id)
      if id and type(entry) == "table" then
        self.nodes[id] = { id = id, name = tostring(entry.name or ("Node " .. id)), online = false,
          pos = Position.normalize(entry.pos),
          posSource = type(entry.posSource) == "string" and entry.posSource or nil }
        if not self.nodes[id].pos then self.nodes[id].posSource = nil end
      end
    end
  end
  return self
end

function Nodes:save()
  if not self.config then return end
  local known = {}
  for id, node in pairs(self.nodes) do
    known[id] = { name = node.name, pos = node.pos, posSource = node.pos and node.posSource or nil }
  end
  self.config.save("nodes", { known = known })
end

function Nodes:emit(kind, node)
  log.info("node #%d %s: %s", node.id, node.name, kind)
  if self.onEvent then
    local ok, err = pcall(self.onEvent, kind, node)
    if not ok then log.warn("nodes: onEvent: %s", tostring(err)) end
  end
end

--- Record a report from computer `id`. Returns the node.
function Nodes:report(id, args)
  args = type(args) == "table" and args or {}
  local name = type(args.name) == "string" and args.name ~= "" and args.name or ("Node " .. id)
  local node = self.nodes[id]
  local kind
  if not node then
    node = { id = id, name = name }
    self.nodes[id] = node
    kind = "joined"
  elseif node.name ~= name then
    node.name = name
    kind = "renamed"
  elseif not node.online then
    kind = "online"
  end
  node.online = true
  node.lastSeen = self.clock()
  node.version = args.version
  node.uptime = tonumber(args.uptime)
  node.peripherals = type(args.peripherals) == "table" and args.peripherals or {}
  if type(args.gauges) == "table" then self:setGauges(node, args.gauges) end
  node.stock = type(args.stock) == "table" and args.stock or nil
  node.flow = type(args.flow) == "table" and args.flow or nil
  node.packagers = type(args.packagers) == "table" and args.packagers or {}
  node.generators = type(args.generators) == "table" and type(args.generators.list) == "table"
    and args.generators or nil
  self:setFuel(node, args.fuel)
  local moved = self:setPos(node, args)
  if kind == "joined" or kind == "renamed" or moved then self:save() end
  if kind then self:emit(kind, node) end
  return node
end

local POS_SOURCES = { gps = true, manual = true }

--- Take the map position from a report. Returns true when it changed.
function Nodes:setPos(node, args)
  if args.posSource == nil and args.pos == nil then return false end   -- older node: keep
  local pos = Position.normalize(args.pos)
  local source = pos and (POS_SOURCES[args.posSource] and args.posSource or "manual") or nil
  local old = node.pos
  local same = (old == nil and pos == nil) or (old and pos and old.x == pos.x and old.y == pos.y
    and old.z == pos.z and node.posSource == source)
  node.pos, node.posSource = pos, source
  return not same
end

local FUEL_LEVEL = { ok = 0, low = 1, empty = 2 }

--- Fuel tanks from a report. Each step down is told once, until it's ok again.
function Nodes:setFuel(node, list)
  node.fuel = type(list) == "table" and #list > 0 and list or nil
  local told = node.fuelTold or {}
  node.fuelTold = {}
  for _, f in ipairs(node.fuel or {}) do
    if type(f) == "table" and f.name then
      local level, before = FUEL_LEVEL[f.state], told[f.name] or 0
      node.fuelTold[f.name] = level and (level == 0 and 0 or math.max(level, before)) or before
      if self.onFuel and level and (level > before or (level == 0 and before > 0)) then
        local ok, err = pcall(self.onFuel, node, f, f.state)
        if not ok then log.warn("nodes: onFuel: %s", tostring(err)) end
      end
    end
  end
end

--- Store gauge readings from a node (nodes.report or nodes.gauges).
function Nodes:setGauges(node, gauges)
  local before = {}
  for name in pairs(node.gauges or {}) do before[name] = true end
  node.gauges = {}
  node.gaugesAt = self.clock()
  local changed = false
  for _, g in ipairs(gauges) do
    if type(g) == "table" and type(g.name) == "string" then
      node.gauges[g.name] = g
      if not before[g.name] then changed = true end
      before[g.name] = nil
    end
  end
  if next(before) then changed = true end
  if changed then self.gaugeSetChanged = true end
end

--- Readings from computer `id` between reports. Unknown nodes are ignored
--- until their first full report.
function Nodes:gaugeReport(id, args)
  local node = self.nodes[id]
  if not node or type(args) ~= "table" or type(args.gauges) ~= "table" then return false end
  node.lastSeen = self.clock()
  self:setGauges(node, args.gauges)
  return true
end

--- Colony data from computer `id` (services/colony.lua reads node.colony).
function Nodes:colonyReport(id, args)
  local node = self.nodes[id]
  if not node or type(args) ~= "table" then return false end
  node.lastSeen = self.clock()
  node.colony = type(args.colony) == "table" and args.colony or nil
  node.colonyAt = self.clock()
  return true
end

--- Health-check name for a node's gauge.
function Nodes.gaugeName(id, periph) return ("node%d:%s"):format(id, periph) end

--- Adapters (same shape as adapters/kinetic.lua) for every building gauge,
--- for services/health.lua. Each one reads the latest reported value.
function Nodes:gaugeAdapters()
  local out = {}
  for id, node in pairs(self.nodes) do
    for periph, g in pairs(node.gauges or {}) do
      local nodes = self
      out[#out + 1] = {
        name = Nodes.gaugeName(id, periph),
        kind = g.kind == "stress" and "stress" or "speed",
        typeLabel = g.type,
        node = id,
        defaultLabel = ("%s %s"):format(node.name, g.type or periph),
        read = function()
          local n = nodes.nodes[id]
          local cur = n and n.gauges and n.gauges[periph]
          if not cur then return nil, "gone from building" end
          -- Readings are refreshed at least every report (10 s). While the
          -- building is offline (chunk unloaded, computer off) its last reading
          -- stays: the "went offline" notice already says so, and one alert
          -- per gauge on top of it would be noise.
          if cur.error then return nil, cur.error end
          if g.kind == "stress" then return { stress = cur.stress, capacity = cur.capacity } end
          return { speed = cur.speed }
        end,
      }
    end
  end
  table.sort(out, function(a, b) return a.name < b.name end)
  return out
end

--- True once after the set of building gauges changed (add/remove).
function Nodes:takeGaugeSetChanged()
  local changed = self.gaugeSetChanged
  self.gaugeSetChanged = false
  return changed and true or false
end

--- Mark nodes that stopped reporting as offline. Call every few seconds.
function Nodes:tick()
  local now = self.clock()
  for _, node in pairs(self.nodes) do
    if node.online and node.lastSeen and now - node.lastSeen > self.offlineAfter then
      node.online = false
      self:emit("offline", node)
    end
  end
end

function Nodes:forget(id)
  if self.nodes[id] then
    self.nodes[id] = nil
    self:save()
    return true
  end
  return false
end

local SEVERITY = { ok = 1, warn = 2, bad = 3 }

--- Worst health status of a node's gauges (nil when it has none).
function Nodes:healthStatus(node)
  if not self.healthOf then return nil end
  local worst
  for periph in pairs(node.gauges or {}) do
    local st = self.healthOf(Nodes.gaugeName(node.id, periph))
    if st and (not worst or (SEVERITY[st] or 0) > (SEVERITY[worst] or 0)) then worst = st end
  end
  return worst
end

--- Short network-safe summary of one node.
function Nodes:summary(node)
  local now = self.clock()
  local f = node.flow and node.flow.m10
  local gaugeCount = 0
  for _ in pairs(node.gauges or {}) do gaugeCount = gaugeCount + 1 end
  return {
    id = node.id, name = node.name, online = node.online and true or false,
    version = node.version, uptime = node.uptime,
    ageSeconds = node.lastSeen and math.floor(now - node.lastSeen) or nil,
    kinds = node.stock and node.stock.kinds or nil,
    total = node.stock and node.stock.total or nil,
    inPerMin = f and f.minutes and f.inTotal / f.minutes or nil,
    outPerMin = f and f.minutes and f.outTotal / f.minutes or nil,
    packagers = #(node.packagers or {}),
    gauges = gaugeCount,
    health = self:healthStatus(node),
    pos = node.pos and { x = node.pos.x, y = node.pos.y, z = node.pos.z } or nil,
    posSource = node.pos and node.posSource or nil,
  }
end

--- Everything known about node `id` (nodes.detail op), or nil.
function Nodes:detail(id)
  local node = self.nodes[id]
  if not node then return nil end
  local out = self:summary(node)
  out.stock = node.stock
  out.flow = node.flow
  out.packagers = node.packagers or {}
  out.generators = node.generators
  out.fuel = node.fuel
  out.peripherals = node.peripherals or {}
  out.gauges = {}
  for periph, g in pairs(node.gauges or {}) do
    out.gauges[#out.gauges + 1] = { name = periph, kind = g.kind, type = g.type,
      speed = g.speed, stress = g.stress, capacity = g.capacity, error = g.error,
      health = self.healthOf and self.healthOf(Nodes.gaugeName(id, periph)) or nil }
  end
  table.sort(out.gauges, function(a, b) return a.name < b.name end)
  return out
end

--- Network-safe list, sorted by name.
function Nodes:list()
  local out = {}
  for _, node in pairs(self.nodes) do
    out[#out + 1] = self:summary(node)
  end
  table.sort(out, function(a, b)
    if a.name ~= b.name then return a.name < b.name end
    return a.id < b.id
  end)
  return out
end

--- { total, online }
function Nodes:counts()
  local total, online = 0, 0
  for _, node in pairs(self.nodes) do
    total = total + 1
    if node.online then online = online + 1 end
  end
  return total, online
end

--- opts.resetToken(): current reset token (services/reset.lua), sent back
--- with every report so nodes wipe their data after a reset (optional)
function Nodes.install(server, nodes, opts)
  opts = opts or {}
  server:handle("nodes.report", function(args, ctx)
    nodes:report(ctx.sender, args)
    return { reportSeconds = Nodes.REPORT_SECONDS,
             resetToken = opts.resetToken and opts.resetToken() or nil }
  end)
  server:handle("nodes.gauges", function(args, ctx)
    if not nodes:gaugeReport(ctx.sender, args) then return nil, "report first" end
    return true
  end)
  server:handle("nodes.colony", function(args, ctx)
    if not nodes:colonyReport(ctx.sender, args) then return nil, "report first" end
    return true
  end)
  server:handle("nodes.list", function()
    return { nodes = nodes:list() }
  end)
  server:handle("nodes.detail", function(args)
    local d = nodes:detail(tonumber(args.id))
    if not d then return nil, "unknown building" end
    return d
  end)
end

return Nodes
