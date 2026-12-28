-- adapters/glasses.lua
-- Advanced Peripherals smart glasses (0.8.2a or newer), seen from the
-- computer inside them: the modules, who wears them and the game window.
--
-- Everything that waits for the server (smartglasses.isEquipped / getOwner)
-- is in glasses.wearer(). CC drops other events while such a call waits, so
-- only call it from its own coroutine (see apps/glasses.lua). The overlay
-- functions answer at once and are safe anywhere.

local glasses = {}

glasses.SIDE = "back"   -- the module peripheral is always on the back
glasses.OVERLAY = "advancedperipherals:overlay"
glasses.HOTKEY = "advancedperipherals:hotkey"

--- Are we running on smart glasses?
function glasses.present()
  return smartglasses ~= nil
end

local function module(id)
  local ok, m = pcall(peripheral.call, glasses.SIDE, "getModule", id)
  return ok and type(m) == "table" and m or nil
end

--- The Overlay Module's functions, or nil when it isn't installed.
function glasses.overlay() return module(glasses.OVERLAY) end

--- A Geo Scanner installed in the glasses, or nil.
function glasses.scanner()
  for _, name in ipairs(peripheral.getNames()) do
    if peripheral.hasType(name, "geo_scanner") then
      local p = peripheral.wrap(name)
      if p and p.scanBlocks then return p end
    end
  end
  return nil
end

function glasses.hasHotkey()
  local ok, has = pcall(peripheral.call, glasses.SIDE, "hasModule", glasses.HOTKEY)
  return ok and has == true
end

--- Waits for the server. { worn, dimension }
function glasses.wearer()
  local ok, worn = pcall(smartglasses.isEquipped)
  if not ok or not worn then return { worn = false } end
  local owner
  ok, owner = pcall(smartglasses.getOwner)
  return { worn = true, dimension = ok and type(owner) == "table" and owner.dimension or nil }
end

--- The wearer's eyes as { x, y, z }, or nil when nobody has the glasses.
function glasses.eye(overlay)
  local ok, x, y, z = pcall(overlay.getEyePosition)
  if not ok or not (tonumber(x) and tonumber(y) and tonumber(z)) then return nil end
  return { x = x, y = y, z = z }
end

--- Size of the wearer's screen in GUI pixels, or nil until the game sent it.
function glasses.screen(overlay)
  local ok, w, h, scale = pcall(overlay.getGuiSize)
  if not ok or not w or not h or w <= 0 or h <= 0 then return nil end
  scale = (tonumber(scale) or 1) > 0 and scale or 1
  return w / scale, h / scale
end

return glasses
