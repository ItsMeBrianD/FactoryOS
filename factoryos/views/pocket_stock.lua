-- views/pocket_stock.lua
-- Pocket "Stock" page: searchable, sortable stock list. Tap an item, tap
-- it again (or Enter / o) to order it (views/pocket_order.lua).
-- With opts.quickOrder (the "Order" page) one tap opens the order form.

local util = require("core.util")
local List = require("ui.list")
local OrderForm = require("views.pocket_order")

local TREND_UP, TREND_DOWN = "\30", "\31"

--- 1234567 -> "1,234,567"
local function thousands(n)
  local s = tostring(math.floor(tonumber(n) or 0))
  local sign, digits = s:match("^(-?)(%d+)$")
  if not digits then return s end
  return sign .. digits:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
end

local StockTab = {}
StockTab.__index = StockTab

StockTab.title = "Stock"

--- ctx: shared pocket context (see apps/pocket.lua)
--- opts.quickOrder: one tap (or Enter) on an item opens the order form
function StockTab.new(ctx, opts)
  opts = opts or {}
  local self = setmetatable({
    ctx = ctx,
    quickOrder = opts.quickOrder or false,
    items = List.new({ id = opts.quickOrder and "oq" or "stock" }),
    query = "",
    searching = false,
    sort = ctx.cfg.sort or "count",
    filteredFor = nil,   -- data table the rows were built from
    form = nil,          -- OrderForm while ordering
  }, StockTab)
  self.list = self.items   -- active list (footer arrows / wheel use it)
  return self
end

local SORTS = {
  count = function(a, b)
    if a.count ~= b.count then return a.count > b.count end
    return a.displayName < b.displayName
  end,
  name = function(a, b) return a.displayName:lower() < b.displayName:lower() end,
}

--- Rebuild rows from the latest stock payload + current search/sort.
function StockTab:rebuild()
  local data = self.ctx.data.stock
  local rows = {}
  local q = self.query:lower()
  for _, item in ipairs(data and data.items or {}) do
    if q == "" or item.displayName:lower():find(q, 1, true)
        or item.name:lower():find(q, 1, true) then
      rows[#rows + 1] = item
    end
  end
  table.sort(rows, SORTS[self.sort] or SORTS.count)
  self.items:setRows(rows)
  self.filteredFor = data
end

function StockTab:onData()
  self:rebuild()
end

function StockTab:setSort(mode)
  self.sort = mode
  self.ctx.cfg.sort = mode
  self.ctx.saveConfig()
  self:rebuild()
end

---------------------------------------------------------------------------
-- Ordering
---------------------------------------------------------------------------

function StockTab:canOrder()
  return self.ctx.client:supports("orders.place")
end

--- Open the order form for the selected item.
function StockTab:openOrder()
  local item = self.items:selectedRow()
  if not item then return false end
  if not self:canOrder() then
    self.ctx.toast("Main computer can't take orders", "warn")
    return true
  end
  self.searching = false
  self.form = OrderForm.new(self.ctx, {
    item = item,
    count = self.ctx.cfg.orderCount,
    onClose = function(result) self:closeOrder(result) end,
  })
  self.list = self.form.list
  return true
end

function StockTab:closeOrder(result)
  if result then
    self.ctx.cfg.orderCount = self.form and self.form.count or self.ctx.cfg.orderCount
    self.ctx.saveConfig()
    local label = util.formatCount(result.count) .. " " .. result.item.displayName
    -- the send bar follows it from here (views/pocket_runs.lua)
    self.ctx.toast("Sending " .. label .. " > " .. result.address, "warn", 3, true)
  end
  self.form = nil
  self.list = self.items
  self.ctx.invalidate()
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------

local function paintRow(s, item, x, y, w, selected, index)
  local t = s.theme
  local bg, fg
  if selected then
    bg, fg = t.selectedBg, t.selectedFg
  elseif index % 2 == 0 then
    bg, fg = t.rowAltBg, t.rowAltFg
  else
    bg, fg = t.bg, t.fg
  end
  local countW = 6
  local nameW = w - countW - 3
  local trend, trendFg = " ", fg
  if (item.delta or 0) > 0 then trend, trendFg = TREND_UP, t.up
  elseif (item.delta or 0) < 0 then trend, trendFg = TREND_DOWN, t.down end
  s:text(x, y, util.padRight(item.displayName, nameW) .. " ", fg, bg)
  if selected then
    -- the whole selected row is the tap target; this just says what it does
    s:text(x + w - 7, y, " Order ", t.buttonFg, t.up)
    return
  end
  s:text(x + nameW + 1, y, util.padLeft(util.formatCount(item.count), countW),
    t.accent, bg)
  s:text(x + nameW + 1 + countW, y, " " .. trend, trendFg, bg)
end

function StockTab:drawToolbar(s, y)
  local t = s.theme
  local sortLabel = self.sort == "name" and "A-Z" or "Qty"
  local sortW = #sortLabel + 2
  local fieldW = s.w - sortW - 1

  local label
  if self.query ~= "" or self.searching then
    label = "/" .. self.query
  elseif self.quickOrder then
    label = "/ find, tap to order"
  elseif self.items.selected then
    label = "Enter=order /=find"   -- key hint while an item is selected
  else
    label = "/ search"
  end
  if self.searching then
    -- show the end of long queries, plus a cursor block
    label = util.truncate(label:sub(-(fieldW - 2)), fieldW - 2) .. "_"
  end
  local fieldBg = self.searching and t.fg or t.rowAltBg
  local fieldFg = self.searching and t.bg or ((self.query ~= "") and t.fg or t.muted)
  s:text(1, y, util.padRight(" " .. label, fieldW), fieldFg, fieldBg)
  s:addHit("stock:search", 1, y, fieldW, 1)
  s:button("stock:sort", s.w - sortW + 1, y, sortLabel)
end

function StockTab:draw(s, top, height)
  if self.form then return self.form:draw(s, top, height) end
  local data = self.ctx.data.stock
  if data ~= self.filteredFor then self:rebuild() end

  self:drawToolbar(s, top)
  local listTop, listH = top + 1, height - 1

  if not data then
    local msg = self.ctx.client.state == "online" and "Loading stock..." or "Waiting for main computer"
    s:textCenter(listTop + math.floor(listH / 2), util.truncate(msg, s.w), s.theme.muted)
    return
  end
  if #self.items.rows == 0 then
    local msg = self.query ~= "" and ("No match for \"" .. self.query .. "\"") or
      (data.error and ("Error: " .. data.error) or "Network is empty")
    s:textCenter(listTop + math.floor(listH / 2), util.truncate(msg, s.w), s.theme.muted)
    return
  end
  self.items:draw(s, 1, listTop, s.w, listH, paintRow)
end

--- Status line text + colour.
function StockTab:status()
  if self.form then return self.form:status() end
  local item = self.items:selectedRow()
  if item then
    local delta = item.delta or 0
    local d = delta ~= 0 and ((delta > 0 and " +" or " ") .. util.formatCount(delta)) or ""
    return util.truncate(item.displayName, 14) .. " " .. thousands(item.count) .. d
  end
  if self.searching then return "Type to filter, Enter=pick" end
  if self.quickOrder and self.ctx.data.stock then return "Tap an item to order it" end
  local data = self.ctx.data.stock
  if not data then return nil end
  local shown = #self.items.rows
  local text = self.query ~= "" and (shown .. " match") or (data.kinds .. " types")
  text = text .. "  " .. util.formatCount(data.total)
  if data.updatedAt then
    text = text .. "  " .. util.formatAge((os.epoch("utc") - data.updatedAt) / 1000)
  end
  return text, data.error and "warn" or nil
end

function StockTab:pageInfo()
  return self.items
end

---------------------------------------------------------------------------
-- Input
---------------------------------------------------------------------------

function StockTab:touch(id)
  if self.form then return self.form:touch(id) end
  if id == "stock:search" then
    self.searching = not self.searching
    return true
  elseif id == "stock:sort" then
    self:setSort(self.sort == "count" and "name" or "count")
    return true
  end
  local index = self.items:touch(id)
  if index then
    if self.items.selected == index or self.quickOrder then
      self.items:select(index)
      self:openOrder()               -- tap again to order
    else
      self.items:select(index)
    end
    self.searching = false
    return true
  end
  return false
end

--- True while typing into the search box (app routes all chars here).
function StockTab:capturesText()
  return self.searching or self.form ~= nil
end

function StockTab:char(ch)
  if self.form then return self.form:char(ch) end
  if self.searching then
    self.query = self.query .. ch
    self.items.selected, self.items.top = nil, 1
    self:rebuild()
    return true
  end
  if ch == "/" or ch == "f" then
    self.searching = true
    return true
  elseif ch == "o" then
    return self:openOrder()
  elseif ch == "s" then
    self:setSort(self.sort == "count" and "name" or "count")
    return true
  elseif ch == "c" or ch == "x" then
    self.query = ""
    self:rebuild()
    return true
  end
  return false
end

--- Backspace / q: leave the order form, else clear the search, else the
--- selection. False when there was nothing to leave.
function StockTab:back()
  if self.form then self:closeOrder(nil) return true end
  if self.query ~= "" then
    self.query = ""
    self:rebuild()
    return true
  end
  if self.items.selected then self.items.selected = nil return true end
  return false
end

function StockTab:key(code)
  if self.form then return self.form:key(code) end
  if self.searching then
    if code == keys.backspace then
      self.query = self.query:sub(1, -2)
      self:rebuild()
      return true
    elseif code == keys.enter or code == keys.tab or code == keys.down then
      -- leave the search box on the first match, so a second Enter orders it
      self.searching = false
      if code ~= keys.tab and not self.items.selected then self.items:move(1) end
      return true
    end
    return false
  end
  if code == keys.backspace and self.query ~= "" then
    self.query = ""
    self:rebuild()
    return true
  end
  if code == keys.enter then
    if self.items.selected then self:openOrder() else self.items:move(1) end
    return true
  end
  return self.items:key(code)
end

return StockTab
