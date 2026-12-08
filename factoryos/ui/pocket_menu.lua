-- ui/pocket_menu.lua
-- The pocket remote's full-screen page menu (opened from the header's "="
-- button or page name, M or Tab). One row per page from ui/pocket_pages.lua
-- ("!" = needs attention, "<" = the page you are on), then Refresh / Help /
-- Quit.
--   touch: tap a row, "x" closes
--   keys:  Up/Down + Enter, 1-9 jump to a page, M / Tab / Backspace / q close
--
--   local menu = Menu.new({ pages = function() return specs end,
--     current = function() return id end, attention = function(id) end,
--     onPick = function(id) end, onAction = function(name) end })

local util = require("core.util")
local auth = require("core.auth")
local List = require("ui.list")

local Menu = {}
Menu.__index = Menu

Menu.ACTIONS = {
  { id = "refresh", label = "Refresh all" },
  { id = "help", label = "Keys + help" },
  { id = "quit", label = "Quit remote" },
}

function Menu.new(opts)
  return setmetatable({
    opts = opts,
    open = false,
    list = List.new({ id = "menu" }),
  }, Menu)
end

function Menu:rebuild()
  local rows, pick = {}, nil
  local current = self.opts.current()
  for i, spec in ipairs(self.opts.pages()) do
    rows[#rows + 1] = { key = spec.id, page = spec, n = i }
    if spec.id == current then pick = #rows end
  end
  rows[#rows + 1] = { header = true }
  for _, a in ipairs(Menu.ACTIONS) do
    rows[#rows + 1] = { key = "a:" .. a.id, action = a.id, label = a.label }
  end
  self.list.selected = nil
  self.list:setRows(rows)
  if pick then self.list:select(pick) end
end

function Menu:show()
  self.open = true
  self.list.top = 1
  self:rebuild()
end

function Menu:close() self.open = false end

function Menu:activate(row)
  if not row then return end
  self:close()
  if row.page then
    self.opts.onPick(row.page.id)
  elseif row.action then
    self.opts.onAction(row.action)
  end
end

function Menu:draw(s)
  local t = s.theme
  s:fill(1, 1, s.w, 1, t.headerBg)
  -- The factory's name (core/auth.lua) when paired.
  s:text(2, 1, util.truncate(auth.name() or "Menu", s.w - 6), t.headerFg, t.headerBg)
  s:text(s.w - 2, 1, " x ", t.headerFg, t.headerBg)
  s:addHit("menu:close", s.w - 3, 1, 4, 1)
  local current = self.opts.current()
  self.list:draw(s, 1, 2, s.w, s.h - 1, function(s2, row, x, y, w, selected)
    if row.header then
      s2:text(x, y, ("\140"):rep(w), t.dim, t.bg)
      return
    end
    local bg = selected and t.selectedBg or t.bg
    local fg = selected and t.selectedFg or t.fg
    s2:fill(x, y, w, 1, bg)
    if row.page then
      local here = row.page.id == current
      local num = row.n <= 9 and tostring(row.n) or " "
      s2:text(x + 1, y, num, selected and fg or t.dim, bg)
      s2:text(x + 3, y, util.truncate(row.page.label, w - 7), here and not selected and t.accent or fg, bg)
      if self.opts.attention(row.page.id) then s2:text(x + w - 3, y, "!", selected and fg or t.warn, bg) end
      if here then s2:text(x + w - 1, y, "\17", selected and fg or t.accent, bg) end
    else
      s2:text(x + 3, y, util.truncate(row.label, w - 4), selected and fg or t.muted, bg)
    end
  end)
end

function Menu:touch(id)
  if id == "menu:close" then self:close() return true end
  local index = self.list:touch(id)
  if index then self:activate(self.list.rows[index]) end
  return true
end

function Menu:key(code)
  if code == keys.enter then
    self:activate(self.list:selectedRow())
  elseif code == keys.tab or code == keys.backspace then
    self:close()
  else
    self.list:key(code)
  end
  return true
end

function Menu:char(ch)
  local n = tonumber(ch)
  if n and n >= 1 then
    for _, row in ipairs(self.list.rows) do
      if row.page and row.n == n then self:activate(row) return true end
    end
  elseif ch == "m" or ch == "M" or ch == "q" or ch == "Q" then
    self:close()
  end
  return true
end

function Menu:scroll(dir) self.list:scroll(dir) end

return Menu
