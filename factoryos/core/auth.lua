-- core/auth.lua
-- Factory identity and signed network messages.
--
-- Ender modems reach every computer in the world, so separate FactoryOS
-- installs (other players, other factories) would otherwise all talk on the
-- same rednet protocol. Each factory has a key, kept in
-- <root>/config/auth.cfg on every computer of that factory:
--   { id = "16 hex", name = "My Factory", secret = "64 hex", created = epoch ms }
-- The main computer creates it on its first start (init with create = true)
-- and is the only one that hands it out: onto installer floppies and onto
-- pocket remotes put in its disk drive (services/provision.lua). auth.cfg is
-- a secret: anyone holding it can talk to the factory.
--
-- Traffic is scoped by factory id (rednet protocol "factoryos/<id>", main's
-- hostname "factoryos-main/<id>"), and every message carries
--   msg.auth = { f = factory id, s = sender computer id, ts = os.epoch("utc"),
--                n = nonce, mac = HMAC-SHA-256(secret, encode(msg) .. f, s, ts, n) }
-- where encode() is a canonical serialization (sorted keys), so the MAC does
-- not depend on table iteration order. verify() drops messages that are
-- unsigned, for another factory, from a different sender than they claim,
-- older (or newer) than WINDOW_MS, replayed (nonce seen before), or whose
-- MAC doesn't match. core/net.lua signs and verifies everything it sends.
--
--   local auth = require("core.auth")
--   if not auth.init(ROOT) then auth.showNotPaired("building node") return end

local sha256 = require("core.sha256")

local auth = {}

auth.FILE = "config/auth.cfg"         -- relative to the FactoryOS root
auth.DISK_FILE = "auth.cfg"           -- at the root of an installer floppy
auth.BASE_PROTOCOL = "factoryos"
auth.BASE_HOSTNAME = "factoryos-main"
auth.WINDOW_MS = 60 * 1000            -- accepted clock skew / message age
auth.DEFAULT_NAME = "My Factory"

local state = {
  key = nil,          -- { id, name, secret, created }
  path = nil,         -- where it was loaded from
  boot = nil,         -- random per-start nonce prefix
  counter = 0,
  seen = {},          -- sender -> { [nonce] = ts }
  seenCount = {},     -- sender -> number of nonces cached
  rejects = {},       -- sender -> { reason, at, count }
}

--- Milliseconds since the epoch (replaceable in tests).
auth.clock = function() return os.epoch("utc") end

---------------------------------------------------------------------------
-- Randomness
---------------------------------------------------------------------------

local seeded = false
--- `n` random hex chars. math.random is seeded from the clock, the computer
--- id and a table address, then every chunk is run through SHA-256 together
--- with fresh clock readings, so ids from computers started together differ.
function auth.randomHex(n)
  local id = os.getComputerID and os.getComputerID() or 0
  if not seeded then
    seeded = true
    local seed = (os.epoch and os.epoch("utc") or os.time()) + id * 7919
      + math.floor((os.clock() * 1000) % 100000)
    math.randomseed(seed % 2147483647)
  end
  local out = {}
  local len = 0
  while len < n do
    local parts = { tostring({}), tostring(os.clock()), tostring(id), tostring(len) }
    if os.epoch then parts[#parts + 1] = tostring(os.epoch("utc")) end
    for _ = 1, 8 do parts[#parts + 1] = tostring(math.random(0, 2147483646)) end
    local h = sha256.hex(table.concat(parts, "|"))
    out[#out + 1] = h
    len = len + #h
  end
  return table.concat(out):sub(1, n)
end

---------------------------------------------------------------------------
-- Key file
---------------------------------------------------------------------------

local function readFile(path)
  if not fs.exists(path) or fs.isDir(path) then return nil end
  local h = fs.open(path, "r")
  if not h then return nil end
  local data = h.readAll() or ""
  h.close()
  return data
end

local function writeFile(path, data)
  local dir = fs.getDir(path)
  if dir ~= "" and not fs.exists(dir) then fs.makeDir(dir) end
  local h = fs.open(path, "w")
  if not h then return false end
  h.write(data)
  h.close()
  return true
end

--- Is `key` a usable factory key table?
function auth.valid(key)
  return type(key) == "table"
    and type(key.id) == "string" and key.id:match("^%x+$") ~= nil and #key.id >= 8
    and type(key.secret) == "string" and #key.secret >= 32
end

--- A new key (random id + secret).
function auth.generate(name)
  return {
    id = auth.randomHex(16),
    name = (type(name) == "string" and name ~= "") and name or auth.DEFAULT_NAME,
    secret = auth.randomHex(64),
    created = os.epoch and os.epoch("utc") or 0,
  }
end

--- Read a key file; nil + reason when missing or broken.
function auth.load(path)
  local raw = readFile(path)
  if not raw then return nil, "missing" end
  local key = textutils.unserialize(raw)
  if not auth.valid(key) then return nil, "broken" end
  if type(key.name) ~= "string" or key.name == "" then key.name = auth.DEFAULT_NAME end
  return key
end

--- Serialized key file contents.
function auth.serialize(key)
  return textutils.serialize({ id = key.id, name = key.name, secret = key.secret, created = key.created })
end

function auth.save(path, key)
  return writeFile(path, auth.serialize(key))
end

--- Load <root>/config/auth.cfg and make it the key this computer uses.
--- opts.create: make (and save) a new key when there is none (main only);
--- opts.name: its factory name. Returns the key, or nil + reason.
function auth.init(root, opts)
  opts = opts or {}
  local path = fs.combine(root or "/factoryos", auth.FILE)
  local key, why = auth.load(path)
  if not key and opts.create then
    if why == "broken" and fs.exists(path) then
      -- Keep the broken file for inspection instead of silently losing it.
      pcall(fs.delete, path .. ".broken")
      pcall(fs.move, path, path .. ".broken")
    end
    key = auth.generate(opts.name)
    if not auth.save(path, key) then return nil, "could not write " .. path end
  end
  if not key then return nil, why end
  state.path = path
  auth.set(key)
  return key
end

--- Use `key` (a table as in auth.cfg; nil = none). Clears the replay cache.
function auth.set(key)
  state.key = key
  state.boot = state.boot or auth.randomHex(8)
  state.seen, state.seenCount, state.rejects = {}, {}, {}
end

function auth.key() return state.key end
function auth.paired() return state.key ~= nil end
function auth.factoryId() return state.key and state.key.id end
function auth.name() return state.key and state.key.name end
function auth.path() return state.path end

--- Short, safe-to-show fingerprint of a key's secret (tells keys apart).
function auth.fingerprint(key)
  key = key or state.key
  if not key then return nil end
  return sha256.hex("fingerprint|" .. key.secret):sub(1, 8)
end

--- Rename the factory (the key stays the same). Saves when loaded from a file.
function auth.rename(name)
  if not state.key or type(name) ~= "string" or name == "" then return false end
  state.key.name = name
  if state.path then return auth.save(state.path, state.key) end
  return true
end

--- New secret for this factory (same id and name). Every other computer has
--- to be given the new auth.cfg (installer disk / main's disk drive).
function auth.rotate()
  if not state.key then return nil end
  local key = { id = state.key.id, name = state.key.name, secret = auth.randomHex(64),
                created = os.epoch and os.epoch("utc") or 0 }
  if state.path and not auth.save(state.path, key) then return nil end
  auth.set(key)
  return key
end

---------------------------------------------------------------------------
-- Names on the network
---------------------------------------------------------------------------

--- rednet protocol of this factory (or of factory `id`).
function auth.protocol(id)
  id = id or auth.factoryId()
  return id and (auth.BASE_PROTOCOL .. "/" .. id) or nil
end

--- rednet hostname main registers under.
function auth.hostname(id)
  id = id or auth.factoryId()
  return id and (auth.BASE_HOSTNAME .. "/" .. id) or nil
end

---------------------------------------------------------------------------
-- Canonical encoding
---------------------------------------------------------------------------

local format = string.format

local function encodeValue(v, out, depth)
  local t = type(v)
  if t == "string" then
    out[#out + 1] = "s" .. #v .. ":"
    out[#out + 1] = v
  elseif t == "number" then
    local s
    if v ~= v then s = "nan"
    elseif v == math.huge then s = "inf"
    elseif v == -math.huge then s = "-inf"
    elseif v == math.floor(v) and v > -2^53 and v < 2^53 then s = format("%.0f", v)
    else s = format("%.17g", v) end
    out[#out + 1] = "d" .. s .. ";"
  elseif t == "boolean" then
    out[#out + 1] = v and "T" or "F"
  elseif t == "nil" then
    out[#out + 1] = "N"
  elseif t == "table" then
    if depth > 64 then error("auth.encode: table nested too deep", 0) end
    local entries = {}
    for k, val in pairs(v) do
      local kb, vb = {}, {}
      encodeValue(k, kb, depth + 1)
      encodeValue(val, vb, depth + 1)
      entries[#entries + 1] = { table.concat(kb), table.concat(vb) }
    end
    table.sort(entries, function(a, b) return a[1] < b[1] end)
    out[#out + 1] = "{"
    for _, e in ipairs(entries) do
      out[#out + 1] = e[1]
      out[#out + 1] = e[2]
    end
    out[#out + 1] = "}"
  else
    error("auth.encode: can't send a " .. t, 0)
  end
end

--- Canonical string form of a message value: the same for equal values,
--- whatever order a table's keys come out of pairs().
function auth.encode(v)
  local out = {}
  encodeValue(v, out, 0)
  return table.concat(out)
end

---------------------------------------------------------------------------
-- Sign / verify
---------------------------------------------------------------------------

local function macFor(secret, msg, a)
  local saved = msg.auth
  msg.auth = nil
  local ok, body = pcall(auth.encode, msg)
  msg.auth = saved
  if not ok then return nil, body end
  return sha256.hmacHex(secret, body .. "\0" .. tostring(a.f) .. "\0" .. tostring(a.s)
    .. "\0" .. tostring(a.ts) .. "\0" .. tostring(a.n))
end

--- Add msg.auth (signs the whole table). Returns msg, or nil + error when
--- this computer has no key.
function auth.sign(msg, key)
  key = key or state.key
  if not key then return nil, "not paired" end
  state.boot = state.boot or auth.randomHex(8)
  state.counter = state.counter + 1
  local a = {
    f = key.id,
    s = os.getComputerID(),
    ts = auth.clock(),
    n = state.boot .. ":" .. state.counter,
  }
  msg.auth = nil
  local mac, err = macFor(key.secret, msg, a)
  if not mac then return nil, err end
  a.mac = mac
  msg.auth = a
  return msg
end

local function constantEq(a, b)
  if #a ~= #b then return false end
  local diff = 0
  for i = 1, #a do
    if a:byte(i) ~= b:byte(i) then diff = diff + 1 end
  end
  return diff == 0
end

--- Forget nonces older than the window (they'd fail the age check anyway).
local function prune(sender, now)
  local seen = state.seen[sender]
  if not seen then return end
  local n = 0
  for nonce, ts in pairs(seen) do
    if now - ts > auth.WINDOW_MS * 2 then seen[nonce] = nil else n = n + 1 end
  end
  state.seenCount[sender] = n
end

local function reject(sender, reason)
  local r = state.rejects[sender]
  if not r then
    r = { count = 0 }
    state.rejects[sender] = r
  end
  r.reason, r.at, r.count = reason, auth.clock(), r.count + 1
  return false, reason
end

--- Check a received message. `sender` is the rednet sender id. Returns true,
--- or false + reason ("unsigned", "other factory", "wrong sender", "too old",
--- "replayed", "bad signature", "not paired").
function auth.verify(msg, sender, key)
  key = key or state.key
  if not key then return false, "not paired" end
  if type(msg) ~= "table" then return false, "unsigned" end
  local a = msg.auth
  if type(a) ~= "table" or type(a.mac) ~= "string" or type(a.ts) ~= "number"
      or type(a.n) ~= "string" or #a.n > 64 then
    return reject(sender, "unsigned")
  end
  if a.f ~= key.id then return false, "other factory" end   -- not ours: ignore quietly
  if a.s ~= sender then return reject(sender, "wrong sender") end
  local now = auth.clock()
  if math.abs(now - a.ts) > auth.WINDOW_MS then return reject(sender, "too old") end
  local seen = state.seen[sender]
  if seen and seen[a.n] then return reject(sender, "replayed") end
  local mac = macFor(key.secret, msg, a)
  if not mac or not constantEq(mac, a.mac) then return reject(sender, "bad signature") end
  if not seen then
    seen = {}
    state.seen[sender] = seen
    state.seenCount[sender] = 0
  end
  seen[a.n] = a.ts
  state.seenCount[sender] = state.seenCount[sender] + 1
  if state.seenCount[sender] > 256 then prune(sender, now) end
  return true
end

--- Computers whose messages were dropped: { {id, reason, ageSeconds, count}, ... },
--- most recent first (for main's Factory menu: they need the current key).
function auth.rejected()
  local list, now = {}, auth.clock()
  for id, r in pairs(state.rejects) do
    list[#list + 1] = { id = id, reason = r.reason, ageSeconds = math.floor((now - r.at) / 1000), count = r.count }
  end
  table.sort(list, function(a, b) return a.ageSeconds < b.ageSeconds end)
  return list
end

---------------------------------------------------------------------------
-- Not paired
---------------------------------------------------------------------------

--- Screen for a computer that has no factory key. `what` names it
--- ("building node", "GPS host", "pocket remote").
function auth.showNotPaired(what, reason)
  local colour = term.isColour and term.isColour()
  term.setBackgroundColor(colors.black)
  term.clear()
  term.setCursorPos(1, 1)
  if colour then term.setTextColor(colors.red) end
  print("Not paired")
  term.setTextColor(colors.white)
  print()
  print(("This %s has no factory key%s, so it can't talk to the main computer.")
    :format(what or "computer", reason == "broken" and " (auth.cfg is damaged)" or ""))
  print()
  if colour then term.setTextColor(colors.lightGray) end
  if pocket or smartglasses then
    print("Put this " .. (pocket and "pocket" or "pair of glasses") .. " into the disk drive next to the main computer to pair it.")
  else
    print("On the main computer, make an installer disk (put a blank floppy in its disk drive), then boot this computer with it and press R.")
  end
  term.setTextColor(colors.white)
end

return auth
