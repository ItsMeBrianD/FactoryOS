-- test/generators_test.lua
-- Generators (services/generators.lua) against a simulated kinetic network with
-- Diesel Generators behind Redstone Relays: starting, stopping, overstress, no
-- fuel, other power sources, lost parts. Fuel tanks. Then the setup page, main's side and
-- screens, and the whole node app. A rough stand-in for the game, not a copy.
-- Run from the repo root (computer/1):  lua test/generators_test.lua
package.path = "./factoryos/?.lua;" .. package.path

local unpack = table.unpack or unpack
table.pack = table.pack or function(...) return { n = select("#", ...), ... } end
local passed, failed = 0, 0
local realPrint, realPcall = print, pcall
local function test(name, fn)
  local ok, err = xpcall(fn, function(e) return debug.traceback(e, 2) end)
  if ok then passed = passed + 1 else failed = failed + 1; realPrint("FAIL " .. name .. ": " .. tostring(err)) end
end
local function eq(a, b, msg)
  if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. ", got " .. tostring(a), 2) end
end

---------------------------------------------------------------------------
-- The network: W.load in SU, W.gen[i] = what generator i gives, W.other = water wheels
---------------------------------------------------------------------------

local W, parts
local GAUGE = "Create_Stressometer_0"
local function relayName(i) return "redstone_relay_" .. i end

local function capacity()
  local c = W.other
  for i, su in ipairs(W.gen) do if not W.signal[i] then c = c + su end end
  return c
end

local function world(o)
  W = { t = 0, load = 0, other = 0, gen = { 1000, 1000, 1000, 1000 }, signal = {}, sides = {}, gone = {}, switches = 0 }
  for k, v in pairs(o or {}) do W[k] = v end
  parts = { [GAUGE] = { type = "Create_Stressometer",
    getStress = function() return capacity() > 0 and W.load or 0 end,   -- no rotation, no load to see
    getStressCapacity = capacity } }
  for i = 1, #W.gen + (W.spare or 0) do
    parts[relayName(i)] = { type = "redstone_relay",
      getOutput = function(side) if side == "front" then return W.signal[i] == true end return W.sides[i .. side] == true end,
      setOutput = function(side, v)
        assert(type(v) == "boolean")
        if side ~= "front" then W.sides[i .. side] = v return end
        if (W.signal[i] or false) ~= v then W.switches = W.switches + 1 end
        W.signal[i] = v
      end }
  end
  for name, t in pairs(W.tanks or {}) do
    parts[name] = { type = "fluid_storage", tanks = function()
      if W.app then coroutine.yield() end   -- waits for a tick, and the event is lost
      return t.amount > 0 and { { name = "createdieselgenerators:diesel", amount = t.amount } } or {}
    end }
  end
end
local function part(n) return not W.gone[n] and parts[n] or nil end

colors = setmetatable({}, { __index = function(_, k) return k end })
keys = setmetatable({}, { __index = function(_, k) return k end })
os.clock = function() return W.t end
os.epoch = function() return W.t * 1000 end
peripheral = {
  getNames = function() local out = {} for n in pairs(parts) do if part(n) then out[#out + 1] = n end end table.sort(out) return out end,
  isPresent = function(n) return part(n) ~= nil end,
  hasType = function(n, t) return part(n) and part(n).type == t end,
  getType = function(n) return part(n) and part(n).type end,
  getMethods = function(n) local out = {} for k in pairs(part(n) or {}) do if k ~= "type" then out[#out + 1] = k end end return out end,
  wrap = part,
  call = function(n, m, ...) local p = part(n) return p and p[m](...) end,
}
package.loaded["core.log"] = { init = function() end, info = function() end, warn = function() end,
  error = function(f, ...) realPrint("LOG " .. f:format(...)) end }

local util = require("core.util")
local Generators = require("services.generators")
local Kinetic = require("adapters.kinetic")

local function config(n, extra)
  local cfg = util.copy(Generators.DEFAULTS)
  for i = 1, n or 4 do cfg.list[i] = { relay = relayName(i), name = "Generator " .. i, mode = "auto" } end
  for k, v in pairs(extra or {}) do cfg[k] = v end
  return cfg
end
local function make(cfg)
  return Generators.new({ cfg = cfg or config(), gauges = function()
    return part(GAUGE) and { Kinetic.new(part(GAUGE), GAUGE, "stress") } or {}
  end })
end
local function run(gens, seconds, each)
  for _ = 1, seconds do W.t = W.t + 1 gens:step() if each then each() end end
end
local function on()
  local out = {}
  for i = 1, #W.gen do out[i] = W.signal[i] and "-" or tostring(i) end
  return table.concat(out)
end

test("low load: stops the last ones, one at a time, and keeps the first", function()
  world({ load = 100 })
  local gens = make()
  run(gens, 29) eq(on(), "1234")
  run(gens, 4) eq(on(), "123-", "after 30 s")
  run(gens, 200) eq(on(), "1---")
  run(gens, 600) eq(W.switches, 3, "stays there")
end)

test("rising load: starts the next one after 3 s, falling load stops it, no flicker", function()
  world({ load = 100 })
  local gens = make()
  run(gens, 200)
  W.load = 850
  run(gens, 2) eq(on(), "1---")
  run(gens, 3) eq(on(), "12--")
  run(gens, 300) eq(on(), "12--", "42%, but 85% without it")
  W.load = 3500
  local worst = 0
  run(gens, 60) eq(on(), "1234")
  W.load = 1700
  run(gens, 300) eq(on(), "123-", "1700 of 2000 would be over 60%")
  local before = W.switches
  for load = 0, 4000, 10 do W.load = load run(gens, 60) assert(capacity() >= math.min(load, 4000), load) end
  eq(W.switches - before, 5, "2 stopped, 3 started")
  before = W.switches
  for load = 4000, 0, -10 do W.load = load run(gens, 60) end
  eq(W.switches - before, 3)
end)

test("any steady load settles", function()
  for _, sizes in ipairs({ { 1000, 1000, 1000, 1000 }, { 200, 3000, 500, 1000 }, { 3000, 200, 200, 200 } }) do
    local total = 0
    for _, v in ipairs(sizes) do total = total + v end
    for load = 0, total, 50 do
      world({ load = load, gen = sizes })
      local gens = make()
      run(gens, 400)
      local before = W.switches
      run(gens, 1000)
      eq(W.switches, before, "load " .. load .. " keeps switching")
      assert(capacity() >= load and capacity() > 0, "enough for " .. load)
      assert(load < capacity() * 0.8 or on() == "1234", "room left at " .. load .. ": " .. on())
    end
  end
end)

test("overstressed: the next one starts at once", function()
  world({ load = 100 })
  local gens = make()
  run(gens, 200)
  W.load = 2500
  run(gens, 1) eq(on(), "12--")
  run(gens, 3) eq(on(), "123-")
end)

test("a short peak doesn't start one, a short dip doesn't stop one", function()
  world({ load = 100 })
  local gens = make()
  run(gens, 200)
  for _ = 1, 20 do W.load = 900 run(gens, 2) W.load = 100 run(gens, 2) end
  eq(on(), "1---")
  W.load = 1000 run(gens, 10) eq(on(), "12--")
  for _ = 1, 20 do W.load = 100 run(gens, 20) W.load = 1000 run(gens, 2) end
  eq(on(), "12--")
end)

test("no fuel: marked, left on, the next one starts; back when it has fuel", function()
  world({ load = 100, gen = { 1000, 0, 1000, 1000 } })
  local gens = make()
  run(gens, 300)
  W.load = 900
  run(gens, 15) eq(on(), "1-3-", "it gave nothing when it was stopped: tried last")
  W.load = 2700
  run(gens, 60) eq(on(), "1234")
  eq(gens:payload().list[2].state, "no power")
  eq(gens:payload().running, 3)
  local before = W.switches
  run(gens, 600) eq(W.switches, before, "no flicker")
  W.gen[2] = 1000
  run(gens, 2) eq(gens:payload().list[2].state, "running")
end)

test("the running one runs dry: another takes over", function()
  world({ load = 100 })
  local gens = make()
  run(gens, 300) eq(on(), "1---")
  W.gen[1] = 0
  run(gens, 5)
  assert(capacity() > 0, on())
  run(gens, 600) assert(capacity() > 0, "still")
  W.gen = { 0, 0, 0, 0 }
  run(gens, 60)
  eq(on(), "1234") eq(gens:payload().problem, "No power: check the fuel")
end)

test("only stops the last source of power when something else turns the network", function()
  world({ load = 0 })
  local gens = make(config(4, { keep = 0 }))
  run(gens, 600) eq(on(), "1---")
  local before = W.switches
  run(gens, 600) eq(W.switches, before, "tried once")
  world({ load = 200, other = 1000 })
  gens = make(config(4, { keep = 0 }))
  run(gens, 600) eq(on(), "----", "something else turns it")
  W.load = 900
  run(gens, 10) eq(on(), "1---")
  world({ load = 200, other = 1000 })
  gens = make(config(4, { keep = 2 }))
  run(gens, 600) eq(on(), "12--")
end)

test("no reading: everything runs; several Stressometers: asks for one", function()
  world({ load = 100 })
  local gens = make()
  run(gens, 200)
  W.gone[GAUGE] = true
  run(gens, 3) eq(on(), "1---")
  run(gens, 5) eq(on(), "1234") eq(gens:payload().problem, "No Stressometer found")
  W.gone = {}
  run(gens, 200) eq(on(), "1---")
  local two = { Kinetic.new(part(GAUGE), GAUGE, "stress"), Kinetic.new(part(GAUGE), "other", "stress") }
  gens.gauges = function() return two end
  run(gens, 10) eq(on(), "1234") eq(gens:payload().problem, "Pick a Stressometer")
  gens.cfg.gauge = GAUGE
  run(gens, 200) eq(on(), "1---")
end)

test("always on, always off, a missing relay, and relays that aren't ours", function()
  world({ load = 100, spare = 1 })
  local cfg = config()
  cfg.list[4].mode, cfg.list[1].mode = "on", "off"
  local gens = make(cfg)
  W.signal[5] = true
  run(gens, 300)
  eq(on(), "---4") eq(W.signal[5], true, "not touched")
  W.load = 900 run(gens, 10) eq(on(), "-2-4")
  W.gone[relayName(3)] = true
  W.load = 3000 run(gens, 30)
  eq(gens:payload().list[3].state, "relay missing") eq(on(), "-2-4")
  W.gone = {}
  gens:stop() eq(on(), "-234", "all but the one that's always off")
end)

test("only the front gives a signal; what other sides still give is taken off", function()
  world({ load = 100, spare = 1 })
  for _, side in ipairs({ "top", "bottom", "left", "right", "back" }) do W.sides["2" .. side], W.sides["5" .. side] = true, true end
  W.signal[2] = true
  local gens = make()
  run(gens, 1)
  for k, v in pairs(W.sides) do assert(not v or k:sub(1, 1) == "5", k) end
  eq(W.sides["5left"], true, "not our relay") eq(on(), "1-34", "still stopped")
  run(gens, 300) eq(on(), "1---")
  for k, v in pairs(W.sides) do assert(not v or k:sub(1, 1) == "5", k) end
end)

test("a restart takes over the relays as they are", function()
  world({ load = 100 })
  run(make(), 300)
  local before = W.switches
  local gens = make()
  run(gens, 300) eq(W.switches, before)
  W.signal = {}   -- world reload: relays send nothing
  run(gens, 300) eq(on(), "1---")
end)

test("a test switches one the other way and back, even on Ctrl+T", function()
  world({ load = 100 })
  local gens = make()
  run(gens, 300)
  local seen
  eq(gens:test(relayName(2), function(r) seen = r eq(on(), "12--") run(gens, 50) eq(on(), "12--") end), true)
  eq(seen, true) eq(on(), "1---")
  eq(pcall(gens.test, gens, relayName(1), function() error("Terminated", 0) end), false)
  eq(on(), "1---") eq(gens.testing, nil)
  eq(gens:test("nope", function() end), false)
end)

---------------------------------------------------------------------------
-- Fuel
---------------------------------------------------------------------------

local Fuel = require("services.fuel")
local function tank(amount)
  world({ tanks = { t = { amount = amount } } })
  local cfg = config(0, { tanks = { { tank = "t", name = "Fuel tank 1", full = false } } })
  local saves = 0
  local fuel = Fuel.new({ cfg = cfg, save = function() saves = saves + 1 end })
  return fuel, W.tanks.t, cfg.tanks[1], function() return saves end
end
local function burn(fuel, t, seconds, perSecond)
  for _ = 1, seconds / 5 do W.t = W.t + 5 t.amount = math.max(0, t.amount - perSecond * 5) fuel:step() end
end

test("fuel: the most seen is full, time left follows the last 5 minutes", function()
  local fuel, t, cfg, saves = tank(0)
  eq(fuel:payload()[1].state, "reading")
  fuel:step() eq(fuel:payload()[1].state, "empty")
  burn(fuel, t, 500, -200)                       -- fills to 100 B
  eq(t.amount, 100000) eq(cfg.seen, 100000) eq(fuel:payload()[1].percent, 100)
  assert(saves() <= 10, "not saved at every reading: " .. saves())
  eq(fuel:payload()[1].minutes, nil, "filling")
  burn(fuel, t, 400, 20)
  local f = fuel:payload()[1]
  eq(f.percent, 92) eq(f.minutes, 76) eq(f.state, "ok")
  eq(Fuel.wordings(f)[1], "92%, 92 B, 1.3 h left")
  burn(fuel, t, 400, 50) eq(fuel:payload()[1].minutes, 24)
end)

test("fuel: low, empty and back, without flicker; missing tank", function()
  local fuel, t = tank(100000)
  fuel:step()
  t.amount = 19000 eq(fuel:step(), true) eq(fuel:payload()[1].state, "low")
  t.amount = 22000 eq(fuel:step(), false, "needs 25%")
  t.amount = 0 fuel:step() eq(fuel:payload()[1].state, "empty")
  t.amount = 30000 fuel:step() eq(fuel:payload()[1].state, "ok")
  W.gone.t = true eq(fuel:step(), true) eq(fuel:payload()[1].state, "tank missing")
  eq(Fuel.wordings(fuel:payload()[1])[1], "tank missing")
  W.gone = {} fuel:step() eq(fuel:payload()[1].state, "ok")
end)

test("main tells about fuel once per step down", function()
  world({ told = {} })
  local nodes = require("services.nodes").new({ onFuel = function(_, _, kind) W.told[#W.told + 1] = kind end })
  for _, s in ipairs({ "ok", "low", "low", "empty", "low", "empty", "tank missing", "empty", "ok", "ok", "low" }) do
    nodes:report(7, { name = "Power", fuel = { { name = "Fuel tank 1", state = s } } })
  end
  eq(table.concat(W.told, " "), "low empty ok low")
  eq(nodes:detail(7).fuel[1].state, "low")
end)

---------------------------------------------------------------------------
-- The whole node app, with the setup page
---------------------------------------------------------------------------

-- (CC's pcall can yield, plain Lua 5.1's can't)
local function yieldingPcall(fn, ...)
  local co = coroutine.create(fn)
  local r = table.pack(coroutine.resume(co, ...))
  while r[1] and coroutine.status(co) == "suspended" do
    r = table.pack(coroutine.resume(co, coroutine.yield(unpack(r, 2, r.n))))
  end
  return unpack(r, 1, r.n)
end

local function encode(v)
  if type(v) ~= "table" then return type(v) == "string" and ("%q"):format(v) or tostring(v) end
  local out = {}
  for k, x in pairs(v) do out[#out + 1] = "[" .. encode(k) .. "]=" .. encode(x) end
  table.sort(out)
  return "{" .. table.concat(out, ",") .. "}"
end

local function ioFs(files)
  local function norm(p) return (p:gsub("^/", "")) end
  return { combine = function(a, b) return norm(a) .. "/" .. b end,
    getDir = function(p) return p:match("^(.*)/") or "" end,
    exists = function(p) return files[norm(p)] ~= nil end, isDir = function() return false end, makeDir = function() end,
    open = function(p, mode)
      p = norm(p)
      if mode == "r" then return files[p] and { readAll = function() return files[p] end, close = function() end } end
      local buf = ""
      return { write = function(s) buf = buf .. s end, close = function() files[p] = buf end }
    end }
end

local function app(files, play)
  local env = { requests = {}, rows = {}, files = files }
  parts.ender = { type = "modem", isWireless = function() return true end }
  fs = ioFs(files)
  textutils = { serialize = encode, unserialize = function(s) local f = loadstring("return " .. s) return f and f() end }
  gps = { locate = function() end }
  local timers, nextTimer, cx, cy = {}, 0, 1, 1
  term = { getSize = function() return 51, 19 end, clear = function() env.rows = {} end, current = function() end,
    setCursorPos = function(a, b) cx, cy = a, b end, getCursorPos = function() return cx, cy end,
    setTextColor = function() end, setBackgroundColor = function() end, setCursorBlink = function() end,
    write = function(s)
      s = tostring(s)
      assert(cx + #s - 1 <= 51, "off the edge: " .. s)
      local r = env.rows[cy] or (" "):rep(51)
      env.rows[cy] = r:sub(1, cx - 1) .. s .. r:sub(cx + #s)
      cx = cx + #s
    end }
  shell = { getRunningProgram = function() return "factoryos/apps/node.lua" end }
  os.getComputerID, os.getComputerLabel = function() return 7 end, function() return "Power" end
  os.setComputerLabel, os.reboot = function() end, function() end
  os.startTimer = function(s) nextTimer = nextTimer + 1 timers[nextTimer] = W.t + s return nextTimer end
  os.cancelTimer = function(id) timers[id] = nil end
  os.pullEventRaw = coroutine.yield
  os.pullEvent = function(filter)
    while true do
      local e = { coroutine.yield() }
      if e[1] == "terminate" then error("Terminated", 0) end
      if not filter or e[1] == filter then return unpack(e) end
    end
  end
  pcall = yieldingPcall
  read = function() return env.typed end
  sleep = function(s)
    local id = os.startTimer(s)
    repeat local _, i = os.pullEvent("timer") until i == id
  end
  print = function() end
  parallel = { waitForAny = function(...)
    local tasks, ev = {}, {}
    for i, fn in ipairs({ ... }) do tasks[i] = coroutine.create(fn) end
    while true do
      for _, t in ipairs(tasks) do
        local ok, err = coroutine.resume(t, unpack(ev))
        if not ok then error(err, 0) end
        if coroutine.status(t) == "dead" then return end
      end
      ev = { coroutine.yield() }
    end
  end }
  package.loaded["core.net"] = { Client = { new = function()
    local c = { state = "offline", server = 1 }
    function c:open() return true end
    function c:connect() self.state = "online" self.onState("online") end
    function c:supports(op) return op:find("^nodes") ~= nil end
    function c:tick() end
    function c:onMessage() end
    function c:request(op, args, cb) env.requests[#env.requests + 1] = { op = op, args = args } if cb then cb(true, {}) end end
    return c
  end } }
  package.loaded["core.auth"] = { init = function() return {} end }
  local co = coroutine.create(assert(loadfile("factoryos/apps/node.lua")))
  function env.send(...)
    if coroutine.status(co) == "dead" then return end
    local ok, err = coroutine.resume(co, ...)
    assert(ok, err)
  end
  env.send()
  function env.run(seconds)
    local stop = W.t + seconds
    while W.t < stop do
      W.t = W.t + 0.5
      local due = {}
      for id, at in pairs(timers) do if at <= W.t then due[#due + 1] = id end end
      table.sort(due)
      for _, id in ipairs(due) do if timers[id] then timers[id] = nil env.send("timer", id) end end
    end
  end
  function env.key(k) env.send("key", k) end
  function env.screen()
    local out = {}
    for y = 1, 19 do out[y] = env.rows[y] or "" end
    local s = table.concat(out, "\n")
    if os.getenv("DUMP") then realPrint(s .. "\n" .. ("="):rep(51)) end
    return s
  end
  env.dead = function() return coroutine.status(co) == "dead" end
  local ok, err = realPcall(play, env)
  print, pcall = realPrint, realPcall
  assert(ok, err)
end

local function has(screen, text) assert(screen:find(text, 1, true), "no '" .. text .. "' in\n" .. screen) end

test("app: add, name and test a generator on the setup page, then it switches", function()
  world({ load = 100, gen = { 1000, 1000 }, app = true, tanks = { ["create:fluid_tank_0"] = { amount = 144000 } } })
  local files = { ["factoryos/config/node.cfg"] = encode({ name = "Power" }) }
  app(files, function(env)
    env.run(3)
    has(env.screen(), "G generators")
    env.send("char", "g")
    has(env.screen(), "Add a generator...")
    env.key("enter")                                     -- the only row that opens first
    has(env.screen(), "redstone_relay_1")
    env.send("char", "t")
    eq(W.signal[1], true, "test stops it")
    has(env.screen(), "Watch which generator")
    env.run(5)
    eq(W.signal[1], false, "and lets it run again")
    env.key("enter")
    has(env.screen(), "Generator 1")
    assert(not env.screen():find("missing"), "known at once")
    env.key("down") env.key("enter")
    env.key("enter")                                     -- in use: says so
    has(env.screen(), "is Generator 1 already")
    env.key("enter")
    env.key("down") env.key("enter")
    has(env.screen(), "Generator 2")
    env.key("up") env.key("enter")                       -- open Generator 1
    has(env.screen(), "automatic")
    env.typed = "Big Bertha"
    env.key("enter")
    has(env.screen(), "Big Bertha")
    env.key("backspace")
    env.run(60)
    local screen = env.screen()
    has(screen, "Big Bertha") has(screen, "running") has(screen, "stopped") has(screen, "load 10% now")
    has(screen, "Stop one if the rest stay under") has(screen, "Always keep running")
    eq(on(), "1-", "switches while the page is open")
    for _ = 1, 3 do env.key("down") end                  -- Generator 2, Add a generator, Add a fuel tank
    env.key("enter")
    has(env.screen(), "Looking...")
    env.run(3)
    has(env.screen(), "create:fluid_tank_0") has(env.screen(), "144 B Diesel")
    env.key("enter")
    has(env.screen(), "Fuel tank 1")
    env.run(7)
    has(env.screen(), "100%, 144 B") has(env.screen(), "Warn when fuel is under")
    env.key("enter")                                     -- the new tank is selected
    has(env.screen(), "144 B (most seen so far)")
    env.key("end") env.key("up") env.key("enter")        -- full at
    env.send("char", "2") env.send("char", "8") env.send("char", "8") env.key("enter")
    env.run(7)
    has(env.screen(), "50%, 144 B")
    W.tanks["create:fluid_tank_0"].amount = 28800
    env.run(7)
    env.key("backspace")
    has(env.screen(), "10%, 28 B")
    env.key("backspace")
    env.run(2)
    has(env.screen(), "1 of 2 running, load 10%") has(env.screen(), "Fuel      10%, 28 B")
    local cfg = textutils.unserialize(files["factoryos/config/generators.cfg"])
    eq(cfg.list[1].name, "Big Bertha") eq(cfg.list[2].relay, "redstone_relay_2")
    local last
    for _, r in ipairs(env.requests) do if r.op == "nodes.report" then last = r.args end end
    eq(last.fuel[1].state, "low") eq(last.fuel[1].name, "Fuel tank 1") eq(cfg.tanks[1].full, 288000)
    eq(last.generators.list[1].name, "Big Bertha") eq(last.generators.list[2].state, "stopped")
    env.send("terminate")
    eq(env.dead(), true) eq(on(), "12", "all run when the program ends")
  end)
end)

test("app: reorder, change places, mode, remove; Q lets them run", function()
  world({ load = 100, gen = { 1000, 1000 } })
  local cfg = config(2)
  local files = { ["factoryos/config/node.cfg"] = encode({ name = "Power" }), ["factoryos/config/generators.cfg"] = encode(cfg) }
  app(files, function(env)
    local function saved() return textutils.unserialize(files["factoryos/config/generators.cfg"]).list end
    env.run(60) eq(on(), "1-")
    env.send("char", "g")
    env.key("down") env.key("enter")                     -- Generator 2
    env.key("end") env.key("up") env.key("enter")        -- earlier
    eq(saved()[1].name, "Generator 2")
    env.key("backspace") env.key("home") env.key("enter")   -- Generator 2 again, now first
    env.key("home") env.key("down") env.key("enter")     -- its relay
    env.key("home") env.key("enter")                     -- relay 1: they change places
    eq(saved()[1].relay, relayName(1)) eq(saved()[2].relay, relayName(2))
    env.key("home") env.key("down") env.key("down") env.key("enter") env.key("enter")
    eq(saved()[1].mode, "off")
    env.run(10)
    eq(on(), "-2")
    env.key("end") env.key("enter")                      -- remove: it runs again
    eq(#saved(), 1) eq(on(), "12")
    env.key("backspace")
    env.send("char", "q")
    eq(env.dead(), true) eq(on(), "12")
  end)
end)

test("app: a building without relays says what to put down", function()
  world({ gen = {} })
  app({ ["factoryos/config/node.cfg"] = encode({ name = "Power" }) }, function(env)
    env.run(2)
    assert(not env.screen():find("of 0 running"))
    env.send("char", "g") env.key("enter")
    has(env.screen(), "No Redstone Relay found")
  end)
end)

---------------------------------------------------------------------------
-- Main's side
---------------------------------------------------------------------------

local FUEL = { { name = "Fuel tank 1", state = "low", percent = 18, amount = 51800, minutes = 25 } }
local PAYLOAD = { percent = 62, running = 2, total = 4, list = { { name = "Generator 1", state = "running", mode = "auto" },
  { name = "Big Bertha", state = "no power", mode = "auto" }, { name = "Generator 3", state = "relay missing", mode = "auto" },
  { name = "Generator 4", state = "stopped", mode = "auto" } } }

test("main keeps the generators of a building and shows them", function()
  world()
  local Nodes = require("services.nodes")
  local nodes = Nodes.new()
  nodes:report(7, { name = "Power", generators = PAYLOAD, fuel = FUEL })
  eq(nodes:detail(7).generators.list[2].name, "Big Bertha")
  local Screen = require("ui.screen")
  local View = require("views.buildings_view")
  for _, size in ipairs({ { 18, 12 }, { 29, 12 }, { 57, 24 }, { 100, 40 } }) do
    local w, h, rows, cx, cy = size[1], size[2], {}, 1, 1
    local mon = setmetatable({ getSize = function() return w, h end, isColour = function() return true end,
      setCursorPos = function(a, b) cx, cy = a, b end, getCursorPos = function() return cx, cy end,
      write = function(s)
        s = tostring(s)
        assert(cx >= 1 and cx + #s - 1 <= w, "off the edge: " .. s)
        local r = rows[cy] or (" "):rep(w)
        rows[cy] = r:sub(1, cx - 1) .. s .. r:sub(cx + #s)
        cx = cx + #s
      end }, { __index = function() return function() end end })
    mon.getTextScale, mon.setTextScale = function() return 1 end, function() end
    window = { create = function() return mon end }
    local s = Screen.new(mon, { theme = require("ui.theme"), scale = 1 })
    local view = View.new({ nodes = nodes })
    view.open = 7
    s:frame(function() view:draw(s) end)
    local all = {}
    for y = 1, h do all[y] = rows[y] or "" end
    all = table.concat(all, "\n")
    if os.getenv("DUMP") then realPrint(all .. "\n" .. ("="):rep(w)) end
    if h >= 24 then has(all, "Big Bertha") has(all, "relay missing") has(all, "18%") end
  end
  nodes:report(7, { name = "Power" })
  eq(nodes:detail(7).generators, nil)
end)

test("pocket lists them; the node's monitor counts them", function()
  local Pocket = require("views.pocket_buildings")
  local tab = Pocket.new({ client = {} })
  tab.open, tab.detail = 7, { name = "Power", generators = PAYLOAD, fuel = FUEL }
  tab:rebuild()
  local found
  for _, row in ipairs(tab.list.rows) do if row.text == "Big Bertha" then found = row end end
  local right
  for _, row in ipairs(tab.list.rows) do if row.text == "Fuel tank 1" then right = row.right end end
  eq(right, "18%, 25 min")
  eq(found.right, "no power") eq(found.colour, "warn")
  local lines = require("ui.node_status").lines({ name = "Power", generators = PAYLOAD })
  eq(lines[#lines][1][1], "2 of 4 generators on")
  lines = require("ui.node_status").lines({ name = "Power", fuel = FUEL[1] })
  eq(lines[#lines][1][3], "fuel 18%, 25 min") eq(lines[#lines][2], "orange")
end)

test("the node file set has the new files", function()
  local have = {}
  for _, p in ipairs(require("core.nodefiles").FILES) do have[p] = true end
  assert(have["services/generators.lua"] and have["ui/generator_setup.lua"] and have["ui/menu.lua"] and have["services/fuel.lua"] and have["ui/number_field.lua"])
end)

print(("%d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
