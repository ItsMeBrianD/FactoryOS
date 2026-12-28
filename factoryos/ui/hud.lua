-- ui/hud.lua
-- What the smart glasses show (apps/glasses.lua): the corner display and the
-- markers over buildings in trouble. Turns main's answers into overlay items
-- (ui/overlay.lua); does no networking and no drawing itself.
--
-- data: { map = map.list, health = health.list, alerts = alerts.list,
--         runs = { run, ... }, online = bool }   (core/protocol.lua)
-- cfg:  config/glasses.cfg, defaults in hud.DEFAULTS

local util = require("core.util")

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
  corner = "top-left",        -- see hud.CORNERS
  textSize = 1,
  background = true,
  status = true,              -- the "All good" / "2 problems" line
  problems = true,            -- machine problems and offline buildings
  lowStock = true,
  orders = true,              -- sends in progress, just done or failed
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

--- The corner display's lines: { { text, colour }, ... }
function hud.lines(data, cfg)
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

--- Overlay items for `buildings` (hud.settled) seen from `eye`. Text turns to
--- the wearer and grows with distance, so it stays readable; everything is
--- drawn through walls.
function hud.markers(buildings, cfg, eye)
  local items = {}
  for _, b in ipairs(buildings) do
    if b.x and b.y and b.z and (b.level == "bad" or cfg.markWarnings) then
      local x, y, z = b.x + 0.5, b.y + 2.5, b.z + 0.5
      local dx, dy, dz = eye.x - x, eye.y - y, eye.z - z
      local flat = math.sqrt(dx * dx + dz * dz)
      local distance = math.sqrt(flat * flat + dy * dy)
      local yaw, pitch = atan2(dx, dz), -atan2(dy, flat)
      local size = math.max(0.02, distance * 0.005) * (tonumber(cfg.markerSize) or 1)
      local colour = b.level == "bad" and C.bad or C.warn

      -- One text line further up, along the tilted sign.
      local up = LINE * size
      local ux = math.sin(yaw) * math.sin(pitch) * up
      local uy = math.cos(pitch) * up
      local uz = math.cos(yaw) * math.sin(pitch) * up
      local function text(key, content, col, lift)
        items[#items + 1] = { key = key .. b.id, type = "Text", props = {
          x = x + ux * lift, y = y + uy * lift, z = z + uz * lift,
          rotX = math.deg(pitch) % 360, rotY = math.deg(yaw) % 360,
          content = content, color = col, fontSize = size,
          center = true, depthTest = false, culling = false } }
      end
      text("name", b.name, C.text, 1)
      text("why", ("%s - %dm"):format(capital(b.why), math.floor(distance + 0.5)), colour, 0)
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

--- Everything to draw right now. view: { eye, dimension, w, h }
function hud.items(data, cfg, view, buildings)
  if not cfg.show then return {} end
  local items = hud.panel(hud.lines(data, cfg), cfg, view.w, view.h)
  if cfg.markers and data.online and view.eye and view.dimension == cfg.dimension then
    for _, item in ipairs(hud.markers(buildings, cfg, view.eye)) do items[#items + 1] = item end
  end
  return items
end

return hud
