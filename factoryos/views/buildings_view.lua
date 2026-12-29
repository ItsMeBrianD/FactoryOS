-- views/buildings_view.lua
-- Monitor page for building nodes (services/nodes.lua): one block per
-- building with link status, machine health, its stock and what goes in and
-- out through its Packagers. Tap a building for details: items in / out over
-- the last 10 minutes, the last hour per minute, its stock and its gauges.
-- With opts.onOpenMap the pager row has a "Map" button (views/pages.lua
-- opens views/map_view.lua).
--
--   view:draw(screen)
--   view:touch(id) -> true if handled (caller should redraw)

local util = require("core.util")
local Fuel = require("services.fuel")
local Screen = require("ui.screen")

local BuildingsView = {}
BuildingsView.__index = BuildingsView

local ROW_H = 3

--- opts.nodes: services/nodes.lua instance
function BuildingsView.new(opts)
  return setmetatable({
    nodes = opts.nodes,
    title = opts.title or "FactoryOS",
    onOpenMap = opts.onOpenMap,
    page = 1,
    pages = 1,
    open = nil,   -- node id shown in detail
  }, BuildingsView)
end

--- Items per minute: "0", "0.4", "12", "1.2k".
function BuildingsView.rate(n)
  n = tonumber(n) or 0
  if n > 0 and n < 10 then
    local s = ("%.1f"):format(n)
    return (s:gsub("%.0$", ""))
  end
  return util.formatCount(n)
end
local rate = BuildingsView.rate

local HEALTH = {
  ok = { "OK", "up" },
  warn = { "high stress", "warn" },
  bad = { "PROBLEM", "down" },
}

local function themeColour(t, key)
  if key == "warn" then return colors.orange end
  return t[key] or t.fg
end

local WIDE = 48   -- detail page: two columns from this width, one below it

---------------------------------------------------------------------------
-- List of buildings
---------------------------------------------------------------------------

function BuildingsView:drawRow(s, b, y, alt)
  local t = s.theme
  local bg = alt and t.rowAltBg or t.bg
  local fg = alt and t.rowAltFg or t.fg
  s:fill(1, y, s.w, ROW_H, bg)
  s:addHit("bld:" .. b.id, 1, y, s.w, ROW_H)
  local avail = s.w - 4            -- columns 4 .. w-1

  -- Line 1: dot, name, link state (shortened so the name keeps 8+ columns).
  local links = b.online and { "#" .. b.id, "" } or {
    ("offline %s  #%d"):format(util.formatAge(b.ageSeconds or 0), b.id),
    "off " .. util.formatAge(b.ageSeconds or 0), "off" }
  local link = links[#links]
  for _, l in ipairs(links) do
    if avail - #l - 1 >= math.min(#b.name, 8) then link = l; break end
  end
  s:text(2, y, "\7", b.online and t.up or t.down, bg)
  s:text(4, y, util.truncate(b.name, math.min(30, avail - (#link > 0 and #link + 1 or 0))), fg, bg)
  if link ~= "" then s:textRight(s.w - 1, y, link, b.online and t.muted or t.down, bg) end

  -- Line 2: in / out rates, then stock if there's room (less indent when narrow).
  local indent = s.w >= 30 and 4 or 2
  local x = indent
  local function part(alternatives, colour, gap)
    for _, text in ipairs(alternatives) do
      if x + #text - 1 <= s.w - 1 then
        s:text(x, y + 1, text, colour, bg)
        x = x + #text + gap
        return true
      end
    end
  end
  if (b.packagers or 0) > 0 then
    local i, o = rate(b.inPerMin), rate(b.outPerMin)
    part({ ("in %s/min   out %s/min"):format(i, o), ("in %s  out %s /min"):format(i, o),
      ("in %s out %s"):format(i, o) }, fg, 4)
  else
    part({ "no Packager (no in/out counts)", "no Packager" }, t.muted, 4)
  end
  if b.kinds then
    local total = util.formatCount(b.total or 0)
    part({ ("stock %d kinds, %s"):format(b.kinds, total), ("%d kinds %s"):format(b.kinds, total) },
      t.muted, 0)
  end

  -- Line 3: machine health.
  if (b.gauges or 0) > 0 then
    local h = HEALTH[b.health or "ok"] or HEALTH.ok
    local hx = indent
    if indent + 9 + #h[1] - 1 <= s.w - 1 then
      s:text(indent, y + 2, "machines ", t.muted, bg)
      hx = indent + 9
    end
    s:text(hx, y + 2, util.truncate(h[1], s.w - hx), themeColour(t, h[2]), bg)
  end
end

function BuildingsView:drawList(s)
  local t = s.theme
  s:header(self.title, "Buildings")
  local list = self.nodes:list()
  local total, online = self.nodes:counts()
  local inSum, outSum = 0, 0
  for _, b in ipairs(list) do
    inSum = inSum + (b.inPerMin or 0)
    outSum = outSum + (b.outPerMin or 0)
  end
  local i, o = rate(inSum), rate(outSum)
  s:pair(2, {
    ("%d buildings, %d online    in %s/min   out %s/min  (last 10 min)"):format(total, online, i, o),
    ("%d buildings, %d online    in %s/min   out %s/min"):format(total, online, i, o),
    ("%d/%d online  in %s  out %s /min"):format(online, total, i, o),
    ("%d/%d online"):format(online, total),
  }, t.muted)

  if #list == 0 then
    s:centerLines(math.floor(s.h / 2) - 1, {
      { "No buildings yet", "", "Put a blank floppy in a disk drive next to this computer,",
        "then boot a new computer with that disk to install a building node." },
      { "No buildings yet", "", "Put a blank floppy in a disk drive",
        "next to this computer, then boot", "a new computer with that disk." },
      { "No buildings", "", "Boot a computer", "from a floppy", "made by main." },
    }, { t.fg })
    return
  end

  local top, bottom = s:body()
  local perPage = math.max(1, math.floor((bottom - top + 1) / ROW_H))
  self.pages = math.max(1, math.ceil(#list / perPage))
  self.page = math.min(math.max(1, self.page), self.pages)
  local first = (self.page - 1) * perPage
  for n = 1, perPage do
    local b = list[first + n]
    if not b then break end
    self:drawRow(s, b, top + (n - 1) * ROW_H, n % 2 == 0)
  end

  s:pager({ prev = "bprev", next = "bnext", page = self.page, pages = self.pages,
    right = self.onOpenMap and { labels = { "Map" }, id = "bmap" }
      or { labels = { "tap a building for details", "tap for details", "tap = info" } } })
end

---------------------------------------------------------------------------
-- One building
---------------------------------------------------------------------------

--- Per-minute bars (one column per minute), `rows` high, values scaled to
--- the largest minute.
local function bars(s, x, y, w, rows, series, field, colour)
  local t = s.theme
  local n = math.min(w, #series)
  local first = #series - n + 1
  local maxV = 0
  for i = first, #series do maxV = math.max(maxV, series[i][field] or 0) end
  s:fill(x, y, w, rows, t.bg)
  if maxV <= 0 then
    s:text(x, y + rows - 1, ("_"):rep(n), t.dim)
    return 0
  end
  for i = first, #series do
    local v = series[i][field] or 0
    local h = math.floor(v / maxV * rows + 0.5)
    if v > 0 and h == 0 then h = 1 end
    local col = x + (i - first) + (w - n)
    if h > 0 then s:fill(col, y + rows - h, 1, h, colour) end
  end
  return maxV
end

local function itemList(s, x, y, w, rows, items, field, minutes, colour)
  local t = s.theme
  local shown = 0
  for _, e in ipairs(items or {}) do
    local n = e[field] or 0
    if n > 0 then
      shown = shown + 1
      if shown > rows then break end
      local right = ("%s  %s/min"):format(util.formatCount(n), rate(n / minutes))
      if #right > w - 6 then right = util.formatCount(n) end
      s:text(x, y + shown - 1, util.padRight(util.prettyName(e.name), w - #right - 1), t.fg)
      s:textRight(x + w - 1, y + shown - 1, right, colour)
    end
  end
  if shown == 0 and rows > 0 then s:text(x, y, "nothing", t.dim) end
end

-- Detail sections. Each draws into columns x .. x+w-1 from row y using at
-- most `rows` rows and returns the rows it used (0 = skipped).
local sections = {}

function sections.noPackager(s, d, x, y, w, rows)
  if #(d.packagers or {}) > 0 then return 0 end
  local wordings = {
    { "No Packager connected to this building's computer,",
      "so there are no in/out counts. Attach one directly", "or with a wired modem." },
    { "No Packager on this building,", "so no in/out counts." },
    { "No Packager:", "no in/out counts" },
  }
  local lines = wordings[#wordings]
  for _, wording in ipairs(wordings) do
    local fits = #wording <= rows
    for _, l in ipairs(wording) do if #l > w then fits = false end end
    if fits then lines = wording; break end
  end
  local n = math.min(#lines, rows)
  for i = 1, n do s:text(x, y + i - 1, util.truncate(lines[i], w), s.theme.muted) end
  return n
end

local function flowList(dir)
  local field = dir == "in" and "inCount" or "outCount"
  return function(s, d, x, y, w, rows, opts)
    if #(d.packagers or {}) == 0 or rows < 2 then return 0 end
    local m10 = (d.flow or {}).m10 or { items = {}, minutes = 10 }
    local minutes = math.max(1, m10.minutes or 10)
    local total = dir == "in" and m10.inTotal or m10.outTotal
    local packages = dir == "in" and m10.packagesIn or m10.packagesOut
    local colour = dir == "in" and s.theme.up or colors.orange
    local name = dir == "in" and "In " or "Out"
    local r = rate((total or 0) / minutes)
    s:text(x, y, Screen.fit({
      ("%s %s/min  (%d packages, 10 min)"):format(name, r, packages or 0),
      ("%s %s/min  (10 min)"):format(name, r),
      ("%s %s/min"):format(name, r),
    }, w), colour)
    local listRows = math.min(rows - 1, opts.listRows or rows - 1)
    itemList(s, x, y + 1, w, listRows, m10.items, field, minutes, colour)
    return 1 + listRows
  end
end
sections.inList, sections.outList = flowList("in"), flowList("out")

function sections.destinations(s, d, x, y, w, rows)
  local dest = (((d.flow or {}).m10) or {}).destinations or {}
  if not dest[1] or rows < 1 then return 0 end
  local parts = {}
  for i = 1, math.min(3, #dest) do parts[i] = dest[i].address .. " " .. util.formatCount(dest[i].count) end
  s:text(x, y, util.truncate("to: " .. table.concat(parts, ", "), w), s.theme.muted)
  return 1
end

--- Last hour per minute: in bars, gap, out bars (9 rows; 7 without the gap
--- and title when short on rows). The "max" labels sit right of the bars.
function sections.lastHour(s, d, x, y, w, rows)
  if #(d.packagers or {}) == 0 then return 0 end
  local series = (d.flow or {}).series or {}
  local barRows = rows >= 9 and 3 or 2
  local need = barRows * 2 + 2
  if rows < need then return 0 end
  local t = s.theme
  s:text(x, y, Screen.fit({ "Last hour, per minute", "Last hour" }, w), t.muted)
  local labelW = math.min(9, math.max(0, w - 12))     -- "max 1.2k"
  local bw = math.min(60, w - (labelW > 0 and labelW + 1 or 0))
  local maxIn = bars(s, x, y + 1, bw, barRows, series, "inCount", t.up)
  local maxOut = bars(s, x, y + barRows + 2, bw, barRows, series, "outCount", colors.orange)
  if labelW > 0 then
    s:textRight(x + w - 1, y + 1, util.truncate("max " .. util.formatCount(maxIn), labelW), t.dim)
    s:textRight(x + w - 1, y + barRows + 2, util.truncate("max " .. util.formatCount(maxOut), labelW), t.dim)
  end
  return need + 1 <= rows and need + 1 or need
end

function sections.stock(s, d, x, y, w, rows)
  local stock = d.stock
  if not stock or rows < 1 then return 0 end
  local t = s.theme
  local kinds, total = stock.kinds or 0, util.formatCount(stock.total or 0)
  s:text(x, y, Screen.fit({ ("Stock: %d kinds, %s items"):format(kinds, total),
    ("Stock: %d kinds, %s"):format(kinds, total), ("Stock %s"):format(total) }, w), t.muted)
  local used = 1
  for i = 1, math.min(5, rows - 1) do
    local item = stock.items and stock.items[i]
    if not item then break end
    local count = util.formatCount(item.count)
    s:text(x, y + used, util.padRight(item.displayName or util.prettyName(item.name), w - #count - 1), t.fg)
    s:textRight(x + w - 1, y + used, count, t.fg)
    used = used + 1
  end
  if used < rows then used = used + 1 end    -- spacer
  return used
end

function sections.gauges(s, d, x, y, w, rows)
  if #(d.gauges or {}) == 0 or rows < 2 then return 0 end
  local t = s.theme
  s:text(x, y, Screen.fit({ "Machines (Health tab has details)", "Machines" }, w), t.muted)
  local used = 1
  for _, g in ipairs(d.gauges) do
    if used >= rows then break end
    local h = HEALTH[g.health or "ok"] or HEALTH.ok
    local reading
    if g.error then
      reading = tostring(g.error)
    elseif g.kind == "stress" then
      reading = ("%d/%d SU"):format(g.stress or 0, g.capacity or 0)
    else
      reading = ("%d RPM"):format(math.floor(math.abs(g.speed or 0) + 0.5))
    end
    local status = h[1]
    if #status > w - 8 then status = util.truncate(status, math.max(2, w - 8)) end
    local typeW = math.min(14, w - #status - 2)
    s:text(x, y + used, util.padRight(g.type or g.name, typeW), t.fg)
    local readW = w - typeW - #status - 2
    if readW >= 4 then s:text(x + typeW + 1, y + used, util.truncate(reading, readW), t.muted) end
    s:textRight(x + w - 1, y + used, status, themeColour(t, h[2]))
    used = used + 1
  end
  return used
end

local FUEL = { ok = "up", low = "warn", reading = "muted" }
local GENERATOR = { running = "up", stopped = "muted", ["no power"] = "warn", ["relay missing"] = "down" }

function sections.generators(s, d, x, y, w, rows)
  local gens = d.generators
  if not gens or rows < 2 then return 0 end
  local t = s.theme
  local count = ("%d of %d on"):format(gens.running or 0, gens.total or 0)
  local load = gens.problem or gens.percent and ("load %d%%"):format(gens.percent)
  s:text(x, y, Screen.fit(load and { "Generators: " .. count .. ", " .. load, ("%d/%d on, %s"):format(gens.running or 0, gens.total or 0, load), count }
    or { "Generators: " .. count, count }, w), gens.problem and t.down or t.muted)
  local used = 1
  for _, g in ipairs(gens.list) do
    if used >= rows then break end
    local state = util.truncate(g.state or "?", math.max(2, w - 8))
    s:text(x, y + used, util.padRight(g.name or "?", w - #state - 1), t.fg)
    s:textRight(x + w - 1, y + used, state, themeColour(t, GENERATOR[g.state] or "muted"))
    used = used + 1
  end
  return used
end

function sections.fuel(s, d, x, y, w, rows)
  if not d.fuel or rows < 1 then return 0 end
  local used = 0
  for _, f in ipairs(d.fuel) do
    if used >= rows then break end
    local text = util.fit(Fuel.wordings(f), math.max(4, w - 12))
    s:text(x, y + used, util.padRight(f.name or "?", w - #text - 1), s.theme.fg)
    s:textRight(x + w - 1, y + used, text, themeColour(s.theme, FUEL[f.state] or "down"))
    used = used + 1
  end
  return used
end

--- Draw `list` of section names top to bottom in a column; stops when out of rows.
local function column(s, d, list, x, y, w, bottom, opts)
  for _, name in ipairs(list) do
    local rows = bottom - y + 1
    if rows <= 0 then break end
    y = y + sections[name](s, d, x, y, w, rows, opts or {})
  end
  return y
end

function BuildingsView:drawDetail(s)
  local t = s.theme
  local d = self.nodes:detail(self.open)
  if not d then
    self.open = nil
    return self:drawList(s)
  end
  local back = s.w >= 30 and "< Back" or "<"
  s:header(d.name, nil, 2 + #back + 3)
  s:button("bback", 2, 1, back)

  local age = util.formatAge(d.ageSeconds or 0)
  s:text(2, 2, Screen.fit(d.online and {
    ("online  #%d  v%s"):format(d.id, tostring(d.version or "?")), ("online  #%d"):format(d.id), "online",
  } or {
    ("offline for %s  #%d"):format(age, d.id), "offline " .. age, "offline",
  }, s.w - 2), d.online and t.muted or t.down)

  local top = s:body()

  -- Loop-back warning: boxes this building packed that came straight back in.
  -- Row 3 is free when the body starts at 4; on short screens it takes row 3
  -- and the body moves down one.
  local m10 = (d.flow or {}).m10 or {}
  local loop = m10.loops and m10.loops[1]
  if loop then
    s:text(2, 3, util.truncate(("! %d box(es) to %s came back in via %s (10 min, not counted)")
      :format(m10.returned or loop.count, loop.address, loop.via), s.w - 3), t.down)
    if top <= 3 then top = 4 end
  end

  if s.w >= WIDE then
    -- Left: in / out lists (last 10 minutes), destinations on the last row.
    -- Right: last hour, stock, gauges.
    local half = math.floor(s.w / 2)
    local lw, rx, rw = half - 3, half + 1, s.w - half - 1
    local listRows = math.max(2, math.floor((s.h - 8) / 2))
    local y = column(s, d, { "noPackager", "inList" }, 2, top, lw, s.h - 2, { listRows = listRows - 1 })
    column(s, d, { "outList" }, 2, y + 1, lw, s.h - 2, { listRows = listRows - 1 })
    sections.destinations(s, d, 2, s.h - 1, lw, 1)
    column(s, d, { "lastHour", "generators", "fuel", "stock", "gauges" }, rx, top, rw, s.h)
  else
    -- One column, most useful first; whatever doesn't fit is left out.
    local rows = s.h - top + 1
    local listRows = math.max(1, math.floor((rows - 2) / 4))
    column(s, d, { "noPackager", "inList", "outList", "generators", "fuel", "gauges", "lastHour", "stock" },
      2, top, s.w - 2, s.h, { listRows = listRows })
  end
end

--- The detail page has its own header (back button + name): main shows no tabs.
function BuildingsView:ownsHeader() return self.open ~= nil end

function BuildingsView:draw(s)
  if self.open then return self:drawDetail(s) end
  return self:drawList(s)
end

function BuildingsView:touch(id)
  if id == "bprev" then
    self.page = math.max(1, self.page - 1)
  elseif id == "bnext" then
    self.page = math.min(self.pages, self.page + 1)
  elseif id == "bback" then
    self.open = nil
  elseif id == "bmap" and self.onOpenMap then
    self.onOpenMap()
  else
    local nodeId = id:match("^bld:(%d+)$")
    if not nodeId then return false end
    self.open = tonumber(nodeId)
  end
  return true
end

return BuildingsView
