-- ui/picker.lua
-- Full-screen pick-from-a-list dialog for the main computer's terminal, in
-- the style of ui/menu.lua: type to filter, mouse or arrows to choose.
--
--   +-------------------------------------------------+
--   | FactoryOS > Pick item for slot 5        < Back  |  click Back = cancel
--   | Search: iron_                                   |  typing filters
--   |   (empty slot)                                  |  optional "clear" row
--   |   Iron Ingot                              1.2k  |  click / Enter picks
--   |   Use "iron" as an item id                      |  optional custom row
--   |   ...                                           |
--   | 12 of 340 match            Enter pick  Bksp     |
--   +-------------------------------------------------+
--
--   local Picker = require("ui.picker")
--   Picker.choose({
--     title = "Pick an address",
--     entries = { { value = "crusher", text = "crusher", detail = "default" }, ... },
--     current = "crusher",            -- starts selected (optional)
--     custom = { label = 'Use "%s"', normalise = fn }, -- typed text as a value (optional)
--     clear = "(empty slot)",         -- a row that returns false (optional)
--     search = true,                  -- false hides the search line (short lists)
--   }) -> value | false (clear row) | nil (cancelled)
--
--   Picker.item({ stock = stock, title = ..., current = id, clear = "(empty)" })
--   Picker.address(actionsService, { title = ..., current = "crusher" })
--
-- Keys: type to filter, Backspace deletes (on an empty search it cancels),
-- Up/Down/PgUp/PgDn/Home/End move, Enter picks. Mouse: click a row, scroll
-- wheel scrolls, click "< Back" cancels. (CC's Esc closes the terminal GUI,
-- so it never reaches programs: Backspace and Back are the cancels.)

local util = require("core.util")
local Menu = require("ui.menu")

local Picker = {}
Picker.__index = Picker

--- Entries whose text, value or search text contain every word of `query`
--- (case-insensitive). Pure; used by the dialog and the tests.
function Picker.filter(entries, query)
  local words = {}
  for word in tostring(query or ""):lower():gmatch("%S+") do words[#words + 1] = word end
  if #words == 0 then return entries end
  local out = {}
  for _, e in ipairs(entries) do
    local hay = (tostring(e.text or "") .. " " .. tostring(e.value or "") .. " " .. tostring(e.search or "")):lower()
    local all = true
    for _, word in ipairs(words) do
      if not hay:find(word, 1, true) then all = false; break end
    end
    if all then out[#out + 1] = e end
  end
  return out
end

function Picker.new(opts)
  local self = setmetatable({ opts = opts, query = "", sel = 1, scroll = 0 }, Picker)
  self:rebuild()
  if opts.current ~= nil then
    for i, row in ipairs(self.rows) do
      if row.value == opts.current and not row.special then self.sel = i end
    end
  end
  return self
end

--- Rows shown now: the clear row, a custom row for the typed text, matches.
function Picker:rebuild()
  local opts = self.opts
  local rows = {}
  if opts.clear and self.query == "" then
    rows[#rows + 1] = { special = "clear", text = opts.clear, value = false }
  end
  self.matches = Picker.filter(opts.entries or {}, self.query)
  for _, e in ipairs(self.matches) do rows[#rows + 1] = e end
  -- the typed text as a value comes after the matches, so Enter on a
  -- search picks the first match
  local typed = self.query:gsub("^%s+", ""):gsub("%s+$", "")
  if opts.custom and typed ~= "" then
    local value = opts.custom.normalise and opts.custom.normalise(typed) or typed
    local exists = false
    for _, e in ipairs(opts.entries or {}) do if e.value == value then exists = true end end
    if not exists then
      rows[#rows + 1] = { special = "custom", value = value,
        text = (opts.custom.label or 'Use "%s"'):format(value) }
    end
  end
  self.rows = rows
  self.sel = math.min(math.max(1, self.sel), math.max(1, #rows))
end

function Picker:layout()
  local w, h = term.getSize()
  self.w, self.h = w, h
  self.top = self.opts.search == false and 2 or 3
  self.bottom = h - 1
  self.visible = math.max(1, self.bottom - self.top + 1)
  local maxScroll = math.max(0, #self.rows - self.visible)
  if self.sel - 1 < self.scroll then self.scroll = self.sel - 1 end
  if self.sel > self.scroll + self.visible then self.scroll = self.sel - self.visible end
  self.scroll = math.min(math.max(0, self.scroll), maxScroll)
end

function Picker:draw()
  local c = Menu.colours()
  self:layout()
  term.setBackgroundColor(c.bg)
  term.clear()
  self.backX1, self.backX2 = Menu.drawHeader(self.opts.title or "Pick")
  if self.opts.search ~= false then
    Menu.put(2, 2, "Search: ", c.key, c.bg)
    Menu.put(10, 2, util.truncate(self.query, self.w - 11) .. "_", c.fg, c.bg)
  end

  local scrollbar = #self.rows > self.visible
  local width = self.w - (scrollbar and 1 or 0)
  for i = 1, self.visible do
    local index = self.scroll + i
    local row = self.rows[index]
    if not row then break end
    local y = self.top + i - 1
    local selected = index == self.sel
    local bg = selected and c.selBg or c.bg
    Menu.band(y, bg, 1, width)
    local detail = row.detail and tostring(row.detail) or ""
    local room = width - 3
    if detail ~= "" then
      detail = util.truncate(detail, math.max(0, math.floor(room / 2)))
      room = room - #detail - 1
    end
    local fg = selected and c.selFg or (row.special and c.key or c.fg)
    Menu.put(3, y, util.truncate(row.text or tostring(row.value), room), fg, bg)
    if detail ~= "" then Menu.put(width - #detail, y, detail, selected and c.selFg or c.muted, bg) end
  end
  if #self.rows == 0 then
    Menu.put(3, self.top, self.query ~= "" and "No match" or "Nothing to pick", c.muted, c.bg)
  end
  if scrollbar then
    Menu.put(self.w, self.top, self.scroll > 0 and "\30" or " ", c.muted, c.bg)
    Menu.put(self.w, self.bottom, self.scroll + self.visible < #self.rows and "\31" or " ", c.muted, c.bg)
  end

  local total = #(self.opts.entries or {})
  local status = self.query ~= "" and ("%d of %d match"):format(#self.matches, total) or (total .. " to pick from")
  Menu.drawFooter(self.h, status, { "Type to filter  Enter pick  Bksp", "Enter Bksp", "" })
  term.setCursorBlink(false)
end

function Picker:move(delta)
  self.sel = math.min(math.max(1, self.sel + delta), math.max(1, #self.rows))
end

function Picker:pick(index)
  local row = self.rows[index]
  if not row then return false end
  return true, row.value
end

--- One event. Returns done, value (value nil = cancelled).
function Picker:handle(ev, a, b, c)
  if ev == "char" then
    if self.opts.search ~= false then
      self.query = self.query .. a
      self.sel, self.scroll = 1, 0
      self:rebuild()
    end
  elseif ev == "key" then
    if a == keys.backspace then
      if self.query == "" or self.opts.search == false then return true, nil end
      self.query = self.query:sub(1, -2)
      self.sel, self.scroll = 1, 0
      self:rebuild()
    elseif a == keys.up then self:move(-1)
    elseif a == keys.down then self:move(1)
    elseif a == keys.pageUp then self:move(-(self.visible or 1))
    elseif a == keys.pageDown then self:move(self.visible or 1)
    elseif a == keys.home then self:move(-#self.rows)
    elseif a == keys["end"] then self:move(#self.rows)
    elseif a == keys.enter or a == keys.numPadEnter then
      local done, value = self:pick(self.sel)
      if done then return true, value end
    end
  elseif ev == "mouse_click" then
    local x, y = b, c
    if y == 1 and self.backX1 and x >= self.backX1 and x <= self.backX2 then return true, nil end
    if self.top and y >= self.top and y <= self.bottom then
      local index = self.scroll + (y - self.top) + 1
      if self.rows[index] then
        self.sel = index
        return self:pick(index)
      end
    end
  elseif ev == "mouse_scroll" then
    self.scroll = math.max(0, self.scroll + a)
    -- keep the selection on screen so Enter picks something visible
    local visible = self.visible or 1
    if self.sel <= self.scroll then self.sel = math.min(#self.rows, self.scroll + 1) end
    if self.sel > self.scroll + visible then self.sel = self.scroll + visible end
  end
  return false
end

--- Show the dialog until something is picked or it is cancelled.
function Picker.choose(opts)
  local self = Picker.new(opts)
  while true do
    self:draw()
    local done, value = self:handle(os.pullEvent())
    if done then return value end
  end
end

---------------------------------------------------------------------------
-- Ready-made pickers
---------------------------------------------------------------------------

--- "cobblestone" -> "minecraft:cobblestone"
function Picker.itemId(text)
  text = tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", ""):lower()
  if text ~= "" and not text:find(":", 1, true) then text = "minecraft:" .. text end
  return text
end

--- Entries for every item in network stock (counts summed), by name.
function Picker.itemEntries(stock, current)
  local totals, out = {}, {}
  for _, it in ipairs(stock and stock.items or {}) do
    if it.name then totals[it.name] = (totals[it.name] or 0) + (tonumber(it.count) or 0) end
  end
  if current and current ~= "" and not totals[current] then
    out[#out + 1] = { value = current, text = util.prettyName(current), detail = "not in stock",
      search = current }
  end
  local names = {}
  for name in pairs(totals) do names[#names + 1] = name end
  table.sort(names, function(x, y) return util.prettyName(x) < util.prettyName(y) end)
  for _, name in ipairs(names) do
    out[#out + 1] = { value = name, text = util.prettyName(name),
      detail = util.formatCount(totals[name]), search = name }
  end
  return out
end

--- Pick an item from network stock, or type any id.
--- opts: stock, title, current, clear (label of an "empty" row, returns false).
function Picker.item(opts)
  return Picker.choose({
    title = opts.title or "Pick an item",
    entries = Picker.itemEntries(opts.stock, opts.current),
    current = opts.current,
    clear = opts.clear,
    custom = { label = 'Use "%s" as the item id', normalise = Picker.itemId },
  })
end

--- Pick an address from the actions address book, or type a new one.
function Picker.address(svc, opts)
  opts = opts or {}
  local def = svc.defaultAddress and svc:defaultAddress()
  local entries = {}
  for _, a in ipairs(svc:addresses()) do
    entries[#entries + 1] = { value = a, text = a, detail = a == def and "default" or nil }
  end
  return Picker.choose({
    title = opts.title or "Pick an address",
    entries = entries,
    current = opts.current,
    clear = opts.clear,
    custom = { label = 'New address "%s"' },
  })
end

return Picker
