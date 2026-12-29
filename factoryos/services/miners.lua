-- services/miners.lua
-- Main computer side of miners (apps/miner.lua, apps/vein.lua): their latest report, and
-- whether they still send one. Shown on the Miners monitor page, the factory
-- map, the Buildings menu and smart glasses.
--
-- Ops:
--   miners.report { name, version, state = "setup"|"error"|"stopped"|"driving"|"drilling",
--                   holding, hold? = { dir, off, angle, lined, lost? }, note?, waiting,
--                   drill (rpm), pos? = {x,y,z}, heading?, speed?, cargo? = { used, size },
--                   fluids = { { name, amount }, ... }, energy?, stress?, pitch?, roll?,
--                   tracks? = { down, total }, warnings = { { text, level = "warn"|"bad" }, ... } }
--                 every 2 s while it moves, else every 10 s
--     Vein mining turtles (apps/vein.lua) send the same with state = "idle"|"placing"|
--     "searching"|"mining"|"unloading"|"returning"|"waiting"|"error"|"done" and
--     vein = { kind?, mined, left, depot? = { used, size }, fuel? (nil = unlimited) }.
--   miners.list   -> { miners = { report + { id, online, ageSeconds }, ... } }   by name
-- Topic "miners": the same payload, after every report and when one goes quiet.
--
-- Names and last positions are kept in config/miners.cfg, so a miner parked
-- in unloaded chunks stays on the map after main restarts.

local log = require("core.log")
local Position = require("core.position")

local Miners = {}
Miners.__index = Miners

Miners.OFFLINE_AFTER = 35

--- opts.config: core/config; opts.clock (default os.clock)
--- opts.onEvent(kind, miner): "joined" | "online" | "offline"; opts.onChange()
function Miners.new(opts)
  local self = setmetatable({ config = opts.config, clock = opts.clock or os.clock,
    onEvent = opts.onEvent, onChange = opts.onChange, miners = {} }, Miners)
  local saved = self.config and self.config.load("miners", { known = {} }) or {}
  for id, m in pairs(type(saved.known) == "table" and saved.known or {}) do
    id = tonumber(id)
    if id and type(m) == "table" then
      self.miners[id] = { id = id, online = false,
        report = { name = tostring(m.name or ("Miner " .. id)), pos = Position.normalize(m.pos), warnings = {} } }
    end
  end
  return self
end

function Miners:save()
  if not self.config then return end
  local known = {}
  for id, m in pairs(self.miners) do known[id] = { name = m.report.name, pos = m.report.pos } end
  self.config.save("miners", { known = known })
end

function Miners:emit(kind, m)
  log.info("miner #%d %s: %s", m.id, m.report.name, kind)
  if self.onEvent then self.onEvent(kind, m) end
end

local function table_(v) return type(v) == "table" and v or nil end

function Miners:report(id, r)
  local old = self.miners[id]
  local m = { id = id, online = true, lastSeen = self.clock(), report = {
    name = type(r.name) == "string" and r.name ~= "" and r.name or ("Miner " .. id),
    version = r.version, state = tostring(r.state or "stopped"), note = r.note and tostring(r.note) or nil,
    holding = r.holding == true, waiting = r.waiting == true, drill = tonumber(r.drill) or 0,
    pos = Position.normalize(r.pos) or old and old.report.pos,
    heading = tonumber(r.heading), speed = tonumber(r.speed), energy = tonumber(r.energy),
    stress = tonumber(r.stress), pitch = tonumber(r.pitch), roll = tonumber(r.roll),
    cargo = table_(r.cargo), tracks = table_(r.tracks), fluids = table_(r.fluids) or {},
    warnings = table_(r.warnings) or {},
  } }
  local v = table_(r.vein)
  if v then
    local d = table_(v.depot)
    m.report.vein = { kind = v.kind and tostring(v.kind) or nil, mined = tonumber(v.mined) or 0,
      left = tonumber(v.left) or 0, fuel = tonumber(v.fuel),
      depot = d and tonumber(d.used) and tonumber(d.size) and { used = tonumber(d.used), size = tonumber(d.size) } or nil }
  end
  local h = table_(r.hold)
  if h and tonumber(h.off) and tonumber(h.angle) then
    m.report.hold = { dir = tostring(h.dir), off = tonumber(h.off), angle = tonumber(h.angle),
      lined = h.lined == true, lost = h.lost == true or nil }
  end
  self.miners[id] = m
  local kind = not old and "joined" or not old.online and "online" or nil
  if kind or old.report.name ~= m.report.name then self:save() end
  if kind then self:emit(kind, m) end
  if self.onChange then self.onChange() end
end

--- Call every few seconds: notices the ones that went quiet.
function Miners:tick()
  for _, m in pairs(self.miners) do
    if m.online and self.clock() - m.lastSeen > Miners.OFFLINE_AFTER then
      m.online = false
      self:save()   -- where it was last
      self:emit("offline", m)
      if self.onChange then self.onChange() end
    end
  end
end

function Miners:forget(id)
  if not self.miners[id] then return false end
  self.miners[id] = nil
  self:save()
  if self.onChange then self.onChange() end
  return true
end

--- "offline", "crit", "warn" or "ok" (the words the map uses).
function Miners.status(m)
  if not m.online then return "offline" end
  local worst = "ok"
  for _, w in ipairs(m.warnings or {}) do
    if w.level == "bad" then return "crit" end
    worst = "warn"
  end
  return m.state == "setup" and "warn" or worst
end

--- Every miner's last report plus { id, online, ageSeconds }, by name.
function Miners:list()
  local out = {}
  for id, m in pairs(self.miners) do
    local e = { id = id, online = m.online,
      ageSeconds = m.lastSeen and math.floor(self.clock() - m.lastSeen) or nil }
    for k, v in pairs(m.report) do e[k] = v end
    out[#out + 1] = e
  end
  table.sort(out, function(a, b)
    if a.name ~= b.name then return a.name < b.name end
    return a.id < b.id
  end)
  return out
end

function Miners:count()
  local n = 0
  for _ in pairs(self.miners) do n = n + 1 end
  return n
end

local STATES = { setup = "needs setup", error = "stopped by an error", stopped = "standing still",
  driving = "driving", drilling = "drilling",
  idle = "ready", placing = "setting up", searching = "looking for ore", unloading = "unloading",
  returning = "coming back", waiting = "waiting", done = "done" }

--- One line about a list() entry: "drilling north", "lining up east".
function Miners.stateText(m)
  if not m.online then return "offline" end
  local text = STATES[m.state] or tostring(m.state)
  if m.vein and m.vein.kind and m.vein.kind ~= "any" and m.state == "mining" then text = "mining " .. m.vein.kind end
  if m.hold and not m.hold.lost and (m.state == "driving" or m.state == "drilling") then
    if m.state == "driving" and not m.hold.lined then text = "lining up" end
    text = text .. " " .. m.hold.dir
  end
  return text
end

--- "0.04 left of the line" / "on the line", or nil.
function Miners.lineText(m)
  if not m.online or not m.hold or m.hold.lost then return nil end
  local off = math.floor(math.abs(m.hold.off) * 100 + 0.5) / 100
  if off == 0 then return "on the line" end
  return ("%.2f %s of the line"):format(off, m.hold.off < 0 and "left" or "right")
end

function Miners.install(server, miners)
  local function payload() return { miners = miners:list() } end
  server:topic("miners")
  server:handle("miners.report", function(args, ctx)
    miners:report(ctx.sender, args)
    server:publish("miners", payload())
    return true
  end)
  server:handle("miners.list", payload)
end

return Miners
