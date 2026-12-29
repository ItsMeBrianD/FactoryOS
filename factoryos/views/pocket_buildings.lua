-- views/pocket_buildings.lua
-- Pocket "Buildings" page: every building node (nodes.list on the
-- main computer) with link status and items in / out per minute (last 10
-- minutes, from its Packagers). Tap a building twice (or Enter) to open it:
-- items in and out, its stock and its machines (nodes.detail). Tap the
-- "< name" row, Backspace or Enter to go back. The "Map" row on top opens
-- the Map page (views/pocket_map.lua) when it is installed.

local util = require("core.util")
local List = require("ui.list")
local Fuel = require("services.fuel")

local POLL_SECONDS = 5
local FUEL = { ok = "up", low = "warn", reading = "muted" }
local GENERATOR = { running = "up", stopped = "muted", ["no power"] = "warn", ["relay missing"] = "down" }

local BuildingsTab = {}
BuildingsTab.__index = BuildingsTab

BuildingsTab.title = "Buildings"
BuildingsTab.short = "Bld"

function BuildingsTab.new(ctx)
  return setmetatable({
    ctx = ctx,
    list = List.new({ id = "bl" }),
    data = nil,        -- nodes.list reply
    detail = nil,      -- nodes.detail reply while a building is open
    open = nil,        -- id of the open building
    dataAt = nil,
    pending = false,
  }, BuildingsTab)
end

--- Items per minute: "0", "0.4", "12", "1.2k".
local function rate(n)
  n = tonumber(n) or 0
  if n > 0 and n < 10 then
    local s = ("%.1f"):format(n)
    return (s:gsub("%.0$", ""))
  end
  return util.formatCount(n)
end

function BuildingsTab:available()
  return self.ctx.client:supports("nodes.list")
end

function BuildingsTab:refresh(force)
  local c = self.ctx.client
  if c.state ~= "online" or self.pending or not self:available() then return end
  if not force and self.dataAt and os.clock() - self.dataAt < POLL_SECONDS then return end
  self.pending = true
  local op, args = "nodes.list", {}
  if self.open and c:supports("nodes.detail") then op, args = "nodes.detail", { id = self.open } end
  c:request(op, args, function(ok, data)
    self.pending = false
    self.dataAt = os.clock()
    if ok and type(data) == "table" then
      if op == "nodes.detail" then self.detail = data else self.data = data end
    elseif op == "nodes.detail" then
      self.open, self.detail = nil, nil
    end
    self:rebuild()
    self.ctx.invalidate()
  end)
end

function BuildingsTab:onData() end

--- Tab bar hint: a building is offline or has a machine problem.
function BuildingsTab:attention()
  for _, b in ipairs(self.data and self.data.nodes or {}) do
    if not b.online or b.health == "bad" then return true end
  end
  return false
end

function BuildingsTab:rebuild()
  local rows = {}
  if self.open and self.detail then
    local d = self.detail
    rows[#rows + 1] = { key = "back", back = true, label = "\27 " .. d.name }
    local f = d.flow and d.flow.m10
    local minutes = f and math.max(1, f.minutes or 10) or 10
    local loop = f and f.loops and f.loops[1]
    if loop then
      rows[#rows + 1] = { key = "loop", text = ("! %d box(es) to %s looped back"):format(f.returned or loop.count, loop.address),
        right = tostring(loop.via):gsub("^[Cc]reate_", ""), colour = "down" }
    end
    if #(d.packagers or {}) == 0 then
      rows[#rows + 1] = { header = true, label = "No Packager: no in/out" }
    elseif f then
      rows[#rows + 1] = { header = true, label = ("In %s/min (10 min)"):format(rate(f.inTotal / minutes)) }
      for _, e in ipairs(f.items or {}) do
        if (e.inCount or 0) > 0 then
          rows[#rows + 1] = { key = "in:" .. e.name, text = util.prettyName(e.name),
            right = rate(e.inCount / minutes), colour = "up" }
        end
      end
      rows[#rows + 1] = { header = true, label = ("Out %s/min (10 min)"):format(rate(f.outTotal / minutes)) }
      for _, e in ipairs(f.items or {}) do
        if (e.outCount or 0) > 0 then
          rows[#rows + 1] = { key = "out:" .. e.name, text = util.prettyName(e.name),
            right = rate(e.outCount / minutes), colour = "warn" }
        end
      end
    end
    local gens = d.generators
    if gens then
      rows[#rows + 1] = { header = true, label = ("Generators %d/%d on"):format(gens.running or 0, gens.total or 0) }
      if gens.problem then rows[#rows + 1] = { key = "genproblem", text = gens.problem, colour = "down" } end
      for i, g in ipairs(gens.list) do
        rows[#rows + 1] = { key = "gen:" .. i, text = g.name or "?", right = g.state,
          colour = GENERATOR[g.state] or "muted" }
      end
    end
    if d.fuel then
      rows[#rows + 1] = { header = true, label = "Fuel" }
      for i, f in ipairs(d.fuel) do
        rows[#rows + 1] = { key = "fuel:" .. i, text = f.name or "?", right = util.fit(Fuel.wordings(f), 13),
          colour = FUEL[f.state] or "down" }
      end
    end
    if #(d.gauges or {}) > 0 then
      rows[#rows + 1] = { header = true, label = "Machines" }
      for _, g in ipairs(d.gauges) do
        local right = g.error and "ERR" or (g.kind == "stress" and
          ((g.capacity or 0) > 0 and (math.floor((g.stress or 0) / g.capacity * 100 + 0.5) .. "%") or "0 SU")
          or (math.floor(math.abs(g.speed or 0) + 0.5) .. "rpm"))
        rows[#rows + 1] = { key = "g:" .. g.name, text = g.type or g.name, right = right,
          colour = g.health == "bad" and "down" or (g.health == "warn" and "warn" or "muted") }
      end
    end
    if d.stock then
      rows[#rows + 1] = { header = true, label = ("Stock %d kinds"):format(d.stock.kinds or 0) }
      for _, item in ipairs(d.stock.items or {}) do
        rows[#rows + 1] = { key = "s:" .. item.key, text = item.displayName or util.prettyName(item.name),
          right = util.formatCount(item.count), colour = "muted" }
      end
    end
  else
    if self.ctx.page and self.ctx.page("map") and #(self.data and self.data.nodes or {}) > 0 then
      rows[#rows + 1] = { key = "map", mapRow = true, label = "\16 Map" }
    end
    for _, b in ipairs(self.data and self.data.nodes or {}) do
      rows[#rows + 1] = { key = "b:" .. b.id, building = b }
    end
  end
  self.list:setRows(rows)
end

function BuildingsTab:openBuilding(id)
  self.open, self.detail = id, nil
  self.list.selected, self.list.top = nil, 1
  self:rebuild()
  self:refresh(true)
end

function BuildingsTab:close()
  local id = self.open
  self.open, self.detail = nil, nil
  self:rebuild()
  for i, row in ipairs(self.list.rows) do
    if row.building and row.building.id == id then self.list:select(i) end
  end
  self:refresh(true)
end

function BuildingsTab:draw(s, top, height)
  self:refresh()
  local t = s.theme
  local c = self.ctx.client
  if c.state ~= "online" then
    s:textCenter(top + 2, "Not connected", t.dim)
    return
  end
  if not self:available() then
    s:textCenter(top + 2, "Update main computer", t.muted)
    s:textCenter(top + 3, "for buildings", t.muted)
    return
  end
  if self.open and not self.detail then
    s:textCenter(top + 2, "Loading...", t.dim)
    return
  end
  if not self.open and #self.list.rows == 0 then
    s:textCenter(top + 1, self.data and "No buildings yet" or "Loading...", t.fg)
    if self.data then
      s:textCenter(top + 3, "Blank floppy in main's", t.muted)
      s:textCenter(top + 4, "disk drive makes an", t.muted)
      s:textCenter(top + 5, "installer disk.", t.muted)
    end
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
    if row.back or row.mapRow then
      s2:text(x, y, util.truncate(row.label, w), selected and fg or t.accent, bg)
      return
    end
    if row.building then
      local b = row.building
      s2:text(x, y, "\7", b.online and (b.health == "bad" and t.down or t.up) or t.down, bg)
      local right
      if not b.online then
        right = "off " .. util.formatAge(b.ageSeconds or 0)
      elseif (b.packagers or 0) > 0 then
        right = rate(b.inPerMin) .. "\26" .. rate(b.outPerMin)
      else
        right = "online"
      end
      s2:text(x + 2, y, util.padRight(b.name, w - #right - 3), fg, bg)
      s2:text(x + w - #right, y, right, selected and fg or t.muted, bg)
      return
    end
    local right = row.right or ""
    s2:text(x + 1, y, util.padRight(row.text, w - #right - 2), fg, bg)
    s2:text(x + w - #right, y, right, selected and fg or (t[row.colour] or t.muted), bg)
  end)
end

function BuildingsTab:status()
  local row = self.list:selectedRow()
  if row and row.building then
    local b = row.building
    if not b.online then return b.name .. " offline " .. util.formatAge(b.ageSeconds or 0), "warn" end
    if (b.packagers or 0) > 0 then
      return ("%s: in %s, out %s /min"):format(b.name, rate(b.inPerMin), rate(b.outPerMin)), "info"
    end
    return b.name .. ": online, no Packager", "info"
  elseif row and row.text then
    return row.text .. " " .. (row.right or ""), "info"
  end
  if self.open then return "Tap the top row to go back", "info" end
  local list = self.data and self.data.nodes or {}
  if #list == 0 then return nil end
  local online = 0
  for _, b in ipairs(list) do if b.online then online = online + 1 end end
  return ("%d/%d buildings online"):format(online, #list), online == #list and "ok" or "warn"
end

function BuildingsTab:touch(id)
  local index = self.list:touch(id)
  if not index then return false end
  local row = self.list.rows[index]
  if row and row.mapRow then
    self.ctx.showPage("map")
  elseif row and row.back then
    self:close()
  elseif row and row.building and self.list.selected == index then
    self:openBuilding(row.building.id)
  else
    self.list:select(index)
  end
  return true
end

function BuildingsTab:capturesText() return false end
function BuildingsTab:char() return false end

--- Backspace / q: close the open building.
function BuildingsTab:back()
  if not self.open then return false end
  self:close()
  return true
end
function BuildingsTab:key(code)
  if code == keys.backspace and self.open then
    self:close()
    return true
  end
  if code == keys.enter then
    local row = self.list:selectedRow()
    if self.open then
      self:close()
    elseif row and row.mapRow then
      self.ctx.showPage("map")
    elseif row and row.building then
      self:openBuilding(row.building.id)
    end
    return true
  end
  return self.list:key(code)
end

return BuildingsTab
