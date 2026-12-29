-- ui/glasses_prospect.lua
-- The prospecting page on the smart glasses' own screen: which ores to look
-- out for and how much counts as rich (services/prospector.lua). Each ore
-- shows how much this chunk has and what's usual; the bottom line says where
-- the best chunk so far is.
--
-- Up/Down + Enter or tap to change a row, Backspace goes back.

local BlockFinder = require("services.block_finder")
local util = require("core.util")

local Page = {}
Page.__index = Page

Page.TIMES = { 1.5, 2, 3, 4 }

--- opts.cfg: glasses.cfg `prospect`; opts.finder: glasses.cfg `finder` (for
--- the colours); opts.prospector; opts.eye() -> the wearer's eyes or nil;
--- opts.save(); opts.back(): leave the page
function Page.new(opts)
  return setmetatable({ cfg = opts.cfg, finder = opts.finder, prospector = opts.prospector,
    eye = opts.eye, save = opts.save, back = opts.back, selected = 1, top = 1 }, Page)
end

function Page:open() self.selected, self.top = 1, 1 end

--- { { action = "on" | "times" | "marks" } | { target }, ... }
function Page:rows()
  local rows = { { action = "on" }, { action = "times" }, { action = "marks" } }
  for _, t in ipairs(self.prospector:targets(self.cfg)) do rows[#rows + 1] = { target = t } end
  return rows
end

function Page:change(index, by)
  local row, cfg = self:rows()[index], self.cfg
  if not row then return end
  self.selected = index
  if row.action == "times" then
    local at = 1
    for i, v in ipairs(Page.TIMES) do if v <= cfg.times then at = i end end
    cfg.times = Page.TIMES[(at - 1 + (by or 1)) % #Page.TIMES + 1]
  elseif row.action then cfg[row.action] = not cfg[row.action]
  else cfg.ores[row.target.key] = not cfg.ores[row.target.key] end
  self.save()
end

function Page:move(by)
  self.selected = math.max(1, math.min(#self:rows(), self.selected + by))
end

function Page:key(code, held)
  if code == keys.up then self:move(-1)
  elseif code == keys.down then self:move(1)
  elseif code == keys.enter then self:change(self.selected)
  elseif code == keys.left then self:change(self.selected, -1)
  elseif code == keys.right then self:change(self.selected, 1)
  elseif code == keys.backspace and not held then self.back() end
end

function Page:char() end

--- id: what Screen:hitTest gave for this page's rows.
function Page:touch(id)
  if id == "back" then return self.back() end
  self:change(id.index)
end

local function number(n)
  return n < 10 and ("%.1f"):format(n):gsub("%.0$", "") or tostring(math.floor(n + 0.5))
end

--- Rows 2 .. h-1; the app draws the header and the bottom line.
function Page:draw(s)
  local t, p = s.theme, self.prospector
  local eye = self.eye()
  local here = eye and p:here(eye)
  s:button("back", 1, 2, "<")
  s:text(5, 2, "Prospecting", t.fg)
  s:textRight(s.w - 5, 2, "here/usual", t.muted)

  local rows, first = self:rows(), 3
  local room = s.h - first
  self.selected = math.max(1, math.min(#rows, self.selected))
  if self.selected < self.top then self.top = self.selected end
  if self.selected >= self.top + room then self.top = self.selected - room + 1 end
  for i = self.top, math.min(#rows, self.top + room - 1) do
    local row, y = rows[i], first + i - self.top
    local bg = i == self.selected and colors.gray or t.bg
    s:fill(1, y, s.w, 1, bg)
    s:addHit({ index = i }, 1, y, s.w, 1)
    local label, value
    if row.action == "on" then label, value = "Prospecting", self.cfg.on and "on" or "off"
    elseif row.action == "times" then label, value = "Rich from", self.cfg.times .. "x usual"
    elseif row.action == "marks" then label, value = "Signs over rich chunks", self.cfg.marks and "on" or "off"
    else
      local key = row.target.key
      label, value = row.target.label, self.cfg.ores[key] and "on" or "off"
      s:text(2, y, "  ", t.fg, colors[BlockFinder.colour(self.finder, row.target).name])
      local usual = p:usual(key)
      if usual and usual > 0 then
        s:textRight(s.w - 5, y, ("%s/%s"):format(here and here.counts[key] or here and 0 or "-", number(usual)),
          t.muted, bg)
      end
    end
    s:text(row.target and 5 or 2, y, util.truncate(label, s.w - (row.target and 20 or 12)), t.fg, bg)
    s:textRight(s.w - 1, y, value, value == "off" and t.muted or t.up, bg)
  end
end

--- The bottom line: where the most of the selected ore is.
function Page:hint()
  local row = self:rows()[self.selected]
  if row and row.target then
    local best = self.prospector:best(row.target.key)
    if best then return ("Best chunk: %d at x %d, z %d"):format(best.n, best.x, best.z) end
    return "None counted yet"
  end
  local left = self.prospector:learning()
  if left > 0 then return ("Walk through %d more chunks"):format(left) end
  return "Pick an ore to see its best chunk"
end

return Page
