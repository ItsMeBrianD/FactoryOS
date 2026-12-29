-- ui/menu.lua
-- Colour, mouse + keyboard menu screens for an Advanced Computer's own
-- terminal (the main computer's management menu, views/term_menu.lua).
--
-- Every screen has a header bar (title, "< Back" button), a content area,
-- an optional row of buttons and a footer status line:
--
--   +-------------------------------------------------+
--   | FactoryOS > Buildings                   < Back  |  header (click Back)
--   |  B  Iron Works            online, 3s ago        |  rows (click / Enter)
--   |  ...                                            |
--   | W:Write installer  F:Forget                     |  buttons (optional)
--   | 2/3 buildings online        Up/Dn Enter Bksp    |  footer
--   +-------------------------------------------------+
--
--   local Menu = require("ui.menu")
--   local result = Menu.page({
--     title = "Buildings",                 -- string or function()
--     rows = function() return { ... } end, -- list or function(), re-read on every redraw
--     buttons = { { label = "Forget", key = "f", run = fn } },  -- optional
--     status = function() return "2/3 online" end,               -- optional footer text
--     refresh = 1,                          -- seconds between live redraws (default 1)
--     root = true,                          -- no Back button (the top menu)
--     scrollToEnd = true,                   -- start at the bottom (logs)
--     selected = 5,                         -- row to start on (default: the first)
--   })
--
-- A row: { text = "Status", key = "s", detail = "right-aligned text",
--          colour = colors.white, run = function(row, page) ... end,
--          heading = true (section title, not selectable) }
-- Rows with `run` are selectable. run() / a button's run() may return
-- Menu.BACK (leave this page) or Menu.EXIT (leave every page, the caller of
-- the top page gets Menu.EXIT back); anything else stays on the page.
--
-- Keys: Up/Down, PgUp/PgDn, Home/End, Enter/Space opens, Backspace or Left
-- goes back, a row's or button's key letter runs it. Mouse: click a row or
-- button, scroll wheel scrolls. A "menu_redraw" event redraws straight away
-- (os.queueEvent(Menu.REDRAW_EVENT) from services that changed something).
--
-- Dialogs (full screen, return when answered):
--   Menu.confirm({ title, text, yes = "Yes", no = "Cancel", danger = true }) -> bool
--   Menu.prompt({ title, label, default, text }) -> string, or nil if left empty
--   Menu.message({ title, text })      -- waits for any key or click
-- `text` is a string (wrapped) or a list of lines.

local util = require("core.util")

local Menu = {}

Menu.BACK = setmetatable({}, { __tostring = function() return "Menu.BACK" end })
Menu.EXIT = setmetatable({}, { __tostring = function() return "Menu.EXIT" end })
Menu.REDRAW_EVENT = "menu_redraw"
Menu.HOME = "FactoryOS"     -- first part of every header title

-- Colours, looked up when drawing (colors is a CC global).
local function C()
  return {
    bg = colors.black, fg = colors.white, muted = colors.lightGray, dim = colors.gray,
    headerBg = colors.blue, headerFg = colors.white, backBg = colors.lightBlue, backFg = colors.black,
    selBg = colors.cyan, selFg = colors.black, key = colors.yellow, heading = colors.lightBlue,
    barBg = colors.gray, barFg = colors.white, buttonBg = colors.lightGray, buttonFg = colors.black,
    danger = colors.red, ok = colors.lime,
  }
end

---------------------------------------------------------------------------
-- Drawing helpers (only ever write inside the terminal)
---------------------------------------------------------------------------

local function size()
  local w, h = term.getSize()
  return w, h
end

--- Write `text` at x, y clipped to the terminal width.
local function put(x, y, text, fg, bg)
  local w = size()
  if x > w then return end
  text = tostring(text)
  if x < 1 then text = text:sub(2 - x); x = 1 end
  text = text:sub(1, w - x + 1)
  if text == "" then return end
  if bg then term.setBackgroundColor(bg) end
  if fg then term.setTextColor(fg) end
  term.setCursorPos(x, y)
  term.write(text)
end

--- Paint row y (from x, `n` cells) with background `bg`.
local function band(y, bg, x, n)
  local w = size()
  x = x or 1
  n = n or (w - x + 1)
  if n <= 0 then return end
  put(x, y, (" "):rep(n), nil, bg)
end

--- Wrap `text` (string or list of strings) to `width`; returns lines.
function Menu.wrap(text, width)
  local out = {}
  local list = type(text) == "table" and text or { tostring(text or "") }
  width = math.max(1, width)
  for _, para in ipairs(list) do
    para = tostring(para)
    if para == "" then out[#out + 1] = "" end
    local line = ""
    for word in para:gmatch("%S+") do
      while #word > width do
        if line ~= "" then out[#out + 1] = line; line = "" end
        out[#out + 1] = word:sub(1, width)
        word = word:sub(width + 1)
      end
      if line == "" then line = word
      elseif #line + 1 + #word <= width then line = line .. " " .. word
      else out[#out + 1] = line; line = word end
    end
    if line ~= "" then out[#out + 1] = line end
  end
  return out
end

--- Header bar: title on the left, a "< Back" button on the right (unless
--- `noBack`), or `right` text. Returns the back button's x range.
local function header(title, noBack, right)
  local c = C()
  local w = size()
  band(1, c.headerBg)
  local backLabel = (not noBack) and "< Back" or nil
  local rightText = backLabel or right
  local rightW = rightText and (#rightText + 2) or 0
  local titleW = math.max(0, w - rightW - 2)
  put(2, 1, util.truncate(title, titleW), c.headerFg, c.headerBg)
  if backLabel then
    local x = w - #backLabel - 1
    put(x, 1, " " .. backLabel .. " ", c.backFg, c.backBg)
    return x, w
  elseif right and rightW > 0 and w - #right >= 2 then
    put(w - #right, 1, right, c.muted, c.headerBg)
  end
end

--- Footer: `left` text and the key hints on the right (dropped first when
--- there is no room).
local function footer(y, left, hints)
  local c = C()
  local w = size()
  band(y, c.barBg)
  left = left or ""
  local hint = hints and util.fit(hints, math.max(0, w - #left - 3)) or ""
  if #left + #hint + 3 > w then hint = "" end
  put(2, y, util.truncate(left, w - 2), c.barFg, c.barBg)
  if hint ~= "" then put(w - #hint, y, hint, c.muted, c.barBg) end
end

local function title(t)
  if type(t) == "function" then t = t() end
  t = tostring(t or "")
  if t == "" or t == Menu.HOME then return Menu.HOME end
  return Menu.HOME .. " > " .. t
end

---------------------------------------------------------------------------
-- Pages
---------------------------------------------------------------------------

local HINTS = { "Up/Dn Enter Bksp=back", "Enter Bksp", "" }
local ROOT_HINTS = { "Up/Dn Enter or letter", "Enter", "" }

local Page = {}
Page.__index = Page

local function resolve(v, self)
  if type(v) == "function" then return v(self) end
  return v
end

--- Re-read rows/buttons and lay out the screen.
function Page:layout()
  local w, h = size()
  self.w, self.h = w, h
  self.rowList = resolve(self.spec.rows, self) or {}
  self.buttonList = resolve(self.spec.buttons, self) or {}
  self.top = 2
  self.bottom = h - 1 - (#self.buttonList > 0 and 1 or 0)
  self.visible = math.max(1, self.bottom - self.top + 1)
  self.selectable = {}
  for i, row in ipairs(self.rowList) do
    if row.run and not row.heading then self.selectable[#self.selectable + 1] = i end
  end
  -- Keep the selection on a selectable row.
  if #self.selectable == 0 then
    self.sel = nil
  else
    local ok = false
    for _, i in ipairs(self.selectable) do if i == self.sel then ok = true end end
    if not ok then
      local pick = self.selectable[1]
      for _, i in ipairs(self.selectable) do
        if self.sel and i <= self.sel then pick = i end
      end
      self.sel = pick
    end
  end
  local maxScroll = math.max(0, #self.rowList - self.visible)
  if self.atEnd then self.scroll = maxScroll end
  self.scroll = math.min(math.max(0, self.scroll), maxScroll)
end

--- Scroll so the selected row is on screen.
function Page:reveal()
  if not self.sel then return end
  if self.sel - 1 < self.scroll then self.scroll = self.sel - 1 end
  if self.sel > self.scroll + self.visible then self.scroll = self.sel - self.visible end
end

function Page:drawRow(y, row, selected, width)
  local c = C()
  local bg = selected and c.selBg or c.bg
  band(y, bg, 1, width)
  if row.heading then
    put(2, y, util.truncate(row.text or "", width - 2), c.heading, bg)
    return
  end
  local x = 2
  if self.hasKeys then
    if row.key then put(x, y, row.key:upper(), selected and c.selFg or c.key, bg) end
    x = x + 3
  end
  local detail = row.detail and tostring(row.detail) or ""
  local textRoom = width - x
  if detail ~= "" then
    local room = width - x - 2 - math.min(#(row.text or ""), math.max(8, math.floor((width - x) / 2)))
    detail = util.truncate(detail, math.max(0, room))
    textRoom = width - x - (#detail > 0 and #detail + 2 or 0)
  end
  put(x, y, util.truncate(row.text or "", textRoom), selected and c.selFg or (row.colour or c.fg), bg)
  if detail ~= "" then
    put(width - #detail, y, detail, selected and c.selFg or (row.detailColour or c.muted), bg)
  end
end

function Page:draw()
  local c = C()
  self:layout()
  term.setBackgroundColor(c.bg)
  term.clear()
  self.backX1, self.backX2 = header(title(self.spec.title), self.spec.root, self.spec.headerRight
    and resolve(self.spec.headerRight, self))

  self.hasKeys = false
  for _, row in ipairs(self.rowList) do if row.key then self.hasKeys = true end end

  local scrollbar = #self.rowList > self.visible
  local width = self.w - (scrollbar and 1 or 0)
  for i = 1, self.visible do
    local index = self.scroll + i
    local row = self.rowList[index]
    if row then self:drawRow(self.top + i - 1, row, index == self.sel, width) end
  end
  if scrollbar then
    put(self.w, self.top, self.scroll > 0 and "\30" or " ", c.muted, c.bg)
    put(self.w, self.bottom, self.scroll + self.visible < #self.rowList and "\31" or " ", c.muted, c.bg)
  end

  -- Buttons
  self.buttonHits = {}
  if #self.buttonList > 0 then
    local y = self.h - 1
    band(y, c.bg)
    local x = 2
    for i, b in ipairs(self.buttonList) do
      local label = " " .. (b.key and (b.key:upper() .. ":") or "") .. b.label .. " "
      if x + #label - 1 > self.w then break end
      put(x, y, label, b.danger and c.fg or c.buttonFg, b.danger and c.danger or c.buttonBg)
      self.buttonHits[i] = { x1 = x, x2 = x + #label - 1, y = y }
      x = x + #label + 1
    end
  end

  local status = self.spec.status and resolve(self.spec.status, self)
  footer(self.h, status, self.spec.hints or (self.spec.root and ROOT_HINTS or HINTS))
  term.setCursorBlink(false)
end

-- Run a row or button. Returns Menu.BACK / Menu.EXIT / nil.
function Page:activate(item)
  if not item or not item.run then return nil end
  local result = item.run(item, self)
  self.timer = nil   -- the action may have swallowed our timer event
  return result
end

function Page:move(delta)
  if #self.selectable == 0 then
    self.atEnd = false
    self.scroll = self.scroll + delta
    return
  end
  local pos = 1
  for i, index in ipairs(self.selectable) do if index == self.sel then pos = i end end
  pos = math.min(math.max(1, pos + delta), #self.selectable)
  self.sel = self.selectable[pos]
  self:reveal()
end

function Page:byKey(ch)
  for _, row in ipairs(self.rowList) do
    if row.key and row.key:lower() == ch and row.run then return row end
  end
  for _, b in ipairs(self.buttonList) do
    if b.key and b.key:lower() == ch then return b end
  end
  for _, k in ipairs(self.spec.shortcuts or {}) do
    if k.key:lower() == ch then return k end
  end
end

--- Handle one event. Returns Menu.BACK / Menu.EXIT to leave the page.
function Page:handle(ev, a, b, c)
  if ev == "key" then
    local k = a
    if k == keys.up then self:move(-1)
    elseif k == keys.down then self:move(1)
    elseif k == keys.pageUp then self:move(-self.visible)
    elseif k == keys.pageDown then self:move(self.visible)
    elseif k == keys.home then self.atEnd = false; self:move(-#self.rowList)
    elseif k == keys["end"] then self:move(#self.rowList)
    elseif k == keys.enter or k == keys.numPadEnter or k == keys.space then
      if self.sel then return self:activate(self.rowList[self.sel]) end
    elseif k == keys.backspace or k == keys.left then
      if not self.spec.root then return Menu.BACK end
    end
  elseif ev == "char" then
    local item = self:byKey(tostring(a):lower())
    if item then
      if item.run and self.rowList then
        for i, row in ipairs(self.rowList) do if row == item then self.sel = i end end
      end
      return self:activate(item)
    end
  elseif ev == "mouse_click" then
    local x, y = b, c
    if y == 1 and self.backX1 and x >= self.backX1 and x <= self.backX2 then return Menu.BACK end
    for i, hit in ipairs(self.buttonHits or {}) do
      if y == hit.y and x >= hit.x1 and x <= hit.x2 then return self:activate(self.buttonList[i]) end
    end
    if y >= self.top and y <= self.bottom then
      local index = self.scroll + (y - self.top) + 1
      local row = self.rowList[index]
      if row and row.run and not row.heading then
        self.sel = index
        return self:activate(row)
      end
    end
  elseif ev == "mouse_scroll" then
    self.atEnd = false
    self.scroll = self.scroll + a
    if self.scroll + self.visible >= #self.rowList then self.atEnd = self.spec.scrollToEnd end
  end
  if self.spec.scrollToEnd and #self.selectable == 0 then
    self.atEnd = self.scroll + self.visible >= #self.rowList
  end
end

--- Build a page without running it (tests draw and feed events directly).
function Menu.newPage(spec)
  return setmetatable({
    spec = spec, scroll = 0, sel = spec.selected, atEnd = spec.scrollToEnd or false,
  }, Page)
end

--- Show a page until the user goes back. Returns nil, or Menu.EXIT.
function Menu.page(spec)
  local self = Menu.newPage(spec)
  local refresh = spec.refresh or 1
  if spec.selected then
    self:layout()
    self:reveal()
  end
  while true do
    self:draw()
    if not self.timer then self.timer = os.startTimer(refresh) end
    local ev, a, b, c = os.pullEvent()
    if ev == "timer" and a == self.timer then
      self.timer = nil
    elseif ev ~= "timer" then
      local result = self:handle(ev, a, b, c)
      if result == Menu.BACK then return nil end
      if result == Menu.EXIT then return Menu.EXIT end
    end
  end
end

---------------------------------------------------------------------------
-- Dialogs
---------------------------------------------------------------------------

-- Draw a dialog: header + wrapped text. Returns the next free row.
local function dialogFrame(t, text, colour)
  local c = C()
  local w = size()
  term.setBackgroundColor(c.bg)
  term.clear()
  header(title(t), true)
  local y = 3
  for _, line in ipairs(Menu.wrap(text or "", w - 4)) do
    put(3, y, line, colour or c.fg, c.bg)
    y = y + 1
  end
  return y + 1
end

--- Ask yes / no. Enter picks the highlighted button (Cancel first when
--- opts.danger), Y / N answer directly, Backspace cancels. Returns a boolean.
function Menu.confirm(opts)
  local c = C()
  local yesLabel = " " .. (opts.yes or "Yes") .. " "
  local noLabel = " " .. (opts.no or "Cancel") .. " "
  local focus = opts.danger and "no" or "yes"
  while true do
    local w, h = size()
    local y = dialogFrame(opts.title or "Confirm", opts.text, opts.danger and c.danger or nil)
    y = math.min(y, h - 2)
    local yx = 3
    local nx = yx + #yesLabel + 2
    put(yx, y, yesLabel, focus == "yes" and c.selFg or c.buttonFg,
      focus == "yes" and (opts.danger and c.danger or c.selBg) or c.buttonBg)
    put(nx, y, noLabel, focus == "no" and c.selFg or c.buttonFg, focus == "no" and c.selBg or c.buttonBg)
    footer(h, "Y yes, N no", { "Left/Right Enter", "" })
    local ev, a, b, cc = os.pullEvent()
    if ev == "char" then
      local ch = tostring(a):lower()
      if ch == "y" then return true end
      if ch == "n" then return false end
    elseif ev == "key" then
      if a == keys.left or a == keys.right or a == keys.tab then
        focus = focus == "yes" and "no" or "yes"
      elseif a == keys.enter or a == keys.numPadEnter or a == keys.space then
        return focus == "yes"
      elseif a == keys.backspace then
        return false
      end
    elseif ev == "mouse_click" and cc == y then
      if b >= yx and b < yx + #yesLabel then return true end
      if b >= nx and b < nx + #noLabel then return false end
    elseif ev == "mouse_click" and cc == 1 then
      return false
    end
  end
end

--- Ask for a line of text. Returns the text (trimmed), or nil when left
--- empty (cancel). opts.default is pre-filled.
function Menu.prompt(opts)
  local c = C()
  local w, h = size()
  local y = dialogFrame(opts.title or "Enter text", opts.text)
  footer(h, "Enter to accept, empty to cancel")
  put(3, y, (opts.label or "Value") .. ":", c.key, c.bg)
  band(y + 1, c.dim, 3, w - 4)
  term.setCursorPos(3, y + 1)
  term.setTextColor(c.fg)
  term.setBackgroundColor(c.dim)
  term.setCursorBlink(true)
  local win = window and window.create and window.create(term.current(), 3, y + 1, w - 4, 1)
  local old
  if win then
    win.setBackgroundColor(c.dim)
    win.setTextColor(c.fg)
    win.clear()
    win.setCursorPos(1, 1)
    old = term.redirect(win)
  end
  local ok, value = pcall(read, nil, nil, nil, opts.default)
  if old then term.redirect(old) end
  term.setCursorBlink(false)
  term.setBackgroundColor(c.bg)
  if not ok then error(value, 0) end
  value = (value or ""):gsub("^%s+", ""):gsub("%s+$", "")
  if value == "" then return nil end
  return value
end

---------------------------------------------------------------------------
-- Drawing helpers for other full-screen widgets (ui/picker.lua,
-- ui/recipe_grid.lua), so they look like menu pages.
---------------------------------------------------------------------------

Menu.colours = C
Menu.put = put
Menu.band = band
--- Header bar with "FactoryOS > title"; returns the Back button's x range.
function Menu.drawHeader(t, noBack, right) return header(title(t), noBack, right) end
Menu.drawFooter = footer

--- Show text until any key or click.
function Menu.message(opts)
  local c = C()
  local _, h = size()
  dialogFrame(opts.title or "", opts.text, opts.colour)
  footer(h, "Press any key")
  while true do
    local ev = os.pullEvent()
    if ev == "key" or ev == "mouse_click" then return end
  end
end

return Menu
