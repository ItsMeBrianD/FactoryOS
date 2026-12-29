-- services/vein_map.lua
-- What a vein miner (services/vein_miner.lua) knows about the blocks around
-- it: which are dug, which are ore, what may be dug at all, the way from one
-- cell to another, and where to look next. No turtle calls in here.
--
-- Cells are blocks relative to where the turtle started (0,0,0), x = east,
-- y = up, z = south. Each known cell is one letter:
--   a  air, water or lava: the turtle can move in
--   o  ore of the vein
--   u  ore of the same kind, but not (yet) connected to the vein
--   f  filler: what large veins are padded with (tuff for iron, granite for copper)
--   s  any other natural block: may be dug to get somewhere
--   w  everything else (built blocks, bedrock, ...): never touched
--
-- Only natural blocks are ever dug, so a tunnel goes around a building.

local VeinMap = {}
VeinMap.__index = VeinMap

-- 0-3 = north, east, south, west (turtle.turnRight adds one), 4 up, 5 down.
VeinMap.DIRS = { [0] = { 0, 0, -1 }, { 1, 0, 0 }, { 0, 0, 1 }, { -1, 0, 0 }, { 0, 1, 0 }, { 0, -1, 0 } }
VeinMap.HEADINGS = { north = 0, east = 1, south = 2, west = 3 }
local DIRS = VeinMap.DIRS

---------------------------------------------------------------------------
-- Blocks
---------------------------------------------------------------------------

local FILLER = { iron = "minecraft:tuff", copper = "minecraft:granite" }

local function set(text)
  local out = {}
  for name in text:gmatch("%S+") do out[name:find(":") and name or "minecraft:" .. name] = true end
  return out
end

-- Natural blocks. The tags cover most; the names are for blocks without one.
local NATURAL_TAGS = set([[overworld_carver_replaceables nether_carver_replaceables base_stone_overworld
  base_stone_nether dirt sand terracotta c:ores c:cobblestones c:stones c:gravels c:sands c:sandstone/blocks]])
local NATURAL = set([[stone granite diorite andesite deepslate tuff calcite dripstone_block pointed_dripstone
  smooth_basalt basalt blackstone netherrack end_stone dirt coarse_dirt rooted_dirt grass_block mud clay gravel
  sand red_sand sandstone red_sandstone moss_block magma_block obsidian snow_block ice packed_ice soul_sand
  soul_soil glowstone infested_stone infested_deepslate
  create:asurine create:crimsite create:limestone create:ochrum create:scorchia create:scoria create:veridium]])
local LIQUID = set("water lava bubble_column")

-- Items that are thrown away unless cfg.keepStone.
local JUNK = set([[stone cobblestone granite diorite andesite deepslate cobbled_deepslate tuff calcite
  dripstone_block pointed_dripstone smooth_basalt basalt blackstone netherrack end_stone dirt coarse_dirt
  rooted_dirt mud gravel sand red_sand sandstone red_sandstone moss_block
  create:asurine create:crimsite create:limestone create:ochrum create:scorchia create:scoria create:veridium]])

function VeinMap.isJunk(item) return JUNK[item] == true end

--- "iron" for iron_ore, deepslate_iron_ore and raw_iron_block, else nil.
function VeinMap.oreKind(name)
  local id = tostring(name):match("([^:]+)$") or ""
  local raw = id:match("^raw_(.+)_block$")
  if raw then return raw end
  local ore = id:match("^(.+)_ore$")
  if not ore then return id == "ancient_debris" and "ancient_debris" or nil end
  return (ore:gsub("^deepslate_", ""):gsub("^nether_", ""):gsub("^end_", ""):gsub("^stone_", ""))
end

--- The letter for a block (nil = no block). `kind` = the ore wanted; "any", or
--- nil while it isn't known yet = every ore.
function VeinMap.classify(name, tags, kind)
  tags = tags or {}
  if not name or LIQUID[name] or tags["minecraft:air"] or name:find("^minecraft:.*air$") then return "a" end
  local ore = VeinMap.oreKind(name)
  if ore and (kind == nil or kind == "any" or kind == ore) then return "u" end
  if kind == nil or kind == "any" then
    for _, f in pairs(FILLER) do if name == f then return "f" end end
  elseif FILLER[kind] == name then
    return "f"
  end
  if ore or NATURAL[name] then return "s" end
  for tag in pairs(NATURAL_TAGS) do if tags[tag] then return "s" end end
  if tags["minecraft:replaceable"] then return "a" end   -- grass, thin snow, ...: moved into
  return "w"
end

---------------------------------------------------------------------------
-- Cells
---------------------------------------------------------------------------

local OFFSET, SPAN = 512, 1024
local function key(x, y, z) return ((x + OFFSET) * SPAN + y + OFFSET) * SPAN + z + OFFSET end
VeinMap.key = key
local function cell(k)
  local z = k % SPAN
  local y = (k - z) / SPAN % SPAN
  return ((k - z) / SPAN - y) / SPAN - OFFSET, y - OFFSET, z - OFFSET
end
VeinMap.cell = cell
local STEP = {}
for d = 0, 5 do STEP[d] = key(DIRS[d][1], DIRS[d][2], DIRS[d][3]) - key(0, 0, 0) end

--- opts.range: how far from the start (blocks, every direction)
--- opts.gap: ore this many blocks from the vein still belongs to it
--- opts.back: heading of the contraption behind the start; the turtle stays out of there
function VeinMap.new(opts)
  return setmetatable({
    range = opts.range or 32, gap = opts.gap or 3, back = opts.back,
    cells = {},
    vein = {},        -- keys of vein ore still in the ground: { x, y, z }
    loose = {},       -- keys of ore not connected to the vein
    look = {},        -- keys worth a visit, because a neighbour is still unknown: { x, y, z, neighbours }
    skipped = {},     -- keys that can't be reached
    nearby = {},      -- keys within `gap` blocks of any vein ore ever found
    left = 0,         -- number of keys in vein
    outside = 0,      -- vein ore beyond the range, or too close to the contraption
    seeThrough = false,   -- true with a Geo Scanner: gaps of plain stone are searched too
  }, VeinMap)
end

-- The contraption behind the start: this far back, and this far to the sides, up and down.
VeinMap.KEEP_OUT, VeinMap.KEEP_OUT_SIDE = 8, 4

--- May the turtle be in, or dig, this cell?
function VeinMap:allowed(x, y, z)
  local r = self.range
  if x > r or x < -r or y > r or y < -r or z > r or z < -r then return false end
  if self.back then
    local d = DIRS[self.back]
    local behind = x * d[1] + z * d[3]
    if behind >= 1 and behind <= VeinMap.KEEP_OUT and math.abs(y) <= VeinMap.KEEP_OUT_SIDE
        and math.abs(x * d[3]) + math.abs(z * d[1]) <= VeinMap.KEEP_OUT_SIDE then
      return false
    end
  end
  return true
end

--- Beyond the range? Worth a glance from the edge, to know if the vein goes on.
function VeinMap:pastRange(x, y, z)
  return math.max(math.abs(x), math.abs(y), math.abs(z)) > self.range
end

function VeinMap:get(x, y, z) return self.cells[key(x, y, z)] end

--- Is this cell within `gap` blocks of ore of the vein?
function VeinMap:near(x, y, z) return self.nearby[key(x, y, z)] == true end

--- This ore is part of the vein; so is every loose ore close to it.
function VeinMap:link(k)
  local todo = { k }
  while #todo > 0 do
    k = table.remove(todo)
    if self.cells[k] == "u" then
      local x, y, z = cell(k)
      self.cells[k], self.loose[k] = "o", nil
      if self:allowed(x, y, z) then
        self.vein[k] = { x, y, z }
        self.left = self.left + 1
      else
        self.outside = self.outside + 1
      end
      -- The ground around it is worth a look now.
      local again = {}
      for dx = -self.gap, self.gap do for dy = -self.gap, self.gap do for dz = -self.gap, self.gap do
        local n = k + (dx * SPAN + dy) * SPAN + dz
        if not self.nearby[n] then
          self.nearby[n] = true
          local c = self.cells[n]
          if c == "u" then
            todo[#todo + 1] = n
          elseif c then
            again[n] = true
          else
            for d = 0, 5 do again[n + STEP[d]] = true end
          end
        end
      end end end
      for n in pairs(again) do
        self.look[n] = nil
        if self.nearby[n] and self.cells[n] then self:consider(n, self.cells[n]) end
      end
    end
  end
end

function VeinMap:consider(k, c)
  if self.look[k] or not (c == "a" or c == "f" or self.seeThrough and c == "s") then return end
  local x, y, z = cell(k)
  if not self:allowed(x, y, z) then return end
  local unknown = self:unknown(x, y, z)
  if unknown > 0 then self.look[k] = { x, y, z, unknown } end
end

--- Remember a cell's letter (from classify). Returns true when it changed.
function VeinMap:set(x, y, z, c)
  local k = key(x, y, z)
  local old = self.cells[k]
  if c == "u" and old == "o" or c == old then return false end
  if old == "o" and self.vein[k] then
    self.vein[k] = nil
    self.left = self.left - 1
  end
  self.loose[k] = c == "u" or nil
  self.cells[k] = c
  if not old and self.nearby[k] and self:allowed(x, y, z) then
    for d = 0, 5 do
      local e = self.look[k + STEP[d]]
      if e then
        e[4] = e[4] - 1
        if e[4] <= 0 then self.look[k + STEP[d]] = nil end
      end
    end
  end
  if c == "w" then self.look[k] = nil end
  if c == "u" then
    if self:near(x, y, z) then self:link(k) end
  elseif self:near(x, y, z) then
    self:consider(k, c)
  end
  return true
end

--- How many neighbours of a cell are still unknown, close to the vein and in range.
function VeinMap:unknown(x, y, z)
  local n, k = 0, key(x, y, z)
  for d = 0, 5 do
    if not self.cells[k + STEP[d]] and self.nearby[k + STEP[d]] and self:allowed(x + DIRS[d][1], y + DIRS[d][2], z + DIRS[d][3]) then n = n + 1 end
  end
  return n
end

---------------------------------------------------------------------------
-- Where next
---------------------------------------------------------------------------

--- The best next cell from x, y, z: vein ore to dig, or a cell to look from.
--- Returns key, "dig" | "look", or nil when the vein is finished.
function VeinMap:next(x, y, z)
  local best, bestCost, what
  local function offer(k, cost, kind)
    if not best or cost < bestCost or cost == bestCost and k < best then best, bestCost, what = k, cost, kind end
  end
  for k, ore in pairs(self.vein) do
    if not self.skipped[k] then
      offer(k, math.abs(ore[1] - x) + math.abs(ore[2] - y) + math.abs(ore[3] - z), "dig")
    end
  end
  for k, e in pairs(self.look) do
    local far = math.abs(e[1] - x) + math.abs(e[2] - y) + math.abs(e[3] - z)
    if (not best or far < bestCost) and not self.skipped[k] then
      -- Places that show more come first.
      offer(k, far + (5 - math.min(5, e[4])) * 1.5 + (self.cells[k] == "a" and 1 or 2.5), "look")
    end
  end
  return best, what
end

function VeinMap:skip(k) self.skipped[k] = true end

---------------------------------------------------------------------------
-- Ways
---------------------------------------------------------------------------

local COST = { a = 1, o = 2, u = 2, f = 2.2, s = 2.2 }
local MAX_NODES = 12000

-- A small binary heap of { cost, key }.
local function push(heap, cost, k)
  local i = #heap + 1
  heap[i] = { cost, k }
  while i > 1 do
    local p = math.floor(i / 2)
    if heap[p][1] <= heap[i][1] then break end
    heap[p], heap[i], i = heap[i], heap[p], p
  end
end
local function pop(heap)
  local top, n = heap[1], #heap
  heap[1] = heap[n]
  heap[n] = nil
  n = n - 1
  local i = 1
  while true do
    local c = i * 2
    if c > n then break end
    if c < n and heap[c + 1][1] < heap[c][1] then c = c + 1 end
    if heap[i][1] <= heap[c][1] then break end
    heap[c], heap[i], i = heap[i], heap[c], c
  end
  return top
end

--- The way from one cell to another, through dug cells where that isn't a
--- detour, else through natural blocks. Returns a list of directions, or nil.
function VeinMap:path(x, y, z, goal)
  local start = key(x, y, z)
  if start == goal then return {} end
  local gx, gy, gz = cell(goal)
  local cost, from, closed = { [start] = 0 }, {}, {}
  local heap, nodes = {}, 0
  push(heap, 0, start)
  while #heap > 0 and nodes < MAX_NODES do
    local k = pop(heap)[2]
    if k == goal then
      local out = {}
      while k ~= start do
        table.insert(out, 1, from[k])
        k = k - STEP[from[k]]
      end
      return out
    end
    if not closed[k] then
      closed[k] = true
      nodes = nodes + 1
      local cx, cy, cz = cell(k)
      for d = 0, 5 do
        local n = k + STEP[d]
        local nx, ny, nz = cx + DIRS[d][1], cy + DIRS[d][2], cz + DIRS[d][3]
        local c = self.cells[n]
        local step = c == nil and 2.6 or COST[c]
        if step and not closed[n] and self:allowed(nx, ny, nz) then
          local total = cost[k] + step
          if not cost[n] or total < cost[n] then
            cost[n], from[n] = total, d
            push(heap, total + math.abs(nx - gx) + math.abs(ny - gy) + math.abs(nz - gz), n)
          end
        end
      end
    end
  end
  return nil
end

return VeinMap
