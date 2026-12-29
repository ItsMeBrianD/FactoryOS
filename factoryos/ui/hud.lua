-- ui/hud.lua
-- What the smart glasses show (apps/glasses.lua): the corner display and the
-- markers over buildings in trouble, plus blocks found with a Geo Scanner
-- (services/block_finder.lua) and ore-rich chunks (services/prospector.lua). Turns main's answers into overlay items
-- (ui/overlay.lua); does no networking and no drawing itself.
--
-- data: { map = map.list, health = health.list, alerts = alerts.list,
--         runs = { run, ... }, miners = { miner, ... }, online = bool }   (core/protocol.lua)
-- cfg:  config/glasses.cfg, defaults in hud.DEFAULTS

local util = require("core.util")
local Miners = require("services.miners")
local BlockFinder = require("services.block_finder")
local Prospector = require("services.prospector")

local atan2 = math.atan2 or math.atan   -- newer Lua: atan takes both

local hud = {}

hud.DEFAULTS = {
  show = true,                -- everything on / off (the hotkey flips this)
  markers = true,             -- markers over buildings in trouble
  markWarnings = false,       -- also for warnings (high stress)
  beams = true,               -- a light beam at each marker
  markerSize = 1,
  markerDelay = 6,            -- seconds a machine problem lasts before it's marked
  dimension = "minecraft:overworld",   -- where the factory is
  finder = BlockFinder.defaults(),   -- needs a Geo Scanner in the glasses
  prospect = Prospector.defaults(),  -- needs one too
  corner = "top-left",        -- see hud.CORNERS
  textSize = 1,
  background = true,
  status = true,              -- the "All good" / "2 problems" line
  problems = true,            -- machine problems and offline buildings
  lowStock = true,
  orders = true,              -- sends in progress, just done or failed
  miners = true,              -- what a miner within hud.MINER_RANGE blocks is doing
  maxLines = 4,               -- per section, then "+3 more"
}

hud.CORNERS = { "top-left", "top-right", "bottom-left", "bottom-right", "off" }

hud.COLOURS = {
  text = 0xffffff, muted = 0xaaaaaa, ok = 0x55ff55, warn = 0xffaa00, bad = 0xff5555,
}
local C = hud.COLOURS

local LINE = 10          -- GUI pixels per text line
local MARGIN, PAD = 6, 3
local MAX_CHARS = 42

---------------------------------------------------------------------------
-- What's wrong
---------------------------------------------------------------------------

local WORDS = { over = "overstressed", high = "high stress", stopped = "stopped", slow = "slow",
                lost = "gauge disconnected", error = "gauge error" }

--- Building id a health row belongs to (services/nodes.lua gaugeName), or nil
--- for a gauge wired to main.
local function rowBuilding(row)
  return tonumber(tostring(row.name):match("^node(%d+):"))
end

--- Buildings in trouble: { { id, name, x, y, z, level = "bad"|"warn", why }, ... }
function hud.troubled(data)
  local worst = {}
  for _, row in ipairs(data.health and data.health.gauges or {}) do
    local id = rowBuilding(row)
    if id and (row.severity or 0) > 0 and (not worst[id] or row.severity > worst[id].severity) then
      worst[id] = row
    end
  end
  local out = {}
  for _, e in ipairs(data.map and data.map.entities or {}) do
    if e.kind == "building" and e.status ~= "ok" then
      local row = worst[e.id]
      out[#out + 1] = {
        id = e.id, name = tostring(e.name), x = e.x, y = e.y, z = e.z,
        level = e.status == "warn" and "warn" or "bad",
        offline = e.status == "offline",
        why = e.status == "offline" and "offline" or row and WORDS[row.status] or "needs attention",
      }
    end
  end
  return out
end

--- Machine problems flicker (a line that stops for a second), so a building
--- is marked once it has been in trouble for cfg.markerDelay seconds.
--- `since` is kept by the caller between calls: { [building id] = seconds }.
function hud.settled(troubled, since, now, delay)
  local seen, out = {}, {}
  for _, b in ipairs(troubled) do
    seen[b.id] = true
    since[b.id] = since[b.id] or now
    if b.offline or now - since[b.id] >= delay then out[#out + 1] = b end
  end
  for id in pairs(since) do
    if not seen[id] then since[id] = nil end
  end
  return out
end

---------------------------------------------------------------------------
-- Corner display
---------------------------------------------------------------------------

local function capital(s) return (tostring(s):gsub("^%l", string.upper)) end

local function section(out, lines, max)
  local shown = #lines > max and max - 1 or #lines
  for i = 1, shown do out[#out + 1] = lines[i] end
  if #lines > shown then
    out[#out + 1] = { text = ("+%d more"):format(#lines - shown), colour = C.muted }
  end
end

hud.MINER_RANGE = 64

--- Lines about the miners near `eye` (all of them while eye is unknown).
function hud.minerLines(miners, eye)
  local out = {}
  for _, m in ipairs(miners or {}) do
    local p, close = m.pos, true
    if p and eye then
      close = (p.x - eye.x) ^ 2 + (p.y - eye.y) ^ 2 + (p.z - eye.z) ^ 2 <= hud.MINER_RANGE ^ 2
    end
    if m.online and close then
      local on, bad = Miners.lineText(m), Miners.status(m) == "crit"
      out[#out + 1] = { text = ("%s: %s"):format(m.name, Miners.stateText(m)), colour = bad and C.bad or C.text }
      if on then out[#out + 1] = { text = "  " .. on, colour = m.hold.lined and C.ok or C.warn }
      elseif m.holding and m.note and m.state ~= "error" then
        out[#out + 1] = { text = "  Hold: " .. m.note, colour = C.warn }
      end
      if m.waiting then out[#out + 1] = { text = "  Drill waits until lined up", colour = C.warn } end
      local parts = {}
      if m.cargo and (m.cargo.size or 0) > 0 then
        parts[1] = ("Cargo %d%%"):format(math.floor(m.cargo.used / m.cargo.size * 100 + 0.5))
      end
      local fluid = m.fluids and m.fluids[1]
      if fluid then parts[#parts + 1] = ("%s %s mB"):format(fluid.name, util.formatCount(fluid.amount)) end
      if #parts > 0 then out[#out + 1] = { text = "  " .. table.concat(parts, ", "), colour = C.muted } end
      for _, w in ipairs(m.warnings or {}) do
        out[#out + 1] = { text = "  " .. tostring(w.text), colour = w.level == "bad" and C.bad or C.warn }
      end
    end
  end
  return out
end

--- The corner display's lines: { { text, colour }, ... }. eye: the wearer.
function hud.lines(data, cfg, eye)
  if not data.online then return { { text = "No link to main", colour = C.warn } } end
  local problems, low, orders, bad = {}, {}, {}, 0

  local offline = {}
  for _, b in ipairs(hud.troubled(data)) do
    if b.offline then
      offline[b.id] = true
      bad = bad + 1
      problems[#problems + 1] = { text = b.name .. ": offline", colour = C.bad }
    end
  end
  for _, row in ipairs(data.health and data.health.gauges or {}) do
    local severity = row.severity or 0
    -- An offline building's gauges only repeat their last reading.
    if severity > 0 and not offline[rowBuilding(row) or false] then
      bad = bad + 1
      problems[#problems + 1] = { text = row.text or row.label, colour = severity >= 2 and C.bad or C.warn }
    end
  end
  for _, a in ipairs(data.alerts and data.alerts.items or {}) do
    if a.low then
      low[#low + 1] = { colour = C.warn, text = ("Low: %s %s/%s"):format(a.label,
        util.formatCount(a.count), util.formatCount(a.threshold)) }
    end
  end
  local RUN = { sending = C.text, done = C.ok, failed = C.bad }
  for _, r in ipairs(data.runs or {}) do
    if RUN[r.state] then
      local text = capital(r.text or r.label or "order")
      if r.state == "failed" then text = "Failed: " .. text end
      orders[#orders + 1] = { text = text, colour = RUN[r.state] }
    end
  end

  local out = {}
  if cfg.status then
    local parts = {}
    if bad > 0 then parts[#parts + 1] = bad .. (bad == 1 and " problem" or " problems") end
    if #low > 0 then parts[#parts + 1] = #low .. " low" end
    out[1] = #parts > 0 and { text = table.concat(parts, ", "), colour = bad > 0 and C.bad or C.warn }
      or { text = "All good", colour = C.ok }
  end
  if cfg.miners then
    for _, l in ipairs(hud.minerLines(data.miners, eye)) do out[#out + 1] = l end
  end
  local max = math.max(1, tonumber(cfg.maxLines) or 4)
  if cfg.problems then section(out, problems, max) end
  if cfg.lowStock then section(out, low, max) end
  if cfg.orders then section(out, orders, max) end
  for _, l in ipairs(out) do l.text = util.truncate(l.text, MAX_CHARS) end
  return out
end

-- Widths in Minecraft's default font (with the 1 px gap); the rest are 6.
local WIDTHS = {}
for w, chars in pairs({ [2] = "!',.:;i|", [3] = "`l", [4] = " \"()*I[]t{}", [5] = "<>fk", [7] = "@~" }) do
  for ch in chars:gmatch(".") do WIDTHS[ch] = w end
end

function hud.textWidth(text)
  local w = 0
  for ch in text:gmatch(".") do w = w + (WIDTHS[ch] or 6) end
  return w
end

--- Overlay items for the corner display. w, h: screen in GUI pixels (nil =
--- not known yet: the right and bottom corners have to wait for it).
function hud.panel(lines, cfg, w, h)
  local corner = cfg.corner
  if corner == "off" or #lines == 0 then return {} end
  local right, bottom = corner:find("right") ~= nil, corner:find("bottom") ~= nil
  if (right and not w) or (bottom and not h) then return {} end
  local size = tonumber(cfg.textSize) or 1
  local tw = 0
  for _, l in ipairs(lines) do tw = math.max(tw, hud.textWidth(l.text)) end
  local pw, ph = tw * size + PAD * 2, #lines * LINE * size + PAD * 2 - 2 * size
  local left = right and w - MARGIN - pw or MARGIN
  local top = bottom and h - MARGIN - ph or MARGIN

  local items = {}
  if cfg.background then
    -- Rectangles are placed by their centre.
    items[1] = { key = "panel", type = "Rectangle", props = { gui = true, color = 0x000000, opacity = 0.45,
      x = left + pw / 2, y = top + ph / 2, sizeX = pw, sizeY = ph } }
  end
  for i, l in ipairs(lines) do
    items[#items + 1] = { key = "line" .. i, type = "Text", props = { gui = true, shadow = true,
      x = left + PAD, y = top + PAD + (i - 1) * LINE * size, z = 1,
      content = l.text, color = l.colour, fontSize = size } }
  end
  return items
end

---------------------------------------------------------------------------
-- Markers in the world
---------------------------------------------------------------------------

--- How to place a text at x, y, z so it faces `eye`: rotation in degrees, a
--- size that looks the same at any distance, and one text line "up".
local function facing(x, y, z, eye, scale)
  local dx, dy, dz = eye.x - x, eye.y - y, eye.z - z
  local flat = math.sqrt(dx * dx + dz * dz)
  local distance = math.sqrt(flat * flat + dy * dy)
  local yaw, pitch = atan2(dx, dz), -atan2(dy, flat)
  local size = math.max(0.02, distance * 0.005) * (tonumber(scale) or 1)
  local up = LINE * size
  return { distance = distance, size = size, rotX = math.deg(pitch) % 360, rotY = math.deg(yaw) % 360,
    ux = math.sin(yaw) * math.sin(pitch) * up, uy = math.cos(pitch) * up, uz = math.cos(yaw) * math.sin(pitch) * up }
end

local function sign(key, content, colour, x, y, z, f, lift)
  return { key = key, type = "Text", props = {
    x = x + f.ux * lift, y = y + f.uy * lift, z = z + f.uz * lift,
    rotX = f.rotX, rotY = f.rotY, content = content, color = colour, fontSize = f.size,
    center = true, depthTest = false, culling = false } }
end

--- Overlay items for `buildings` (hud.settled) seen from `eye`. Text turns to
--- the wearer and grows with distance, so it stays readable; everything is
--- drawn through walls.
function hud.markers(buildings, cfg, eye)
  local items = {}
  for _, b in ipairs(buildings) do
    if b.x and b.y and b.z and (b.level == "bad" or cfg.markWarnings) then
      local x, y, z = b.x + 0.5, b.y + 2.5, b.z + 0.5
      local f = facing(x, y, z, eye, cfg.markerSize)
      local distance = f.distance
      local colour = b.level == "bad" and C.bad or C.warn
      items[#items + 1] = sign("name" .. b.id, b.name, C.text, x, y, z, f, 1)
      items[#items + 1] = sign("why" .. b.id, ("%s - %dm"):format(capital(b.why), math.floor(distance + 0.5)),
        colour, x, y, z, f, 0)
      if cfg.beams then
        local width = math.max(0.25, distance * 0.004)
        items[#items + 1] = { key = "beam" .. b.id, type = "Box", props = {
          x = x, y = b.y + 17, z = z, sizeX = width, sizeY = 32, sizeZ = width,
          color = colour, opacity = 0.3, depthTest = false, depthMask = false, culling = false } }
      end
    end
  end
  return items
end

local MAX_FINDS = 24 -- drawn at once, closest first

--- The finds to draw: each kind gets a fair share, so a lot of coal nearby
--- doesn't hide the one diamond further off. The rest are the closest.
local function pick(finds)
  local kinds, seen, chosen = 0, {}, {}
  for _, f in ipairs(finds) do
    if not seen[f.target.key] then seen[f.target.key], kinds = 0, kinds + 1 end
  end
  local share, left = math.max(1, math.floor(MAX_FINDS / math.max(1, kinds))), MAX_FINDS
  for i, f in ipairs(finds) do
    if left > 0 and seen[f.target.key] < share then
      seen[f.target.key], chosen[i], left = seen[f.target.key] + 1, true, left - 1
    end
  end
  for i in ipairs(finds) do
    if left > 0 and not chosen[i] then chosen[i], left = true, left - 1 end
  end
  local out = {}
  for i, f in ipairs(finds) do if chosen[i] then out[#out + 1] = f end end
  return out
end

--- Glowing blocks where the finds are. finder: see hud.items().
function hud.finds(finder, cfg, eye)
  local items = {}
  local labels = tonumber(cfg.finder.labels) or 3
  for i, f in ipairs(pick(finder.finds)) do
    local key = ("%d,%d,%d"):format(f.x, f.y, f.z)
    local x, y, z = f.x + 0.5, f.y + 0.5, f.z + 0.5
    -- culling: only the sides facing the wearer, or the glow counts double.
    items[#items + 1] = { key = "find" .. key, type = "Box", props = {
      x = x, y = y, z = z, sizeX = 1.02, sizeY = 1.02, sizeZ = 1.02,
      color = BlockFinder.colour(cfg.finder, f.target).rgb, opacity = cfg.finder.opacity,
      depthTest = false, depthMask = false, culling = true } }
    if i <= labels then
      local text = ("%dm"):format(math.floor(f.distance + 0.5))
      if finder.several then text = f.target.label .. " " .. text end
      items[#items + 1] = sign("far" .. key, text, C.text,
        x, y, z, facing(x, y, z, eye, cfg.markerSize), 0.4)
    end
  end
  return items
end

--- The corner display's lines about finds, one per kind, closest first.
function hud.finderLines(finder, cfg)
  if finder.error and #finder.finds == 0 then
    return { { text = util.truncate("Geo Scanner: " .. finder.error, MAX_CHARS), colour = C.warn } }
  elseif #finder.finds == 0 then
    return { { text = "Finder: nothing nearby", colour = C.muted } }
  end
  local kinds, byKey = {}, {}
  for _, f in ipairs(finder.finds) do
    local k = byKey[f.target.key]
    if not k then
      k = { target = f.target, count = 0, distance = f.distance }
      byKey[f.target.key], kinds[#kinds + 1] = k, k
    end
    k.count = k.count + 1
  end
  local lines, out = {}, {}
  for i, k in ipairs(kinds) do
    lines[i] = { colour = BlockFinder.colour(cfg.finder, k.target).rgb,
      text = util.truncate(("%s: %d%s, nearest %dm"):format(k.target.label, k.count,
        k.count >= BlockFinder.MAX_EACH and "+" or "", math.floor(k.distance + 0.5)), MAX_CHARS) }
  end
  section(out, lines, math.max(1, tonumber(cfg.maxLines) or 4))
  return out
end

local MAX_CHUNK_SIGNS = 3
local CHUNK_SIGN_RANGE = 96   -- blocks

local function amount(r) return ("%s: %d"):format(r.target.label, r.n) end

--- Signs in the middle of rich chunks close by, at eye level. prospect: see
--- hud.items().
function hud.chunkSigns(prospect, cfg, eye)
  local items = {}
  if not cfg.prospect.marks then return items end
  for i = 1, math.min(MAX_CHUNK_SIGNS, #prospect.near) do
    local c = prospect.near[i]
    if c.distance > CHUNK_SIGN_RANGE then break end
    local key, r = c.x .. "," .. c.z, c.rich[1]
    local f = facing(c.x, eye.y, c.z, eye, cfg.markerSize)
    items[#items + 1] = sign("rich" .. key, amount(r), BlockFinder.colour(cfg.finder, r.target).rgb,
      c.x, eye.y, c.z, f, 1)
    items[#items + 1] = sign("richfar" .. key, ("rich chunk - %dm"):format(math.floor(c.distance + 0.5)), C.text,
      c.x, eye.y, c.z, f, 0)
  end
  return items
end

--- The corner display's lines about the chunk the wearer is in: silent unless
--- it is rich, or there's too little to compare with yet.
function hud.prospectLines(prospect, cfg)
  if prospect.error then
    return { { text = util.truncate("Geo Scanner: " .. prospect.error, MAX_CHARS), colour = C.warn } }
  elseif prospect.learning > 0 then
    return { { text = ("Prospecting: %d/%d chunks"):format(Prospector.LEARN - prospect.learning, Prospector.LEARN),
      colour = C.muted } }
  end
  local lines, out = {}, {}
  for i, r in ipairs(prospect.here) do
    lines[i] = { colour = BlockFinder.colour(cfg.finder, r.target).rgb,
      text = util.truncate(("Rich chunk! %s, %.1fx usual"):format(amount(r), r.times), MAX_CHARS) }
  end
  section(out, lines, math.max(1, tonumber(cfg.maxLines) or 4))
  return out
end

--- Everything to draw right now. view: { eye, dimension, w, h, finder =
--- { finds (BlockFinder:nearest), error, several (looking for more than one
--- kind) } while looking for blocks, prospect = Prospector:view() while prospecting }
function hud.items(data, cfg, view, buildings)
  if not cfg.show then return {} end
  local lines = view.finder and hud.finderLines(view.finder, cfg) or {}
  for _, l in ipairs(view.prospect and hud.prospectLines(view.prospect, cfg) or {}) do
    if not lines[1] or lines[1].text ~= l.text then lines[#lines + 1] = l end   -- same scanner error
  end
  for _, l in ipairs(hud.lines(data, cfg, view.eye)) do lines[#lines + 1] = l end
  local items = hud.panel(lines, cfg, view.w, view.h)
  if view.finder and view.eye then
    for _, item in ipairs(hud.finds(view.finder, cfg, view.eye)) do items[#items + 1] = item end
  end
  if view.prospect and view.eye then
    for _, item in ipairs(hud.chunkSigns(view.prospect, cfg, view.eye)) do items[#items + 1] = item end
  end
  if cfg.markers and data.online and view.eye and view.dimension == cfg.dimension then
    for _, item in ipairs(hud.markers(buildings, cfg, view.eye)) do items[#items + 1] = item end
  end
  return items
end

return hud
