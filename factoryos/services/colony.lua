-- services/colony.lua
-- MineColonies on the main computer: every colony read by a Colony
-- Integrator, on main itself or on a building node (nodes.colony op), with
-- its requests compared to factory stock. Read-only: nothing is ever sent
-- to the colony. Raids and attacks beep and become notices.
--
-- Started by addons/minecolonies.lua (feature "mc.colony"). Shown on the
-- monitor's and pocket's Colony page (ui/colony_rows.lua).
--
-- Op: colony.info -> { colonies = { colony, ... } }, a colony being
--   { name, source, stale, age, error, citizens, maxCitizens, happiness, graves,
--     raid, attack, requestTotal, orderTotal, problemTotal, problems,
--     requests = { { label, count, target, choices, have, state }, ... },
--     orders = { { label, kind, level, claimed, stage, needTotal,
--                  needs = { { label, count, have, state } } }, ... } }
--   state: "ready" (all in stock) | "partly" | "missing" | "unknown" (no stock
--   data, or more accepted items than the reader keeps)
-- Requests share the stock: two for 64 planks with 64 in stock give one
-- "ready" and one "missing".

local Reader = require("services.colony_reader")

local Colony = {}
Colony.__index = Colony

Colony.STALE_SECONDS = 90

--- env: { caps, stock, nodes, notice(level, text, cue), sound } (all optional but caps)
function Colony.new(env)
  return setmetatable({ env = env, reader = Reader.new(), danger = {}, readAt = nil,
    clock = os.clock }, Colony)
end

--- Own coroutine (core/peripherals.lua Caps:background): yields.
function Colony:background()
  if self.env.caps:has("colony_integrator") then
    if self.reader:step() then self.readAt = self.clock() end
  else
    self.reader:set(nil)
  end
end

--- Latest reading per colony: { data, source, age, stale }, by name.
function Colony:sources()
  local found = {}
  local now = self.clock()
  if self.reader.data then
    found[1] = { data = self.reader.data, source = "main", age = now - (self.readAt or now) }
  end
  for _, node in pairs(self.env.nodes and self.env.nodes.nodes or {}) do
    if type(node.colony) == "table" then
      found[#found + 1] = { data = node.colony, source = node.name, offline = not node.online,
        age = now - (node.colonyAt or now) }
    end
  end
  -- Two integrators in one colony: keep the fresher reading.
  local out, byKey = {}, {}
  table.sort(found, function(a, b)
    if a.age ~= b.age then return a.age < b.age end
    return a.source < b.source
  end)
  for _, f in ipairs(found) do
    f.stale = f.offline or f.age > Colony.STALE_SECONDS
    f.key = f.data.name and (tostring(f.data.id) .. ":" .. f.data.name) or ("error:" .. f.source)
    if not byKey[f.key] then byKey[f.key] = true; out[#out + 1] = f end
  end
  table.sort(out, function(a, b)
    local x, y = a.data.name or "\255", b.data.name or "\255"
    if x ~= y then return x < y end
    return a.key < b.key
  end)
  return out
end

--- Item counts by id, or nil without stock data.
function Colony:stockCounts()
  local stock = self.env.stock
  if not stock or not stock.updatedAt or stock.error then return nil end
  if self.countsAt ~= stock.updatedAt then
    local counts = {}
    for _, item in ipairs(stock.items) do counts[item.name] = (counts[item.name] or 0) + item.count end
    self.counts, self.countsAt = counts, stock.updatedAt
  end
  return self.counts
end

--- Take up to `count` of any of `names` from `pool`. Returns the amount found.
local function take(pool, names, count)
  local got = 0
  for _, name in ipairs(names) do
    local n = math.min(pool[name] or 0, count - got)
    if n > 0 then
      pool[name] = pool[name] - n
      got = got + n
    end
    if got >= count then break end
  end
  return got
end

local function stateOf(have, count)
  if have >= count then return "ready" end
  return have > 0 and "partly" or "missing"
end

function Colony:info()
  local counts = self:stockCounts()
  local pool
  if counts then
    pool = {}
    for k, v in pairs(counts) do pool[k] = v end
  end
  local out = {}
  for _, src in ipairs(self:sources()) do
    local d = src.data
    local c = {
      name = d.name, source = src.source, stale = src.stale and true or false, age = math.floor(src.age),
      error = d.error or d.requestError, citizens = d.citizens, maxCitizens = d.maxCitizens,
      happiness = d.happiness, graves = d.graves, raid = d.raid, attack = d.attack,
      requestTotal = d.requestTotal, orderTotal = d.orderTotal, problemTotal = d.problemTotal,
      problems = d.problems, requests = {}, orders = {},
    }
    for i, r in ipairs(d.requests or {}) do
      local row = { label = r.label, count = r.count, target = r.target, choices = r.choices, state = "unknown" }
      if pool then
        row.have = take(pool, r.items or {}, r.count)
        row.state = stateOf(row.have, r.count)
        -- Not every accepted item was checked: only "ready" is certain.
        if row.state ~= "ready" and (r.choices or 0) > #(r.items or {}) then row.state = "unknown" end
      end
      if (r.choices or 0) == 0 then row.state = "unknown" end
      c.requests[i] = row
    end
    for i, o in ipairs(d.orders or {}) do
      local row = { label = o.label, kind = o.kind, level = o.level, claimed = o.claimed, stage = o.stage,
        needTotal = o.needTotal, needs = o.needs and {} or nil }
      -- Builders also request these items, so compare with the whole stock.
      for j, n in ipairs(o.needs or {}) do
        local have = counts and math.min(counts[n.name] or 0, n.count) or nil
        row.needs[j] = { label = n.label, count = n.count, have = have,
          state = have and stateOf(have, n.count) or "unknown" }
      end
      c.orders[i] = row
    end
    out[#out + 1] = c
  end
  return { colonies = out }
end

--- Is any colony (with fresh data) being raided or attacked?
function Colony:inDanger()
  for _, src in ipairs(self:sources()) do
    if not src.stale and (src.data.raid or src.data.attack) then return true end
  end
  return false
end

--- Every second: raid / attack notices. A colony that went stale keeps its
--- last state, so the same raid isn't announced twice.
function Colony:tick()
  local present = {}
  for _, src in ipairs(self:sources()) do
    local d = src.data
    present[src.key] = true
    if d.name and not src.stale then
      if self.env.caps.markSeen then self.env.caps:markSeen("minecolonies", "peripheral") end
      local now = d.raid and "raid" or (d.attack and "attack") or false
      local before = self.danger[src.key] or false
      self.danger[src.key] = now
      if now and not before then
        self:say("error", ("%s is under %s!"):format(d.name, now), "machineAlarm")
      elseif before and not now then
        self:say("info", d.name .. " is safe again", "machineOk")
      end
    end
  end
  for key in pairs(self.danger) do if not present[key] then self.danger[key] = nil end end
end

function Colony:say(level, text, cue)
  if self.env.sound then self.env.sound:play(cue) end
  if self.env.notice then self.env.notice(level, text, cue) end
end

return Colony
