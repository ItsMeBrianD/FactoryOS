-- adapters/colony_integrator.lua
-- Wraps the Advanced Peripherals Colony Integrator (MineColonies) and turns
-- what it returns into small, plain tables. Read-only.
--
-- Advanced Peripherals 0.8 renamed much of this API, so every field is read
-- under both names (0.8 first, then 0.7):
--   getCitizenCount / amountOfCitizens     getCitizenLimit / maxOfCitizens
--   getGraveCount / amountOfGraves         displayName / name, pos / location
--   workBuilding / work, homeBuilding / home, isChild true / "child"
--   request.target: a position / the building's name
--
-- The block must sit inside the colony. Every call runs on the server's main
-- thread and yields, and CC drops other events for the calling coroutine
-- meanwhile: use it from a coroutine of its own (services/colony_reader.lua),
-- never from an app loop that also listens for rednet messages.

local util = require("core.util")

local Colony = {}
Colony.__index = Colony

Colony.MAX_CHOICES = 64     -- accepted item ids kept per request
Colony.LOW_SATURATION = 6   -- MineColonies' own "low" mark (full = 60)

local function squash(s) return (tostring(s):lower():gsub("[^%w]", "")) end

--- The attached Colony Integrator: adapter, or nil.
function Colony.find()
  for _, name in ipairs(peripheral.getNames()) do
    for _, t in ipairs({ peripheral.getType(name) }) do
      if squash(t) == "colonyintegrator" then
        return Colony.new(peripheral.wrap(name), name)
      end
    end
  end
  return nil
end

function Colony.new(p, name)
  return setmetatable({ p = p, name = name }, Colony)
end

--- First of `methods` that exists, called protected: value, or nil + error.
function Colony:call(methods, ...)
  for _, m in ipairs(methods) do
    local fn = self.p and self.p[m]
    if type(fn) == "function" then
      local ok, v = pcall(fn, ...)
      if ok then return v end
      return nil, tostring(v)
    end
  end
  return nil, "no method " .. methods[1]
end

--- "com.minecolonies.building.builder" -> "Builder". Custom names stay.
function Colony.label(s)
  if type(s) ~= "string" or s == "" then return nil end
  if not s:find("%s") and s:find("^[%w_]+%.[%w_%.]+$") then
    s = s:gsub("%.name$", "")
    return util.prettyName(s:match("([^%.]+)$"))
  end
  return s
end

local function itemName(item)
  local dn = item.displayName
  if type(dn) == "string" then dn = dn:gsub("^%[(.*)%]$", "%1") end
  return dn or util.prettyName(item.name or "?")
end

local function posKey(p)
  if type(p) ~= "table" or not p.x then return nil end
  return ("%d,%d,%d"):format(p.x, p.y, p.z)
end

function Colony:inColony()
  local v, err = self:call({ "isInColony" })
  return v == true, err
end

--- Name, counts and danger: cheap, read often.
function Colony:readBasics()
  local name, err = self:call({ "getColonyName" })
  if not name then return nil, err end
  return {
    id = self:call({ "getColonyID" }),
    name = name,
    citizens = self:call({ "getCitizenCount", "amountOfCitizens" }),
    maxCitizens = self:call({ "getCitizenLimit", "maxOfCitizens" }),
    happiness = self:call({ "getHappiness" }),
    graves = self:call({ "getGraveCount", "amountOfGraves" }),
    raid = self:call({ "isUnderRaid" }) == true,
    attack = self:call({ "isUnderAttack" }) == true,
  }
end

--- Requests the colony could not fill itself (retrying, or given to the player):
--- { { id, label, count, target, items = { id, ... }, choices }, ... }
--- buildings: position -> name, from readBuildings() (0.8 gives positions).
function Colony:readRequests(buildings)
  local raw, err = self:call({ "getRequests" })
  if type(raw) ~= "table" then return nil, err end
  local out = {}
  for _, r in pairs(raw) do
    if type(r) == "table" then
      local count = tonumber(r.count) or 1
      local items, seen, choices, first = {}, {}, 0, nil
      for _, item in pairs(type(r.items) == "table" and r.items or {}) do
        if type(item) == "table" and item.name and not seen[item.name] then
          seen[item.name] = true
          choices = choices + 1
          first = first or item
          if #items < Colony.MAX_CHOICES then items[#items + 1] = item.name end
        end
      end
      local target = r.target
      if type(target) == "table" then target = buildings and buildings[posKey(target)] end
      out[#out + 1] = {
        id = tostring(r.id),
        label = choices == 1 and (count .. "x " .. itemName(first))
          or Colony.label(r.displayName or r.name) or (count .. " items"),
        count = count,
        target = Colony.label(target),
        items = items,
        choices = choices,
      }
    end
  end
  table.sort(out, function(a, b)
    if a.label ~= b.label then return a.label < b.label end
    return a.id < b.id
  end)
  return out
end

--- Building names by position key.
function Colony:readBuildings()
  local raw = self:call({ "getBuildings" })
  local out = {}
  for _, b in pairs(type(raw) == "table" and raw or {}) do
    local key = type(b) == "table" and posKey(b.pos or b.location)
    if key then out[key] = Colony.label(b.displayName or b.name) end
  end
  return out
end

--- What still has to be brought to work order `id`, or nil when unknown.
function Colony:readNeeds(id)
  local raw = self:call({ "getWorkOrderResources" }, id)
  if type(raw) ~= "table" then return nil end
  local out = {}
  for _, r in pairs(raw) do
    if type(r) == "table" then
      local short = (tonumber(r.needs) or 0) - (tonumber(r.available) or 0) - (tonumber(r.delivering) or 0)
      if short > 0 and type(r.item) == "table" and r.item.name then
        out[#out + 1] = { name = r.item.name, label = itemName(r.item), count = short }
      end
    end
  end
  table.sort(out, function(a, b)
    if a.count ~= b.count then return a.count > b.count end
    return a.label < b.label
  end)
  return out
end

--- Construction: { { id, label, kind, level, claimed, stage, needs }, ... }
function Colony:readOrders()
  local raw, err = self:call({ "getWorkOrders" })
  if type(raw) ~= "table" then return nil, err end
  local out = {}
  for _, o in pairs(raw) do
    if type(o) == "table" then
      local kind = o.workOrderType or o.type
      local claimed = o.isClaimed == true
      out[#out + 1] = {
        id = o.id,
        label = Colony.label(o.displayName or o.buildingName) or "Building",
        kind = type(kind) == "string" and kind:lower() or nil,
        level = tonumber(o.targetLevel),
        claimed = claimed,
        stage = type(o.stage) == "string" and util.prettyName(o.stage:lower()) or nil,
        needs = claimed and o.id and self:readNeeds(o.id) or nil,
      }
    end
  end
  table.sort(out, function(a, b)
    if a.claimed ~= b.claimed then return a.claimed end
    return (tonumber(a.id) or 0) < (tonumber(b.id) or 0)
  end)
  return out
end

--- Citizens with something wrong, worst first:
--- { { name, job, what = "sick, hungry", rank }, ... }
function Colony:readProblems()
  local raw, err = self:call({ "getCitizens" })
  if type(raw) ~= "table" then return nil, err end
  local out = {}
  for _, c in pairs(raw) do
    if type(c) == "table" then
      local what, rank = {}, 99
      local function add(r, text) what[#what + 1] = text; rank = math.min(rank, r) end
      local child = c.isChild == true or c.isChild == "child"
      local work = c.workBuilding or c.work
      local health, max = tonumber(c.health), tonumber(c.maxHealth)
      if c.disease then add(1, "sick") end
      if health and max and max > 0 and health < max / 2 then add(2, "hurt") end
      if (tonumber(c.saturation) or 60) <= Colony.LOW_SATURATION then add(3, "hungry") end
      if c.jobStatus == "STUCK" then add(4, "stuck at work") end
      if not (c.homeBuilding or c.home) then add(5, "no home") end
      if not child and not work then add(6, "no job") end
      if #what > 0 then
        out[#out + 1] = { name = tostring(c.name or "?"), what = table.concat(what, ", "), rank = rank,
          job = type(work) == "table" and Colony.label(work.displayName or work.name) or nil }
      end
    end
  end
  table.sort(out, function(a, b)
    if a.rank ~= b.rank then return a.rank < b.rank end
    return a.name < b.name
  end)
  return out
end

return Colony
