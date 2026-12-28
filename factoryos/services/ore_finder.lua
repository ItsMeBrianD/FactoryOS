-- services/ore_finder.lua
-- Ancient debris near whoever wears the smart glasses (apps/glasses.lua),
-- found with a Geo Scanner in the glasses. Needs neither main nor GPS.
--
-- A scan reads every block in a cube around the wearer (33 x 33 x 33), which
-- is work for the server, so it only happens when it can tell something new:
-- the wearer moved, or is next to debris they may be digging out.
--
--   local finder = OreFinder.new()
--   if finder:due(eye, now) then finder:scan(scanner, eyeFn, now) end
--   finder:nearest(eye, 24) -> { { x, y, z, distance }, ... }   -- block positions

local OreFinder = {}
OreFinder.__index = OreFinder

OreFinder.BLOCK = "minecraft:ancient_debris"
OreFinder.DIMENSION = "minecraft:the_nether"
OreFinder.RADIUS = 16         -- the mod's largest by default (costs fuel, off by default)
OreFinder.FREE_RADIUS = 8     -- always free
OreFinder.MIN_SECONDS = 3     -- the mod allows one scan per 2 s
OreFinder.MOVED = 6           -- blocks walked before scanning again
OreFinder.CLOSE = 6           -- debris this close may be getting mined

function OreFinder.new()
  return setmetatable({ found = {}, radius = OreFinder.RADIUS, at = nil, eye = nil, error = nil }, OreFinder)
end

--- Forget everything (left the Nether, switched off).
function OreFinder:clear()
  self.found, self.eye, self.error = {}, nil, nil
end

local function distance(a, b)
  return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2)
end

--- Closest debris first, at most `max`.
function OreFinder:nearest(eye, max)
  local out = {}
  for _, p in pairs(self.found) do
    out[#out + 1] = { x = p.x, y = p.y, z = p.z,
      distance = distance(eye, { x = p.x + 0.5, y = p.y + 0.5, z = p.z + 0.5 }) }
  end
  table.sort(out, function(a, b) return a.distance < b.distance end)
  for i = #out, max + 1, -1 do out[i] = nil end
  return out
end

function OreFinder:due(eye, now)
  if self.at and now - self.at < OreFinder.MIN_SECONDS then return false end
  if not self.eye or self.error or distance(eye, self.eye) >= OreFinder.MOVED then return true end
  local near = self:nearest(eye, 1)[1]
  return near ~= nil and near.distance <= OreFinder.CLOSE
end

--- Scan now (waits for the server). eye(): the wearer's eyes, or nil.
function OreFinder:scan(scanner, eye, now)
  local before = eye()
  self.at = now
  local ok, blocks, err = pcall(scanner.scanBlocks, self.radius)
  if not ok then blocks, err = nil, blocks end
  local after = eye()
  if not blocks then
    err = tostring(err or "scan failed")
    if self.radius > OreFinder.FREE_RADIUS and not err:find("cooldown") then
      self.radius = OreFinder.FREE_RADIUS   -- this server allows less, or wants fuel
    end
    if not err:find("cooldown") then self.error = err end
    return false
  end
  if not before or not after then return false end
  -- Results are relative to where the eyes were during the scan. Halfway
  -- between before and after is close enough to round to the right block.
  local at = { x = (before.x + after.x) / 2, y = (before.y + after.y) / 2, z = (before.z + after.z) / 2 }
  self.error, self.eye = nil, at

  -- What this scan covered is replaced (dug-out debris disappears); debris
  -- seen earlier and now out of range is kept.
  local reach = self.radius - 1
  for key, p in pairs(self.found) do
    if math.abs(p.x + 0.5 - at.x) <= reach and math.abs(p.y + 0.5 - at.y) <= reach
        and math.abs(p.z + 0.5 - at.z) <= reach then
      self.found[key] = nil
    end
  end
  for _, b in ipairs(blocks) do
    if b.name == OreFinder.BLOCK then
      -- x, y, z point at the block's centre, so eye + offset is n + 0.5.
      local x, y, z = math.floor(at.x + b.x), math.floor(at.y + b.y), math.floor(at.z + b.z)
      self.found[x .. "," .. y .. "," .. z] = { x = x, y = y, z = z }
    end
  end
  return true
end

return OreFinder
