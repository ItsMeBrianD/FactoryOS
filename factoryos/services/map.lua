-- services/map.lua
-- The factory map's data on the main computer: every building (services/
-- nodes.lua, positions from their reports), every miner (services/miners.lua,
-- moving), every GPS host (services/gps.lua)
-- and main itself, as one list of entities.
--
-- Main's own position: its GPS fix (main pings the GPS hosts itself, see
-- services/gps.lua) plus main.cfg `posOffset` (GPS finds the block the
-- modem is mounted on, not the computer), else `pos = { x, y, z }` in
-- config/main.cfg. Both are set from the terminal: G GPS > Main position.
--
-- Entity: { kind = "building"|"miner"|"gps"|"main", id, name, x, y, z (nil = position
--           unknown), status = "ok"|"warn"|"crit"|"offline", source =
--           "gps"|"manual"|"host"|nil }
--   miners also have `heading` (degrees, 0 = north, clockwise)
--   building status: offline, else its machine health (bad = crit)
--   GPS hosts: their configured position (source "host"); warn when their
--   coords look off
--
-- Op: map.list -> { entities = { entity, ... }, main = entity }

local Position = require("core.position")
local Miners = require("services.miners")

local Map = {}
Map.__index = Map

Map.KIND_ORDER = { main = 1, building = 2, miner = 3, gps = 4 }

--- opts.nodes: services/nodes.lua; opts.miners: services/miners.lua; opts.gps: services/gps.lua (optional)
--- opts.cfg: main.cfg table (its `pos` is main's manual position); opts.save()
--- opts.id / opts.label: main's computer id and label (default os.*)
function Map.new(opts)
  opts = opts or {}
  return setmetatable({
    nodes = opts.nodes,
    miners = opts.miners,
    gps = opts.gps,
    cfg = opts.cfg or {},
    save = opts.save,
    id = opts.id or (os.getComputerID and os.getComputerID()) or 0,
    label = opts.label,
  }, Map)
end

--- Status of a building summary (nodes:list()) as the Buildings tab shows it.
function Map.buildingStatus(b)
  if not b.online then return "offline" end
  if b.health == "bad" then return "crit" end
  if b.health == "warn" then return "warn" end
  return "ok"
end

--- Main's raw GPS fix (the modem's block), or nil.
function Map:rawFix()
  if not self.gps then return nil end
  local ok, p = pcall(self.gps.payload, self.gps)
  return ok and type(p) == "table" and Position.normalize(p.fix) or nil
end

--- Main's position and its source: GPS fix + offset, else main.cfg `pos`, else nil.
function Map:mainPos()
  local fix = self:rawFix()
  if fix then return Position.add(fix, self.cfg.posOffset), "gps" end
  local manual = Position.normalize(self.cfg.pos)
  if manual then return manual, "manual" end
  return nil, nil
end

--- Set (or clear with nil) main's manual position in main.cfg. `offset`:
--- nil keeps posOffset, false clears it, a position sets it.
function Map:setMainPos(p, offset)
  p = Position.normalize(p)
  self.cfg.pos = p and { x = p.x, y = p.y, z = p.z } or false
  if offset ~= nil then self.cfg.posOffset = Position.normalize(offset) or false end
  if self.save then self.save() end
  return p
end

--- Apply a line typed at the "Main position" prompt (Position.interpret).
--- Returns true when it was understood.
function Map:applyTyped(text)
  local res = Position.interpret(text, self:rawFix())
  if not res then return false end
  local manual = res.manual
  if manual == nil then manual = self.cfg.pos or nil end
  self:setMainPos(manual or nil, res.offset)
  return true
end

local function entity(kind, id, name, p, status, source)
  return { kind = kind, id = id, name = name, x = p and p.x, y = p and p.y, z = p and p.z,
    status = status, source = p and source or nil }
end

function Map:mainEntity()
  local p, source = self:mainPos()
  local name = self.label or (os.getComputerLabel and os.getComputerLabel()) or "Main"
  return entity("main", self.id, name, p, "ok", source)
end

--- Every entity: main first, then buildings and miners by name, then GPS hosts by id.
function Map:entities()
  local out = { self:mainEntity() }
  if self.nodes then
    for _, b in ipairs(self.nodes:list()) do
      out[#out + 1] = entity("building", b.id, b.name, b.pos, Map.buildingStatus(b), b.posSource)
    end
  end
  for _, m in ipairs(self.miners and self.miners:list() or {}) do
    local e = entity("miner", m.id, m.name, m.pos, Miners.status(m), nil)
    e.heading = m.heading
    out[#out + 1] = e
  end
  if self.gps then
    local ok, p = pcall(self.gps.payload, self.gps)
    for _, h in ipairs(ok and type(p) == "table" and p.hosts or {}) do
      local pos = Position.normalize(h)
      local status = not h.online and "offline" or (h.coordsOff and "warn" or "ok")
      out[#out + 1] = entity("gps", h.id, h.label or ("GPS #" .. h.id), pos, status, "host")
    end
  end
  return out
end

--- { placed, unknown } counts of buildings.
function Map:counts()
  local placed, unknown = 0, 0
  for _, e in ipairs(self:entities()) do
    if e.kind == "building" then
      if e.x then placed = placed + 1 else unknown = unknown + 1 end
    end
  end
  return placed, unknown
end

function Map.install(server, map)
  server:handle("map.list", function()
    local list = map:entities()
    return { entities = list, main = list[1] }
  end)
end

return Map
