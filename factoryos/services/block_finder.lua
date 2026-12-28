-- services/block_finder.lua
-- Finds blocks near whoever wears the smart glasses (apps/glasses.lua) with a
-- Geo Scanner in the glasses: ancient debris, ores, sculk shriekers, anything
-- picked on the finder screen (ui/glasses_finder.lua). Needs neither main nor GPS.
--
-- A scan reads every block in a cube around the wearer (33 x 33 x 33), which
-- is work for the server, so it only happens when it can tell something new:
-- the wearer moved, or is next to a find they may be digging out.
--
-- A target is one thing to look for:
--   { key, label, colour (a BlockFinder.COLOURS name), dimension (only there),
--     and one of: tag = "c:ores/tin", id = "minecraft:spawner", text = "tin"
--     (any block with that in its name) }
--
-- cfg is glasses.cfg `finder` (BlockFinder.defaults()): labels = how many of
-- the closest finds get a name / distance, distance = how far finds show,
-- in blocks, targets[key] = on/off,
-- colours[key] = chosen colour, added = targets that aren't in PRESETS.

local util = require("core.util")

local BlockFinder = {}
BlockFinder.__index = BlockFinder

BlockFinder.RADIUS = 16         -- the mod's largest by default (costs fuel, off by default)
BlockFinder.FREE_RADIUS = 8     -- always free
BlockFinder.MIN_SECONDS = 3     -- the mod allows one scan per 2 s
BlockFinder.MOVED = 6           -- blocks walked before scanning again
BlockFinder.CLOSE = 5           -- a find this close may be getting mined ...
BlockFinder.CLOSE_SECONDS = 5   -- ... so look again this often
BlockFinder.FORGET = 8          -- blocks past the distance limit a find is forgotten
BlockFinder.MAX_EACH = 200      -- closest finds kept per target ("stone" is everywhere)

-- Names are ComputerCraft colours, so the glasses' own screen can show them.
BlockFinder.COLOURS = {
  { name = "orange", rgb = 0xff8844 }, { name = "red", rgb = 0xff4444 },
  { name = "pink", rgb = 0xff99cc }, { name = "magenta", rgb = 0xdd66ff },
  { name = "purple", rgb = 0x9955ee }, { name = "blue", rgb = 0x4466ff },
  { name = "lightBlue", rgb = 0x66bbff }, { name = "cyan", rgb = 0x33cccc },
  { name = "green", rgb = 0x44aa44 }, { name = "lime", rgb = 0x77ee55 },
  { name = "yellow", rgb = 0xffee55 }, { name = "brown", rgb = 0xaa7744 },
  { name = "white", rgb = 0xffffff }, { name = "lightGray", rgb = 0xaaaaaa },
}

BlockFinder.PRESETS = {
  { key = "debris", label = "Ancient debris", id = "minecraft:ancient_debris", colour = "orange",
    dimension = "minecraft:the_nether" },
  { key = "diamond", label = "Diamond ore", tag = "c:ores/diamond", colour = "lightBlue" },
  { key = "emerald", label = "Emerald ore", tag = "c:ores/emerald", colour = "lime" },
  { key = "gold", label = "Gold ore", tag = "c:ores/gold", colour = "yellow" },
  { key = "iron", label = "Iron ore", tag = "c:ores/iron", colour = "pink" },
  { key = "copper", label = "Copper ore", tag = "c:ores/copper", colour = "brown" },
  { key = "zinc", label = "Zinc ore", tag = "c:ores/zinc", colour = "green" },
  { key = "redstone", label = "Redstone ore", tag = "c:ores/redstone", colour = "red" },
  { key = "lapis", label = "Lapis ore", tag = "c:ores/lapis", colour = "blue" },
  { key = "coal", label = "Coal ore", tag = "c:ores/coal", colour = "lightGray" },
  { key = "quartz", label = "Quartz ore", tag = "c:ores/quartz", colour = "white" },
  { key = "shrieker", label = "Sculk shrieker", id = "minecraft:sculk_shrieker", colour = "cyan" },
  { key = "sensor", label = "Sculk sensor", id = "minecraft:sculk_sensor", colour = "purple" },
  { key = "spawner", label = "Spawner", id = "minecraft:spawner", colour = "magenta" },
}

function BlockFinder.defaults()
  return { on = true, opacity = 0.2, labels = 3, distance = 32, targets = { debris = true }, colours = {}, added = {} }
end

---------------------------------------------------------------------------
-- Targets (what to look for)
---------------------------------------------------------------------------

--- Presets, then the ones added from a search.
function BlockFinder.targets(cfg)
  local out = {}
  for _, t in ipairs(BlockFinder.PRESETS) do out[#out + 1] = t end
  for _, t in ipairs(cfg.added) do out[#out + 1] = t end
  return out
end

function BlockFinder.colour(cfg, target)
  local want = cfg.colours[target.key] or target.colour
  for i, c in ipairs(BlockFinder.COLOURS) do
    if c.name == want then return c, i end
  end
  return BlockFinder.COLOURS[1], 1
end

function BlockFinder.stepColour(cfg, target, by)
  local _, i = BlockFinder.colour(cfg, target)
  cfg.colours[target.key] = BlockFinder.COLOURS[(i - 1 + by) % #BlockFinder.COLOURS + 1].name
end

local function isPreset(key)
  for _, t in ipairs(BlockFinder.PRESETS) do if t.key == key then return true end end
  return false
end

--- Switch a target on or off. One that isn't a preset joins the list when
--- switched on and leaves it when switched off.
function BlockFinder.toggle(cfg, target)
  local on = not cfg.targets[target.key]
  if isPreset(target.key) then cfg.targets[target.key] = on return end
  for i = #cfg.added, 1, -1 do
    if cfg.added[i].key == target.key then table.remove(cfg.added, i) end
  end
  cfg.targets[target.key] = on or nil
  if on then
    cfg.added[#cfg.added + 1] = { key = target.key, label = target.label, tag = target.tag,
      id = target.id, text = target.text, colour = target.colour }
  else
    cfg.colours[target.key] = nil
  end
end

--- Targets to look for in `dimension`.
function BlockFinder.active(cfg, dimension)
  local out = {}
  if not cfg.on or not dimension then return out end
  for _, t in ipairs(BlockFinder.targets(cfg)) do
    if cfg.targets[t.key] and (not t.dimension or t.dimension == dimension) then out[#out + 1] = t end
  end
  return out
end

-- The mod writes block tags as "minecraft:block/c:ores/tin".
local TAG_PREFIX = "minecraft:block/"

local function matches(t, name, tags)
  if t.id then return name == t.id end
  if t.tag then return type(tags) == "table" and (tags[TAG_PREFIX .. t.tag] or tags[t.tag]) == true end
  return name:gsub("_", " "):find(t.text, 1, true) ~= nil
end

---------------------------------------------------------------------------
-- Scanning
---------------------------------------------------------------------------

function BlockFinder.new()
  return setmetatable({ found = {}, seen = {}, radius = BlockFinder.RADIUS, looking = "" }, BlockFinder)
end

--- Forget the finds (another dimension, switched off). Blocks seen stay
--- searchable.
function BlockFinder:clear()
  self.found, self.eye, self.error = {}, nil, nil
end

--- What to look for from now on; finds of other targets are dropped and the
--- next scan happens right away when something new was added. limit: how far
--- finds show, in blocks.
function BlockFinder:look(targets, limit)
  if limit ~= self.limit then self.limit, self.eye = limit, nil end
  local keys = {}
  for i, t in ipairs(targets) do keys[i] = t.key end
  local looking = table.concat(keys, "\n")
  self.active = targets
  if looking == self.looking then return end
  self.looking = looking
  self.eye = nil
  local want = {}
  for _, k in ipairs(keys) do want[k] = true end
  for at, p in pairs(self.found) do
    if not want[p.target.key] then self.found[at] = nil end
  end
end

local function distance(a, b)
  return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2)
end

local function away(eye, p)
  return distance(eye, { x = p.x + 0.5, y = p.y + 0.5, z = p.z + 0.5 })
end

--- Closest finds first: { { x, y, z, distance, target }, ... }, at most `max`
--- and only those within the distance limit.
function BlockFinder:nearest(eye, max)
  local out, limit = {}, self.limit or math.huge
  for _, p in pairs(self.found) do
    local d = away(eye, p)
    if d <= limit then out[#out + 1] = { x = p.x, y = p.y, z = p.z, target = p.target, distance = d } end
  end
  table.sort(out, function(a, b) return a.distance < b.distance end)
  for i = #out, (max or #out) + 1, -1 do out[i] = nil end
  return out
end

--- Drop finds well past the limit. Not right at it: a find just outside comes
--- back with a few steps, too few for a new scan.
function BlockFinder:forget(eye)
  local limit = (self.limit or math.huge) + BlockFinder.FORGET
  for key, p in pairs(self.found) do
    if away(eye, p) > limit then self.found[key] = nil end
  end
end

function BlockFinder:due(eye, now)
  local since = self.at and now - self.at or math.huge
  if since < BlockFinder.MIN_SECONDS then return false end
  if not self.eye or self.error or distance(eye, self.eye) >= BlockFinder.MOVED then return true end
  if since < BlockFinder.CLOSE_SECONDS then return false end
  local near = self:nearest(eye, 1)[1]
  return near ~= nil and near.distance <= BlockFinder.CLOSE
end

--- Scan now (waits for the server). eye(): the wearer's eyes, or nil.
function BlockFinder:scan(scanner, eye, now)
  local before = eye()
  self.at = now
  local targets = self.active or {}
  local looking = self.looking
  local ok, blocks, err = pcall(scanner.scanBlocks, self.radius)
  if not ok then blocks, err = nil, blocks end
  local after = eye()
  if not blocks then
    err = tostring(err or "scan failed")
    if self.radius > BlockFinder.FREE_RADIUS and not err:find("cooldown") then
      self.radius = BlockFinder.FREE_RADIUS   -- this server allows less, or wants fuel
    end
    if not err:find("cooldown") then self.error = err end
    return false
  end
  -- The list changed while the scan ran: look again with the new one.
  if not before or not after or looking ~= self.looking then return false end
  -- Results are relative to where the eyes were during the scan. Halfway
  -- between before and after is close enough to round to the right block.
  local at = { x = (before.x + after.x) / 2, y = (before.y + after.y) / 2, z = (before.z + after.z) / 2 }
  self.error, self.eye = nil, at

  -- What this scan covered is replaced (dug-out blocks disappear); finds
  -- from earlier that are out of range now are kept.
  local reach = self.radius - 1
  for key, p in pairs(self.found) do
    if math.abs(p.x + 0.5 - at.x) <= reach and math.abs(p.y + 0.5 - at.y) <= reach
        and math.abs(p.z + 0.5 - at.z) <= reach then
      self.found[key] = nil
    end
  end
  local targetOf = {}   -- block id -> target or false; there are far fewer ids than blocks
  for _, b in ipairs(blocks) do
    local target = targetOf[b.name]
    if target == nil then
      target = false
      for _, t in ipairs(targets) do
        if matches(t, b.name, b.tags) then target = t break end
      end
      targetOf[b.name] = target
      self:note(b)
    end
    if target then
      -- x, y, z point at the block's centre, so eye + offset is n + 0.5.
      local x, y, z = math.floor(at.x + b.x), math.floor(at.y + b.y), math.floor(at.z + b.z)
      self.found[x .. "," .. y .. "," .. z] = { x = x, y = y, z = z, target = target }
    end
  end
  self:trim(at)
  return true
end

--- Keep only the MAX_EACH closest finds of each target.
function BlockFinder:trim(eye)
  local count, over = {}, false
  for _, p in pairs(self.found) do
    count[p.target.key] = (count[p.target.key] or 0) + 1
    over = over or count[p.target.key] > BlockFinder.MAX_EACH
  end
  if not over then return end
  count = {}
  for _, p in ipairs(self:nearest(eye)) do
    count[p.target.key] = (count[p.target.key] or 0) + 1
    if count[p.target.key] > BlockFinder.MAX_EACH then
      self.found[p.x .. "," .. p.y .. "," .. p.z] = nil
    end
  end
end

---------------------------------------------------------------------------
-- Search
---------------------------------------------------------------------------

--- Remember a block that exists around here, so a search can offer it. Ores
--- are offered per ore ("Tin ore"), whatever stone they are in.
function BlockFinder:note(b)
  if self.seen[b.name] then return end
  local target = { key = b.name, label = util.prettyName(b.name), id = b.name, colour = "orange" }
  for tag in pairs(type(b.tags) == "table" and b.tags or {}) do
    local ore = type(tag) == "string" and tag:gsub("^" .. TAG_PREFIX, ""):match("^c:ores/([^/]+)$")
    if ore then
      tag = "c:ores/" .. ore
      target = { key = tag, label = util.prettyName(ore) .. " ore", tag = tag, colour = "orange" }
    end
  end
  for _, p in ipairs(BlockFinder.PRESETS) do
    if matches(p, b.name, b.tags) then target = p end
  end
  self.seen[b.name] = target
end

--- What the finder screen lists for `query` ("" = the presets and added
--- ones): targets, then blocks seen nearby, then any name with that text.
function BlockFinder:search(cfg, query)
  query = query:lower():gsub("_", " "):match("^%s*(.-)%s*$")
  local out, have = {}, {}
  local function add(t)
    if not have[t.key] then have[t.key] = true out[#out + 1] = t end
  end
  local function hit(t)
    return t.label:lower():find(query, 1, true) or (t.id or t.tag or ""):gsub("_", " "):find(query, 1, true)
  end
  for _, t in ipairs(BlockFinder.targets(cfg)) do
    if query == "" or hit(t) then add(t) end
  end
  if query == "" then return out end
  local near = {}
  for name, t in pairs(self.seen) do
    if hit(t) or name:gsub("_", " "):find(query, 1, true) then near[#near + 1] = t end
  end
  table.sort(near, function(a, b)
    if a.label ~= b.label then return a.label < b.label end
    return a.key < b.key
  end)
  for _, t in ipairs(near) do add(t) end
  if #query >= 3 then
    add({ key = "text:" .. query, label = 'Any "' .. query .. '"', text = query, colour = "orange" })
  end
  return out
end

return BlockFinder
