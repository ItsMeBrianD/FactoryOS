-- views/health_view.lua
-- Monitor page for machine health: every Stressometer / Speedometer with its
-- status, reading and a bar, worst first, then Packagers/Frogports with their
-- addresses, then GPS (services/gps.lua: fix status and one line per GPS
-- host) when GPS hosts are set up. Gauges are renamed from the terminal
-- (press H) or in /factoryos/config/health.cfg; GPS hosts are removed with G.
--
--   view:draw(screen)
--   view:touch(id) -> true if handled (caller should redraw)

local util = require("core.util")

local HealthView = {}
HealthView.__index = HealthView

HealthView.BADGES = {
  ok = "OK", idle = "IDLE", ignored = "OFF", missing = "??",
  high = "HIGH", over = "OVER", stopped = "STOP", slow = "SLOW",
  lost = "LOST", error = "ERR",
}
local BADGE_W, BADGE_W_NARROW = 6, 5
local NARROW = 30   -- below this width a gauge shows its reading on line 2

--- Badge colours { fg, bg } for a status.
function HealthView.badgeColours(t, status)
  if status == "ok" then return colors.black, t.up end
  if status == "high" then return colors.black, colors.orange end
  if status == "idle" or status == "ignored" or status == "missing" then
    return t.muted, t.dim
  end
  return colors.white, t.down
end

--- Shortest useful reading for narrow monitors: "1k/2k SU" or "128 CW".
function HealthView.shortReading(row)
  if row.stress ~= nil then
    return ("%s/%s SU"):format(util.formatCount(row.stress), util.formatCount(row.capacity or 0))
  end
  if row.speed ~= nil then return util.formatRpm(row.speed, row.direction, "") end
  return "-"
end

--- Short reading: "1024/2048 SU", "128 RPM CW" or both for a linked line.
function HealthView.reading(row)
  local parts = {}
  if row.speed ~= nil then parts[#parts + 1] = util.formatRpm(row.speed, row.direction) end
  if row.stress ~= nil then
    parts[#parts + 1] = ("%s/%s SU"):format(util.formatCount(row.stress), util.formatCount(row.capacity or 0))
  end
  return #parts > 0 and table.concat(parts, "  ") or "-"
end

--- 0..1 fill for a line's bar: stress share when there's a Stressometer,
--- otherwise speed against 256 RPM.
function HealthView.fill(row)
  if row.stress ~= nil or row.kind == "stress" then
    if (row.capacity or 0) <= 0 then return (row.stress or 0) > 0 and 1 or 0 end
    return math.min(1, (row.stress or 0) / row.capacity)
  end
  return math.min(1, math.abs(row.speed or 0) / 256)
end

--- Badge colours { fg, bg } for a GPS status (services/gps.lua).
function HealthView.gpsColours(t, status)
  if status == "ok" then return colors.black, t.up end
  if status == "warn" then return colors.black, colors.orange end
  if status == "bad" then return colors.white, t.down end
  return t.muted, t.dim
end

local GPS_BADGES = { ok = "OK", warn = "WARN", bad = "CRIT", pending = "...", none = "OFF" }

--- "GPS #12 (10,64,-3)" / "online 3s" texts for one host of a gps payload.
function HealthView.gpsHostText(h)
  local where = h.x and ("(%d,%d,%d)"):format(h.x, h.y, h.z) or "(?)"
  local state
  if h.coordsOff then state = "coords off"
  elseif h.online then state = "online " .. util.formatAge(h.ageSeconds or 0)
  elseif h.ageSeconds then state = "offline " .. util.formatAge(h.ageSeconds)
  else state = "offline" end
  return h.label or ("GPS #" .. h.id), where, state
end

--- opts.health: services/health.lua instance
--- opts.gps: function() -> services/gps.lua payload (optional)
function HealthView.new(opts)
  return setmetatable({
    health = opts.health,
    gps = opts.gps,
    title = opts.title or "FactoryOS",
    page = 1,
    pages = 1,
  }, HealthView)
end

function HealthView:drawHeader(s)
  local t = s.theme
  s:header(self.title, "Health")

  -- Summary parts { long, short, colour }. When space is short the line
  -- count moves to the end, so problems are the last thing to go.
  local sum = self.health:summary()
  local parts = {}
  local function add(long, short, colour) parts[#parts + 1] = { long, short, colour } end
  local lines = ("%d line%s"):format(sum.total, sum.total == 1 and "" or "s")
  add(lines, lines, t.muted)
  if sum.bad > 0 then
    add(("%d problem%s"):format(sum.bad, sum.bad == 1 and "" or "s"), sum.bad .. " bad", t.down)
  end
  if sum.warn > 0 then add(("%d high"):format(sum.warn), sum.warn .. " high", colors.orange) end
  if sum.bad == 0 and sum.warn == 0 and sum.total > 0 then add("all running", "ok", t.up) end
  if not self.health:isEnabled() then add("alerts off", "alerts off", colors.orange) end

  local function width(form, gap)
    local w = 0
    for i, p in ipairs(parts) do w = w + #p[form] + (i > 1 and gap or 0) end
    return w
  end
  local avail = s.w - 2
  local form, gap = 1, 3
  if width(1, 3) > avail then
    form, gap = 2, 1
    table.insert(parts, table.remove(parts, 1))
  end
  local x = 2
  for _, p in ipairs(parts) do
    if x + #p[form] - 1 > s.w - 1 then break end
    s:text(x, 2, p[form], p[3])
    x = x + #p[form] + gap
  end
  local used = x - gap   -- column after the last part
  for _, hint in ipairs({ "rename/link: press H on the computer", "rename: H on computer" }) do
    if used + 2 + #hint <= s.w then
      s:textRight(s.w - 1, 2, hint, t.dim)
      break
    end
  end
end

function HealthView:drawGauge(s, row, y, alt)
  local t = s.theme
  local bg = alt and t.rowAltBg or t.bg
  local fg = alt and t.rowAltFg or t.fg
  s:fill(1, y, s.w, 2, bg)

  local narrow = s.w < NARROW
  local badgeW = narrow and BADGE_W_NARROW or BADGE_W
  local bfg, bbg = HealthView.badgeColours(t, row.status)
  local badge = HealthView.BADGES[row.status] or row.status
  s:text(2, y, util.padRight(" " .. badge, badgeW), bfg, bbg)

  local readingColour = row.severity > 0 and (row.severity > 1 and t.down or colors.orange) or t.accent
  local x = 2 + badgeW + 1
  local avail = s.w - x          -- columns x .. w-1
  if narrow then
    -- Label on line 1, reading on line 2 (no room for a bar).
    s:text(x, y, util.truncate(row.label, avail), fg, bg)
    local short = HealthView.shortReading(row)
    local readings = { short }
    if row.percent then
      table.insert(readings, 1, ("%d%%  "):format(row.percent) .. short)
      readings[#readings + 1] = ("%d%% %s"):format(row.percent, util.formatCount(row.stress or 0))
      readings[#readings + 1] = ("%d%%"):format(row.percent)
    end
    s:text(x, y + 1, util.fit(readings, avail), readingColour, bg)
    return
  end

  -- Longest reading that leaves the label at least 8 columns.
  local full = HealthView.reading(row)
  local readings = { full, HealthView.shortReading(row) }
  if row.percent then table.insert(readings, 1, ("%d%%  "):format(row.percent) .. full) end
  local reading = readings[#readings]
  for _, r in ipairs(readings) do
    if avail - #r - 2 >= math.min(8, #row.label) then reading = r; break end
  end
  reading = util.truncate(reading, math.max(0, avail - 2))
  s:text(x, y, util.padRight(row.label, avail - #reading - 2), fg, bg)
  s:textRight(s.w - 1, y, reading, readingColour, bg)

  -- Bar + detail line
  local KIND_TEXT = { stress = "stress", speed = "speed", line = "speed + stress" }
  local kindText = KIND_TEXT[row.kind] or ""
  local detail
  if row.status == "error" then detail = tostring(row.error)
  elseif row.status == "lost" then detail = "disconnected"
  elseif row.status == "missing" then detail = "not found since boot"
  elseif row.status == "slow" then detail = ("below %d RPM"):format(row.minRpm or 0)
  else detail = kindText end
  if row.since and row.severity > 0 then detail = detail .. " for " .. util.formatAge(row.since) end
  local barW = math.max(4, math.floor((s.w - x) / 2))
  local filled = math.floor(HealthView.fill(row) * barW + 0.5)
  local barColour = row.severity >= 2 and t.down or (row.severity == 1 and colors.orange or t.up)
  if row.status == "idle" or row.status == "missing" or row.status == "ignored" then barColour = t.muted end
  s:fill(x, y + 1, barW, 1, t.dim)
  if filled > 0 then s:fill(x, y + 1, filled, 1, barColour) end
  s:text(x + barW + 2, y + 1, util.truncate(detail, s.w - x - barW - 3), t.muted, bg)
end

function HealthView:drawEmpty(s)
  local t = s.theme
  local mid = math.floor(s.h / 2)
  -- The longest wording whose lines all fit.
  local wordings = {
    { "No Stressometers or Speedometers found", "",
      "Put a wired modem on each gauge, cable it to this",
      "computer and right-click the modem to connect it.",
      "They show up here automatically." },
    { "No gauges found", "", "Connect Stressometers or", "Speedometers with wired",
      "modems to this computer." },
    { "No gauges", "", "Connect them", "with wired", "modems." },
  }
  s:centerLines(mid - 1, wordings, { t.fg })
end

function HealthView:draw(s)
  local t = s.theme
  self:drawHeader(s)
  local gauges = self.health:list()
  local logistics = self.health:logisticsList()
  local gps = self.gps and self.gps()
  if gps and gps.status == "none" then gps = nil end
  if #gauges == 0 and #logistics == 0 and not gps then return self:drawEmpty(s) end

  -- Blocks: gauges (2 lines), then a heading + one line per logistics block.
  local blocks = {}
  for _, row in ipairs(gauges) do blocks[#blocks + 1] = { h = 2, gauge = row } end
  if #logistics > 0 then
    blocks[#blocks + 1] = { h = 1, heading = "Logistics" }
    for _, l in ipairs(logistics) do blocks[#blocks + 1] = { h = 1, logistics = l } end
  end
  if gps then
    blocks[#blocks + 1] = { h = 1, gps = gps }
    for _, host in ipairs(gps.hosts or {}) do blocks[#blocks + 1] = { h = 1, gpsHost = host } end
  end

  local top, bottom = s:body()
  local pages, used = { {} }, 0
  for _, b in ipairs(blocks) do
    if used + b.h > bottom - top + 1 and #pages[#pages] > 0 then
      pages[#pages + 1] = {}
      used = 0
    end
    local page = pages[#pages]
    page[#page + 1] = b
    used = used + b.h
  end
  self.pages = #pages
  self.page = math.min(math.max(1, self.page), self.pages)

  local y = top
  for i, b in ipairs(pages[self.page]) do
    if b.gauge then
      self:drawGauge(s, b.gauge, y, i % 2 == 0)
    elseif b.heading then
      s:text(2, y, b.heading, t.accent)
    elseif b.gps then
      self:drawGps(s, b.gps, y)
    elseif b.gpsHost then
      self:drawGpsHost(s, b.gpsHost, y)
    else
      self:drawLogistics(s, b.logistics, y)
    end
    y = y + b.h
  end

  s:pager({ prev = "hprev", next = "hnext", page = self.page, pages = self.pages, hideSingle = true })
end

--- One Packager / Frogport: type, name, address. Columns share the width
--- (type is dropped on narrow monitors).
function HealthView:drawLogistics(s, l, y)
  local t = s.theme
  local addr = l.address and ("\26 " .. l.address) or (l.error and "can't read" or "no address")
  local avail = s.w - 2                     -- columns 2 .. w-1
  local typeW = s.w >= NARROW and math.min(14, math.floor(avail * 0.3)) or 0
  local addrW = math.min(#addr, math.max(4, math.floor(avail * 0.35)))
  local nameW = avail - typeW - addrW - (typeW > 0 and 2 or 1)
  local x = 2
  if typeW > 0 then
    s:text(x, y, util.padRight(l.type, typeW), t.muted)
    x = x + typeW + 1
  end
  s:text(x, y, util.truncate(l.name, nameW), t.fg)
  s:textRight(s.w - 1, y, util.truncate(addr, addrW), l.address and t.accent or t.dim)
end

--- GPS summary line: badge, "GPS: fix OK 4/4 hosts" and the fix position.
function HealthView:drawGps(s, g, y)
  local t = s.theme
  local badgeW = s.w < NARROW and BADGE_W_NARROW or BADGE_W
  local bfg, bbg = HealthView.gpsColours(t, g.status)
  s:text(2, y, util.padRight(" " .. (GPS_BADGES[g.status] or g.status), badgeW), bfg, bbg)
  local x = 2 + badgeW + 1
  local avail = s.w - x
  local at = g.fix and ("at %d,%d,%d"):format(g.fix.x, g.fix.y, g.fix.z) or ""
  local full = tostring(g.text)
  local text = util.fit({ "GPS: " .. full, "GPS " .. full, full, full:match("^[^,]+") or full }, avail)
  local colour = (g.severity or 0) >= 2 and t.down or ((g.severity or 0) == 1 and colors.orange or t.accent)
  s:text(x, y, text, colour)
  if #at > 0 and #text + 2 + #at <= avail then s:textRight(s.w - 1, y, at, t.muted) end
end

--- One GPS host: name, position, online/offline for how long.
function HealthView:drawGpsHost(s, h, y)
  local t = s.theme
  local name, where, state = HealthView.gpsHostText(h)
  local stateColour = h.coordsOff and colors.orange or (h.online and t.up or t.down)
  local avail = s.w - 2
  state = util.truncate(state, math.max(0, avail - 2))
  local left = avail - #state - 1
  local x = 3
  local room = left - 1
  if room >= #name + 1 + #where then
    s:text(x, y, name, t.fg)
    s:text(x + #name + 1, y, where, t.muted)
  elseif room >= #where + 6 then
    s:text(x, y, util.truncate(name, room - #where - 1), t.fg)
    s:text(x + room - #where, y, where, t.muted)
  elseif room > 0 then
    s:text(x, y, util.fit({ name, "#" .. tostring(h.id) }, room), t.fg)
  end
  s:textRight(s.w - 1, y, state, stateColour)
end

function HealthView:touch(id)
  if id == "hprev" then
    self.page = math.max(1, self.page - 1)
    return true
  elseif id == "hnext" then
    self.page = math.min(self.pages, self.page + 1)
    return true
  end
  return false
end

return HealthView
