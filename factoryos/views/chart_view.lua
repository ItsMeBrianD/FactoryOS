-- views/chart_view.lua
-- One item's stock history: count, production rate, and an area chart with
-- range buttons (2h / 1d / 1w / 30d). Opened by touching an item in the grid.

local util = require("core.util")
local chart = require("ui.chart")
local Screen = require("ui.screen")

local ChartView = {}
ChartView.__index = ChartView

local LABEL_WIDTH, LABEL_WIDTH_NARROW = 7, 5   -- y-axis labels ("12.3k" fits in 5)

--- opts.stock, opts.history, opts.onClose, opts.range (default "2h"),
--- opts.fromZero (default true), opts.onScaleChange(fromZero)
function ChartView.new(opts)
  return setmetatable({
    stock = opts.stock,
    history = opts.history,
    onClose = opts.onClose,
    onScaleChange = opts.onScaleChange,
    fromZero = opts.fromZero ~= false,
    range = opts.range or "2h",
    key = nil,
  }, ChartView)
end

function ChartView:open(key)
  self.key = key
end

--- Rate text alternatives, longest first.
local function formatRate(perHour)
  if not perHour then return { "rate: collecting...", "collecting", "..." } end
  local sign = perHour > 0 and "+" or (perHour < 0 and "-" or "")
  return { sign .. util.formatCount(math.abs(perHour)) .. "/h" }
end

function ChartView:itemName()
  local item = self.stock.byKey[self.key]
  if item then return item.displayName end
  return util.prettyName((self.key or ""):gsub("#.*$", ""))
end

function ChartView:drawHeader(s)
  local t = s.theme
  s:header(self:itemName(), nil, 5)   -- after the " < " back button
  s:button("back", 1, 1, "<")

  local item = self.stock.byKey[self.key]
  local count = item and item.count or 0
  local rate = self.history:rate(self.key)
  local rateColour = t.muted
  if rate and rate > 0 then rateColour = t.up elseif rate and rate < 0 then rateColour = t.down end

  count = util.formatCount(count)
  s:pair(2, { count .. " in stock", count }, t.accent, formatRate(rate), rateColour)
end

-- Value axis: from 0 (true size of the stock) or zoomed to fit (shows small changes).
local SCALE_LABELS = {
  [true] = { "Scale: From 0", "From 0", "0.." },
  [false] = { "Scale: Fit", "Fit" },
}

function ChartView:drawRanges(s)
  local y = s.h
  local selectedOpts = { fg = s.theme.buttonFg, bg = s.theme.accent }
  local tiers = self.history.tiers
  local labels = SCALE_LABELS[self.fromZero]

  -- One button per range when they fit next to the scale button; otherwise
  -- a single button showing the range that steps to the next one.
  local rangesW = 0
  for _, tier in ipairs(tiers) do rangesW = rangesW + #tier.name + 3 end
  local scaleLabel = Screen.fit(labels, s.w)
  local all = 1 + rangesW + #labels[#labels] + 2 <= s.w - 1
  if all then
    for _, label in ipairs(labels) do
      if 1 + rangesW + #label + 2 <= s.w - 1 then scaleLabel = label; break end
    end
    local x = 2
    for _, tier in ipairs(tiers) do
      x = x + s:button("range:" .. tier.name, x, y, tier.name,
        tier.name == self.range and selectedOpts or nil) + 1
    end
  else
    local rangeW = #self.range + 2
    for _, label in ipairs(labels) do
      scaleLabel = label
      if 1 + rangeW + 1 + #label + 2 <= s.w - 1 then break end
    end
    s:button("range:next", 2, y, self.range, selectedOpts)
  end
  s:button("scale", s.w - #scaleLabel - 2, y, scaleLabel)
end

function ChartView:draw(s)
  local t = s.theme
  self:drawHeader(s)

  local tier = self.history:tier(self.range)
  local times, values = self.history:series(self.key, self.range)

  -- Rows: chart from the body top, a time axis line, then the range buttons.
  local top = s:body()
  local bottom = s.h - 2
  local labelW = s.w >= 30 and LABEL_WIDTH or LABEL_WIDTH_NARROW
  local cx, cw = labelW + 2, s.w - labelW - 2
  local ch = bottom - top + 1

  if #times < 2 then
    local step = util.formatAge(tier.step)
    s:textCenter(math.floor((top + bottom) / 2), { "Collecting history...", "Collecting..." }, t.muted)
    s:textCenter(math.floor((top + bottom) / 2) + 1,
      { ("one sample every %s"):format(step), ("1 sample / %s"):format(step) }, t.dim)
  else
    local now = os.epoch("utc") / 1000
    local lo, hi = chart.draw(s, cx, top, cw, ch, {
      times = times, values = values,
      from = now - tier.span, to = now, step = tier.step,
      colour = t.accent,
      fromZero = self.fromZero,
    })
    -- k/M labels keep big counts short; a middle label helps read the scale.
    s:text(1, top, util.padLeft(util.formatCount(hi), labelW), t.muted)
    if ch >= 5 then
      s:text(1, math.floor((top + bottom) / 2),
        util.padLeft(util.formatCount((lo + hi) / 2), labelW), t.dim)
    end
    s:text(1, bottom, util.padLeft(util.formatCount(lo), labelW), t.muted)
    s:text(cx, bottom + 1, "-" .. self.range, t.dim)
    s:textRight(s.w, bottom + 1, "now", t.dim)
  end

  self:drawRanges(s)
end

--- Draws its own header (back button + item name): main shows no tabs.
function ChartView:ownsHeader() return true end

function ChartView:touch(id)
  if id == "back" then
    if self.onClose then self.onClose() end
    return true
  end
  if id == "scale" then
    self.fromZero = not self.fromZero
    if self.onScaleChange then self.onScaleChange(self.fromZero) end
    return true
  end
  local range = type(id) == "string" and id:match("^range:(.+)$")
  if range == "next" then
    -- Narrow monitors: one button that steps through the ranges.
    local tiers = self.history.tiers
    for i, tier in ipairs(tiers) do
      if tier.name == self.range then
        self.range = tiers[i % #tiers + 1].name
        return true
      end
    end
    self.range = tiers[1].name
    return true
  end
  if range then
    self.range = range
    return true
  end
  return false
end

return ChartView
