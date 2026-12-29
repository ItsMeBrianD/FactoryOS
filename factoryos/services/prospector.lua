-- services/prospector.lua
-- Finds ore-rich chunks for whoever wears the smart glasses (apps/glasses.lua).
-- The Geo Scanner's chunkAnalyze() counts every ore in the 16 x 16 chunk the
-- wearer is in, from bedrock to sky. It doesn't say where they are: the block
-- finder (services/block_finder.lua) does that within 16 blocks.
--
-- Worlds and mods differ too much for fixed numbers, so a chunk is "rich" in
-- an ore when it holds cfg.times as much as the average chunk counted so far
-- in that dimension.
--
-- cfg is glasses.cfg `prospect` (Prospector.defaults()): on, times, marks =
-- signs over rich chunks close by, ores[key] = on/off.
-- What is remembered (config/prospects.cfg), per dimension:
--   { chunks = how many were counted, sums = { [ore] = total },
--     last = the last one counted ("x,z" in chunks), so a restart there doesn't count twice,
--     best = { [ore] = { { n, x, z }, ... } } }   x, z: the chunk's middle

local util = require("core.util")
local BlockFinder = require("services.block_finder")

local Prospector = {}
Prospector.__index = Prospector

Prospector.LEARN = 10           -- chunks to count before calling any rich
Prospector.MIN_COUNT = 4        -- fewer than this is never rich
Prospector.RECOUNT_SECONDS = 30 -- count the chunk again (it may be getting mined)
Prospector.KEEP = 256           -- blocks; counts of chunks further off are dropped
Prospector.BEST = 3             -- best chunks remembered per ore

function Prospector.defaults()
  return { on = true, times = 2, marks = true,
    ores = { iron = true, copper = true, zinc = true, diamond = true } }
end

---------------------------------------------------------------------------
-- Ores
---------------------------------------------------------------------------

-- chunkAnalyze gives block names without tags: "minecraft:deepslate_iron_ore".
local STONES = { "deepslate_", "nether_", "netherrack_", "end_stone_", "end_", "stone_", "tuff_",
  "granite_", "diorite_", "andesite_" }

--- The ore a block is, whatever stone or mod it is from ("iron").
function Prospector.oreOf(name)
  local ore = name:match(":(.+)$") or name
  if ore == "ancient_debris" then return "debris" end
  ore = ore:gsub("_ore$", "")
  for _, stone in ipairs(STONES) do
    if #ore > #stone and ore:sub(1, #stone) == stone then return ore:sub(#stone + 1) end
  end
  return ore
end

local PRESETS = {}
for _, t in ipairs(BlockFinder.PRESETS) do
  if t.key == "debris" or t.tag then PRESETS[#PRESETS + 1], PRESETS[t.key] = t, t end
end

--- A target like BlockFinder's (key, label, colour).
function Prospector.target(ore)
  return PRESETS[ore] or { key = ore, label = util.prettyName(ore) .. " ore", colour = "orange" }
end

---------------------------------------------------------------------------
-- Counting
---------------------------------------------------------------------------

--- saved: the table to keep results in ({} at first).
function Prospector.new(saved)
  return setmetatable({ saved = saved, chunks = {}, counted = {} }, Prospector)
end

function Prospector.chunkOf(eye)
  return math.floor(eye.x / 16), math.floor(eye.z / 16)
end

local function middle(c) return c * 16 + 8 end

local function away(eye, chunk)
  return math.sqrt((chunk.x - eye.x) ^ 2 + (chunk.z - eye.z) ^ 2)
end

--- The wearer is in this dimension now (nil: unknown, or the glasses are
--- off); counts from another one are dropped.
function Prospector:enter(dimension)
  if not dimension or dimension == self.dimension then return end
  self.dimension, self.chunks, self.error = dimension, {}, nil
  self.counted[dimension] = self.counted[dimension] or {}
  if not self.saved[dimension] then
    self.saved[dimension] = { chunks = 0, sums = {}, best = {} }
  end
end

function Prospector:stats() return self.saved[self.dimension] end

--- The counted chunk at `eye`: { x, z, at, counts = { [ore] = n } }, or nil.
function Prospector:here(eye)
  local x, z = Prospector.chunkOf(eye)
  return self.chunks[x .. "," .. z]
end

function Prospector:due(eye, now)
  if not self.dimension then return false end
  local chunk = self:here(eye)
  return not chunk or now - chunk.at >= Prospector.RECOUNT_SECONDS
end

--- Count the chunk now (waits for the server). eye(): the wearer's eyes or
--- nil; dimension(): asks where the wearer is.
function Prospector:scan(scanner, eye, dimension, now)
  local before = eye()
  local ok, blocks, err = pcall(scanner.chunkAnalyze)
  if not ok then blocks, err = nil, blocks end
  if not blocks then
    err = tostring(err or "chunk count failed")
    if not err:find("cooldown") then self.error = err end
    return false
  end
  self.error = nil
  local after = eye()
  if not before or not after then return false end
  local x, z = Prospector.chunkOf(before)
  local x2, z2 = Prospector.chunkOf(after)
  -- Crossed a border or a portal meanwhile: no telling which chunk this is.
  if x ~= x2 or z ~= z2 or dimension() ~= self.dimension then return false end
  local counts = {}
  for name, n in pairs(blocks) do
    local ore = Prospector.oreOf(name)
    counts[ore] = (counts[ore] or 0) + n
  end
  self:note(x, z, counts, now)
  for key, c in pairs(self.chunks) do
    if away(after, c) > Prospector.KEEP then self.chunks[key] = nil end
  end
  return true
end

function Prospector:note(cx, cz, counts, now)
  local key, stats, counted = cx .. "," .. cz, self:stats(), self.counted[self.dimension]
  local x, z = middle(cx), middle(cz)
  self.chunks[key] = { x = x, z = z, at = now, counts = counts }
  if not counted[key] and stats.last ~= key then   -- mining a chunk doesn't change what's usual
    stats.chunks = stats.chunks + 1
    for ore, n in pairs(counts) do stats.sums[ore] = (stats.sums[ore] or 0) + n end
  end
  counted[key], stats.last = true, key
  for ore in pairs(stats.sums) do
    local best = stats.best[ore] or {}
    for i = #best, 1, -1 do
      if best[i].x == x and best[i].z == z then table.remove(best, i) end
    end
    if counts[ore] then best[#best + 1] = { n = counts[ore], x = x, z = z } end
    table.sort(best, function(a, b) return a.n > b.n end)
    best[Prospector.BEST + 1] = nil
    stats.best[ore] = best
  end
  self.changed = true
end

---------------------------------------------------------------------------
-- What it means
---------------------------------------------------------------------------

--- Average per chunk, or nil when nothing was counted yet.
function Prospector:usual(ore)
  local stats = self:stats()
  if not stats or stats.chunks == 0 then return nil end
  return (stats.sums[ore] or 0) / stats.chunks
end

--- The richest chunk known in this dimension: { n, x, z } or nil.
function Prospector:best(ore)
  local stats = self:stats()
  return stats and stats.best[ore] and stats.best[ore][1] or nil
end

--- Chunks still to count before it can tell what's rich.
function Prospector:learning()
  local stats = self:stats()
  return math.max(0, Prospector.LEARN - (stats and stats.chunks or 0))
end

--- What a chunk is rich in, most unusual first: { { target, n, times }, ... }
function Prospector:rich(chunk, cfg)
  local out = {}
  if self:learning() > 0 then return out end
  for ore, n in pairs(chunk.counts) do
    local usual = self:usual(ore)
    if cfg.ores[ore] and n >= Prospector.MIN_COUNT and usual > 0 and n >= usual * cfg.times then
      out[#out + 1] = { target = Prospector.target(ore), n = n, times = n / usual }
    end
  end
  table.sort(out, function(a, b)
    if a.times ~= b.times then return a.times > b.times end
    return a.target.key < b.target.key
  end)
  return out
end

--- For ui/hud.lua: { learning, error, here = rich(), near = { { x, z,
--- distance, rich }, ... } }; near: rich chunks other than this one, closest first.
function Prospector:view(eye, cfg)
  local current, near = self:here(eye), {}
  for _, c in pairs(self.chunks) do
    local rich = c ~= current and self:rich(c, cfg) or {}
    if #rich > 0 then near[#near + 1] = { x = c.x, z = c.z, distance = away(eye, c), rich = rich } end
  end
  table.sort(near, function(a, b) return a.distance < b.distance end)
  return { learning = self:learning(), error = self.error,
    here = current and self:rich(current, cfg) or {}, near = near }
end

--- Is any ore switched on?
function Prospector.active(cfg)
  if not cfg.on then return false end
  for _, on in pairs(cfg.ores) do if on then return true end end
  return false
end

--- Ores to choose from: the common ones, then others counted here or switched on.
function Prospector:targets(cfg)
  local out, more, have = {}, {}, {}
  for _, t in ipairs(PRESETS) do out[#out + 1], have[t.key] = t, true end
  local stats = self:stats()
  for _, set in ipairs({ stats and stats.sums or {}, cfg.ores }) do
    for ore, on in pairs(set) do
      if on and not have[ore] then have[ore], more[#more + 1] = true, Prospector.target(ore) end
    end
  end
  table.sort(more, function(a, b) return a.label < b.label end)
  for _, t in ipairs(more) do out[#out + 1] = t end
  return out
end

return Prospector
