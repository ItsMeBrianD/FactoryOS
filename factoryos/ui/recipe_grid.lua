-- ui/recipe_grid.lua
-- Mouse-first 3x3 crafting grid editor for craft actions (services/craft.lua),
-- on the main computer's terminal:
--
--   +-------------------------------------------------+
--   | FactoryOS > Recipe                      < Back  |
--   | 1             | 2             | 3              |  each slot is a box:
--   |  Oak Planks   |  Oak Planks   |  Oak Planks    |  click = pick item
--   | 4 ...                                           |  right-click = clear
--   | Per craft: 4 Cobblestone, 3 Oak Planks, ...     |
--   | [F:Fill] [C:Clear] [Done] [Cancel]              |
--   | 1-9 pick  X# clear  Enter done        Bksp      |
--   +-------------------------------------------------+
--
--   RecipeGrid.edit(recipe, { stock = stock, title = "Recipe" })
--     -> 9-slot recipe (item id or false), or nil when cancelled
--
-- Keys: 1-9 pick that slot's item (ui/picker.lua), X then 1-9 clears it,
-- arrows move the highlight, Space picks the highlighted slot, Delete clears
-- it, F fills every slot with one item, C clears all, Enter = Done,
-- Backspace = Cancel.

local util = require("core.util")
local Menu = require("ui.menu")
local Picker = require("ui.picker")
local Craft = require("services.craft")

local RecipeGrid = {}
RecipeGrid.__index = RecipeGrid

--- opts.stock: services.stock (picker list); opts.pick(slot, current) can
--- replace the item picker (tests); returns an id, false (empty) or nil.
function RecipeGrid.new(recipe, opts)
  opts = opts or {}
  local self = setmetatable({
    recipe = Craft.normaliseRecipe(recipe),
    opts = opts,
    focus = 1,
    clearing = false,   -- X pressed, waiting for a slot number
  }, RecipeGrid)
  return self
end

function RecipeGrid:pickFor(slot)
  local current = self.recipe[slot] or nil
  if self.opts.pick then return self.opts.pick(slot, current) end
  return Picker.item({ stock = self.opts.stock, current = current, clear = "(empty slot)",
    title = ("Item for slot %d"):format(slot) })
end

--- Open the picker for `slot` and store the answer (nil = unchanged).
function RecipeGrid:editSlot(slot)
  self.focus = slot
  local value = self:pickFor(slot)
  if value ~= nil then self.recipe[slot] = (value ~= "" and value) or false end
end

function RecipeGrid:fill()
  local value
  if self.opts.pick then
    value = self.opts.pick(0, nil)
  else
    value = Picker.item({ stock = self.opts.stock, title = "Fill every slot with" })
  end
  if value then
    for i = 1, Craft.SLOTS do self.recipe[i] = value end
  end
end

function RecipeGrid:clearAll()
  self.recipe = Craft.normaliseRecipe({})
end

function RecipeGrid:layout()
  local w, h = term.getSize()
  self.w, self.h = w, h
  -- rows: 1 header, grid, 1 summary, 1 buttons, 1 footer (+ spacing when room)
  local gridRows = h - 5
  local cellH = math.max(1, math.min(3, math.floor((gridRows + 1) / 3) - 1))
  local cellW = math.max(5, math.floor((w - 2 - 2) / 3))
  self.cellW, self.cellH = cellW, cellH
  self.cells = {}
  local gap = cellH > 1 and 1 or 0
  for i = 1, Craft.SLOTS do
    local col, row = (i - 1) % 3, math.floor((i - 1) / 3)
    local x = 2 + col * (cellW + 1)
    local y = 3 + row * (cellH + gap)
    self.cells[i] = { x1 = x, y1 = y, x2 = x + cellW - 1, y2 = y + cellH - 1 }
  end
  self.summaryY = self.cells[9].y2 + 2
  if self.summaryY > h - 2 then self.summaryY = h - 2 end
  self.buttonY = h - 1
end

function RecipeGrid:buttons()
  return {
    { id = "fill", label = "F:Fill" },
    { id = "clear", label = "C:Clear" },
    { id = "done", label = "Done" },
    { id = "cancel", label = "Cancel" },
  }
end

function RecipeGrid:draw()
  local c = Menu.colours()
  self:layout()
  term.setBackgroundColor(c.bg)
  term.clear()
  self.backX1, self.backX2 = Menu.drawHeader(self.opts.title or "Recipe")

  for i, cell in ipairs(self.cells) do
    local id = self.recipe[i]
    local focused = i == self.focus
    local bg = focused and c.selBg or (id and c.dim or c.barBg)
    local fg = focused and c.selFg or c.fg
    for y = cell.y1, cell.y2 do Menu.band(y, bg, cell.x1, self.cellW) end
    local name = id and util.prettyName(id) or "empty"
    local mid = cell.y1 + math.floor((self.cellH - 1) / 2)
    if self.cellH >= 3 then
      Menu.put(cell.x1, cell.y1, tostring(i), focused and c.selFg or c.key, bg)
      Menu.put(cell.x1 + 1, mid, util.truncate(name, self.cellW - 2), id and fg or c.muted, bg)
    else
      Menu.put(cell.x1, mid, tostring(i), focused and c.selFg or c.key, bg)
      Menu.put(cell.x1 + 2, mid, util.truncate(name, self.cellW - 2), id and fg or c.muted, bg)
    end
  end

  local per = {}
  for _, ing in ipairs(Craft.ingredients(self.recipe, 1)) do
    per[#per + 1] = ing.count .. " " .. util.prettyName(ing.name)
  end
  local summary = #per > 0 and ("Per craft: " .. table.concat(per, ", ")) or "Empty recipe: pick at least one item"
  Menu.put(2, self.summaryY, util.truncate(summary, self.w - 2), c.muted, c.bg)

  self.buttonHits = {}
  local x = 2
  for _, b in ipairs(self:buttons()) do
    local label = " " .. b.label .. " "
    if x + #label - 1 > self.w then break end
    Menu.put(x, self.buttonY, label, c.buttonFg, b.id == "done" and c.ok or c.buttonBg)
    self.buttonHits[#self.buttonHits + 1] = { id = b.id, x1 = x, x2 = x + #label - 1 }
    x = x + #label + 1
  end

  local status = self.clearing and "Clear which slot? 1-9" or "Click a slot to pick, right-click clears"
  Menu.drawFooter(self.h, status, { "1-9 pick X# clear Enter done", "Enter done", "" })
  term.setCursorBlink(false)
end

--- Slot under (x, y), or nil.
function RecipeGrid:slotAt(x, y)
  for i, cell in ipairs(self.cells or {}) do
    if x >= cell.x1 and x <= cell.x2 and y >= cell.y1 and y <= cell.y2 then return i end
  end
end

function RecipeGrid:button(id)
  if id == "fill" then self:fill()
  elseif id == "clear" then self:clearAll()
  elseif id == "done" then return true, self.recipe
  elseif id == "cancel" then return true, nil
  end
  return false
end

--- One event. Returns done, recipe (nil recipe = cancelled).
function RecipeGrid:handle(ev, a, b, c)
  if ev == "char" then
    local ch = tostring(a):lower()
    local n = tonumber(ch)
    if self.clearing then
      self.clearing = false
      if n and n >= 1 and n <= 9 then self.recipe[n] = false; self.focus = n end
    elseif n and n >= 1 and n <= 9 then self:editSlot(n)
    elseif ch == "x" then self.clearing = true
    elseif ch == "f" then self:fill()
    elseif ch == "c" then self:clearAll()
    elseif ch == " " then self:editSlot(self.focus)
    end
  elseif ev == "key" then
    if a == keys.enter or a == keys.numPadEnter then return true, self.recipe
    elseif a == keys.backspace then return true, nil
    elseif a == keys.delete then self.recipe[self.focus] = false
    elseif a == keys.left and (self.focus - 1) % 3 > 0 then self.focus = self.focus - 1
    elseif a == keys.right and (self.focus - 1) % 3 < 2 then self.focus = self.focus + 1
    elseif a == keys.up and self.focus > 3 then self.focus = self.focus - 3
    elseif a == keys.down and self.focus < 7 then self.focus = self.focus + 3
    end
  elseif ev == "mouse_click" then
    local button, x, y = a, b, c
    if y == 1 and self.backX1 and x >= self.backX1 and x <= self.backX2 then return true, nil end
    if y == self.buttonY then
      for _, hit in ipairs(self.buttonHits or {}) do
        if x >= hit.x1 and x <= hit.x2 then return self:button(hit.id) end
      end
    end
    local slot = self:slotAt(x, y)
    if slot then
      self.clearing = false
      if button == 2 then
        self.recipe[slot] = false
        self.focus = slot
      else
        self:editSlot(slot)
      end
    end
  end
  return false
end

--- Show the grid until Done (returns the recipe) or Cancel (returns nil).
function RecipeGrid.edit(recipe, opts)
  local self = RecipeGrid.new(recipe, opts)
  while true do
    self:draw()
    local done, result = self:handle(os.pullEvent())
    if done then return result end
  end
end

return RecipeGrid
