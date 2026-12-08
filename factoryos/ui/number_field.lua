-- ui/number_field.lua
-- Full-screen number dialog for the main computer's terminal, in the style
-- of ui/menu.lua: replaces the one-line "type a number" prompts.
--
--   +-------------------------------------------------+
--   | FactoryOS > Crafts per run              < Back  |
--   |                                                 |
--   |  Crafts (1-256)                                 |
--   |                                                 |
--   |  [-16] [ - ]        12         [ + ] [+16]      |  click to step
--   |                                                 |
--   |  1 to 256                                       |
--   |                                                 |
--   |  [ OK ]  [ Cancel ]                             |
--   | Type digits, scroll or +/-     Enter OK  Bksp   |
--   +-------------------------------------------------+
--
--   local NumberField = require("ui.number_field")
--   NumberField.ask({ title = "Crafts per run", label = "Crafts", value = 4,
--     min = 1, max = 256, step = 1, bigStep = 16, help = "0 = off" })
--     -> number (clamped to min..max), or nil when cancelled
--
-- Typing digits replaces the shown value (then appends), Backspace deletes a
-- digit (on an empty value it cancels), Up/Down and the scroll wheel step by
-- `step`, PgUp/PgDn by `bigStep`, + / - keys step too, Enter or OK accepts.

local Menu = require("ui.menu")

local NumberField = {}
NumberField.__index = NumberField

function NumberField.new(opts)
  local self = setmetatable({ opts = opts, step = opts.step or 1, bigStep = opts.bigStep }, NumberField)
  self.text = tostring(math.floor(tonumber(opts.value) or opts.min or 0))
  self.fresh = true   -- the first digit typed replaces the value
  return self
end

function NumberField:clamp(n)
  if self.opts.min and n < self.opts.min then n = self.opts.min end
  if self.opts.max and n > self.opts.max then n = self.opts.max end
  return n
end

--- Current value (nil while the text is empty or just "-").
function NumberField:value()
  local n = tonumber(self.text)
  return n and self:clamp(math.floor(n)) or nil
end

function NumberField:add(delta)
  local n = tonumber(self.text) or self.opts.min or 0
  self.text = tostring(self:clamp(math.floor(n) + delta))
  self.fresh = false
end

local function range(opts)
  if opts.min and opts.max then return ("%d to %d"):format(opts.min, opts.max) end
  if opts.min then return ("%d or more"):format(opts.min) end
  if opts.max then return ("up to %d"):format(opts.max) end
  return nil
end

function NumberField:buttons()
  local out = {}
  if self.bigStep then out[#out + 1] = { id = "-big", label = "-" .. self.bigStep, delta = -self.bigStep } end
  out[#out + 1] = { id = "-", label = " - ", delta = -self.step }
  out[#out + 1] = { id = "value" }
  out[#out + 1] = { id = "+", label = " + ", delta = self.step }
  if self.bigStep then out[#out + 1] = { id = "+big", label = "+" .. self.bigStep, delta = self.bigStep } end
  return out
end

function NumberField:draw()
  local c = Menu.colours()
  local w, h = term.getSize()
  self.w, self.h = w, h
  term.setBackgroundColor(c.bg)
  term.clear()
  self.backX1, self.backX2 = Menu.drawHeader(self.opts.title or "Number")
  local compact = h < 15
  local y = compact and 2 or 3
  Menu.put(3, y, self.opts.label or "Value", c.key, c.bg)

  -- stepper row: [-16] [ - ]   value   [ + ] [+16]
  self.stepY = y + (compact and 2 or 2)
  self.hits = {}
  local row = self:buttons()
  local x = 3
  local valueW = math.max(6, w - 4 - 2 * (#row - 1))
  for _, b in ipairs(row) do
    if b.label then valueW = valueW - #b.label - 1 end
  end
  valueW = math.max(4, math.min(valueW, 12))
  for _, b in ipairs(row) do
    if b.id == "value" then
      local shown = self.text ~= "" and self.text or " "
      local pad = math.max(0, valueW - #shown)
      local left = math.floor(pad / 2)
      Menu.band(self.stepY, c.dim, x, valueW)
      Menu.put(x + left, self.stepY, shown:sub(1, valueW), c.fg, c.dim)
      x = x + valueW + 1
    else
      Menu.put(x, self.stepY, b.label, c.buttonFg, c.buttonBg)
      self.hits[#self.hits + 1] = { id = b.id, delta = b.delta, x1 = x, x2 = x + #b.label - 1, y = self.stepY }
      x = x + #b.label + 1
    end
  end

  local info = {}
  local r = range(self.opts)
  if r then info[#info + 1] = r end
  if self.opts.help then info[#info + 1] = self.opts.help end
  if #info > 0 then
    Menu.put(3, self.stepY + (compact and 1 or 2), table.concat(info, "   "):sub(1, w - 4), c.muted, c.bg)
  end

  self.okY = math.min(h - 1, self.stepY + (compact and 3 or 4))
  local okLabel, cancelLabel = " OK ", " Cancel "
  Menu.put(3, self.okY, okLabel, c.buttonFg, c.ok)
  Menu.put(3 + #okLabel + 1, self.okY, cancelLabel, c.buttonFg, c.buttonBg)
  self.hits[#self.hits + 1] = { id = "ok", x1 = 3, x2 = 2 + #okLabel, y = self.okY }
  self.hits[#self.hits + 1] = { id = "cancel", x1 = 4 + #okLabel, x2 = 3 + #okLabel + #cancelLabel, y = self.okY }

  Menu.drawFooter(h, "Type digits, scroll or +/-", { "Enter OK  Bksp", "Enter", "" })
  term.setCursorBlink(false)
end

--- One event. Returns done, value (nil value = cancelled).
function NumberField:handle(ev, a, b, c)
  if ev == "char" then
    if a:match("%d") then
      if self.fresh or self.text == "0" then self.text = "" end
      self.fresh = false
      if #self.text < 9 then self.text = self.text .. a end
    elseif a == "-" and self.fresh and self.opts.min and self.opts.min < 0 then
      self.text, self.fresh = "-", false
    elseif a == "+" or a == "=" then self:add(self.step)
    elseif a == "-" then self:add(-self.step)
    end
  elseif ev == "key" then
    if a == keys.enter or a == keys.numPadEnter then
      local v = self:value()
      if v then return true, v end
    elseif a == keys.backspace then
      if self.text == "" then return true, nil end
      self.text = self.text:sub(1, -2)
      self.fresh = false
    elseif a == keys.up then self:add(self.step)
    elseif a == keys.down then self:add(-self.step)
    elseif a == keys.pageUp then self:add(self.bigStep or self.step * 10)
    elseif a == keys.pageDown then self:add(-(self.bigStep or self.step * 10))
    end
  elseif ev == "mouse_scroll" then
    -- wheel up (-1) raises the number
    self:add(-a * self.step)
  elseif ev == "mouse_click" then
    local x, y = b, c
    if y == 1 and self.backX1 and x >= self.backX1 and x <= self.backX2 then return true, nil end
    for _, hit in ipairs(self.hits or {}) do
      if y == hit.y and x >= hit.x1 and x <= hit.x2 then
        if hit.id == "ok" then
          local v = self:value()
          if v then return true, v end
        elseif hit.id == "cancel" then
          return true, nil
        else
          self:add(hit.delta)
        end
      end
    end
  end
  return false
end

--- Show the dialog; returns the number or nil (cancelled).
function NumberField.ask(opts)
  local self = NumberField.new(opts)
  while true do
    self:draw()
    local done, value = self:handle(os.pullEvent())
    if done then return value end
  end
end

return NumberField
