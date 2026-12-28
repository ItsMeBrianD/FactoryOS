-- test/glasses_test.lua
-- Smart glasses (apps/glasses.lua): what the corner display says, where the
-- markers go, that only changes are sent to the Overlay Module, and the whole
-- app running against a mock pair of glasses and a mock main computer.
-- The mock module knows the fields of Advanced Peripherals 0.8.2a and fails
-- on any other. Run from the repo root (computer/1):  lua test/glasses_test.lua
package.path = "./factoryos/?.lua;" .. package.path

local clock = 0
os.clock = function() return clock end
os.epoch = function() return math.floor(clock * 1000) end
colors = setmetatable({}, { __index = function(_, k) return k end })
keys = setmetatable({}, { __index = function(_, k) return k end })

local passed, failed = 0, 0
local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then passed = passed + 1 else failed = failed + 1; print("FAIL " .. name .. ": " .. tostring(err)) end
end
local function eq(a, b, msg)
  if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. ", got " .. tostring(a), 2) end
end
local function near(a, b, msg)
  if math.abs(a - b) > 1e-4 then error((msg or "") .. " expected " .. b .. ", got " .. a, 2) end
end

---------------------------------------------------------------------------
-- Mock Overlay Module (fields and ranges from the 0.8.2a source)
---------------------------------------------------------------------------

local BASE = { enabled = "boolean", gui = "boolean", relativePosition = "boolean", relativeRotation = "boolean",
  opacity = { 0, 1 }, color = { -1, 0xffffff }, x = "number", y = "number", z = "number",
  rotX = { 0, 360 }, rotY = { 0, 360 }, rotZ = { 0, 360 } }
local SOLID = { culling = "boolean", depthTest = "boolean", depthMask = "boolean" }
local FIELDS = {
  Text = { SOLID, { content = "string", fontSize = { 0, 128 }, shadow = "boolean", center = "boolean" } },
  Box = { SOLID, { sizeX = "number", sizeY = "number", sizeZ = "number" } },
  Rectangle = { { sizeX = { 0, 1e9 }, sizeY = { 0, 1e9 } } },
}

local function newModule(old)
  local m = { objects = {}, sent = 0, nextId = 0, eye = { 0, 65, 0 }, size = { 1920, 1080, 4 } }
  local function make(kind, props)
    local fields = {}
    for k, v in pairs(BASE) do fields[k] = v end
    for _, set in ipairs(FIELDS[kind]) do for k, v in pairs(set) do fields[k] = v end end
    if old then fields.gui = nil end
    local obj = { kind = kind, props = {} }
    local function set(k, v)
      local rule = fields[k]
      assert(rule or old, kind .. " has no field " .. k)
      if type(rule) == "table" then
        assert(type(v) == "number" and v >= rule[1] and v <= rule[2], k .. " out of range: " .. tostring(v))
      elseif rule then assert(type(v) == rule, k .. " must be a " .. rule) end
      assert(v == v, k .. " is NaN")
      obj.props[k] = v
    end
    for k in pairs(fields) do
      obj["set" .. k:sub(1, 1):upper() .. k:sub(2)] = function(v) m.sent = m.sent + 1 set(k, v) end
    end
    for _, r in ipairs({ "X", "Y", "Z" }) do obj["setRot" .. r .. "LerpSteps"] = function(n) obj["glide" .. r] = n end end
    m.nextId = m.nextId + 1
    local id = m.nextId
    obj.getId = function() return id end
    for k, v in pairs(props) do set(k, v) end
    m.objects[id] = obj
    m.sent = m.sent + 1
    return obj
  end
  for kind in pairs(FIELDS) do m["create" .. kind] = function(p) return make(kind, p) end end
  m.removeObject = function(id) local had = m.objects[id] ~= nil m.objects[id] = nil return had end
  m.clear = function() m.objects = {} end
  m.getObjectsCount = function() local n = 0 for _ in pairs(m.objects) do n = n + 1 end return n end
  m.getEyePosition = function() return unpack(m.eye) end
  m.getGuiSize = function() return unpack(m.size) end
  m.texts = function(gui)
    local out = {}
    for _, o in pairs(m.objects) do
      if o.kind == "Text" and (o.props.gui or false) == gui then out[o.props.content] = o end
    end
    return out
  end
  return m
end

---------------------------------------------------------------------------
-- hud
---------------------------------------------------------------------------

local hud = require("ui.hud")
local util = require("core.util")
local Overlay = require("ui.overlay")

local function sample()
  return {
    online = true,
    map = { entities = {
      { kind = "main", id = 1, name = "Main", x = 0, y = 64, z = 0, status = "ok" },
      { kind = "building", id = 5, name = "Smelter", x = 100, y = 64, z = 0, status = "offline" },
      { kind = "building", id = 6, name = "Crushers", x = 0, y = 64, z = -50, status = "crit" },
      { kind = "building", id = 7, name = "Farm", x = 9, y = 64, z = 9, status = "warn" },
      { kind = "building", id = 8, name = "Store", x = 1, y = 64, z = 1, status = "ok" },
      { kind = "building", id = 9, name = "Lost", status = "offline" },
      { kind = "gps", id = 3, name = "GPS", x = 5, y = 200, z = 5, status = "offline" },
    } },
    health = { gauges = {
      { name = "node5:s_0", status = "stopped", severity = 2, text = "Stopped: Smelter" },
      { name = "node6:s_0", status = "over", severity = 2, text = "Overstressed: Crushers 9/8 SU" },
      { name = "node7:s_0", status = "high", severity = 1, text = "High stress: Farm 95%" },
      { name = "s_1", status = "ok", severity = 0, text = "Mixers" },
    } },
    alerts = { items = { { label = "Iron Ingot", count = 12, threshold = 64, low = true },
      { label = "Coal", count = 900, threshold = 64, low = false } } },
    runs = { { id = "order:1", state = "sending", text = "sending Bread: 3/64 out" } },
  }
end
local function settings(over)
  local cfg = util.copy(hud.DEFAULTS)
  for k, v in pairs(over or {}) do cfg[k] = v end
  return cfg
end
local function texts(lines)
  local out = {}
  for _, l in ipairs(lines) do out[#out + 1] = l.text end
  return table.concat(out, "|")
end

test("corner display: problems, low stock and orders", function()
  eq(texts(hud.lines(sample(), settings())),
    "4 problems, 1 low|Smelter: offline|Lost: offline|Overstressed: Crushers 9/8 SU|High stress: Farm 95%"
    .. "|Low: Iron Ingot 12/64|Sending Bread: 3/64 out")
end)

test("corner display: each section can be switched off, long ones are cut", function()
  eq(texts(hud.lines(sample(), settings({ problems = false, orders = false }))),
    "4 problems, 1 low|Low: Iron Ingot 12/64")
  eq(texts(hud.lines(sample(), settings({ status = false, lowStock = false, orders = false, maxLines = 2 }))),
    "Smelter: offline|+3 more")
  eq(texts(hud.lines({ online = true }, settings())), "All good")
  eq(texts(hud.lines({ online = false, map = sample().map }, settings())), "No link to main")
end)

test("corner display stays on screen in every corner", function()
  local lines = hud.lines(sample(), settings())
  for _, corner in ipairs({ "top-left", "top-right", "bottom-left", "bottom-right" }) do
    local items = hud.panel(lines, settings({ corner = corner, textSize = 0.75 }), 480, 270)
    local p = items[1].props
    assert(p.x - p.sizeX / 2 >= 0 and p.x + p.sizeX / 2 <= 480, corner .. " x")
    assert(p.y - p.sizeY / 2 >= 0 and p.y + p.sizeY / 2 <= 270, corner .. " y")
    eq(p.x > 240, corner:find("right") ~= nil, corner)
    eq(p.y > 135, corner:find("bottom") ~= nil, corner)
  end
  eq(#hud.panel(lines, settings({ corner = "off" }), 480, 270), 0)
  eq(#hud.panel(lines, settings({ corner = "top-right" }), nil, nil), 0, "screen size unknown")
end)

test("only buildings in trouble for a while are marked, offline ones at once", function()
  local since = {}
  local t = hud.troubled(sample())
  eq(#t, 4)
  local first = hud.settled(t, since, 100, 6)
  eq(#first, 2)
  eq(first[1].name, "Smelter")
  eq(#hud.settled(t, since, 107, 6), 4)
  hud.settled({}, since, 108, 6)
  eq(next(since), nil, "forgotten once fine")
end)

test("markers face the wearer and keep their size on screen", function()
  local cfg = settings()
  local b = { { id = 6, name = "Crushers", x = 0, y = 64, z = -50, level = "bad", why = "overstressed" } }
  local function name(eye)
    for _, i in ipairs(hud.markers(b, cfg, eye)) do if i.key == "name6" then return i.props end end
  end
  near(name({ x = 0.5, y = 66.5, z = 0 }).rotY, 0, "from the south")
  near(name({ x = 50, y = 66.5, z = -49.5 }).rotY, 90, "from the east")
  near(name({ x = 0.5, y = 66.5, z = -90 }).rotY, 180, "from the north")
  -- Looking down on it: the sign tips up towards the wearer.
  near(name({ x = 0.5, y = 106.5, z = -9.5 }).rotX, 315)
  near(name({ x = 0.5, y = 66.5, z = 50.5 }).fontSize, 2 * name({ x = 0.5, y = 66.5, z = 0.5 }).fontSize)
  -- Right underneath / inside it: no NaN.
  for _, i in ipairs(hud.markers(b, cfg, { x = 0.5, y = 66.5, z = -49.5 })) do
    for k, v in pairs(i.props) do assert(v == v, k) end
  end
end)

test("markers: warnings, unknown positions, other dimensions, hidden overlay", function()
  local data = sample()
  local all = hud.troubled(data)
  local view = { eye = { x = 0, y = 65, z = 0 }, dimension = "minecraft:overworld" }
  local function marked(cfg, v)
    local out = {}
    for _, i in ipairs(hud.items(data, cfg, v or view, all)) do
      if i.key:match("^name") then out[#out + 1] = i.props.content end
    end
    return table.concat(out, ",")
  end
  eq(marked(settings()), "Smelter,Crushers")
  eq(marked(settings({ markWarnings = true })), "Smelter,Crushers,Farm")
  eq(marked(settings({ markers = false })), "")
  eq(marked(settings(), { eye = view.eye, dimension = "minecraft:the_nether" }), "")
  eq(#hud.items(data, settings({ show = false }), view, all), 0)
end)

---------------------------------------------------------------------------
-- Ancient debris
---------------------------------------------------------------------------

local OreFinder = require("services.ore_finder")

-- A Nether with debris at `blocks` ("x,y,z" -> true), scanned like the mod
-- does: a cube around the eyes' block, offsets from the eyes to block centres.
local function newScanner(blocks, where)
  local s = { scans = 0, limit = 16 }
  s.scanBlocks = function(r)
    s.scans = s.scans + 1
    if r > s.limit then return nil, "Radius is exceed max value" end
    local e = where()
    local out = { { name = "minecraft:netherrack", x = 0.1, y = -1, z = 0.2 } }
    for key in pairs(blocks) do
      local x, y, z = key:match("(%-?%d+),(%-?%d+),(%-?%d+)")
      x, y, z = tonumber(x), tonumber(y), tonumber(z)
      if math.max(math.abs(x - math.floor(e.x)), math.abs(y - math.floor(e.y)), math.abs(z - math.floor(e.z))) <= r then
        out[#out + 1] = { name = "minecraft:ancient_debris", x = x + 0.5 - e.x, y = y + 0.5 - e.y, z = z + 0.5 - e.z }
      end
    end
    if s.after then s.after() end
    return out
  end
  return s
end

local function keysOf(finder)
  local out = {}
  for k in pairs(finder.found) do out[#out + 1] = k end
  table.sort(out)
  return table.concat(out, " ")
end

test("debris: exact blocks, also at negative positions and while walking", function()
  local eye = { x = -10.3, y = 16.62, z = -7.99 }
  local blocks = { ["-15,14,-8"] = true, ["-1,20,3"] = true, ["40,14,0"] = true }
  local s = newScanner(blocks, function() return eye end)
  local f = OreFinder.new()
  f:scan(s, function() return eye end, 0)
  eq(keysOf(f), "-1,20,3 -15,14,-8")
  s.after = function() eye = { x = eye.x + 0.5, y = eye.y, z = eye.z - 0.5 } end   -- sprinting
  f:scan(s, function() return eye end, 5)
  eq(keysOf(f), "-1,20,3 -15,14,-8")
  local n = f:nearest(eye, 1)
  eq(#n, 1)
  eq(n[1].x, -15)
end)

test("debris: dug out disappears, out of range is remembered", function()
  local eye = { x = 0.5, y = 16, z = 0.5 }
  local function where() return eye end
  local blocks = { ["3,15,0"] = true, ["-14,15,0"] = true }
  local s, f = newScanner(blocks, where), OreFinder.new()
  f:scan(s, where, 0)
  blocks["3,15,0"] = nil
  eye = { x = 8.5, y = 16, z = 0.5 }
  f:scan(s, where, 5)
  eq(keysOf(f), "-14,15,0")
end)

test("debris: scans only when that can tell something new", function()
  local eye = { x = 0.5, y = 16, z = 0.5 }
  local function where() return eye end
  local blocks = {}
  local s, f = newScanner(blocks, where), OreFinder.new()
  eq(f:due(eye, 0), true, "first")
  f:scan(s, where, 0)
  eq(f:due(eye, 100), false, "standing still")
  eq(f:due({ x = 9, y = 16, z = 0 }, 1), false, "too soon")
  eq(f:due({ x = 9, y = 16, z = 0 }, 4), true, "moved")
  blocks["2,16,0"] = true
  f:scan(s, where, 10)
  eq(f:due(eye, 14), true, "next to debris")
end)

test("debris: falls back to the free range, a cooldown is no error", function()
  local eye = { x = 0.5, y = 16, z = 0.5 }
  local function where() return eye end
  local s, f = newScanner({ ["5,16,0"] = true }, where), OreFinder.new()
  s.limit = 8
  eq(f:scan(s, where, 0), false)
  assert(f.error)
  eq(f:due(eye, 4), true)
  eq(f:scan(s, where, 4), true)
  eq(keysOf(f), "5,16,0")
  eq(f.error, nil)
  f:scan({ scanBlocks = function() return nil, "scanBlocks is on cooldown" end }, where, 8)
  eq(f.error, nil)
  eq(f.radius, 8)
end)

test("debris: drawn on the block, with a line in the corner, without main too", function()
  local eye = { x = 0.5, y = 16, z = 0.5 }
  local view = { eye = eye, dimension = "minecraft:the_nether",
    finder = { ores = { { x = 3, y = 15, z = -4, distance = 5.4 } } } }
  local items = {}
  for _, i in ipairs(hud.items({ online = false }, settings(), view, {})) do items[i.key] = i.props end
  local box = items["ore3,15,-4"]
  eq(box.x, 3.5) eq(box.y, 15.5) eq(box.z, -3.5) eq(box.depthTest, false)
  eq(items["far3,15,-4"].content, "5m")
  eq(items.line1.content, "Ancient debris: 1, nearest 5m")
  eq(items.line2.content, "No link to main")
  view.finder = { ores = {} }
  eq(hud.items({ online = false }, settings(), view, {})[2].props.content, "No ancient debris nearby")
end)

---------------------------------------------------------------------------
-- Overlay
---------------------------------------------------------------------------

test("overlay sends only what changed, and starts over after a wipe", function()
  local m = newModule()
  local canvas = Overlay.new(m)
  local function item(content) return { { key = "a", type = "Text", props = { gui = true, x = 1, content = content } } } end
  canvas:draw(item("one"))
  eq(m.sent, 1)
  clock = clock + 1
  canvas:draw(item("one"))
  eq(m.sent, 1, "nothing changed")
  canvas:draw(item("two"))
  eq(m.sent, 2)
  assert(m.texts(true).two)
  eq(select(2, next(m.objects)).glideY, 0, "rotation doesn't glide")
  m.clear()                       -- glasses taken off
  clock = clock + 1
  canvas:draw(item("two"))
  assert(m.texts(true).two, "drawn again")
  canvas:draw({})
  eq(m.getObjectsCount(), 0)
end)

test("overlay names the problem on mod versions before 0.8.2", function()
  local ok, err = pcall(Overlay.draw, Overlay.new(newModule(true)),
    { { key = "a", type = "Text", props = { gui = true, content = "x" } } })
  eq(ok, false)
  assert(tostring(err):find("0.8.2a"), err)
end)

---------------------------------------------------------------------------
-- The file set
---------------------------------------------------------------------------

local function ioFs()
  return {
    combine = function(a, b) return (a .. "/" .. b):gsub("//+", "/") end,
    getDir = function(p) return p:match("^(.*)/[^/]*$") or "" end,
    exists = function(p) local f = io.open(p) if f then f:close() end return f ~= nil end,
    isDir = function() return false end,
    makeDir = function() end,
    getSize = function() return 0 end,
    open = function(p, mode)
      local f = io.open(p, mode:sub(1, 1))
      return f and { readAll = function() return f:read("*a") end, close = function() f:close() end }
    end,
  }
end

test("remotes get the glasses app and everything it needs", function()
  fs = ioFs()
  package.loaded["core.pocketfiles"], package.loaded["core.nodefiles"] = nil, nil
  local pocketfiles = require("core.pocketfiles")
  local have = {}
  for _, p in ipairs(pocketfiles.list("./factoryos")) do
    assert(fs.exists("./factoryos/" .. p), "missing " .. p)
    have[p] = true
  end
  for _, p in ipairs({ "apps/glasses.lua", "apps/pocket.lua", "adapters/glasses.lua", "ui/hud.lua",
      "ui/overlay.lua", "ui/glasses_settings.lua", "services/ore_finder.lua" }) do assert(have[p], p) end
end)

test("startup picks the app for the computer it runs on", function()
  local startup = require("core.pocketfiles").STARTUP
  local function runs(env)
    local ran
    env.shell = { run = function(p) ran = p return true end }
    env.print = function() end
    local f = assert(loadstring(startup))
    setfenv(f, env)()
    return ran
  end
  eq(runs({ pocket = {} }), "/factoryos/apps/pocket.lua")
  eq(runs({ smartglasses = {} }), "/factoryos/apps/glasses.lua")
  eq(runs({}), nil)
end)

---------------------------------------------------------------------------
-- The whole app
---------------------------------------------------------------------------

test("app: connects, draws, hides on the hotkey, survives taking the glasses off", function()
  local m = newModule()
  local worn, saved, printed = true, {}, {}
  local dimension = "minecraft:overworld"
  local scanner = newScanner({ ["4,60,0"] = true }, function()
    return { x = m.eye[1], y = m.eye[2], z = m.eye[3] } end)
  local fsMock = ioFs()
  fsMock.combine = function(a, b) return ((a .. "/" .. b):gsub("//+", "/")) end
  fs = fsMock
  shell = { getRunningProgram = function() return "factoryos/apps/glasses.lua" end }
  smartglasses = { isEquipped = function() return worn end,
    getOwner = function() return { dimension = dimension } end }
  local modules = { ["advancedperipherals:overlay"] = m }
  peripheral = {
    getNames = function() return { "back", "left" } end,
    hasType = function(n, t) return n == "left" and t == "geo_scanner" end,
    wrap = function(n) return n == "left" and scanner or nil end,
    call = function(side, fn, id)
      assert(side == "back")
      if fn == "getModule" then return modules[id] end
      return fn == "hasModule"
    end,
  }
  local rows = {}
  local x, y = 1, 1
  term = { getSize = function() return 39, 13 end, clear = function() end, isColour = function() return true end,
    setCursorPos = function(a, b) x, y = a, b end, setBackgroundColor = function() end,
    setTextColor = function() end, setVisible = function() end,
    write = function(s)
      local r = rows[y] or (" "):rep(39)
      rows[y] = r:sub(1, x - 1) .. s .. r:sub(x + #s)
      x = x + #s
    end }
  term.current = function() return term end
  window = { create = function() return term end }
  os.date = function() return "12:00" end
  os.getComputerID = function() return 20 end
  local queue, timers, nextTimer = {}, {}, 0
  os.startTimer = function(s) nextTimer = nextTimer + 1 timers[nextTimer] = clock + s return nextTimer end
  os.cancelTimer = function(id) timers[id] = nil end
  os.queueEvent = function(...) queue[#queue + 1] = { ... } end
  os.pullEventRaw = coroutine.yield
  table.pack = table.pack or function(...) return { n = select("#", ...), ... } end
  sleep = function(s) local id = os.startTimer(s) repeat local e, i = coroutine.yield() until e == "timer" and i == id end

  -- Main, answering like services/api.lua and services/map.lua.
  local data, client, NetMock = sample(), nil, {}
  local asked = {}
  local replies = { ["map.list"] = function() return data.map end, ["alerts.list"] = function() return data.alerts end,
    ["health.list"] = function() return data.health end, ["runs.list"] = function() return { runs = data.runs } end }
  NetMock.new = function(opts)
    client = { state = "offline", opts = opts }
    function client:open(name) self.modem = name return true end
    function client:isOpen() return self.modem ~= nil end
    function client:connect() self.state = "online" self.onState("online") end
    function client:supports(op) return replies[op] ~= nil end
    function client:request(op, _, cb) asked[op] = (asked[op] or 0) + 1 cb(true, replies[op]()) end
    function client:tick() end
    function client:onMessage() end
    return client
  end
  local cfgStore
  local mocks = {
    ["core.net"] = { Client = NetMock },
    ["core.devices"] = { find = function() return {}, "top" end },
    ["core.auth"] = { init = function() return {} end },
    ["core.log"] = { init = function() end, info = function() end, warn = function() end,
      error = function(f, ...) printed[#printed + 1] = f:format(...) end },
    ["core.config"] = { init = function() end, load = function(_, d) cfgStore = d return d end,
      save = function(_, d) saved = d end },
    ["core.updater"] = { CHECK_SECONDS = 10, NOTICE_SECONDS = 3, new = function() return { check = function() end } end },
    ["core.pocketlink"] = { new = function() return { tick = function() end } end },
  }
  for k, v in pairs(mocks) do package.loaded[k] = v end
  package.loaded["core.app"] = nil

  -- parallel.waitForAny + the event loop, driven by step().
  local tasks
  parallel = { waitForAny = function(...)
    tasks = {}
    for i, fn in ipairs({ ... }) do tasks[i] = coroutine.create(fn) end
    coroutine.yield("started")
  end }
  local function send(...)
    for _, t in ipairs(tasks) do
      if coroutine.status(t) ~= "dead" then
        local ok, err = coroutine.resume(t, ...)
        assert(ok, err)
      end
    end
  end
  local app = coroutine.create(assert(loadfile("factoryos/apps/glasses.lua")))
  assert(coroutine.resume(app))
  assert(tasks, "app didn't start: " .. coroutine.status(app))
  send()
  local function run(seconds)
    local stop = clock + seconds
    while true do
      while #queue > 0 do send(unpack(table.remove(queue, 1))) end
      local id, at
      for i, t in pairs(timers) do if not at or t < at or (t == at and i < id) then id, at = i, t end end
      if not at or at > stop then break end
      timers[id] = nil
      clock = math.max(clock, at)
      send("timer", id)
    end
    clock = stop
  end

  run(8)
  eq(table.concat(printed, ";"), "", "errors")
  assert(m.texts(true)["4 problems, 1 low"], "corner display")
  assert(m.texts(false).Smelter and m.texts(false).Crushers and not m.texts(false).Farm, "markers")
  assert(rows[13]:find("Connected"), rows[13])
  assert(asked["map.list"] <= 4, "polls gently")

  -- Main's health push clears the crushers.
  data.map.entities[3].status = "ok"
  data.health.gauges[2].severity = 0
  client.opts.onEvent("health", data.health)
  client.opts.onEvent("notice", { text = "Running again" })
  run(1)
  assert(not m.texts(false).Crushers and m.texts(false).Smelter, "marker gone")

  send("glasses_key_pressed", "key.keyboard.g", 100)
  eq(m.getObjectsCount(), 0, "hidden")
  eq(saved.show, false)
  send("glasses_key_pressed", "key.keyboard.g", 100)
  assert(m.texts(true)["3 problems, 1 low"], "shown again")

  -- Row 3 is "Corner display": tapping it moves the panel.
  send("mouse_click", 1, 5, 3)
  eq(cfgStore.corner, "top-right")
  run(1)
  assert(m.texts(true)["3 problems, 1 low"].props.x > 240, "moved right")

  worn = false
  m.clear()
  run(2)
  worn = true
  run(2)
  assert(m.texts(false).Smelter, "back after putting them on again")

  -- Off to the Nether: debris instead of building markers.
  eq(scanner.scans, 0, "no scans in the overworld")
  dimension = "minecraft:the_nether"
  run(5)
  assert(m.texts(true)["Ancient debris: 1, nearest 6m"], "debris line")
  assert(m.texts(false)["6m"] and not m.texts(false).Smelter, "debris marked, buildings not")
  assert(scanner.scans <= 3, "scans gently: " .. scanner.scans)
  dimension = "minecraft:overworld"
  run(5)
  assert(m.texts(false).Smelter and not m.texts(false)["6m"], "back home")

  client.state = "searching"
  run(35)
  assert(m.texts(true)["No link to main"], "says when main is gone")
  eq(next(m.texts(false)), nil, "no stale markers")

  modules["advancedperipherals:overlay"] = nil
  send("glasses_module_detach", "advancedperipherals:overlay")
  assert(rows[13]:find("Overlay Module"), rows[13])
  eq(table.concat(printed, ";"), "", "errors")
end)

print(("%d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
