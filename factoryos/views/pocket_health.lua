-- views/pocket_health.lua
-- Pocket "Health" page: the main computer's Stressometers and
-- Speedometers (services/health.lua there), worst first, plus Packagers /
-- Frogports with their addresses, then GPS (fix status + one row per GPS
-- host) when the main computer has GPS hosts. Tap a row for its details in
-- the status line. Data comes from the "health" topic, with health.list as a
-- fallback (main adds `gps` = its gps.status payload to both).

local util = require("core.util")
local List = require("ui.list")

local POLL_SECONDS = 10   -- re-ask when pushes stop arriving

local BADGES = {
  ok = "OK", idle = "IDLE", ignored = "OFF", missing = "??",
  high = "HIGH", over = "OVER", stopped = "STOP", slow = "SLOW",
  lost = "LOST", error = "ERR",
}

local GPS_BADGES = { ok = "OK", warn = "WARN", bad = "CRIT", pending = "...", none = "OFF" }

local HealthTab = {}
HealthTab.__index = HealthTab

HealthTab.title = "Health"
HealthTab.short = "Hlth"

function HealthTab.new(ctx)
  return setmetatable({
    ctx = ctx,
    list = List.new({ id = "hl" }),
    builtFor = nil,
    pending = false,
    askedAt = nil,
  }, HealthTab)
end

function HealthTab:available()
  return self.ctx.client:supports("health.list")
end

function HealthTab:refresh()
  local c = self.ctx.client
  if c.state ~= "online" or self.pending or not self:available() then return end
  self.pending, self.askedAt = true, os.clock()
  c:request("health.list", {}, function(ok, data)
    self.pending = false
    if ok and type(data) == "table" then
      self.ctx.data.health = data
      self.ctx.data.healthAt = os.clock()
    end
    self.ctx.invalidate()
  end)
end

function HealthTab:rebuild()
  local data = self.ctx.data.health
  local rows = {}
  for _, g in ipairs(data and data.gauges or {}) do
    g.key = g.key or g.name
    rows[#rows + 1] = g
  end
  local logistics = data and data.logistics or {}
  if #logistics > 0 then
    rows[#rows + 1] = { header = true, label = "Logistics" }
    for _, l in ipairs(logistics) do
      rows[#rows + 1] = { key = "l:" .. l.name, logistics = true, label = l.type,
        name = l.name, address = l.address }
    end
  end
  local gps = data and data.gps
  if type(gps) == "table" and gps.status ~= "none" then
    rows[#rows + 1] = { key = "gps", gps = gps, label = "GPS", status = gps.status }
    for _, h in ipairs(gps.hosts or {}) do
      rows[#rows + 1] = { key = "g:" .. tostring(h.id), gpsHost = h, label = h.label or ("GPS #" .. h.id) }
    end
  end
  self.list:setRows(rows)
  self.builtFor = data
end

function HealthTab:onData() end

--- Opening the page asks for readings when there are none yet.
function HealthTab:onShow()
  if not self.ctx.data.health then self:refresh() end
end

--- Header note: "2 bad" / "1 high" / "ok".
function HealthTab:subtitle()
  local sum = self.ctx.data.health and self.ctx.data.health.summary
  if not sum or (sum.total or 0) == 0 then return nil end
  if (sum.bad or 0) > 0 then return sum.bad .. " bad", colors.red end
  if (sum.warn or 0) > 0 then return sum.warn .. " high", colors.orange end
  return "ok"
end

--- True when the main computer reports a problem (marked "!" in the menu).
function HealthTab:attention()
  local data = self.ctx.data.health
  if data and type(data.gps) == "table" and data.gps.status == "bad" then return true end
  return data and data.summary and (data.summary.bad or 0) > 0 or false
end

local function gpsWhere(h)
  return h.x and ("%d,%d,%d"):format(h.x, h.y, h.z) or "?"
end

local function gpsHostState(h)
  if h.coordsOff then return "coords?" end
  if h.online then return "on " .. util.formatAge(h.ageSeconds or 0) end
  if h.ageSeconds then return "off " .. util.formatAge(h.ageSeconds) end
  return "off"
end

local function reading(g)
  if g.percent then
    if g.speed ~= nil then return util.formatRpm(g.speed, g.direction, "") .. " " .. g.percent .. "%" end
    return g.percent .. "%"
  end
  if g.speed ~= nil then return util.formatRpm(g.speed, g.direction, "rpm") end
  if g.stress then return util.formatCount(g.stress) .. "SU" end
  return ""
end

local function badgeColours(t, status)
  if status == "ok" then return colors.black, t.up end
  if status == "high" then return colors.black, t.warn end
  if status == "idle" or status == "ignored" or status == "missing" then return t.muted, t.dim end
  return colors.white, t.down
end

function HealthTab:draw(s, top, height)
  local t = s.theme
  local data = self.ctx.data.health
  local stale = not self.ctx.data.healthAt or os.clock() - self.ctx.data.healthAt > POLL_SECONDS
  if stale and (not self.askedAt or os.clock() - self.askedAt > POLL_SECONDS) then self:refresh() end
  if data ~= self.builtFor then self:rebuild() end

  local c = self.ctx.client
  if c.state == "online" and not self:available() then
    s:textCenter(top + 2, "Update main computer", t.muted)
    s:textCenter(top + 3, "for machine health", t.muted)
    return
  end
  if not data then
    s:textCenter(top + 2, c.state == "online" and "Loading..." or "Not connected", t.dim)
    return
  end
  if #self.list.rows == 0 then
    s:textCenter(top + 1, "No gauges found", t.fg)
    s:textCenter(top + 3, "Wire Stressometers or", t.muted)
    s:textCenter(top + 4, "Speedometers to the", t.muted)
    s:textCenter(top + 5, "main computer with", t.muted)
    s:textCenter(top + 6, "wired modems.", t.muted)
    return
  end

  self.list:draw(s, 1, top, s.w, height, function(s2, row, x, y, w, selected)
    if row.header then
      s2:fill(x, y, w, 1, t.headerBg)
      s2:text(x, y, " " .. util.truncate(row.label, w - 1), t.accent, t.headerBg)
      return
    end
    local bg = selected and t.selectedBg or t.bg
    local fg = selected and t.selectedFg or t.fg
    s2:fill(x, y, w, 1, bg)
    if row.gps then
      local g = row.gps
      local bfg, bbg
      if g.status == "ok" then bfg, bbg = colors.black, t.up
      elseif g.status == "warn" then bfg, bbg = colors.black, t.warn
      elseif g.status == "bad" then bfg, bbg = colors.white, t.down
      else bfg, bbg = t.muted, t.dim end
      s2:text(x, y, util.padRight(GPS_BADGES[g.status] or g.status, 4), bfg, bbg)
      s2:text(x + 5, y, util.truncate("GPS " .. tostring(g.text), w - 5), fg, bg)
      return
    end
    if row.gpsHost then
      local h = row.gpsHost
      local st = gpsHostState(h)
      local where = gpsWhere(h)
      local left = w - #st - 2
      local text = #row.label + 1 + #where <= left and (row.label .. " " .. where) or row.label
      s2:text(x + 1, y, util.padRight(text, left), fg, bg)
      s2:text(x + w - #st, y, st, selected and fg
        or (h.coordsOff and t.warn or (h.online and t.up or t.down)), bg)
      return
    end
    if row.logistics then
      local addr = row.address or "-"
      s2:text(x + 1, y, util.padRight(row.name, w - #addr - 3), fg, bg)
      s2:text(x + w - #addr - 1, y, addr, selected and fg or t.accent, bg)
      return
    end
    local bfg, bbg = badgeColours(t, row.status)
    s2:text(x, y, util.padRight(BADGES[row.status] or row.status, 4), bfg, bbg)
    local r = reading(row)
    s2:text(x + 5, y, util.padRight(row.label, w - 6 - #r), fg, bg)
    s2:text(x + w - #r, y, r, selected and fg or ((row.severity or 0) > 0 and t.down or t.muted), bg)
  end)
end

function HealthTab:status()
  local row = self.list:selectedRow()
  if row and row.gps then
    local g = row.gps
    local level = g.status == "bad" and "error" or (g.status == "warn" and "warn" or "ok")
    return "GPS " .. tostring(g.text) .. (g.fix and (" at %d,%d,%d"):format(g.fix.x, g.fix.y, g.fix.z) or ""),
      level
  elseif row and row.gpsHost then
    local h = row.gpsHost
    local text = ("#%d at %s, %s"):format(h.id, gpsWhere(h),
      h.online and ("online, %d pings"):format(h.served or 0)
        or ("offline" .. (h.ageSeconds and (" " .. util.formatAge(h.ageSeconds)) or "")))
    if h.coordsOff then text = ("#%d coords %s disagree with others"):format(h.id, gpsWhere(h)) end
    return text, h.coordsOff and "warn" or (h.online and "info" or "error")
  elseif row and row.logistics then
    return row.label .. " " .. (row.address and ("\26 " .. row.address) or "no address"), "info"
  elseif row then
    local level = (row.severity or 0) >= 2 and "error" or ((row.severity or 0) == 1 and "warn" or "info")
    local text = row.text or row.label
    if row.status == "ok" then
      local parts = {}
      if row.speed ~= nil then parts[#parts + 1] = util.formatRpm(row.speed, row.direction) end
      if row.stress ~= nil then
        parts[#parts + 1] = util.formatCount(row.stress) .. "/" .. util.formatCount(row.capacity or 0) .. " SU"
          .. (row.percent and (" (" .. row.percent .. "%)") or "")
      end
      text = row.label .. ": " .. (#parts > 0 and table.concat(parts, ", ") or "running")
    end
    if row.status == "idle" then text = row.label .. ": idle" end
    return text, level
  end
  local data = self.ctx.data.health
  local sum = data and data.summary
  local gps = data and type(data.gps) == "table" and data.gps
  if gps and (gps.status == "bad" or gps.status == "warn") and not (sum and sum.bad > 0) then
    return "GPS " .. tostring(gps.text), gps.status == "bad" and "error" or "warn"
  end
  if not sum or sum.total == 0 then return nil end
  if sum.bad > 0 then return ("%d problem%s"):format(sum.bad, sum.bad == 1 and "" or "s"), "error" end
  if sum.warn > 0 then return ("%d under high stress"):format(sum.warn), "warn" end
  return ("All %d running"):format(sum.total), "ok"
end

function HealthTab:touch(id)
  local index = self.list:touch(id)
  if not index then return false end
  if self.list.selected == index then
    self.list.selected = nil
  else
    self.list:select(index)
  end
  return true
end

function HealthTab:capturesText() return false end
function HealthTab:char() return false end
function HealthTab:key(code)
  if code == keys.enter then
    self.list.selected = nil
    return true
  end
  return self.list:key(code)
end

return HealthTab
