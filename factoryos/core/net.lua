-- core/net.lua
-- Rednet transport for the FactoryOS protocol (see core/protocol.lua).
--
-- Server (main computer):
--   local server = net.Server.new({ name = "main" })
--   server:open(modemName)
--   server:handle("stock.list", function(args, ctx) return data end)
--   app:on("rednet_message", function(...) server:onMessage(...) end)
--   server:publish("stock", payload)
--
-- Client (pocket computer):
--   local client = net.Client.new({ onEvent = fn, onState = fn })
--   client:open(modemName); client:connect()
--   client:request("stock.list", {}, function(ok, data) ... end)
--   app:on("rednet_message", function(...) client:onMessage(...) end)
--   app:every(1, function() client:tick() end)
--
-- Neither side blocks: replies and events arrive as rednet_message events
-- through the normal app loop.
--
-- Everything goes over this factory's rednet protocol ("factoryos/<id>",
-- core/auth.lua) and is signed with the factory key; messages that don't
-- verify (unsigned, other key, too old, replayed) are dropped. Load the key
-- with auth.init(ROOT) before opening a modem.

local protocol = require("core.protocol")
local auth = require("core.auth")
local log = require("core.log")

local net = {}

local function now() return os.clock() end

local function openModem(modemName)
  if not auth.paired() then return false, "not paired" end
  if not modemName then return false, "no modem" end
  if not rednet.isOpen(modemName) then rednet.open(modemName) end
  return true
end

--- Sign `msg` and send it to `target` (nil = broadcast).
local function transmit(target, msg)
  if not auth.sign(msg) then return false end
  if target then return rednet.send(target, msg, auth.protocol()) end
  rednet.broadcast(msg, auth.protocol())
  return true
end
net.transmit = transmit

--- Is this rednet message ours and genuine? Drops (and logs, now and then)
--- anything that doesn't verify.
local lastDropLog = {}
local function accept(sender, msg, proto)
  if proto == nil or proto ~= auth.protocol() then return false end
  local ok, why = auth.verify(msg, sender)
  if not ok then
    local t = os.clock()
    if why ~= "other factory" and (not lastDropLog[sender] or t - lastDropLog[sender] > 60) then
      lastDropLog[sender] = t
      log.warn("net: dropped message from #%s: %s", tostring(sender), tostring(why))
    end
    return false
  end
  return true
end
net.accept = accept

---------------------------------------------------------------------------
-- Server
---------------------------------------------------------------------------

local Server = {}
Server.__index = Server
net.Server = Server

--- Return this from a handler to answer later with ctx.reply(ok, data).
Server.DEFER = setmetatable({}, { __tostring = function() return "DEFER" end })

--- opts.name: shown to clients; opts.version: app version string;
--- opts.subscriptionTtl: seconds a subscription lasts without renewal.
function Server.new(opts)
  opts = opts or {}
  local self = setmetatable({
    name = opts.name or ("computer " .. os.getComputerID()),
    version = opts.version or "1",
    hostname = opts.hostname,       -- nil = this factory's main hostname
    ttl = opts.subscriptionTtl or 60,
    handlers = {},     -- op -> fn(args, ctx)
    topics = {},       -- topic -> true (advertised in hello)
    subs = {},         -- topic -> { [computerId] = expiresAt }
    modem = nil,
  }, Server)

  self:handle("hello", function()
    return {
      name = self.name,
      version = self.version,
      protocol = protocol.VERSION,
      id = os.getComputerID(),
      factory = auth.name(),
      ops = self:ops(),
      topics = self:topicList(),
    }
  end)

  self:handle("sub", function(args, ctx)
    local topics = type(args.topics) == "table" and args.topics or {}
    for _, topic in ipairs(topics) do
      self.subs[topic] = self.subs[topic] or {}
      self.subs[topic][ctx.sender] = now() + self.ttl
    end
    return { ttl = self.ttl }
  end)

  self:handle("unsub", function(args, ctx)
    for _, topic in ipairs(type(args.topics) == "table" and args.topics or {}) do
      if self.subs[topic] then self.subs[topic][ctx.sender] = nil end
    end
    return true
  end)

  return self
end

function Server:open(modemName)
  local ok, err = openModem(modemName)
  if not ok then
    self.modem = nil
    return false, err
  end
  self.modem = modemName
  local hostname = self.hostname or auth.hostname()
  pcall(rednet.host, auth.protocol(), hostname)
  log.info("net: serving %s as %s on %s", auth.protocol(), hostname, modemName)
  return true
end

function Server:isOpen()
  return self.modem ~= nil and rednet.isOpen(self.modem)
end

--- Register a request handler. fn(args, ctx) returns data, or nil + error,
--- or Server.DEFER and later calls ctx.reply(ok, dataOrErr).
--- ctx = { sender = computerId, op = op, reply = function(ok, data) }
function Server:handle(op, fn)
  self.handlers[op] = fn
end

--- Advertise a topic that clients can subscribe to.
function Server:topic(name)
  self.topics[name] = true
end

function Server:ops()
  local list = {}
  for op in pairs(self.handlers) do list[#list + 1] = op end
  table.sort(list)
  return list
end

function Server:topicList()
  local list = {}
  for t in pairs(self.topics) do list[#list + 1] = t end
  table.sort(list)
  return list
end

function Server:send(target, msg)
  if not self:isOpen() then return false end
  return transmit(target, msg)
end

--- Feed rednet_message events here.
function Server:onMessage(sender, msg, proto)
  if protocol.kindOf(msg) ~= "req" or not accept(sender, msg, proto) then return false end

  local replied = false
  local ctx = { sender = sender, op = msg.op }
  function ctx.reply(ok, payload)
    if replied then return end
    replied = true
    self:send(sender, protocol.reply(msg.id, ok, payload))
  end

  local fn = self.handlers[msg.op]
  if not fn then
    ctx.reply(false, "unknown op: " .. msg.op)
    return true
  end

  local args = type(msg.args) == "table" and msg.args or {}
  local ok, result, err = pcall(fn, args, ctx)
  if not ok then
    log.error("net: %s from #%d failed: %s", msg.op, sender, tostring(result))
    ctx.reply(false, result)
  elseif result == Server.DEFER then
    -- handler answers later
  elseif result == nil and err ~= nil then
    ctx.reply(false, err)
  else
    ctx.reply(true, result)
  end
  return true
end

--- Send an event to every live subscriber of `topic`. Returns how many.
function Server:publish(topic, data)
  local subs = self.subs[topic]
  if not subs or not self:isOpen() then return 0 end
  local t, n = now(), 0
  local msg = protocol.event(topic, data)
  for id, expires in pairs(subs) do
    if expires < t then
      subs[id] = nil
    else
      self:send(id, msg)
      n = n + 1
    end
  end
  return n
end

--- Number of live subscribers (any topic).
function Server:subscriberCount()
  local seen, n, t = {}, 0, now()
  for _, subs in pairs(self.subs) do
    for id, expires in pairs(subs) do
      if expires >= t and not seen[id] then seen[id], n = true, n + 1 end
    end
  end
  return n
end

---------------------------------------------------------------------------
-- Client
---------------------------------------------------------------------------

local Client = {}
Client.__index = Client
net.Client = Client

--- opts.server: pin a server computer id (false/nil = discover)
--- opts.timeout: seconds before a request fails (default 3)
--- opts.topics: topics to keep subscribed to
--- opts.staleAfter: reconnect when the server has been silent this long
--- opts.onEvent(topic, data), opts.onState(state, info)
function Client.new(opts)
  opts = opts or {}
  return setmetatable({
    pinned = opts.server or nil,
    timeout = opts.timeout or 3,
    staleAfter = opts.staleAfter,   -- seconds of silence before reconnecting (nil = never)
    topics = opts.topics or {},
    onEvent = opts.onEvent,
    onState = opts.onState,
    modem = nil,
    server = nil,       -- computer id once connected
    info = nil,         -- hello payload
    state = "offline",  -- offline | searching | online
    nextId = 0,
    pending = {},       -- id -> { op, cb, deadline, sentAt }
    failures = 0,
    latency = nil,      -- seconds, last round trip
    lastSeen = nil,     -- os.clock() of last message from server
    subRenewAt = nil,
    searchAt = nil,
    helloId = nil,
  }, Client)
end

function Client:setState(state)
  if self.state == state then return end
  self.state = state
  log.info("net: %s%s", state, self.server and (" (#" .. self.server .. ")") or "")
  if self.onState then self.onState(state, self.info) end
end

function Client:open(modemName)
  local ok, err = openModem(modemName)
  self.modem = ok and modemName or nil
  if not ok then
    self.server, self.info = nil, nil
    self:failAll("no modem")
    self:setState("offline")
  end
  return ok, err
end

function Client:isOpen()
  return self.modem ~= nil and rednet.isOpen(self.modem)
end

function Client:failAll(reason)
  local pending = self.pending
  self.pending = {}
  for _, p in pairs(pending) do
    if p.cb then pcall(p.cb, false, reason) end
  end
end

--- Look for the main computer (non-blocking). Broadcasts hello, or sends it
--- straight to the pinned id.
function Client:connect()
  if not self:isOpen() then
    self:setState("offline")
    return false
  end
  self.server, self.info = nil, nil
  self:setState("searching")
  self.nextId = self.nextId + 1
  local id = self.nextId
  self.helloId = id
  self.pending[id] = {
    op = "hello",
    deadline = now() + self.timeout,
    sentAt = now(),
    cb = function(ok, data, sender)
      if self.helloId ~= id then return end
      if ok then
        self.server, self.info = sender, data
        self.lastSeen = now()
        self.failures = 0
        self.subRenewAt = 0       -- subscribe on next tick
        self:setState("online")
      else
        self.searchAt = now() + 1 -- retry soon
      end
    end,
  }
  transmit(self.pinned, protocol.request(id, "hello"))
  return true
end

--- Send a request. cb(ok, dataOrErr) is called exactly once.
function Client:request(op, args, cb)
  if self.state ~= "online" or not self.server then
    if cb then cb(false, "not connected") end
    return false
  end
  self.nextId = self.nextId + 1
  local id = self.nextId
  self.pending[id] = { op = op, cb = cb, deadline = now() + self.timeout, sentAt = now() }
  transmit(self.server, protocol.request(id, op, args))
  return true
end

--- Does the connected server support `op`?
function Client:supports(op)
  if not self.info or type(self.info.ops) ~= "table" then return false end
  for _, name in ipairs(self.info.ops) do
    if name == op then return true end
  end
  return false
end

function Client:subscribe()
  if #self.topics == 0 then return end
  self.subRenewAt = now() + 1e9  -- until the reply says otherwise
  self:request("sub", { topics = self.topics }, function(ok, data)
    if ok and type(data) == "table" and data.ttl then
      self.subRenewAt = now() + math.max(5, data.ttl * 0.6)
    else
      self.subRenewAt = now() + 5
    end
  end)
end

--- Feed rednet_message events here.
function Client:onMessage(sender, msg, proto)
  local kind = protocol.kindOf(msg)
  if (kind ~= "res" and kind ~= "evt") or not accept(sender, msg, proto) then return false end
  if kind == "res" then
    local p = self.pending[msg.id]
    if not p then return true end
    -- Only the server we're talking to may answer (any server may answer hello).
    if p.op ~= "hello" and sender ~= self.server then return true end
    self.pending[msg.id] = nil
    self.latency = now() - p.sentAt
    self.lastSeen = now()
    self.failures = 0
    if p.cb then
      local ok, err = pcall(p.cb, msg.ok, msg.ok and msg.data or msg.err, sender)
      if not ok then log.error("net: %s callback: %s", p.op, tostring(err)) end
    end
    return true
  elseif kind == "evt" then
    if sender ~= self.server then return true end
    self.lastSeen = now()
    if self.onEvent then
      local ok, err = pcall(self.onEvent, msg.topic, msg.data)
      if not ok then log.error("net: event %s: %s", msg.topic, tostring(err)) end
    end
    return true
  end
  return false
end

--- Call about once a second: expires requests, renews subscriptions, and
--- reconnects after repeated failures.
function Client:tick()
  local t = now()
  for id, p in pairs(self.pending) do
    if t > p.deadline then
      self.pending[id] = nil
      if p.op ~= "hello" then self.failures = self.failures + 1 end
      if p.cb then pcall(p.cb, false, "timed out") end
    end
  end

  if not self:isOpen() then
    self:setState("offline")
    return
  end

  if self.state == "online" then
    local silent = self.staleAfter and self.lastSeen and (t - self.lastSeen) > self.staleAfter
    if self.failures >= 3 or silent then
      log.warn("net: lost contact with #%s", tostring(self.server))
      self.failures = 0
      self:connect()
    elseif self.subRenewAt and t >= self.subRenewAt then
      self:subscribe()
    end
  elseif self.state == "offline" or (self.searchAt and t >= self.searchAt) then
    self.searchAt = nil
    self:connect()
  end
end

return net
