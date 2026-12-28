-- views/map_view.lua
-- Monitor page "Map": every building, GPS host and the main computer on a
-- top-down map at their real positions (services/map.lua, drawn by
-- ui/map_draw.lua). North (-Z) is up; the view fits everything that has a
-- position. Buildings without one are listed beside the map (or on one line
-- under it on narrow monitors).
-- Tap a building (marker or name) for its details (the Buildings page's
-- detail screen, views/buildings_view.lua); tap a GPS host or main to see
-- its coordinates on row 2.
--
--   view:draw(screen)
--   view:touch(id) -> true if handled (caller should redraw)

local util = require("core.util")
local Screen = require("ui.screen")
local MapDraw = require("ui.map_draw")
local BuildingsView = require("views.buildings_view")

local MapView = {}
MapView.__index = MapView

local SIDE_MIN_W = 44    -- side list of buildings without a position from this width

--- opts.map: services/map.lua (entities()); opts.nodes: services/nodes.lua
--- (for the building detail screen); opts.onClose: show a back button in
--- the header (the map opened from the Buildings page)
function MapView.new(opts)
  return setmetatable({
    map = opts.map,
    onClose = opts.onClose,
    title = opts.title or "FactoryOS",
    detail = BuildingsView.new({ nodes = opts.nodes, title = opts.title }),
    selected = nil,     -- { kind, id } of a tapped GPS host / main
  }, MapView)
end

local KIND_NAMES = { gps = "GPS host", main = "Main computer", building = "Building", miner = "Miner" }
local SOURCE_TEXT = { gps = "GPS", manual = "typed in", host = "host config" }

local function find(list, kind, id)
  for _, e in ipairs(list) do
    if e.kind == kind and e.id == id then return e end
  end
end

--- Row 2: what's selected, else the counts.
function MapView:drawInfo(s, list, placed, unknown, lay)
  local t = s.theme
  local e = self.selected and find(list, self.selected.kind, self.selected.id)
  if e then
    local where = e.x and ("%d %d %d"):format(e.x, e.y or 0, e.z) or "position unknown"
    local src = e.source and SOURCE_TEXT[e.source] or nil
    s:pair(2, {
      ("%s %s: %s%s  %s"):format(KIND_NAMES[e.kind] or e.kind, e.name, where, src and (" (" .. src .. ")") or "",
        e.status or ""),
      ("%s: %s"):format(e.name, where),
      where,
    }, MapDraw.marker(t, e) == "x" and t.down or t.accent)
    return
  end
  s:pair(2, {
    ("%d buildings on the map%s"):format(placed, unknown > 0 and (", " .. unknown .. " without position") or ""),
    ("%d on map%s"):format(placed, unknown > 0 and (", " .. unknown .. " no pos") or ""),
    ("%d mapped"):format(placed),
  }, t.muted, MapDraw.boundsText(lay.view), t.dim)
end

--- Footer: scale on the left, legend on the right (dropped when narrow).
local function drawFooter(s, lay)
  local t = s.theme
  local y = s.h
  local scale = MapDraw.scaleText(lay.view)
  local legend = MapDraw.legend(t)
  local forms = {
    function(e) return e[1] .. " " .. e[3] end,
    function(e) return e[1] .. (e[3] == "building" and " bldg" or (" " .. e[3])) end,
  }
  local chosenScale, parts = util.fit(scale, s.w - 2), nil
  for si = 1, #scale do
    for _, form in ipairs(forms) do
      local list, width = {}, 0
      for i, e in ipairs(legend) do
        list[i] = form(e)
        width = width + #list[i] + (i > 1 and 2 or 0)
      end
      if #scale[si] + 2 + width <= s.w - 2 then
        chosenScale, parts = scale[si], list
        break
      end
    end
    if parts then break end
  end
  s:text(2, y, chosenScale, t.dim)
  if parts then
    local width = 0
    for i, p in ipairs(parts) do width = width + #p + (i > 1 and 2 or 0) end
    local x = s.w - width
    for i, p in ipairs(parts) do
      s:text(x, y, p:sub(1, 1), legend[i][2])
      s:text(x + 1, y, p:sub(2), t.muted)
      x = x + #p + 2
    end
  end
end

function MapView:drawMap(s)
  local t = s.theme
  if self.onClose then
    local back = s.w >= 30 and "< Back" or "<"
    s:header("Factory map", nil, 2 + #back + 3)
    s:button("mapback", 2, 1, back)
  else
    s:header(self.title, "Map")
  end
  local list = self.map:entities()
  local unknownList = {}
  local placed = 0
  for _, e in ipairs(list) do
    if e.kind == "building" then
      if e.x then placed = placed + 1 else unknownList[#unknownList + 1] = e end
    end
  end

  local top, bottom = s:body()
  local mapX, mapW = 1, s.w
  -- Buildings without a position: a side list when wide, else one line.
  if #unknownList > 0 then
    if s.w >= SIDE_MIN_W then
      local sideW = math.min(22, math.floor(s.w / 3))
      mapW = s.w - sideW - 1
      local sx = mapW + 2
      s:text(sx, top, Screen.fit({ "No position:", "No pos:" }, sideW), t.muted)
      local rows = bottom - top
      for i, e in ipairs(unknownList) do
        local y = top + i
        if i == rows and #unknownList > rows then
          s:text(sx, y, util.truncate(("+%d more"):format(#unknownList - rows + 1), sideW), t.dim)
          break
        end
        if y > bottom then break end
        s:text(sx, y, "\7", MapDraw.statusColour(t, e.status))
        s:text(sx + 2, y, util.truncate(e.name, sideW - 2), t.fg)
        s:addHit("nopos:" .. e.id, sx, y, sideW, 1)
      end
    else
      local names = {}
      for i, e in ipairs(unknownList) do names[i] = e.name end
      s:text(2, bottom, util.truncate("No pos: " .. table.concat(names, ", "), s.w - 2), t.dim)
      bottom = bottom - 1
    end
  end

  local lay = MapDraw.draw(s, mapX, top, mapW, bottom - top + 1, list, {
    labelMax = s.w >= 60 and 16 or 12, selected = self.selected,
  })
  local anyPlaced = false
  for _, e in ipairs(list) do if e.x then anyPlaced = true end end
  if not anyPlaced and s.h >= 8 then   -- (no grid is drawn then)
    s:centerLines(math.floor((top + bottom) / 2) - 1, {
      { "No positions yet", "Buildings send theirs when GPS works,",
        "or press C on a building's computer to type it in." },
      { "No positions yet", "Set up GPS, or press", "C on a building" },
      { "No positions", "C on building" },
    }, { t.fg, t.muted, t.muted })
  end
  self:drawInfo(s, list, placed, #unknownList, lay)
  drawFooter(s, lay)
end

--- The building detail screen (and the map opened from Buildings) has its
--- own header with a back button: no tabs there.
function MapView:ownsHeader() return self.detail.open ~= nil or self.onClose ~= nil end

function MapView:draw(s)
  if self.detail.open then return self.detail:draw(s) end
  return self:drawMap(s)
end

function MapView:leave()
  self.detail.open, self.selected = nil, nil
end

function MapView:touch(id)
  if self.detail.open then return self.detail:touch(id) end
  if id == "mapback" and self.onClose then
    self.selected = nil
    self.onClose()
    return true
  end
  local nopos = type(id) == "string" and id:match("^nopos:(%d+)$")
  if nopos then
    self.detail.open = tonumber(nopos)
    return true
  end
  local kind, eid = MapDraw.parseHit(id)
  if not kind then return false end
  if kind == "building" then
    self.detail.open, self.selected = eid, nil
  elseif self.selected and self.selected.kind == kind and self.selected.id == eid then
    self.selected = nil
  else
    self.selected = { kind = kind, id = eid }
  end
  return true
end

return MapView
