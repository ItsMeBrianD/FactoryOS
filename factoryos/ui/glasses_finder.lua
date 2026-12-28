-- ui/glasses_finder.lua
-- The block finder's page on the smart glasses' own screen: what to look for,
-- in which colour, how strong the glow is, how many finds get a label
-- and how far away they show (services/block_finder.lua).
--
-- Type to search, Up/Down + Enter or tap to switch a block on or off,
-- Left/Right or a tap on the coloured square for its colour. Backspace clears
-- the search, then goes back.

local BlockFinder = require("services.block_finder")
local util = require("core.util")

local Finder = {}
Finder.__index = Finder

Finder.GLOW = { 0.05, 0.1, 0.15, 0.2, 0.3, 0.4, 0.6 }
Finder.LABELS = { 0, 1, 3, 5, 10, 99 }   -- 99: every find that is drawn
Finder.DISTANCES = { 8, 16, 24, 32, 48, 64, 128, 9999 }   -- 9999: no limit

--- opts.cfg: glasses.cfg `finder`; opts.finder: BlockFinder; opts.save();
--- opts.back(): leave the page
function Finder.new(opts)
  return setmetatable({ cfg = opts.cfg, finder = opts.finder, save = opts.save, back = opts.back,
    query = "", selected = 1, top = 1 }, Finder)
end

function Finder:open()
  self.query, self.selected, self.top = "", 1, 1
end

--- { { action = "on" | "glow" | "labels" | "distance" } | { target }, ... }
function Finder:rows()
  local rows = {}
  if self.query == "" then
    rows = { { action = "on" }, { action = "glow" }, { action = "labels" }, { action = "distance" } }
  end
  for _, t in ipairs(self.finder:search(self.cfg, self.query)) do rows[#rows + 1] = { target = t } end
  return rows
end

--- The value `by` steps from `now` in `values` (ascending), wrapping around.
local function step(values, now, by)
  local at = 1
  for i, v in ipairs(values) do if v <= now + 1e-6 then at = i end end
  return values[(at - 1 + by) % #values + 1]
end

local function labelsText(n)
  if n <= 0 then return "off" end
  return n >= 99 and "all" or "closest " .. n
end

--- part: "colour" (step it by `by`) or nil (switch on / off)
function Finder:change(index, part, by)
  local row = self:rows()[index]
  if not row then return end
  self.selected = index
  if row.action == "glow" then self.cfg.opacity = step(Finder.GLOW, self.cfg.opacity, by or 1)
  elseif row.action == "labels" then self.cfg.labels = step(Finder.LABELS, self.cfg.labels, by or 1)
  elseif row.action == "distance" then self.cfg.distance = step(Finder.DISTANCES, self.cfg.distance, by or 1)
  elseif row.action == "on" then self.cfg.on = not self.cfg.on
  elseif part == "colour" then BlockFinder.stepColour(self.cfg, row.target, by or 1)
  else BlockFinder.toggle(self.cfg, row.target) end
  self.save()
end

function Finder:move(by)
  self.selected = math.max(1, math.min(#self:rows(), self.selected + by))
end

--- held: the key repeats because it is held down.
function Finder:key(code, held)
  if code == keys.up then self:move(-1)
  elseif code == keys.down then self:move(1)
  elseif code == keys.enter then self:change(self.selected)
  elseif code == keys.left then self:change(self.selected, "colour", -1)
  elseif code == keys.right then self:change(self.selected, "colour", 1)
  elseif code == keys.backspace then
    if self.query == "" then
      if not held then self.back() end   -- holding it to clear the search stops there
      return
    end
    self.query = self.query:sub(1, -2)
    self.selected, self.top = 1, 1
  end
end

function Finder:char(ch)
  self.query = self.query .. ch
  self.selected, self.top = 1, 1
end

--- id: what Screen:hitTest gave for this page's rows.
function Finder:touch(id)
  if id == "back" then return self.back() end
  self:change(id.index, id.part)
end

--- Rows 2 .. h-1; the app draws the header and the bottom line.
function Finder:draw(s)
  local t = s.theme
  s:button("back", 1, 2, "<")
  if self.query == "" then s:text(5, 2, "Type to search any block", t.muted)
  else s:text(5, 2, util.truncate("Search: " .. self.query, s.w - 6) .. "_", t.fg) end

  local rows, first = self:rows(), 3
  local room = s.h - first
  self.selected = math.max(1, math.min(#rows, self.selected))
  if self.selected < self.top then self.top = self.selected end
  if self.selected >= self.top + room then self.top = self.selected - room + 1 end
  if #rows == 0 then s:text(2, first, "Nothing by that name yet", t.muted) end
  for i = self.top, math.min(#rows, self.top + room - 1) do
    local row, y = rows[i], first + i - self.top
    local bg = i == self.selected and colors.gray or t.bg
    s:fill(1, y, s.w, 1, bg)
    s:addHit({ index = i }, 1, y, s.w, 1)
    local label, value
    if row.action == "on" then label, value = "Block finder", self.cfg.on and "on" or "off"
    elseif row.action == "glow" then
      label, value = "Glow strength", ("%d%%"):format(math.floor(self.cfg.opacity * 100 + 0.5))
    elseif row.action == "labels" then label, value = "Labels", labelsText(self.cfg.labels)
    elseif row.action == "distance" then
      label, value = "Distance", self.cfg.distance >= 9999 and "no limit" or self.cfg.distance .. " blocks"
    else
      label, value = row.target.label, self.cfg.targets[row.target.key] and "on" or "off"
      s:text(2, y, "  ", t.fg, colors[BlockFinder.colour(self.cfg, row.target).name])
      s:addHit({ index = i, part = "colour" }, 1, y, 4, 1)
    end
    s:text(row.target and 5 or 2, y, util.truncate(label, s.w - 10), t.fg, bg)
    s:textRight(s.w - 1, y, value, value == "off" and t.muted or t.up, bg)
  end
end

function Finder:hint() return "Enter: on/off  Left/Right: color" end

return Finder
