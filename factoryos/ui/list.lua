-- ui/list.lua
-- A scrollable, selectable list for small screens (pocket computers).
-- Owns selection + scroll state; the caller supplies rows and a row painter.
--
--   local list = List.new({ id = "stock" })
--   list:setRows(rows)               -- rows with `header = true` can't be selected
--   list:draw(s, x, y, w, h, function(s, row, x, y, w, selected) ... end)
--   list:key(keyCode)                -- arrows / page / home / end -> true if handled
--   list:touch(hitId)                -- "<id>:row:<n>" from draw -> row index or nil
--   list:scroll(dir)                 -- mouse wheel

local List = {}
List.__index = List

function List.new(opts)
  opts = opts or {}
  return setmetatable({
    id = opts.id or "list",
    rows = {},
    selected = nil,   -- index into rows
    top = 1,          -- first visible row
    height = 1,       -- visible rows, from the last draw
  }, List)
end

local function selectable(row) return row and not row.header end

--- Replace the rows, keeping the selection on the same key when possible.
-- Rows may carry `key` for that purpose.
function List:setRows(rows)
  local keepKey = self.selected and self.rows[self.selected] and self.rows[self.selected].key
  self.rows = rows
  self.selected = nil
  if keepKey ~= nil then
    for i, row in ipairs(rows) do
      if row.key == keepKey then self.selected = i break end
    end
  end
  self:clamp()
end

function List:selectedRow()
  return self.selected and self.rows[self.selected] or nil
end

function List:clamp()
  local maxTop = math.max(1, #self.rows - self.height + 1)
  self.top = math.min(math.max(1, self.top), maxTop)
end

function List:ensureVisible()
  if not self.selected then return end
  if self.selected < self.top then
    self.top = self.selected
  elseif self.selected > self.top + self.height - 1 then
    self.top = self.selected - self.height + 1
  end
  -- keep a group header visible above the first item
  if self.top > 1 and self.top == self.selected and self.rows[self.top - 1].header then
    self.top = self.top - 1
  end
  self:clamp()
end

--- Move the selection by `delta` selectable rows (clamped to the ends).
function List:move(delta)
  if #self.rows == 0 then return end
  local i = self.selected
  if not i then
    i = delta > 0 and 0 or #self.rows + 1
    if delta > 0 then delta = 1 else delta = -1 end
    local step = delta
    repeat i = i + step until i < 1 or i > #self.rows or selectable(self.rows[i])
    if i >= 1 and i <= #self.rows then self.selected = i end
    self:ensureVisible()
    return
  end
  local step = delta > 0 and 1 or -1
  local remaining = math.abs(delta)
  local last = i
  while remaining > 0 do
    i = i + step
    if i < 1 or i > #self.rows then break end
    if selectable(self.rows[i]) then
      last = i
      remaining = remaining - 1
    end
  end
  self.selected = last
  self:ensureVisible()
end

function List:select(index)
  if selectable(self.rows[index]) then
    self.selected = index
    self:ensureVisible()
    return true
  end
  return false
end

function List:scroll(dir)
  self.top = self.top + dir
  self:clamp()
end

function List:page(dir)
  local h = math.max(1, self.height - 1)
  if self.selected then
    self:move(dir * h)
  else
    self:scroll(dir * h)
  end
end

--- Handle navigation keys. Returns true when the key was used.
function List:key(code)
  if code == keys.up then self:move(-1)
  elseif code == keys.down then self:move(1)
  elseif code == keys.pageUp then self:page(-1)
  elseif code == keys.pageDown then self:page(1)
  elseif code == keys.home then
    self.selected = nil; self.top = 1; self:move(1)
  elseif code == keys["end"] then
    self.selected = nil; self:move(-1)
  else
    return false
  end
  return true
end

--- Index of the row behind a hit id produced by draw(), or nil.
function List:touch(hitId)
  if type(hitId) ~= "string" then return nil end
  local n = hitId:match("^" .. self.id .. ":row:(%d+)$")
  return n and tonumber(n) or nil
end

function List:canScrollUp() return self.top > 1 end
function List:canScrollDown() return self.top + self.height - 1 < #self.rows end

--- Draw visible rows. paint(s, row, x, y, w, selected, index) draws one row.
function List:draw(s, x, y, w, h, paint)
  self.height = math.max(1, h)
  self:clamp()
  for i = 0, h - 1 do
    local index = self.top + i
    local row = self.rows[index]
    if not row then break end
    paint(s, row, x, y + i, w, index == self.selected, index)
    if selectable(row) then
      s:addHit(self.id .. ":row:" .. index, x, y + i, w, 1)
    end
  end
end

return List
