-- adapters/requester.lua
-- Wraps Create's Redstone Requester peripheral.
--
-- A requester holds up to 9 request slots (1-256 items each), an address and
-- a mode ("strict" = only send when everything is in stock, "allow_partial").
-- send() overwrites all three, then fires request(). As with the stock ticker,
-- real method names live in METHODS.

local METHODS = {
  setRequest = "setRequest",              -- setRequest({name=, count=}, ...) up to 9
  setCraftingRequest = "setCraftingRequest", -- setCraftingRequest(crafts, s1..s9)
  setAddress = "setAddress",              -- setAddress(string)
  setConfiguration = "setConfiguration",  -- "strict" | "allow_partial"
  request = "request",                    -- request(): send the package(s)
}

local SLOT_MAX, SLOTS = 256, 9

local Requester = {}
Requester.__index = Requester
Requester.METHODS = METHODS
Requester.MAX_COUNT = SLOT_MAX * SLOTS

function Requester.new(peripheralHandle, name)
  return setmetatable({ p = peripheralHandle, name = name }, Requester)
end

function Requester:call(method, ...)
  local real = METHODS[method] or method
  local fn = self.p and self.p[real]
  if type(fn) ~= "function" then
    return false, ("redstone requester has no method '%s'"):format(real)
  end
  return pcall(fn, ...)
end

--- Send `count` of `item` to `address`. Counts above 256 are split over
-- several request slots (max 9 * 256). Returns the count asked for, or nil, err.
-- The requester does not report how much was actually available.
function Requester:send(address, item, count, strict)
  count = math.min(math.floor(count), Requester.MAX_COUNT)
  local slots, left = {}, count
  while left > 0 do
    local n = math.min(left, SLOT_MAX)
    slots[#slots + 1] = { name = item, count = n }
    left = left - n
  end

  local steps = {
    { "setRequest", table.unpack(slots) },
    { "setAddress", address },
    { "setConfiguration", strict and "strict" or "allow_partial" },
    { "request" },
  }
  for _, step in ipairs(steps) do
    local ok, err = self:call(table.unpack(step))
    if not ok then return nil, tostring(err) end
  end
  return count
end

--- Order `crafts` crafts of a 3x3 recipe, delivered to `address`.
-- `recipe` is 9 slots, row-major; each an item id or false/nil (empty).
-- Create only stamps the recipe on the package when the ordered stacks equal
-- the pattern x crafts, so every filled slot is sent as {name, count=crafts}.
-- Strict mode, so a short ingredient sends nothing rather than a broken set.
-- Returns crafts, or nil, err.
function Requester:craft(address, recipe, crafts)
  crafts = math.floor(crafts)
  if crafts < 1 or crafts > SLOT_MAX then
    return nil, ("crafts must be 1-%d"):format(SLOT_MAX)
  end
  local slots = {}
  for i = 1, SLOTS do
    local id = recipe[i]
    if type(id) == "string" and id ~= "" then slots[i] = { name = id, count = crafts } end
  end

  local ok, err = self:call("setAddress", address)
  if ok then ok, err = self:call("setConfiguration", "strict") end
  -- empty slots stay nil holes in the argument list
  if ok then ok, err = self:call("setCraftingRequest", crafts, table.unpack(slots, 1, SLOTS)) end
  if ok then ok, err = self:call("request") end
  if not ok then return nil, tostring(err) end
  return crafts
end

return Requester
