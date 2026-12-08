-- views/pocket_map.lua
-- Pocket factory map: buildings, GPS hosts and the main computer at their
-- positions (map.list on main, services/map.lua), drawn top-down with north
-- (-Z) up by ui/map_draw.lua, plus this pocket itself as "@" when GPS can
-- find it. Same interface as the other pocket views (PocketMap.new(ctx),
-- draw(s, top, height), touch, key, char, status, ...), so it can be a page
-- of its own.
--
--   local map = PocketMap.new(ctx, { onClose = fn, onOpenBuilding = fn(id) })
--
-- Tap a marker to see its name and coordinates on the status line; tap a
-- building again (or Enter) to open it (opts.onOpenBuilding, when given).
-- Up / Down step through the buildings. With opts.onClose there is a
-- "< Back" row on top (Backspace too).
--
-- Own position ("@"): PocketMap.locatorLoop runs gps.locate in its own
-- coroutine; the pocket app starts it next to its event loop:
--   parallel.waitForAny(function() app:run() end, PocketMap.locatorLoop)
-- While the map is open it asks for a fresh fix every 5 s. Without the
-- loop, or without GPS, the map simply has no "@" (ctx.position, a
-- core/position.lua instance, is used instead when the app provides one).

local util = require("core.util")
local Position = require("core.position")
local MapDraw = require("ui.map_draw")

local POLL_SECONDS = 5
local LOCATE_SECONDS = 5

local PocketMap = {}
PocketMap.__index = PocketMap

PocketMap.title = "Map"
PocketMap.short = "Map"

-- One position for the whole pocket, filled in by locatorLoop.
PocketMap.position = Position.new()
local loopRunning = false
local lastAsk = nil

--- Run next to the app loop. Locates at start and every 5 minutes; the open
--- map asks for more. Never returns (until terminate).
function PocketMap.locatorLoop()
  loopRunning = true
  PocketMap.position:loop(300)
  loopRunning = false
end

--- opts.onClose(): show a back row; opts.onOpenBuilding(id)
--- opts.position: a core/position.lua instance (default ctx.position, else
--- the shared one locatorLoop fills in)
function PocketMap.new(ctx, opts)
  opts = opts or {}
  return setmetatable({
    ctx = ctx,
    onClose = opts.onClose,
    onOpenBuilding = opts.onOpenBuilding,
    position = opts.position or ctx.position or PocketMap.position,
    data = nil,       -- map.list reply
    dataAt = nil,
    pending = false,
    selected = nil,   -- { kind, id }
  }, PocketMap)
end

function PocketMap:available()
  return self.ctx.client:supports("map.list")
end

function PocketMap:refresh(force)
  local c = self.ctx.client
  if c.state ~= "online" or self.pending or not self:available() then return end
  if not force and self.dataAt and os.clock() - self.dataAt < POLL_SECONDS then return end
  self.pending = true
  c:request("map.list", {}, function(ok, data)
    self.pending = false
    self.dataAt = os.clock()
    if ok and type(data) == "table" then self.data = data end
    if self.ctx.invalidate then self.ctx.invalidate() end
  end)
end

--- Ask the locator coroutine for a new fix (at most every few seconds).
function PocketMap:askLocate()
  if self.position == PocketMap.position and not loopRunning then return end
  if lastAsk and os.clock() - lastAsk < LOCATE_SECONDS then return end
  lastAsk = os.clock()
  Position.requestLocate()
end

function PocketMap:onData() end
function PocketMap:attention() return false end

--- Entities from main plus "you are here".
function PocketMap:entities()
  local list = {}
  for _, e in ipairs(self.data and self.data.entities or {}) do list[#list + 1] = e end
  local me = self.position:get()
  if me then list[#list + 1] = { kind = "self", id = "me", name = "you", x = me.x, y = me.y, z = me.z } end
  return list
end

function PocketMap:selectedEntity()
  if not self.selected then return nil end
  for _, e in ipairs(self:entities()) do
    if e.kind == self.selected.kind and e.id == self.selected.id then return e end
  end
end

--- Buildings with a position, by name (Up / Down order).
function PocketMap:buildings()
  local out = {}
  for _, e in ipairs(self:entities()) do
    if e.kind == "building" and e.x then out[#out + 1] = e end
  end
  table.sort(out, function(a, b) return tostring(a.name) < tostring(b.name) end)
  return out
end

function PocketMap:draw(s, top, height)
  self:refresh()
  self:askLocate()
  local t = s.theme
  local c = self.ctx.client
  local y, h = top, height
  if self.onClose then
    s:fill(1, y, s.w, 1, t.bg)
    s:text(1, y, util.truncate("\27 Back", s.w - 4), t.accent)
    s:text(s.w - 2, y, "Map", t.muted)
    s:addHit("pmap:close", 1, y, s.w, 1)
    y, h = y + 1, h - 1
  end
  if c.state ~= "online" then
    s:textCenter(y + 2, "Not connected", t.dim)
    return
  end
  if not self:available() then
    s:textCenter(y + 2, "Update main computer", t.muted)
    s:textCenter(y + 3, "for the map", t.muted)
    return
  end
  if not self.data then
    s:textCenter(y + 2, "Loading...", t.dim)
    return
  end
  if h < 3 then return end

  local list = self:entities()
  local unknown, placed = {}, 0
  for _, e in ipairs(list) do
    if e.kind == "building" then
      if e.x then placed = placed + 1 else unknown[#unknown + 1] = e.name end
    end
  end
  local footer = 1 + (#unknown > 0 and 1 or 0)
  local mapH = h - footer
  local lay = MapDraw.draw(s, 1, y, s.w, mapH, list, { hitPrefix = "pmap:", labelMax = 10,
    gpsLabels = false, selected = self.selected })
  local anyPlaced = false
  for _, e in ipairs(list) do if e.x then anyPlaced = true end end
  if not anyPlaced and mapH >= 4 then   -- (no grid is drawn then)
    s:textCenter(y + math.floor(mapH / 2) - 1, "No positions yet", t.fg)
    s:textCenter(y + math.floor(mapH / 2), "C on a building's PC", t.muted)
  end

  local fy = y + mapH
  if #unknown > 0 then
    s:text(1, fy, util.truncate("No pos: " .. table.concat(unknown, ", "), s.w), t.dim)
    fy = fy + 1
  end
  local scale = MapDraw.scaleText(lay.view)
  s:text(1, fy, util.fit({ scale[2] .. "  N\24", scale[2], scale[3] }, s.w), t.dim)
end

local SOURCE_TEXT = { gps = "GPS", manual = "typed", host = "host" }

function PocketMap:status()
  local e = self:selectedEntity()
  if e then
    local where = e.x and ("%d %d %d"):format(e.x, e.y or 0, e.z) or "no position"
    local level = (e.status == "offline" or e.status == "crit") and "warn" or "info"
    return ("%s %s%s"):format(e.name, where, e.source and (" " .. (SOURCE_TEXT[e.source] or e.source)) or ""), level
  end
  if not self.data then return nil end
  local me = self.position:get()
  local placed, total = 0, 0
  for _, b in ipairs(self.data.entities or {}) do
    if b.kind == "building" then
      total = total + 1
      if b.x then placed = placed + 1 end
    end
  end
  if me then
    return ("You: %d %d %d  %d/%d on map"):format(me.x, me.y, me.z, placed, total), "info"
  end
  return ("%d/%d buildings on map%s"):format(placed, total,
    self.position.located and ", no GPS here" or ""), "info"
end

function PocketMap:select(kind, id)
  self.selected = kind and { kind = kind, id = id } or nil
end

function PocketMap:open(e)
  if e and e.kind == "building" and self.onOpenBuilding then
    self.onOpenBuilding(e.id)
    return true
  end
  return false
end

function PocketMap:touch(id)
  if id == "pmap:close" then
    if self.onClose then self.onClose() end
    return true
  end
  local kind, eid = MapDraw.parseHit(id, "pmap:")
  if not kind then return false end
  local sel = self.selected
  if sel and sel.kind == kind and sel.id == eid then
    if not self:open(self:selectedEntity()) then self.selected = nil end
  else
    self:select(kind, eid)
  end
  return true
end

function PocketMap:capturesText() return false end
function PocketMap:char() return false end

function PocketMap:key(code)
  if code == keys.backspace and self.onClose then
    self.onClose()
    return true
  end
  if code == keys.enter then
    self:open(self:selectedEntity())
    return true
  end
  if code == keys.up or code == keys.down then
    local list = self:buildings()
    if #list == 0 then return true end
    local index = 0
    local sel = self.selected
    for i, e in ipairs(list) do
      if sel and sel.kind == "building" and sel.id == e.id then index = i end
    end
    index = index + (code == keys.down and 1 or -1)
    if index < 1 then index = #list elseif index > #list then index = 1 end
    self:select("building", list[index].id)
    return true
  end
  return false
end

return PocketMap
