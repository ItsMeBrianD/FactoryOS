-- services/colony_reader.lua
-- Reads the attached Colony Integrator on a schedule and keeps the latest
-- result as one network-safe table. Runs on building nodes (apps/node.lua,
-- which sends it to main) and on main (services/colony.lua).
--
-- step() makes yielding peripheral calls: call it from its own coroutine.
--   local reader = Reader.new()
--   while true do reader:step(); sleep(1) end
--   reader.data      latest payload, nil without an integrator
--   reader.revision  goes up whenever data changed
--
-- Payload: { id, name, citizens, maxCitizens, happiness, graves, raid, attack,
--   requests, requestTotal, orders, orderTotal, problems, problemTotal, error }
-- (rows: adapters/colony_integrator.lua; lists are cut to the MAX_* sizes)

local Integrator = require("adapters.colony_integrator")

local Reader = {}
Reader.__index = Reader

Reader.FAST_SECONDS = 5     -- danger, counts, requests
Reader.SLOW_SECONDS = 60    -- citizens, buildings, construction (big lists)
Reader.MAX_REQUESTS = 40
Reader.MAX_ORDERS = 15
Reader.MAX_NEEDS = 8        -- items per work order
Reader.MAX_PROBLEMS = 25

--- opts.clock (tests)
function Reader.new(opts)
  return setmetatable({
    clock = opts and opts.clock or os.clock,
    data = nil, revision = 0, text = nil,
    slow = nil, fastAt = nil, slowAt = nil,
  }, Reader)
end

local function cut(list, max)
  local out = {}
  for i = 1, math.min(#(list or {}), max) do out[i] = list[i] end
  return out, #(list or {})
end

function Reader:set(data)
  local text = data and textutils.serialize(data) or nil
  self.data = data
  if text ~= self.text then
    self.text = text
    self.revision = self.revision + 1
  end
end

function Reader:readSlow(dev)
  local orders = dev:readOrders()
  for _, o in ipairs(orders or {}) do
    if o.needs then o.needs, o.needTotal = cut(o.needs, Reader.MAX_NEEDS) end
  end
  return { buildings = dev:readBuildings(), orders = orders, problems = dev:readProblems() }
end

--- Read whatever is due. Returns true when something was read.
function Reader:step()
  local now = self.clock()
  if self.fastAt and now - self.fastAt < Reader.FAST_SECONDS then return false end
  self.fastAt = now
  local dev = Integrator.find()
  if not dev then
    self.slow = nil
    self:set(nil)
    return false
  end
  local inside, err = dev:inColony()
  if not inside then
    self.slow = nil
    self:set({ error = err or "The Colony Integrator is not inside a colony" })
    return true
  end
  local basics, why = dev:readBasics()
  if not basics then self:set({ error = why }); return true end
  if not self.slow or now - self.slowAt >= Reader.SLOW_SECONDS then
    self.slow, self.slowAt = self:readSlow(dev), now
  end
  local requests, reqErr = dev:readRequests(self.slow.buildings)
  basics.requests, basics.requestTotal = cut(requests, Reader.MAX_REQUESTS)
  if not requests then basics.requestError = reqErr end
  basics.orders, basics.orderTotal = cut(self.slow.orders, Reader.MAX_ORDERS)
  basics.problems, basics.problemTotal = cut(self.slow.problems, Reader.MAX_PROBLEMS)
  self:set(basics)
  return true
end

return Reader
