-- ui/glasses_settings.lua
-- The smart glasses' own screen: what the overlay shows, one setting per
-- row. Tap a row (or Up/Down + Enter) to change it; changes show at once.

local hud = require("ui.hud")

local Settings = {}
Settings.__index = Settings

local SIZES = { 0.5, 0.75, 1, 1.25, 1.5, 2 }

-- key in glasses.cfg, label, values to step through (nil = on / off)
Settings.ROWS = {
  { key = "finder", label = "Block finder", page = "finder" },   -- ui/glasses_finder.lua
  { key = "prospect", label = "Prospecting", page = "prospect" },   -- ui/glasses_prospect.lua
  { key = "show", label = "Show overlay" },
  { key = "corner", label = "Corner display", values = hud.CORNERS },
  { key = "status", label = "  Status line" },
  { key = "problems", label = "  Problems" },
  { key = "lowStock", label = "  Low stock" },
  { key = "orders", label = "  Orders" },
  { key = "miners", label = "  Miner nearby" },
  { key = "background", label = "  Dark background" },
  { key = "textSize", label = "  Text size", values = SIZES },
  { key = "markers", label = "Trouble markers" },
  { key = "markWarnings", label = "  Warnings too" },
  { key = "beams", label = "  Light beams" },
  { key = "markerSize", label = "  Marker size", values = SIZES },
  { key = "dimension", label = "  Factory is in" },
}

--- opts.cfg, opts.save(), opts.dimension() -> the wearer's dimension or nil;
--- opts.open(page): a row that opens another page
function Settings.new(opts)
  return setmetatable({ cfg = opts.cfg, save = opts.save, dimension = opts.dimension, open = opts.open,
    selected = 1, top = 1 }, Settings)
end

function Settings:valueText(row)
  local v = self.cfg[row.key]
  if row.page then return (v.on and "on" or "off") .. " >" end
  if row.key == "dimension" then return (tostring(v):gsub("^minecraft:", "")) end
  if type(v) == "boolean" then return v and "on" or "off" end
  return tostring(v)
end

function Settings:change(index)
  local row = Settings.ROWS[index]
  if not row then return end
  self.selected = index
  if row.page then return self.open(row.page) end
  local cfg = self.cfg
  if row.key == "dimension" then
    -- Stand in the factory and tap: this is the place.
    cfg.dimension = self.dimension() or cfg.dimension
  elseif row.values then
    local at = 0
    for i, v in ipairs(row.values) do if v == cfg[row.key] then at = i end end
    cfg[row.key] = row.values[at % #row.values + 1]
  else
    cfg[row.key] = not cfg[row.key]
  end
  self.save()
end

function Settings:move(by)
  self.selected = math.max(1, math.min(#Settings.ROWS, self.selected + by))
end

--- Rows 2 .. h-1; the app draws the header and the bottom line.
function Settings:draw(s)
  local t = s.theme
  local room = s.h - 2
  if self.selected < self.top then self.top = self.selected end
  if self.selected >= self.top + room then self.top = self.selected - room + 1 end
  for i = self.top, math.min(#Settings.ROWS, self.top + room - 1) do
    local row, y = Settings.ROWS[i], i - self.top + 2
    local bg = i == self.selected and colors.gray or t.bg
    local value = self:valueText(row)
    s:fill(1, y, s.w, 1, bg)
    s:text(2, y, row.label, t.fg, bg)
    s:textRight(s.w - 1, y, value, value:find("^off") and t.muted or t.up, bg)
    s:addHit(i, 1, y, s.w, 1)
  end
end

return Settings
