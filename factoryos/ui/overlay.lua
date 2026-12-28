-- ui/overlay.lua
-- Draws on the smart glasses' Overlay Module. Callers describe the whole
-- picture every time; only the differences are sent to the game:
--
--   local canvas = Overlay.new(module)
--   canvas:draw({
--     { key = "title", type = "Text", props = { gui = true, x = 4, y = 4, content = "hi" } },
--   })
--
-- key: the same thing between draws. type: "Text", "Rectangle", "Box" ... (the
-- module's create<type>). props: the object's fields; an item must always
-- set the same fields.

local Overlay = {}
Overlay.__index = Overlay

-- Rotations jump instead of gliding: the mod always glides upwards through
-- 360, so turning back by one degree would spin the object around.
local NO_GLIDE = { "setRotXLerpSteps", "setRotYLerpSteps", "setRotZLerpSteps" }

function Overlay.new(module)
  local self = setmetatable({ module = module, objects = {}, drawnAt = nil }, Overlay)
  self:reset()
  return self
end

--- Forget everything and wipe the module.
function Overlay:reset()
  self.objects = {}
  pcall(self.module.clear)
end

--- The mod wipes the module when the glasses are taken off. True when that
--- happened since the last draw (given a moment for new objects to appear).
function Overlay:lost()
  if not next(self.objects) or not self.drawnAt or os.clock() - self.drawnAt < 0.2 then return false end
  local ok, n = pcall(self.module.getObjectsCount)
  return ok and n == 0
end

local function setter(field) return "set" .. field:sub(1, 1):upper() .. field:sub(2) end

function Overlay:create(item)
  local obj = self.module["create" .. item.type](item.props)
  -- Before 0.8.2 the mod ignored `gui` and had other coordinates.
  if not obj.setGui then error("Advanced Peripherals is too old: 0.8.2a or newer needed", 0) end
  for _, name in ipairs(NO_GLIDE) do
    if obj[name] then obj[name](0) end
  end
  local props = {}
  for k, v in pairs(item.props) do props[k] = v end
  self.objects[item.key] = { type = item.type, obj = obj, props = props }
end

function Overlay:remove(key)
  local have = self.objects[key]
  self.objects[key] = nil
  self.module.removeObject(have.obj.getId())
end

function Overlay:draw(items)
  if self:lost() then self:reset() end
  local wanted = {}
  for _, item in ipairs(items) do
    wanted[item.key] = true
    local have = self.objects[item.key]
    if have and have.type ~= item.type then
      self:remove(item.key)
      have = nil
    end
    if not have then
      self:create(item)
      self.drawnAt = os.clock()
    else
      for field, value in pairs(item.props) do
        if have.props[field] ~= value then
          have.obj[setter(field)](value)
          have.props[field] = value
        end
      end
    end
  end
  local gone = {}
  for key in pairs(self.objects) do
    if not wanted[key] then gone[#gone + 1] = key end
  end
  for _, key in ipairs(gone) do self:remove(key) end
end

return Overlay
