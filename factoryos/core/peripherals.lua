-- core/peripherals.lua
-- Optional peripherals: which add-on mods are installed, which of their
-- peripherals are attached, and which optional features are running.
--
-- Three registries, filled by add-on modules (addons/*.lua, loaded by
-- core/addons.lua):
--
--   PROVIDERS - a mod that adds peripherals
--     caps.provider({ id = "advancedperipherals", label = "Advanced Peripherals",
--       namespaces = { "advancedperipherals" } })   -- item id prefixes
--
--   CAPABILITIES - one kind of peripheral from a provider. Each one is also a
--   core/devices.lua kind, so devices.find("chat_box") works everywhere.
--     caps.capability({ id = "chat_box", provider = "advancedperipherals",
--       label = "Chat Box",
--       types = { "chat_box", "chatBox" },          -- peripheral types (any case, _ ignored)
--       methods = { "sendMessage" } })              -- fallback: has these methods
--
--   FEATURES - something FactoryOS does when capabilities are present
--     caps.feature({ id = "ap.chat", label = "Chat alerts",
--       needs = { "chat_box" },                     -- all of these ...
--       -- or any = { "me_bridge", "rs_bridge" },   -- ... or one of these
--       nodes = true,                               -- `needs` may also be on a building node
--       events = { "chat" },                        -- raw CC events it wants
--       start = function(env) return instance end, -- env: see Caps:sync()
--       stop = function(instance) end })            -- optional
--     A running instance may have :tick() (every second), :event(name, ...)
--     and :setDevices(env) (called when the attached devices change), and
--     :background() (every second in a coroutine of its own: slow peripheral
--     calls go there, so main doesn't miss network messages meanwhile).
--
-- Pages and menu entries show or hide with `available` functions that ask
-- the instance: ctx.caps:active("ap.chat"), ctx.caps:has("chat_box").
--
-- The Caps instance (one per computer, made in apps/main.lua):
--   local caps = Caps.new({ config = config, statePath = ".../data/mods.dat",
--     env = { ... shared services ... }, onChange = function(caps) end })
--   caps:scan()                 -- on start and every peripheral / peripheral_detach
--   caps:noteItems(stock.items) -- items with a provider's namespace = mod installed
--   caps:noteTypes(types, from) -- peripheral types seen elsewhere (building nodes)
--   caps:modInstalled(id)       -- config override, else anything ever seen
--
-- Mod detection: CC can't list installed mods, so a provider counts as
-- installed once any sign of it was seen: one of its peripherals on main or
-- on a building node, or an item from its namespace in the Stock Ticker.
-- That is remembered (data/mods.dat), so it survives removing the block.
-- config/mods.cfg overrides it per provider: "auto" (default), true or false.

local devices = require("core.devices")

local caps = {}

local providers, providerOrder = {}, {}
local capabilities, capOrder = {}, {}
local features, featureOrder = {}, {}

local function squash(s) return (tostring(s):lower():gsub("[^%w]", "")) end

local function byOrder(list)
  table.sort(list, function(a, b)
    if (a.order or 100) ~= (b.order or 100) then return (a.order or 100) < (b.order or 100) end
    return a.id < b.id
  end)
end

local function remove(list, id)
  for i, v in ipairs(list) do if v.id == id then table.remove(list, i) return end end
end

---------------------------------------------------------------------------
-- Registries
---------------------------------------------------------------------------

--- Register (or replace) a provider: a mod that adds peripherals.
function caps.provider(def)
  assert(type(def) == "table" and type(def.id) == "string", "provider needs an id")
  def.label = def.label or def.id
  def.namespaces = def.namespaces or { def.id }
  if providers[def.id] then remove(providerOrder, def.id) end
  providers[def.id] = def
  providerOrder[#providerOrder + 1] = def
  byOrder(providerOrder)
  return def
end

--- Register (or replace) a capability. Also registers a devices.lua kind.
function caps.capability(def)
  assert(type(def) == "table" and type(def.id) == "string", "capability needs an id")
  assert(def.types or def.methods or def.match, "capability " .. def.id .. " needs types, methods or match")
  def.label = def.label or def.id
  local wanted = {}
  for _, t in ipairs(def.types or {}) do wanted[#wanted + 1] = squash(t) end
  def.squashed = wanted
  def.match = def.match or function(name)
    for _, t in ipairs({ peripheral.getType(name) }) do
      local s = squash(t)
      for _, w in ipairs(wanted) do if s == w then return 2 end end
    end
    if def.methods and #def.methods > 0 and devices.hasMethods(name, def.methods) then return 1 end
    return nil
  end
  devices.register(def.id, { match = def.match, describe = def.describe })
  if capabilities[def.id] then remove(capOrder, def.id) end
  capabilities[def.id] = def
  capOrder[#capOrder + 1] = def
  byOrder(capOrder)
  return def
end

--- Register (or replace) a feature.
function caps.feature(def)
  assert(type(def) == "table" and type(def.id) == "string", "feature needs an id")
  assert(def.needs or def.any, "feature " .. def.id .. " needs `needs` or `any`")
  assert(type(def.start) == "function", "feature " .. def.id .. " needs start(env)")
  def.label = def.label or def.id
  if features[def.id] then remove(featureOrder, def.id) end
  features[def.id] = def
  featureOrder[#featureOrder + 1] = def
  byOrder(featureOrder)
  return def
end

function caps.providers() return providerOrder end
function caps.capabilities() return capOrder end
function caps.features() return featureOrder end
function caps.getProvider(id) return providers[id] end
function caps.getCapability(id) return capabilities[id] end
function caps.getFeature(id) return features[id] end

--- The capability a peripheral type belongs to (by type name only), or nil.
function caps.capabilityForType(typeName)
  local s = squash(typeName)
  for _, c in ipairs(capOrder) do
    for _, w in ipairs(c.squashed or {}) do if w == s then return c end end
  end
  return nil
end

--- The provider whose namespace an item id ("advancedperipherals:chat_box") is in.
function caps.providerForItem(itemName)
  local ns = tostring(itemName):match("^([^:]+):")
  if not ns then return nil end
  for _, p in ipairs(providerOrder) do
    for _, n in ipairs(p.namespaces) do if n == ns then return p end end
  end
  return nil
end

--- Every CC event name some feature listens to (main registers handlers once).
function caps.eventNames()
  local seen, out = {}, {}
  for _, f in ipairs(featureOrder) do
    for _, e in ipairs(f.events or {}) do
      if not seen[e] then seen[e] = true; out[#out + 1] = e end
    end
  end
  table.sort(out)
  return out
end

--- Forget everything (tests).
function caps.clear()
  for id in pairs(capabilities) do devices.register(id, { match = function() return nil end }) end
  providers, providerOrder = {}, {}
  capabilities, capOrder = {}, {}
  features, featureOrder = {}, {}
end

---------------------------------------------------------------------------
-- Instance: what this computer has right now
---------------------------------------------------------------------------

local Caps = {}
Caps.__index = Caps
caps.Caps = Caps

local function readState(path)
  if not path or not fs.exists(path) then return {} end
  local h = fs.open(path, "r")
  if not h then return {} end
  local data = textutils.unserialize(h.readAll() or "")
  h.close()
  return type(data) == "table" and data or {}
end

--- opts.config: core/config.lua (config/mods.cfg overrides), optional
--- opts.statePath: where detected mods are remembered (optional)
--- opts.env: table handed to feature start(env); caps adds env.caps
--- opts.onChange(caps, info): devices or running features changed
---   info = { added = {capId...}, removed = {...}, started = {...}, stopped = {...} }
--- opts.onMod(providerId, source): a provider was detected for the first time
function caps.new(opts)
  opts = opts or {}
  local self = setmetatable({
    config = opts.config,
    statePath = opts.statePath,
    env = opts.env or {},
    onChange = opts.onChange,
    onMod = opts.onMod,
    remote = {},       -- capId -> true: attached to a building node
    present = {},      -- capId -> { name, ... } attached here, best first
    running = {},      -- featureId -> instance
    errors = {},       -- featureId -> last start error
    seen = readState(opts.statePath),   -- providerId -> { source =, at = }
  }, Caps)
  self.env.caps = self
  local defaults = {}
  for _, p in ipairs(providerOrder) do defaults[p.id] = "auto" end
  self.cfg = opts.config and opts.config.load("mods", defaults) or defaults
  return self
end

function Caps:saveState()
  if not self.statePath then return end
  local dir = fs.getDir(self.statePath)
  if dir ~= "" and not fs.exists(dir) then fs.makeDir(dir) end
  local h = fs.open(self.statePath, "w")
  if not h then return end
  h.write(textutils.serialize(self.seen))
  h.close()
end

--- Record that a provider showed up. Returns true the first time.
function Caps:markSeen(providerId, source)
  if not providerId or not providers[providerId] or self.seen[providerId] then return false end
  self.seen[providerId] = { source = source, at = os.epoch and os.epoch("utc") or 0 }
  self:saveState()
  if self.onMod then pcall(self.onMod, providerId, source) end
  return true
end

--- Re-read attached peripherals, start / stop features. Returns true when
--- anything changed.
function Caps:scan()
  local before = self.present
  local now, added, removed = {}, {}, {}
  for _, c in ipairs(capOrder) do
    local names = {}
    for _, found in ipairs(devices.findAll(c.id)) do names[#names + 1] = found.name end
    if #names > 0 then
      now[c.id] = names
      self:markSeen(c.provider, "peripheral")
      if not before[c.id] then added[#added + 1] = c.id end
    end
  end
  for id in pairs(before) do if not now[id] then removed[#removed + 1] = id end end
  local devicesChanged = #added > 0 or #removed > 0
  if not devicesChanged then
    for id, names in pairs(now) do
      if table.concat(names, ",") ~= table.concat(before[id] or {}, ",") then devicesChanged = true end
    end
  end
  self.present = now
  local started, stopped = self:sync(devicesChanged)
  local changed = devicesChanged or #started > 0 or #stopped > 0
  if changed and self.onChange then
    pcall(self.onChange, self, { added = added, removed = removed, started = started, stopped = stopped })
  end
  return changed
end

--- Is a capability attached? Or (with a list) any of them?
function Caps:has(capId)
  if type(capId) == "table" then
    for _, id in ipairs(capId) do if self.present[id] then return true end end
    return false
  end
  return self.present[capId] ~= nil
end

--- Names of attached peripherals of a capability (best first).
function Caps:names(capId) return self.present[capId] or {} end

--- The best attached peripheral of a capability: wrapped, name (or nil).
function Caps:first(capId)
  local name = self.present[capId] and self.present[capId][1]
  if not name or not peripheral.isPresent(name) then return nil end
  return peripheral.wrap(name), name
end

--- Are a feature's needs met right now?
function Caps:satisfied(def)
  if self:featureDisabled(def.id) then return false end
  for _, id in ipairs(def.needs or {}) do
    if not (self.present[id] or (def.nodes and self.remote[id])) then return false end
  end
  if def.any and not self:has(def.any) then return false end
  return true
end

--- mods.cfg can switch single features off: features = { ["ap.chat"] = false }.
function Caps:featureDisabled(id)
  local f = type(self.cfg.features) == "table" and self.cfg.features or nil
  return f ~= nil and f[id] == false
end

function Caps:setFeatureEnabled(id, on)
  if type(self.cfg.features) ~= "table" then self.cfg.features = {} end
  if on then self.cfg.features[id] = nil else self.cfg.features[id] = false end
  if self.config then self.config.save("mods", self.cfg) end
  return self:scan()
end

--- Start features whose needs are now met, stop the others. Returns the
--- started and stopped ids.
function Caps:sync(devicesChanged)
  local started, stopped = {}, {}
  for _, def in ipairs(featureOrder) do
    local inst = self.running[def.id]
    local want = self:satisfied(def)
    if inst and not want then
      if def.stop then pcall(def.stop, inst) end
      self.running[def.id] = nil
      stopped[#stopped + 1] = def.id
    elseif want and not inst then
      local ok, result = pcall(def.start, self.env)
      if ok and result then
        self.running[def.id] = result
        self.errors[def.id] = nil
        started[#started + 1] = def.id
      else
        self.errors[def.id] = tostring(result or "start returned nothing")
      end
    elseif inst and devicesChanged and inst.setDevices then
      pcall(inst.setDevices, inst, self.env)
    end
  end
  return started, stopped
end

--- A running feature's instance, or nil.
function Caps:active(featureId) return self.running[featureId] end

--- Every second (main's app loop).
function Caps:tick()
  for _, def in ipairs(featureOrder) do
    local inst = self.running[def.id]
    if inst and inst.tick then
      local ok, err = pcall(inst.tick, inst)
      if not ok then self.errors[def.id] = tostring(err) end
    end
  end
end

--- One round of every feature's background() (see top). Yields; run it in a
--- coroutine beside the app loop.
function Caps:background()
  for _, def in ipairs(featureOrder) do
    local inst = self.running[def.id]
    if inst and inst.background then
      local ok, err = pcall(inst.background, inst)
      if not ok then
        if tostring(err):find("Terminated", 1, true) then error(err, 0) end
        self.errors[def.id] = tostring(err)
      end
    end
  end
end

--- A raw CC event a feature asked for (caps.eventNames()).
function Caps:event(name, ...)
  for _, def in ipairs(featureOrder) do
    local inst = self.running[def.id]
    if inst and inst.event and def.events then
      for _, e in ipairs(def.events) do
        if e == name then
          local ok, err = pcall(inst.event, inst, name, ...)
          if not ok then self.errors[def.id] = tostring(err) end
          break
        end
      end
    end
  end
end

--- Items from the Stock Ticker: one from a provider's namespace means its
--- mod is installed. Returns true when this found a new provider.
function Caps:noteItems(items)
  local found = false
  for _, item in ipairs(items or {}) do
    local p = caps.providerForItem(item.name or "")
    if p and not self.seen[p.id] then found = self:markSeen(p.id, "item") or found end
  end
  return found
end

--- Peripheral types seen somewhere else (a building node's report).
function Caps:noteTypes(types, source)
  local found = false
  for _, t in ipairs(types or {}) do
    local c = caps.capabilityForType(t)
    if c and c.provider and not self.seen[c.provider] then
      found = self:markSeen(c.provider, source or "remote") or found
    end
  end
  return found
end

--- Peripheral types on building nodes right now (every node together).
--- Starts / stops features with `nodes = true`. Returns true on a change.
function Caps:setRemote(types)
  local remote, changed = {}, false
  for _, t in ipairs(types or {}) do
    local c = caps.capabilityForType(t)
    if c then remote[c.id] = true end
  end
  for id in pairs(remote) do if not self.remote[id] then changed = true end end
  for id in pairs(self.remote) do if not remote[id] then changed = true end end
  self.remote = remote
  return changed and self:scan() or false
end

--- Is a provider's mod installed? config "auto" = detected; true / false force it.
--- Second result: "config", "peripheral", "item", "node" ... or nil.
function Caps:modInstalled(providerId)
  local v = self.cfg[providerId]
  if v == true then return true, "config" end
  if v == false then return false, "config" end
  if self.present then
    for _, c in ipairs(capOrder) do
      if c.provider == providerId and self.present[c.id] then return true, "peripheral" end
    end
  end
  local s = self.seen[providerId]
  if s then return true, s.source end
  return false, nil
end

--- Set a provider's override: "auto", true or false.
function Caps:setMod(providerId, value)
  if value ~= true and value ~= false then value = "auto" end
  self.cfg[providerId] = value
  if self.config then self.config.save("mods", self.cfg) end
end

--- Forget what was detected (the override stays).
function Caps:forgetMods()
  self.seen = {}
  self:saveState()
end

--- { [providerId] = true } for every installed mod (guidebook filter).
function Caps:installedMods()
  local out = {}
  for _, p in ipairs(providerOrder) do
    if self:modInstalled(p.id) then out[p.id] = true end
  end
  return out
end

--- For the network ("caps" topic / caps.list) and status pages.
function Caps:payload()
  local out = { capabilities = {}, features = {}, mods = {} }
  for id, names in pairs(self.present) do out.capabilities[id] = #names end
  for id in pairs(self.running) do out.features[id] = true end
  for _, p in ipairs(providerOrder) do
    local on, source = self:modInstalled(p.id)
    out.mods[p.id] = { label = p.label, installed = on, source = source, setting = self.cfg[p.id] }
  end
  return out
end

return caps
