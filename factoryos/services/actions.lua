-- services/actions.lua
-- Named inventory actions ("send 64 cobblestone to crusher") and the address
-- book they draw from. Stored in /factoryos/config/actions.cfg, which is
-- re-read automatically when it changes, so it can be edited in-game with
-- `edit`, from the terminal editor, or over the network, without touching
-- startup files.
--
-- An action:
--   { id = "cobble_crusher", label = "Cobble to crusher",
--     item = "minecraft:cobblestone", count = 64, address = "crusher",
--     via = "ticker",   -- "ticker" | "requester" | a requester peripheral name
--     keep = 0,         -- never take the network below this many
--     every = 0 }       -- seconds between automatic runs; 0 = manual only
--
-- kind = "craft" actions order a 3x3 recipe through a Redstone Requester
-- instead (recipe, crafts, output; no item/count/keep): see services/craft.lua.
--
-- Knows nothing about drawing. Views and the network API call:
--   actions:list() / get(id) / run(id) / requestNow(item, count, address)
--   actions:saveAction(tbl) / deleteAction(id)
--   actions:addresses() / addAddress(s) / removeAddress(s) / renameAddress(a, b)

local util = require("core.util")
local log = require("core.log")
local Craft = require("services.craft")

local Actions = {}
Actions.__index = Actions

Actions.VIA = { "ticker", "requester" }

-- defaultAddress: where the ticker/requesters are pointed back to after an
-- action finishes (false = leave them alone).
local DEFAULTS = { addresses = {}, actions = {}, defaultAddress = false }

-- How long results stay visible, and how long a send may take to leave storage.
Actions.SHOW_DONE_SECONDS = 10
Actions.SHOW_FAILED_SECONDS = 30
-- Done once the count stops falling for this long (items stopped leaving)...
Actions.SETTLE_SECONDS = 12
-- ...or, if no drop is ever seen (inflow hides it), after this long.
Actions.CONFIRM_TIMEOUT_SECONDS = 45
-- While sending, log the watched count this often (seconds).
Actions.WAIT_LOG_SECONDS = 10
Actions.KEEP_ORDERS = 10       -- one-off orders whose status is remembered

-- Item names no network holds; asking for one moves the ticker's address
-- without sending anything.
local NOTHING = "factoryos:nothing"

--- opts.config: core.config module; opts.name: config name (default "actions")
--- opts.stock: services.stock (for counts and the `keep` check)
--- opts.getTicker(): -> StockTicker adapter or nil
--- opts.getRequester(name|nil): -> Requester adapter or nil
function Actions.new(opts)
  local self = setmetatable({
    config = opts.config,
    name = opts.name or "actions",
    stock = opts.stock,
    getTicker = opts.getTicker or function() return nil end,
    getRequester = opts.getRequester or function() return nil end,
    data = util.copy(DEFAULTS),
    -- id -> { phase = "sending"|"done"|"failed", at = epoch ms, ok, message,
    --        sent, item, address, before = stock count before, left = n, doneAt }
    status = {},
    lastAuto = {},    -- id -> epoch ms of last automatic attempt
    mtime = nil,
    listeners = {},
    eventListeners = {},
  }, Actions)
  self:load()
  return self
end

---------------------------------------------------------------------------
-- Storage
---------------------------------------------------------------------------

local function modified(path)
  if fs.attributes then
    local ok, attr = pcall(fs.attributes, path)
    if ok and attr then return attr.modified end
  end
  return nil
end

function Actions:path()
  return fs.combine(self.config.dir(), self.name .. ".cfg")
end

function Actions:onChange(fn)
  self.listeners[#self.listeners + 1] = fn
end

function Actions:changed()
  for _, fn in ipairs(self.listeners) do pcall(fn, self) end
end

--- fn(kind, id, status) for run events: "start", "progress", "done", "failed".
-- Used for sound cues.
function Actions:onEvent(fn)
  self.eventListeners[#self.eventListeners + 1] = fn
end

function Actions:emit(kind, st)
  for _, fn in ipairs(self.eventListeners) do
    local ok, err = pcall(fn, kind, st.id, st)
    if not ok then log.warn("actions event %s: %s", kind, tostring(err)) end
  end
end

function Actions:load()
  local data = self.config.load(self.name, DEFAULTS)
  if type(data.addresses) ~= "table" then data.addresses = {} end
  if type(data.actions) ~= "table" then data.actions = {} end
  if type(data.defaultAddress) ~= "string" or data.defaultAddress == "" then
    data.defaultAddress = false
  end
  self.data = data
  self.mtime = modified(self:path())
end

function Actions:save()
  self.config.save(self.name, self.data)
  self.mtime = modified(self:path())
  self:changed()
end

--- Re-read the file if someone edited it. Returns true when it reloaded.
function Actions:reloadIfChanged()
  local m = modified(self:path())
  if m and m ~= self.mtime then
    log.info("actions: %s changed, reloading", self:path())
    self:load()
    self:changed()
    return true
  end
  return false
end

---------------------------------------------------------------------------
-- Address book
---------------------------------------------------------------------------

local function trim(s)
  return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

function Actions:addresses()
  local out = {}
  for i, a in ipairs(self.data.addresses) do out[i] = a end
  return out
end

function Actions:hasAddress(address)
  for _, a in ipairs(self.data.addresses) do
    if a == address then return true end
  end
  return false
end

--- Add one address (or a list). Returns how many were new.
function Actions:addAddress(address, noSave)
  local list = type(address) == "table" and address or { address }
  local added = 0
  for _, a in ipairs(list) do
    a = trim(a)
    if a ~= "" and not self:hasAddress(a) then
      self.data.addresses[#self.data.addresses + 1] = a
      added = added + 1
    end
  end
  if added > 0 and not noSave then self:save() end
  return added
end

function Actions:removeAddress(address)
  for i, a in ipairs(self.data.addresses) do
    if a == address then
      table.remove(self.data.addresses, i)
      if self.data.defaultAddress == address then self.data.defaultAddress = false end
      self:save()
      return true
    end
  end
  return false
end

function Actions:defaultAddress()
  return self.data.defaultAddress or nil
end

--- Set (or clear with nil/"") the address restored after each action.
function Actions:setDefaultAddress(address)
  address = trim(address)
  self.data.defaultAddress = address ~= "" and address or false
  if address ~= "" then self:addAddress(address, true) end
  self:save()
  return true
end

--- Point the ticker (or the requester the action used) back at the default
-- address. The Stock Ticker has no "set address" method, so it is asked for
-- an item that doesn't exist at the default address: nothing is sent.
function Actions:resetAddress(st)
  local def = self.data.defaultAddress
  if not def or def == "" or st.address == def then return end
  local ok, err
  if (st.via or "ticker") == "ticker" then
    local ticker = self.getTicker()
    if not ticker then return end
    ok, err = ticker:call("request", def, { name = NOTHING, _requestCount = 1 })
  else
    local requester = self.getRequester(st.via ~= "requester" and st.via or nil)
    if not requester then return end
    ok, err = requester:call("setAddress", def)
  end
  if ok then
    log.info("track %s: %s address reset to %s", tostring(st.id), st.via or "ticker", def)
  else
    log.warn("track %s: couldn't reset address: %s", tostring(st.id), tostring(err))
  end
end

--- Rename an address everywhere, including in actions that use it.
function Actions:renameAddress(old, new)
  new = trim(new)
  if new == "" then return false, "address can't be empty" end
  for i, a in ipairs(self.data.addresses) do
    if a == old then self.data.addresses[i] = new end
  end
  if self.data.defaultAddress == old then self.data.defaultAddress = new end
  for _, act in ipairs(self.data.actions) do
    if act.address == old then act.address = new end
  end
  self:save()
  return true
end

---------------------------------------------------------------------------
-- Actions
---------------------------------------------------------------------------

--- "cobblestone" -> "minecraft:cobblestone"
function Actions.normaliseItem(item)
  item = trim(item):lower()
  if item ~= "" and not item:find(":", 1, true) then item = "minecraft:" .. item end
  return item
end

local function slug(text)
  local s = tostring(text):lower():gsub("[^%w]+", "_"):gsub("^_+", ""):gsub("_+$", "")
  return s ~= "" and s or "action"
end

function Actions:index(id)
  for i, act in ipairs(self.data.actions) do
    if act.id == id then return i end
  end
  return nil
end

function Actions:get(id)
  local i = self:index(id)
  return i and self.data.actions[i] or nil
end

--- What to show for a run status right now:
--   state: "sending" | "done" | "failed" | "idle"; text: short message.
-- "done"/"failed" fade to "idle" after a few seconds.
function Actions.describe(st, now)
  if not st then return "idle", nil end
  now = now or os.epoch("utc")
  local ago = util.formatAge((now - st.at) / 1000) .. " ago"
  local what = st.what or ("%d %s"):format(st.sent or 0, util.prettyName(st.item or "?"))
  if st.phase == "sending" then
    if st.left and st.left > 0 then
      if st.craft then
        return "sending", ("crafting %s: %s/%d out"):format(what, util.formatCount(st.left), st.sent)
      end
      return "sending", ("sending %s: %s/%d out"):format(util.prettyName(st.item), util.formatCount(st.left), st.sent)
    end
    return "sending", ("%s %s to %s..."):format(st.craft and "crafting" or "sending", what, st.address)
  elseif st.phase == "done" then
    if now - (st.doneAt or st.at) < Actions.SHOW_DONE_SECONDS * 1000 then
      if st.unconfirmed then
        return "done", ("requested %s to %s"):format(what, st.address)
      end
      return "done", ("done: %s to %s"):format(what, st.address)
    end
    return "idle", "last sent " .. ago
  else
    if now - st.at < Actions.SHOW_FAILED_SECONDS * 1000 then
      return "failed", st.message
    end
    return "idle", "last failed " .. ago
  end
end

--- Actions with their latest run status attached (copies, safe to send).
-- lastResult carries `state` and `text` from Actions.describe().
function Actions:list()
  local out, now = {}, os.epoch("utc")
  for i, act in ipairs(self.data.actions) do
    local copy = util.copy(act)
    local st = self.status[act.id]
    if st then
      copy.lastResult = util.copy(st)
      copy.lastResult.state, copy.lastResult.text = Actions.describe(st, now)
    end
    out[i] = copy
  end
  return out
end

--- True while any action is sending or showing a fresh result.
function Actions:busy()
  local now = os.epoch("utc")
  for _, st in pairs(self.status) do
    if Actions.describe(st, now) ~= "idle" then return true end
  end
  return false
end

--- Check and clean an action. Returns the cleaned table, or nil, err.
function Actions:validate(act)
  if type(act) ~= "table" then return nil, "action must be a table" end
  local kind = trim(act.kind):lower()
  local clean = {
    id = act.id and trim(act.id) or nil,
    label = trim(act.label),
    item = Actions.normaliseItem(act.item),
    count = math.floor(tonumber(act.count) or 0),
    address = trim(act.address),
    via = trim(act.via),
    keep = math.max(0, math.floor(tonumber(act.keep) or 0)),
    every = math.max(0, math.floor(tonumber(act.every) or 0)),
  }
  if kind == "craft" then
    local ok, err = Craft.validate(act, clean)
    if not ok then return nil, err end
  elseif kind ~= "" and kind ~= "send" then
    return nil, "unknown action kind '" .. kind .. "'"
  else
    if clean.item == "" then return nil, "item is required" end
    if clean.count < 1 then return nil, "count must be at least 1" end
    if clean.via == "" then clean.via = "ticker" end
  end
  if clean.address == "" then return nil, "address is required" end
  if clean.every > 0 and clean.every < 5 then clean.every = 5 end
  if clean.label == "" then
    local what = clean.kind == "craft" and Craft.summary(clean) or util.prettyName(clean.item)
    clean.label = ("%s > %s"):format(what, clean.address)
  end
  if clean.id == "" then clean.id = nil end
  return clean
end

--- Add or replace an action (matched by id). Unknown addresses are added to
-- the address book. Returns the saved action, or nil, err.
function Actions:saveAction(act)
  local clean, err = self:validate(act)
  if not clean then return nil, err end

  local i = clean.id and self:index(clean.id)
  if i then
    self.data.actions[i] = clean
  else
    local base = clean.id or slug(clean.label)
    local id, n = base, 1
    while self:index(id) do
      n = n + 1
      id = base .. "_" .. n
    end
    clean.id = id
    self.data.actions[#self.data.actions + 1] = clean
  end
  self:addAddress(clean.address, true)
  self:save()
  return clean
end

function Actions:deleteAction(id)
  local i = self:index(id)
  if not i then return false end
  table.remove(self.data.actions, i)
  self.status[id] = nil
  self:save()
  return true
end

--- Move an action up (-1) or down (+1) in the list.
function Actions:moveAction(id, delta)
  local i = self:index(id)
  local j = i and i + delta
  if not i or j < 1 or j > #self.data.actions then return false end
  local list = self.data.actions
  list[i], list[j] = list[j], list[i]
  self:save()
  return true
end

---------------------------------------------------------------------------
-- Running
---------------------------------------------------------------------------

--- How many of `item` the network holds right now (nil if unknown).
function Actions:available(item)
  local stock = self.stock
  if not stock or not stock.updatedAt then return nil end
  local total = 0
  for _, entry in ipairs(stock.items) do
    if entry.name == item then total = total + entry.count end
  end
  return total
end

--- Send items. `via`: "ticker" (default), "requester" (first one found) or a
-- requester's peripheral name. Returns ok, message, sentCount.
function Actions:requestNow(item, count, address, via, keep)
  item = Actions.normaliseItem(item)
  count = math.floor(tonumber(count) or 0)
  address = trim(address)
  via = via or "ticker"
  if item == "" or count < 1 or address == "" then
    return false, "need an item, a count and an address", 0
  end

  local have = self:available(item)
  if keep and keep > 0 then
    if not have then return false, "stock unknown, keep check skipped send", 0 end
    if have - keep < 1 then
      return false, ("only %s, keeping %s"):format(util.formatCount(have), util.formatCount(keep)), 0
    end
    count = math.min(count, have - keep)
  end

  local sent, err
  if via == "ticker" then
    local ticker = self.getTicker()
    if not ticker then return false, "no Stock Ticker attached", 0 end
    sent, err = ticker:requestItem(address, item, count)
  else
    local requester = self.getRequester(via ~= "requester" and via or nil)
    if not requester then return false, "no Redstone Requester " .. (via ~= "requester" and via or "attached"), 0 end
    sent, err = requester:send(address, item, count, false)
  end

  if not sent then return false, err or "request failed", 0 end
  if sent == 0 then
    return false, ("none of %s in stock"):format(util.prettyName(item)), 0
  end
  return true, ("sent %d %s to %s"):format(sent, util.prettyName(item), address), sent
end

--- Total network count of several items (nil if stock is unknown).
function Actions:availableAll(ingredients)
  local total = 0
  for _, ing in ipairs(ingredients) do
    local have = self:available(ing.name)
    if not have then return nil end
    total = total + have
  end
  return total
end

--- Have a Redstone Requester order a craft action's recipe (`spec` =
-- { recipe, crafts, address, via, output }). Returns ok, message, and the
-- number of ingredient items that will leave storage.
function Actions:craftNow(spec)
  local via = trim(spec.via ~= nil and spec.via or "requester")
  if via == "" then via = "requester" end
  local address = trim(spec.address)
  local recipe = Craft.normaliseRecipe(spec.recipe)
  local crafts = math.floor(tonumber(spec.crafts) or 0)
  local ingredients = Craft.ingredients(recipe, crafts)
  if via == "ticker" then return false, "crafting needs a Redstone Requester, not the ticker", 0 end
  if #ingredients == 0 then return false, "recipe needs at least one item", 0 end
  if crafts < 1 or crafts > Craft.MAX_CRAFTS then
    return false, ("crafts must be 1-%d"):format(Craft.MAX_CRAFTS), 0
  end
  if address == "" then return false, "need an address", 0 end

  local short = Craft.shortfall(ingredients, function(id) return self:available(id) end)
  if short then return false, short, 0 end

  local requester = self.getRequester(via ~= "requester" and via or nil)
  if not requester then return false, "no Redstone Requester " .. (via ~= "requester" and via or "attached"), 0 end
  local done, err = requester:craft(address, recipe, crafts)
  if not done then return false, err or "craft request failed", 0 end

  local total = 0
  for _, ing in ipairs(ingredients) do total = total + ing.count end
  local what = Craft.summary({ recipe = recipe, crafts = crafts, output = spec.output })
  return true, ("%s: ingredients sent to %s"):format(what, address), total
end

--- Send items and track the send like an action: status, sound events and
-- the address reset afterwards. `spec` = { item, count, address, via, keep },
-- or a craft action ({ kind = "craft", recipe, crafts, ... }), whose
-- ingredients' combined count is watched instead of one item's.
-- `id` keys the status entry. Returns ok, message, sentCount.
function Actions:start(id, spec, auto)
  local item, before, watch, what, ok, message, sent
  if spec.kind == "craft" then
    watch = Craft.ingredients(Craft.normaliseRecipe(spec.recipe), 1)
    item = spec.output or (watch[1] and watch[1].name) or "?"
    what = Craft.summary(spec):gsub("^Craft ", "")
    before = self:availableAll(watch)
    ok, message, sent = self:craftNow(spec)
  else
    item = Actions.normaliseItem(spec.item)
    before = self:available(item)
    ok, message, sent = self:requestNow(spec.item, spec.count, spec.address, spec.via, spec.keep)
  end
  self.status[id] = {
    phase = ok and "sending" or "failed",
    at = os.epoch("utc"), ok = ok, message = message, sent = sent,
    item = item, address = spec.address, count = spec.count,
    label = spec.label or util.prettyName(item),
    via = spec.via or (spec.kind == "craft" and "requester" or "ticker"), id = id,
    before = before, left = 0, auto = auto or nil,
    craft = spec.kind == "craft" or nil, what = what, watch = watch,
  }
  self.runSeq = (self.runSeq or 0) + 1
  self.status[id].seq = self.runSeq
  local st = self.status[id]
  if ok then
    log.info("track %s: requested %d %s, network had %s", id, sent, what or spec.item, tostring(before))
    self:emit("start", st)
    -- Without a stock count to watch, there's no way to see it leave: call it done.
    if not before then self:finish(st, true, "no stock count") end
  else
    self:emit("failed", st)
    self:resetAddress(st)
  end
  if ok then
    log.info("action %s: %s", id, message)
  elseif not auto then
    log.warn("action %s: %s", id, message)
  end
  self:changed()
  return ok, message, sent
end

function Actions:run(id, auto)
  local act = self:get(id)
  if not act then return false, "no action " .. tostring(id), 0 end
  return self:start(id, act, auto)
end

--- One-off order (e.g. from the pocket): send `count` of `item` to `address`
-- (default address when omitted), tracked like an action under the id
-- "order:<n>". Returns ok, message, sentCount, id.
function Actions:order(item, count, address, via)
  address = trim(address or "")
  if address == "" then address = self.data.defaultAddress or "" end
  if address == "" then return false, "no address (and no default set)", 0 end
  self.orderSeq = (self.orderSeq or 0) + 1
  local id = "order:" .. self.orderSeq
  -- keep only the last few one-off orders
  local old = "order:" .. (self.orderSeq - Actions.KEEP_ORDERS)
  self.status[old] = nil
  local ok, message, sent = self:start(id, { item = item, count = count, address = address, via = via })
  return ok, message, sent, id
end

--- Status of one run/order as { id, kind, label, state, phase, text, item,
--- sent, left, address, at, auto }. kind: "order" | "action".
function Actions:statusOf(id, now)
  local st = self.status[id]
  if not st then return nil end
  local state, text = Actions.describe(st, now)
  return { id = id, kind = tostring(id):match("^order:") and "order" or "action",
           label = st.label, state = state, phase = st.phase, text = text, item = st.item,
           sent = st.sent, left = st.left, address = st.address, at = st.at,
           auto = st.auto or nil, seq = st.seq }
end

--- Every run/order still sending or showing a fresh result, newest first.
-- Pushed to pocket controllers as the "runs" topic (services/api.lua).
function Actions:runs()
  local out, now = {}, os.epoch("utc")
  for id in pairs(self.status) do
    local st = self:statusOf(id, now)
    if st and st.state ~= "idle" then out[#out + 1] = st end
  end
  table.sort(out, function(a, b)
    if (a.at or 0) ~= (b.at or 0) then return (a.at or 0) > (b.at or 0) end
    return (a.seq or 0) > (b.seq or 0)
  end)
  return out
end

function Actions:finish(st, unconfirmed, why)
  st.phase = "done"
  st.doneAt = os.epoch("utc")
  st.unconfirmed = unconfirmed or nil
  log.info("track %s: done (%s) after %.0fs, %s/%s left storage",
    tostring(st.id), why or "no stock count", (st.doneAt - st.at) / 1000,
    tostring(st.left), tostring(st.sent))
  self:emit("done", st)
  self:resetAddress(st)
end

--- Follow sends in progress. The network's count of the item is watched:
-- the send is done when it has dropped by the amount sent, or when it dropped
-- and then stopped falling for SETTLE_SECONDS (an inflow such as a cobble
-- generator can hide part of the drop). With no drop at all it is marked
-- "requested" after CONFIRM_TIMEOUT_SECONDS. Also notices results fading out
-- so screens redraw. Call about once a second.
function Actions:track()
  local now, changed = os.epoch("utc"), false
  for _, st in pairs(self.status) do
    if st.phase == "sending" then
      local have
      if st.watch then have = self:availableAll(st.watch) else have = self:available(st.item) end
      if have and st.before then
        local left = math.max(0, st.before - have)
        if left ~= st.left then
          log.info("track %s: network %d (was %d), %d/%d out",
            tostring(st.id), have, st.before, left, st.sent)
          if left > (st.left or 0) then
            st.movedAt = now
            self:emit("progress", st)
          end
          st.left, changed = left, true
          st.loggedAt = now
        elseif not st.loggedAt or now - st.loggedAt >= Actions.WAIT_LOG_SECONDS * 1000 then
          log.info("track %s: waiting, network %d (was %d), %.0fs in",
            tostring(st.id), have, st.before, (now - st.at) / 1000)
          st.loggedAt = now
        end
        if left >= st.sent then
          self:finish(st, false, "all left storage")
        elseif left > 0 and st.movedAt and now - st.movedAt >= Actions.SETTLE_SECONDS * 1000 then
          self:finish(st, false, "count settled")
        end
      end
      if st.phase == "sending" and now - st.at >= Actions.CONFIRM_TIMEOUT_SECONDS * 1000 then
        self:finish(st, true, "timeout, no drop seen")
      end
      if st.phase ~= "sending" then changed = true end
    end
    local state = Actions.describe(st, now)
    if state ~= st.shown then st.shown, changed = state, true end
  end
  if changed then self:changed() end
end

--- Run actions whose `every` interval has passed. Call about once a second.
function Actions:tick()
  self:track()
  local now = os.epoch("utc")
  for _, act in ipairs(self.data.actions) do
    local every = tonumber(act.every) or 0
    if every > 0 then
      local last = self.lastAuto[act.id]
      if not last or now - last >= every * 1000 then
        self.lastAuto[act.id] = now
        self:run(act.id, true)
      end
    end
  end
end

return Actions
