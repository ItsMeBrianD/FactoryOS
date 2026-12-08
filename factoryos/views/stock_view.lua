-- views/stock_view.lua
-- Full-screen stock overview: header, multi-column item grid, pager footer.
--
-- A view owns its own UI state (page, sort) and exposes:
--   view:draw(screen)
--   view:touch(id)  -> true if it handled the touch (caller should redraw)

local util = require("core.util")

local StockView = {}
StockView.__index = StockView

local MIN_COL_WIDTH = 24   -- name + count + trend arrow
local COUNT_WIDTH = 6
local TREND_UP, TREND_DOWN = "\30", "\31"  -- CC font: up / down triangles

--- opts.stock: services.stock instance; opts.sort: "count" | "name"
function StockView.new(opts)
  return setmetatable({
    stock = opts.stock,
    sort = opts.sort or "count",
    page = 1,
    title = opts.title or "FactoryOS",
    onSortChange = opts.onSortChange,
    onOpenItem = opts.onOpenItem,   -- function(key): touch an item for its chart
  }, StockView)
end

---------------------------------------------------------------------------
-- Layout
---------------------------------------------------------------------------

local function layout(screen)
  local cols = math.max(1, math.floor((screen.w + 1) / (MIN_COL_WIDTH + 1)))
  local colWidth = math.floor((screen.w - (cols - 1)) / cols)
  local top, bottom = screen:body()             -- grid rows (inclusive)
  local rows = math.max(1, bottom - top + 1)
  return {
    cols = cols, colWidth = colWidth,
    top = top, rows = rows,
    perPage = cols * rows,
  }
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------

function StockView:drawHeader(s)
  local t = s.theme
  s:header(self.title, "Stock")

  local stock = self.stock
  local kinds, total = stock:totals()
  total = util.formatCount(total)
  local summary = {
    ("%d item types   %s items"):format(kinds, total),
    ("%d types  %s items"):format(kinds, total),
    ("%d types %s"):format(kinds, total),
    ("%d / %s"):format(kinds, total),
  }

  local status
  if stock.updatedAt then
    local age = util.formatAge((os.epoch("utc") - stock.updatedAt) / 1000)
    status = stock.error and { "stale: updated " .. age .. " ago", "stale " .. age }
      or { "updated " .. age .. " ago", age .. " ago" }
  end
  -- A stale count matters more than the totals on a narrow monitor.
  s:pair(2, summary, t.muted, status, stock.error and t.down or t.dim, nil,
    { keep = stock.error and "right" or nil })
end

function StockView:drawCell(s, item, x, y, width, alt)
  local t = s.theme
  local bg = alt and t.rowAltBg or t.bg
  local fg = alt and t.rowAltFg or t.fg

  local count = util.formatCount(item.count)
  local trend, trendColour = " ", fg
  if item.delta and item.delta > 0 then
    trend, trendColour = TREND_UP, t.up
  elseif item.delta and item.delta < 0 then
    trend, trendColour = TREND_DOWN, t.down
  end

  -- " " name " " count(6, right-aligned) " " trend
  local nameWidth = math.max(0, width - COUNT_WIDTH - 4)
  s:text(x, y, " " .. util.padRight(item.displayName, nameWidth) .. " ", fg, bg)
  s:text(x + 2 + nameWidth, y, util.padLeft(count, COUNT_WIDTH), t.accent, bg)
  s:text(x + 2 + nameWidth + COUNT_WIDTH, y, " " .. trend, trendColour, bg)
  if self.onOpenItem then s:addHit("item:" .. item.key, x, y, width, 1) end
end

function StockView:drawGrid(s, items, lay)
  local first = (self.page - 1) * lay.perPage
  for col = 0, lay.cols - 1 do
    local x = 1 + col * (lay.colWidth + 1)
    for row = 0, lay.rows - 1 do
      local y = lay.top + row
      local item = items[first + col * lay.rows + row + 1]
      if item then
        self:drawCell(s, item, x, y, lay.colWidth, row % 2 == 1)
      end
    end
  end
end

local SORT_LABELS = {
  name = { "Sort: Name", "Name", "A-Z" },
  count = { "Sort: Count", "Count", "Cnt" },
}

function StockView:drawFooter(s, pages)
  s:fill(1, s.h, s.w, 1, s.theme.bg)
  s:pager({
    prev = "prev", next = "next", page = self.page, pages = pages,
    right = { id = "sort", labels = SORT_LABELS[self.sort] or SORT_LABELS.count },
  })
end

function StockView:drawMessage(s, title, detail)
  local t = s.theme
  local mid = math.floor(s.h / 2)
  s:fill(1, mid - 1, s.w, 3, t.errorBg)
  s:textCenter(mid - 1, util.truncate(title, s.w - 2), t.errorFg, t.errorBg)
  if detail then
    s:textCenter(mid + 1, util.truncate(detail, s.w - 2), t.errorFg, t.errorBg)
  end
end

function StockView:draw(s)
  self:drawHeader(s)

  local stock = self.stock
  if not stock.updatedAt then
    if stock.error then
      self:drawMessage(s, stock.error, s.w >= 40
        and "Attach a Stock Ticker (adjacent or via wired modem)" or "Attach a Stock Ticker")
    else
      s:textCenter(math.floor(s.h / 2), "Loading stock...", s.theme.muted)
    end
    return
  end

  local items = stock:sorted(self.sort)
  local lay = layout(s)
  local pages = math.max(1, math.ceil(#items / lay.perPage))
  self.page = math.min(math.max(1, self.page), pages)
  self.pages = pages

  if #items == 0 then
    s:textCenter(math.floor(s.h / 2), "Network is empty", s.theme.muted)
  else
    self:drawGrid(s, items, lay)
  end
  self:drawFooter(s, pages)
end

---------------------------------------------------------------------------
-- Input
---------------------------------------------------------------------------

function StockView:touch(id)
  if id == "prev" then
    self.page = math.max(1, self.page - 1)
  elseif id == "next" then
    self.page = math.min(self.pages or 1, self.page + 1)
  elseif id == "sort" then
    self.sort = (self.sort == "count") and "name" or "count"
    self.page = 1
    if self.onSortChange then self.onSortChange(self.sort) end
  elseif type(id) == "string" and id:sub(1, 5) == "item:" and self.onOpenItem then
    self.onOpenItem(id:sub(6))
  else
    return false
  end
  return true
end

return StockView
