-- views/pocket_order.lua
-- Pocket "Order" form: send N of one stock item to an address, using the
-- main computer's orders.place op (tracked like an action there: status,
-- sounds, ticker address reset). Opened from the Stock and Order pages.
--
--   touch: [-] [+] and presets set the count, tap an address, [Send]/[Cancel]
--   keys:  0-9 type count, Bksp delete, Left/Right or - + adjust by 1,
--          [ ] previous/next preset, * / double/halve,
--          Up/Down (PgUp/PgDn, Home/End) pick address, a-z jump to the next
--          address starting with that letter, Enter send, Tab cancel.
--   (Esc can't be used: CC:Tweaked closes the pocket screen on Esc.)

local util = require("core.util")
local List = require("ui.list")

local PRESETS = { 1, 16, 64, 256 }
local MAX_COUNT = 99999

local OrderForm = {}
OrderForm.__index = OrderForm

--- opts.item: stock item {name, displayName, count}; opts.onClose(result|nil)
--- opts.count: starting count (default 64, capped at what's in stock)
function OrderForm.new(ctx, opts)
  local item = opts.item
  local start = opts.count or 64
  if item.count and item.count > 0 then start = math.min(start, item.count) end
  local self = setmetatable({
    ctx = ctx,
    item = item,
    onClose = opts.onClose,
    count = math.max(1, start),
    fresh = true,         -- next digit replaces the count instead of appending
    list = List.new({ id = "addr" }),
    default = nil,
    loading = true,
    sending = false,
    error = nil,
  }, OrderForm)
  self:loadAddresses()
  return self
end

--- Fetch the address book (and the default) from the main computer.
function OrderForm:loadAddresses()
  local client = self.ctx.client
  if not client:supports("actions.addresses") then
    self.loading = false
    return
  end
  client:request("actions.addresses", {}, function(ok, data)
    self.loading = false
    if ok and type(data) == "table" then
      self:setAddresses(data.addresses or {}, data.default)
    else
      self.error = "Addresses: " .. tostring(data)
    end
    self.ctx.invalidate()
  end)
end

function OrderForm:setAddresses(addresses, default)
  self.default = default
  local rows, pick = {}, nil
  local seen = {}
  local function add(a)
    if type(a) ~= "string" or a == "" or seen[a] then return end
    seen[a] = true
    rows[#rows + 1] = { key = a, label = a, default = a == default }
    if a == default then pick = #rows end
  end
  add(default)              -- default first, preselected
  for _, a in ipairs(addresses) do add(a) end
  self.list:setRows(rows)
  if #rows > 0 then self.list:select(pick or 1) end
end

function OrderForm:address()
  local row = self.list:selectedRow()
  return row and row.key or nil
end

function OrderForm:setCount(n)
  self.count = math.min(MAX_COUNT, math.max(1, math.floor(n)))
end

--- Step to the next preset above (dir=1) or below (dir=-1) the count.
function OrderForm:stepPreset(dir)
  local pick
  if dir > 0 then
    for _, n in ipairs(PRESETS) do
      if n > self.count then pick = n break end
    end
    pick = pick or PRESETS[#PRESETS]
  else
    for i = #PRESETS, 1, -1 do
      if PRESETS[i] < self.count then pick = PRESETS[i] break end
    end
    pick = pick or PRESETS[1]
  end
  self:setCount(pick)
  self.fresh = true
end

--- Select the next address (after the current one, wrapping) whose name
--- starts with `letter`. Returns true if one was found.
function OrderForm:jumpTo(letter)
  local rows = self.list.rows
  local n = #rows
  if n == 0 then return false end
  letter = letter:lower()
  local start = self.list.selected or 0
  for step = 1, n do
    local i = (start + step - 1) % n + 1
    if rows[i].label:sub(1, 1):lower() == letter then
      self.list:select(i)
      return true
    end
  end
  return false
end

function OrderForm:close(result)
  if self.onClose then self.onClose(result) end
end

function OrderForm:canSend()
  return not self.sending and self:address() ~= nil and self.count >= 1
end

function OrderForm:send()
  if not self:canSend() then
    if not self:address() then self.ctx.toast("Pick an address first", "warn") end
    return
  end
  local item, address, count = self.item, self:address(), self.count
  self.sending = true
  local runs = self.ctx.runs
  local token = runs and runs:begin(item.displayName)
  self.ctx.client:request("orders.place", { item = item.name, count = count, address = address },
    function(ok, data)
      self.sending = false
      if runs then
        local good = ok and type(data) == "table"
        runs:resolve(token, good, good and data.id or nil,
          ("sending %s %s > %s"):format(util.formatCount(count), item.displayName, address),
          { sent = good and data.sent or count })
      end
      if ok and type(data) == "table" then
        self:close({ id = data.id, item = item, count = data.sent or count,
                     address = address, message = data.message })
      else
        -- stay open so the count/address can be changed and retried
        self.error = tostring(data)
        self.ctx.toast("Order failed: " .. tostring(data), "error", 6)
      end
      self.ctx.invalidate()
    end)
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------

local function paintAddress(s, row, x, y, w, selected)
  local t = s.theme
  local bg = selected and t.selectedBg or t.bg
  local fg = selected and t.selectedFg or t.fg
  s:text(x, y, util.padRight((row.default and "*" or " ") .. row.label, w), fg, bg)
end

--- Rows: item + stock / count / presets / addresses... / key hint / buttons.
function OrderForm:draw(s, top, height)
  local t = s.theme
  local item = self.item
  local y = top
  local bottom = top + height - 1

  -- item and how many are in stock
  local have = item.count and ("have " .. util.formatCount(item.count)) or ""
  s:text(1, y, util.truncate(item.displayName, s.w - #have - 1), t.accent)
  s:textRight(s.w, y, have, t.muted)
  y = y + 1

  -- count row: [-] [ count ] [+] hint
  s:button("ord:minus", 1, y, "-")
  local box = util.padLeft(tostring(self.count), 7) .. " "
  s:text(5, y, box, self.fresh and t.fg or t.bg, self.fresh and t.rowAltBg or t.fg)
  s:addHit("ord:count", 5, y, #box, 1)
  s:button("ord:plus", 5 + #box + 1, y, "+")
  local hintX = 5 + #box + 5
  s:text(hintX, y, util.truncate("0-9 \27\26", s.w - hintX + 1), t.dim)
  y = y + 1

  -- presets
  local x = 1
  for _, n in ipairs(PRESETS) do
    local label = n >= 1000 and (n / 1000 .. "k") or tostring(n)
    x = x + s:button("ord:preset:" .. n, x, y, label,
      { bg = n == self.count and t.accent or nil }) + 1
  end
  y = y + 1

  -- address list (default marked *), then a key hint and the buttons
  local hintY = bottom - 1
  s:text(1, hintY, util.truncate("\24\25 a-z address [ ] size", s.w), t.dim)
  local listH = hintY - y
  if self.loading then
    s:text(2, y, "Loading addresses...", t.muted)
  elseif #self.list.rows == 0 then
    s:text(2, y, util.truncate(self.error or "No addresses yet.", s.w - 2), t.down)
    s:text(2, y + 1, util.truncate("Add them on computer 1 (D)", s.w - 2), t.dim)
  else
    self.list:draw(s, 1, y, s.w, listH, paintAddress)
  end

  local sendLabel = self.sending and "Sending..." or ("Send " .. util.formatCount(self.count))
  s:button("ord:send", 1, bottom, sendLabel,
    { disabled = not self:canSend(), bg = t.up, fg = colors.black })
  s:button("ord:cancel", s.w - 7, bottom, "Cancel")
end

function OrderForm:status()
  local a = self:address()
  if self.sending then return "Sending order...", "warn" end
  if a then
    return util.truncate(util.formatCount(self.count) .. " " .. self.item.displayName, 17) .. " > " .. a
  end
  return "Enter=send  Tab=cancel"
end

---------------------------------------------------------------------------
-- Input
---------------------------------------------------------------------------

function OrderForm:touch(id)
  if id == "ord:minus" then self:setCount(self.count - 1); self.fresh = false
  elseif id == "ord:plus" then self:setCount(self.count + 1); self.fresh = false
  elseif id == "ord:count" then self.fresh = true
  elseif id == "ord:send" then self:send()
  elseif id == "ord:cancel" then self:close(nil)
  else
    local n = type(id) == "string" and id:match("^ord:preset:(%d+)$")
    if n then
      self:setCount(tonumber(n)); self.fresh = true
      return true
    end
    local index = self.list:touch(id)
    if index then
      self.list:select(index)
      return true
    end
    return false
  end
  return true
end

function OrderForm:char(ch)
  if ch:match("%d") then
    if self.fresh then
      self.fresh = false
      if ch ~= "0" then self:setCount(tonumber(ch)) end
    else
      self:setCount(tonumber(tostring(self.count) .. ch))
    end
  elseif ch == "+" or ch == "=" then self:setCount(self.count + 1); self.fresh = false
  elseif ch == "-" or ch == "_" then self:setCount(self.count - 1); self.fresh = false
  elseif ch == "]" then self:stepPreset(1)
  elseif ch == "[" then self:stepPreset(-1)
  elseif ch == "*" then self:setCount(self.count * 2); self.fresh = true
  elseif ch == "/" then self:setCount(math.max(1, math.floor(self.count / 2))); self.fresh = true
  elseif ch:match("%a") then self:jumpTo(ch)
  elseif ch == " " then self:send()
  end
  return true   -- the form owns all typing while open
end

function OrderForm:key(code)
  if code == keys.enter then self:send()
  elseif code == keys.tab or code == keys.delete then self:close(nil)
  elseif code == keys.backspace then
    local digits = tostring(self.count):sub(1, -2)
    self.count = tonumber(digits) or 1
    self.fresh = digits == ""
  elseif code == keys.left then self:setCount(self.count - 1); self.fresh = false
  elseif code == keys.right then self:setCount(self.count + 1); self.fresh = false
  else
    return self.list:key(code)
  end
  return true
end

function OrderForm:scroll(dir)
  self.list:scroll(dir)
end

return OrderForm
