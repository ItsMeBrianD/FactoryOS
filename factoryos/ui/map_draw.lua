-- ui/map_draw.lua
-- Top-down factory map (X across, Z down, so north / -Z is up) drawn into a
-- rectangle of a ui/screen.lua surface. Shared by the main computer's Map
-- page (views/map_view.lua) and the pocket's Buildings tab map.
--
--   local lay = MapDraw.draw(screen, x, y, w, h, entities, { hitPrefix = "map:" })
--   -- entities: services/map.lua entities ({ kind, id, name, x, y, z, status })
--   --           plus optionally { kind = "self", x, z } for "you are here"
--   -- lay.view: the projection (MapDraw.scaleText / boundsText describe it)
--
-- The view fits every entity with a position, centred, with one block per
-- column at most. Character cells are about 2:3 (6 x 9 pixels), so a row
-- covers 1.5 times the blocks of a column and the map keeps its shape.
-- Markers: building = status-coloured dot (x when offline, a digit when
-- several share one cell), miner = arrow the way it faces, GPS host = +, main = diamond, you = @. Names are
-- put beside their marker where they don't run into anything else. Every
-- cell is written once (row by row with blit), so nothing overlaps.

local util = require("core.util")

local MapDraw = {}

MapDraw.ASPECT = 1.5          -- blocks per row / blocks per column
MapDraw.MIN_BPC = 1           -- never zoom in past one block per column
MapDraw.GRID_STEPS = { 8, 16, 32, 64, 128, 256, 512, 1024, 2048, 4096, 8192, 16384 }

---------------------------------------------------------------------------
-- Projection
---------------------------------------------------------------------------

--- A view showing every point ({ x, z }) in a w x h cell area.
--- opts.pad (cells kept free at the left/right edges), opts.aspect.
function MapDraw.fit(points, w, h, opts)
  opts = opts or {}
  local aspect = opts.aspect or MapDraw.ASPECT
  local minX, maxX, minZ, maxZ
  for _, p in ipairs(points) do
    if p.x and p.z then
      minX, maxX = math.min(minX or p.x, p.x), math.max(maxX or p.x, p.x)
      minZ, maxZ = math.min(minZ or p.z, p.z), math.max(maxZ or p.z, p.z)
    end
  end
  if not minX then minX, maxX, minZ, maxZ = 0, 0, 0, 0 end
  local padC = opts.pad or (w >= 20 and 2 or (w >= 8 and 1 or 0))
  local padR = h >= 8 and 1 or 0
  local cols = math.max(1, w - 2 * padC - 1)
  local rows = math.max(1, h - 2 * padR - 1)
  local bpc = math.max(MapDraw.MIN_BPC, (maxX - minX) / cols, (maxZ - minZ) / (aspect * rows))
  return {
    w = w, h = h, bpc = bpc, bpr = bpc * aspect,
    cx = (minX + maxX) / 2, cz = (minZ + maxZ) / 2,
    ox = (w + 1) / 2, oy = (h + 1) / 2,
    minX = minX, maxX = maxX, minZ = minZ, maxZ = maxZ,
  }
end

--- World x, z -> column, row in the area (1-based; may be outside 1..w/h
--- for points the view wasn't fitted to).
function MapDraw.project(view, x, z)
  local col = math.floor((x - view.cx) / view.bpc + view.ox + 0.5)
  local row = math.floor((z - view.cz) / view.bpr + view.oy + 0.5)
  return col, row
end

--- World x, z at the centre of a cell.
function MapDraw.unproject(view, col, row)
  return view.cx + (col - view.ox) * view.bpc, view.cz + (row - view.oy) * view.bpr
end

--- World area the view shows: x1, z1 (top left), x2, z2 (bottom right).
function MapDraw.bounds(view)
  local x1, z1 = MapDraw.unproject(view, 1, 1)
  local x2, z2 = MapDraw.unproject(view, view.w, view.h)
  return math.floor(x1), math.floor(z1), math.ceil(x2), math.ceil(z2)
end

--- Blocks per column as text: "1", "2.5", "16".
local function blocks(n)
  if n < 10 and math.abs(n - math.floor(n + 0.5)) > 0.05 then return ("%.1f"):format(n) end
  return tostring(math.floor(n + 0.5))
end

--- Grid spacing in blocks: the first step that leaves 8+ columns between dots.
function MapDraw.gridStep(view)
  for _, step in ipairs(MapDraw.GRID_STEPS) do
    if step / view.bpc >= 8 then return step end
  end
  return MapDraw.GRID_STEPS[#MapDraw.GRID_STEPS]
end

--- Scale wordings, longest first: "1 col = 4 blocks, dots every 64".
function MapDraw.scaleText(view)
  local b, g = blocks(view.bpc), MapDraw.gridStep(view)
  return {
    ("1 col = %s blocks, dots every %d"):format(b, g),
    ("1 col = %s blocks"):format(b),
    ("1:%s"):format(b),
  }
end

--- Coordinate wordings, longest first: "x -40..16  z -42..18".
function MapDraw.boundsText(view)
  local x1, z1, x2, z2 = MapDraw.bounds(view)
  return {
    ("x %d..%d  z %d..%d  N up"):format(x1, x2, z1, z2),
    ("x %d..%d  z %d..%d"):format(x1, x2, z1, z2),
    ("x %d..%d"):format(x1, x2),
  }
end

---------------------------------------------------------------------------
-- Layout: which character goes in each cell
---------------------------------------------------------------------------

local STATUS_KEYS = { ok = "up", warn = "warn", crit = "down", offline = "down" }
local SEVERITY = { ok = 1, warn = 2, crit = 3, offline = 4 }

--- Colour for a status (theme keys up / warn / down).
function MapDraw.statusColour(t, status)
  local key = STATUS_KEYS[status] or "up"
  if key == "warn" then return t.warn or colors.orange end
  return t[key] or t.fg
end

local ARROWS = { "\30", "\16", "\31", "\17" }   -- north, east, south, west

--- Marker character and colour for an entity.
function MapDraw.marker(t, e)
  if e.kind == "self" then return "@", colors.magenta end
  if e.kind == "main" then return "\4", colors.yellow end
  if e.kind == "gps" then
    return "+", e.status == "offline" and (t.dim or colors.gray)
      or (e.status == "warn" and (t.warn or colors.orange) or (t.accent or colors.cyan))
  end
  if e.kind == "miner" then
    return ARROWS[math.floor((e.heading or 0) / 90 + 0.5) % 4 + 1],
      e.status == "ok" and colors.lightBlue or MapDraw.statusColour(t, e.status)
  end
  return e.status == "offline" and "x" or "\7", MapDraw.statusColour(t, e.status)
end

--- Legend entries: { char, colour, text }.
function MapDraw.legend(t, withSelf)
  local out = {
    { "\7", t.up or colors.lime, "building" },
    { "x", t.down or colors.red, "offline" },
    { "+", t.accent or colors.cyan, "GPS" },
    { "\4", colors.yellow, "main" },
  }
  if withSelf then out[#out + 1] = { "@", colors.magenta, "you" } end
  return out
end

local PRIORITY = { self = 1, main = 2, miner = 3, building = 4, gps = 5 }

--- Work out the cells of a w x h map. Returns
--- { view, cells = cells[row][col] = { ch, fg }, hits = { { entity, x, y, w } },
---   placed = { entity, ... }, labels = n }.
--- opts.labelMax (default 14), opts.gpsLabels (default: when w >= 40),
--- opts.view (reuse a projection instead of fitting).
function MapDraw.layout(t, entities, w, h, opts)
  opts = opts or {}
  local list = {}
  for _, e in ipairs(entities) do
    if e.x and e.z then list[#list + 1] = e end
  end
  -- A miner can be far out: don't shrink the factory for it. It then shows at
  -- the edge, on the side where it is.
  local fixed = {}
  for _, e in ipairs(list) do if e.kind ~= "miner" then fixed[#fixed + 1] = e end end
  local view = opts.view or MapDraw.fit(#fixed > 0 and fixed or list, w, h, opts)
  local cells, kind = {}, {}     -- kind[row][col] = "grid" | "marker" | "label"
  for row = 1, h do cells[row], kind[row] = {}, {} end

  -- Dots where the world grid lines cross.
  local step = MapDraw.gridStep(view)
  local x1, z1, x2, z2 = MapDraw.bounds(view)
  -- (none when nothing has a position: the page shows a hint there instead)
  for gx = math.ceil(x1 / step) * step, #list > 0 and x2 or x1 - 1, step do
    for gz = math.ceil(z1 / step) * step, z2, step do
      local col, row = MapDraw.project(view, gx, gz)
      if col >= 1 and col <= w and row >= 1 and row <= h then
        cells[row][col] = { ".", t.dim or colors.gray }
        kind[row][col] = "grid"
      end
    end
  end

  -- Markers, most important first; a cell keeps the first one, except that
  -- buildings sharing a cell turn into a count.
  table.sort(list, function(a, b)
    local pa, pb = PRIORITY[a.kind] or 9, PRIORITY[b.kind] or 9
    if pa ~= pb then return pa < pb end
    return tostring(a.name or "") < tostring(b.name or "")
  end)
  local placed, byCell, hits = {}, {}, {}
  for _, e in ipairs(list) do
    local col, row = MapDraw.project(view, e.x, e.z)
    col = math.min(math.max(col, 1), w)
    row = math.min(math.max(row, 1), h)
    local key = row * 10000 + col
    local first = byCell[key]
    if not first then
      local ch, fg = MapDraw.marker(t, e)
      cells[row][col] = { ch, fg }
      kind[row][col] = "marker"
      byCell[key] = { e = e, col = col, row = row, n = 1, worst = e.status }
      placed[#placed + 1] = byCell[key]
      hits[#hits + 1] = { entity = e, x = math.max(1, col - 1), y = row,
        w = math.min(w, col + 1) - math.max(1, col - 1) + 1 }
    elseif first.e.kind == "building" and e.kind == "building" then
      first.n = first.n + 1
      if (SEVERITY[e.status] or 0) > (SEVERITY[first.worst] or 0) then first.worst = e.status end
      cells[row][col] = { first.n > 9 and "*" or tostring(first.n), MapDraw.statusColour(t, first.worst) }
    end
  end

  -- Labels beside markers: right, else left; shorter names when crowded.
  local labelMax = opts.labelMax or 14
  local gpsLabels = opts.gpsLabels
  if gpsLabels == nil then gpsLabels = w >= 40 end
  local function free(row, a, b)
    if a < 1 or b > w then return false end
    for col = a, b do
      local k = kind[row][col]
      if k == "marker" or k == "label" then return false end
    end
    return true
  end
  local labels = 0
  for _, p in ipairs(placed) do
    local e = p.e
    local name = e.kind == "self" and "you" or tostring(e.name or "")
    if p.n > 1 then name = p.n .. " bldgs" end
    if e.kind ~= "gps" or gpsLabels then
      local done = false
      for _, max in ipairs({ labelMax, 8, 5 }) do
        local text = util.truncate(name, math.min(max, #name))
        local n = #text
        if n >= 3 or n == #name then
          -- right: marker, space, text (one free column after it)
          local spots = { { p.col + 2, p.col + 1 + n, p.col + 1, p.col + 2 + n },
                          { p.col - 1 - n, p.col - 2, p.col - 2 - n, p.col - 1 } }
          for _, s in ipairs(spots) do
            local a, b = s[1], s[2]
            if free(p.row, math.max(1, s[3]), math.min(w, s[4])) and a >= 1 and b <= w then
              local fg = e.kind == "main" and colors.yellow or (e.kind == "gps" and (t.dim or colors.gray))
                or (e.kind == "self" and colors.magenta)
                or (e.status == "offline" and (t.muted or colors.lightGray) or (t.fg or colors.white))
              for i = 1, n do
                cells[p.row][a + i - 1] = { text:sub(i, i), fg }
                kind[p.row][a + i - 1] = "label"
              end
              hits[#hits + 1] = { entity = e, x = a, y = p.row, w = n }
              labels = labels + 1
              done = true
              break
            end
          end
        end
        if done then break end
      end
    end
  end

  return { view = view, cells = cells, hits = hits, placed = placed, labels = labels }
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------

local HEX = "0123456789abcdef"
local function blitChar(colour)
  local n = math.floor(math.log(colour) / math.log(2) + 0.5)
  return HEX:sub(n + 1, n + 1)
end
MapDraw.blitChar = blitChar

--- Draw the map into columns x .. x+w-1, rows y .. y+h-1 of screen `s`.
--- Touch targets: opts.hitPrefix .. kind .. ":" .. id (default "map:").
--- opts.selected = { kind, id } highlights that marker.
--- Returns the layout (see MapDraw.layout).
function MapDraw.draw(s, x, y, w, h, entities, opts)
  opts = opts or {}
  local t = s.theme
  if w < 1 or h < 1 then return { view = MapDraw.fit({}, 1, 1), hits = {}, placed = {}, labels = 0 } end
  local lay = MapDraw.layout(t, entities, w, h, opts)
  local bgc = blitChar(opts.bg or t.bg)
  -- opts.selected = { kind, id }: that marker gets a highlighted background.
  local sel = opts.selected
  if sel then
    for _, p in ipairs(lay.placed) do
      if p.e.kind == sel.kind and p.e.id == sel.id then
        local c = lay.cells[p.row][p.col]
        lay.cells[p.row][p.col] = { c[1], t.selectedFg or colors.black, t.selectedBg or colors.white }
      end
    end
  end
  for row = 1, h do
    local chars, fgs, bgs = {}, {}, {}
    for col = 1, w do
      local c = lay.cells[row][col]
      chars[col] = c and c[1] or " "
      fgs[col] = blitChar(c and c[2] or t.fg)
      bgs[col] = c and c[3] and blitChar(c[3]) or bgc
    end
    s:blit(x, y + row - 1, table.concat(chars), table.concat(fgs), table.concat(bgs))
  end
  local prefix = opts.hitPrefix or "map:"
  for _, hit in ipairs(lay.hits) do
    local e = hit.entity
    if e.kind ~= "self" then
      s:addHit(prefix .. e.kind .. ":" .. tostring(e.id), x + hit.x - 1, y + hit.y - 1, hit.w, 1)
    end
  end
  return lay
end

--- Parse a hit id made by MapDraw.draw: kind, id (number when numeric).
function MapDraw.parseHit(id, prefix)
  prefix = prefix or "map:"
  if type(id) ~= "string" or id:sub(1, #prefix) ~= prefix then return nil end
  local kind, eid = id:sub(#prefix + 1):match("^(%a+):(.+)$")
  if not kind then return nil end
  return kind, tonumber(eid) or eid
end

return MapDraw
