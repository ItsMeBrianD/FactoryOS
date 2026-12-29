-- test/miner_test.lua
-- Miners (apps/miner.lua): driving, tunnel hold and the setup screens against a
-- simulated tracked miner (skid steering with slip, a steady pull to one side,
-- lag; a rough stand-in for the game's physics, not a copy) with fake Create /
-- Drive-By-Sable / Propulsion peripherals on a virtual clock. Then the sensors,
-- main's side (services/miners.lua), map, monitor page, glasses, the installer,
-- and the whole app. Run from the repo root (computer/1):  lua test/miner_test.lua
package.path = "./factoryos/?.lua;" .. package.path

local DEG = math.pi / 180
local unpack = table.unpack or unpack
table.pack = table.pack or function(...) return { n = select("#", ...), ... } end

local passed, failed = 0, 0
local realPrint = print   -- the setup screens' tests replace print
local function test(name, fn)
  local ok, err = xpcall(fn, function(e) return debug.traceback(e, 2) end)
  if ok then passed = passed + 1 else failed = failed + 1; realPrint("FAIL " .. name .. ": " .. tostring(err)) end
end
local function eq(a, b, msg)
  if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. ", got " .. tostring(a), 2) end
end

---------------------------------------------------------------------------
-- The simulated miner
---------------------------------------------------------------------------

local W
local LEFT, RIGHT, FWD, BACK, DRILL, HOLD = 1, 2, 3, 4, 5, 6
local SPEED, BUS = "Create_RotationSpeedController", "ship_multi_channel_cable_bus_0"

local function world(o)
  W = { t = 0, chan = {}, x = 0.5, z = 0.5, h = 0, v = 0, w = 0, L = 0, R = 0, drill = 0, log = {},
    size = 5, slip = 0.35, pull = 0, perRpm = 0.04, offset = 0, gone = {}, extra = {}, answers = {} }
  for k, v in pairs(o or {}) do W[k] = v end
end

--- Tracks on a directional gearshift and a track brake: W.gears = { gL = { drives = { "L" }, input =, mode =,
--- sign = }, ... }, W.brakes[side] = 0..15. The gearshift passes on one tick later, as in the game.
local function gears()
  for _, g in pairs(W.gears or {}) do
    local v = g.now == "forward" and g.input or g.now == "reverse" and -g.input or 0
    for _, side in ipairs(g.drives) do W[side] = v * (g.sign or 1) * (15 - (W.brakes[side] or 0)) / 15 end
    g.now = g.mode
  end
end

local function tick()
  W.t = W.t + 0.05
  gears()
  local drilling = W.drill > 0
  local speed = (W.L + W.R) / 2 * W.perRpm * (drilling and 0.3 or 1)
  local pull = speed == 0 and 0 or 2 * W.pull * (speed < 0 and -1 or 1)
  local turn = (W.L - W.R + pull) * W.perRpm / W.size * W.slip / DEG * (drilling and 0.5 or 1)
  W.v = W.v + (speed - W.v) * 0.25       -- the hull lags behind the tracks
  W.w = W.w + (turn - W.w) * 0.25
  W.h = (W.h + W.w * 0.05) % 360
  local c = (W.h + W.offset) * DEG
  W.x, W.z = W.x + math.sin(c) * W.v * 0.05, W.z - math.cos(c) * W.v * 0.05
  if W.onTick then W.onTick() end
end
local function physics(dt) for _ = 1, math.max(1, math.floor(dt / 0.05 + 0.5)) do tick() end end

colors = setmetatable({}, { __index = function(_, k) return k end })
keys = setmetatable({}, { __index = function(_, k) return k end })
os.clock = function() return W.t end
os.epoch = function() return W.t * 1000 end
sleep = function(s)
  physics(s)
  if W.stopAt and W.t >= W.stopAt then error("Terminated", 0) end
end
parallel = { waitForAll = function(...) for _, f in ipairs({ ... }) do f() end end }
term = { clear = function() end, clearLine = function() end, setCursorPos = function() end,
  setTextColor = function() end, setBackgroundColor = function() end }

local function controller(key)
  return { type = SPEED, setTargetSpeed = function(v)
    assert(math.abs(v) <= 256 and v == math.floor(v), "speed out of range")
    W[key] = v
  end, getTargetSpeed = function() return W[key] end }
end
local parts = {
  c0 = controller("L"), c1 = controller("R"), c2 = controller("drill"),
  [BUS] = { type = "multi_channel_cable_bus", getAllInputs = function()
    local t = {} for i = 1, 100 do t[i] = W.chan[i] or 0 end return t
  end },
}
local function part(name) return not W.gone[name] and (W.extra[name] or parts[name]) or nil end
peripheral = {
  getNames = function()
    local out = {}
    for _, set in ipairs({ parts, W.extra }) do for n in pairs(set) do if part(n) then out[#out + 1] = n end end end
    table.sort(out)
    return out
  end,
  isPresent = function(n) return part(n) ~= nil end,
  hasType = function(n, t) return part(n) and part(n).type == t end,
  getType = function(n) return part(n) and part(n).type end,
  wrap = part,
  call = function(n, method, ...) local p = part(n) return p and p[method] and p[method](...) end,   -- gone: nil, as in CC
}
ship = { getState = function()
  if W.noShip then error("This computer is not on a ship") end
  local c = (W.h + W.offset) * DEG
  return { computerPosition = { x = W.x, y = 60, z = W.z }, heading = W.h,
    velocity = { x = math.sin(c) * W.v, y = 0, z = -math.cos(c) * W.v } }
end }

package.loaded["core.log"] = { init = function() end, info = function() end, warn = function() end,
  error = function() end }
local util = require("core.util")
local Drive = require("services.miner_drive")
local Setup = require("ui.miner_setup")

local function config(extra)
  local c = util.copy(Drive.DEFAULTS)
  c.controllers = { left = { name = "c0", invert = false }, right = { name = "c1", invert = false },
    drill = { name = "c2", invert = false } }
  for i, id in ipairs({ "left", "right", "forward", "back", "drill", "hold" }) do
    c.inputs[id] = { bus = BUS, channel = i }
  end
  c.forward = 0
  for k, v in pairs(extra or {}) do c[k] = v end
  return c
end

--- Drive for `seconds`; everything is stopped afterwards, as apps/miner.lua does.
local function run(seconds, cfg, prepare)
  local drive = Drive.new({ cfg = cfg or config(), save = function() W.saves = (W.saves or 0) + 1 end })
  if prepare then prepare(drive) end
  W.drive, W.stopAt = drive, W.t + seconds
  local ok, err = pcall(drive.loop, drive)
  assert(not ok and err == "Terminated", err)
  W.last = drive:status()
  W.stopAt = nil
  drive:stop()
  gears() gears()
  eq(W.L == 0 and W.R == 0 and W.drill == 0, true, "stopped at the end")
  return drive
end
local function off(v) return math.abs(v - math.floor(v) - 0.5) end
local function angleOff(h, dir) return math.abs((h - dir + 180) % 360 - 180) end

---------------------------------------------------------------------------
-- Tunnel hold
---------------------------------------------------------------------------

local worst = { t = 0, d = 0, drift = 0 }
test("hold: lines up before drilling and stays on the line, whatever the build", function()
  for _, dir in ipairs({ 0, 90, 180, 270 }) do
    for _, start in ipairs({ { 0.45, 8 }, { -0.45, -8 }, { 0.3, -20 }, { 0, 0 } }) do
      for _, build in ipairs({ { 5, 0.35, 0.04 }, { 9, 0.2, 0.02 }, { 3, 0.8, 0.06 }, { 5, 0.35, 0.12 } }) do
        for _, pull in ipairs({ 0, 6, -6 }) do
          for _, way in ipairs({ FWD, BACK }) do
            local label = ("dir %d start %.2f/%d build %d/%.2f/%.2f pull %d %s"):format(dir, start[1], start[2],
              build[1], build[2], build[3], pull, way == FWD and "fwd" or "back")
            world({ x = -20.5, z = -30.5, h = (dir + start[2]) % 360, size = build[1], slip = build[2],
              perRpm = build[3], pull = pull })
            local side = dir % 180 == 0 and "x" or "z"
            W[side] = W[side] + start[1]
            W.chan = { [way] = 15, [HOLD] = 15, [DRILL] = 15 }
            local lined, path, px, pz = nil, 0, W.x, W.z
            W.onTick = function()
              path = path + math.sqrt((W.x - px) ^ 2 + (W.z - pz) ^ 2)
              px, pz = W.x, W.z
              if W.drill > 0 and not lined then
                lined = W.t
                worst.t, worst.d = math.max(worst.t, W.t), math.max(worst.d, path)
                assert(off(W[side]) < 0.1 and angleOff(W.h, dir) < 2, "drill started off the line: " .. label)
              end
              if lined then worst.drift = math.max(worst.drift, off(W[side])) end
            end
            run(120)
            assert(lined, "never lined up: " .. label)
            assert(angleOff(W.h, dir) < 2 and off(W[side]) < 0.1, "left the line: " .. label)
          end
        end
      end
    end
  end
  assert(worst.drift < 0.2, "drifts: " .. worst.drift)
end)

test("hold: measures which way the tracks push, and keeps it", function()
  for _, offset in ipairs({ 0, 90, 180, 270 }) do
    for _, way in ipairs({ FWD, BACK }) do
      world({ x = 0.8, z = 0.8, h = 3, offset = offset })
      W.chan = { [way] = 15, [HOLD] = 15 }
      local cfg = config({ forward = false })
      run(60, cfg)
      eq(cfg.forward, offset)
      eq(W.saves, 1)
      assert(off(offset % 180 == 0 and W.x or W.z) < 0.1, "then lines up")
    end
  end
end)

test("hold: gives up when shoved off the line, and says why it can't work", function()
  world()
  W.chan = { [FWD] = 15, [HOLD] = 15 }
  local shoved
  W.onTick = function()
    if W.t > 3 and not shoved then shoved = true W.x = W.x + 3 end
    if W.t > 4 then eq(W.L, W.R, "no steering") end
  end
  run(6)
  assert(W.last.hold.lost and W.last.note:find("LOST"), W.last.note)
  world({ noShip = true })
  W.chan = { [FWD] = 15, [HOLD] = 15, [DRILL] = 15 }
  W.onTick = function() eq(W.drill, 0, "drill waits") end
  run(3)
  assert(W.last.note:find("no position"), W.last.note)
  eq(W.last.waiting, true)
end)

---------------------------------------------------------------------------
-- Driving
---------------------------------------------------------------------------

test("drive: the driver stays in charge", function()
  world({ x = 3.7, h = 2 })
  W.chan = { [HOLD] = 15 }
  W.onTick = function() assert(W.L == 0 and W.R == 0, "hold alone never moves it") end
  run(5)
  world({ x = 3.7, h = 2 })
  W.chan = { [HOLD] = 15, [FWD] = 15, [RIGHT] = 15 }
  W.onTick = function() if W.t > 0.3 then assert(W.L == 112 and W.R == 16, "steering by hand is untouched") end end
  run(2)
  world({ x = 3.9, h = 10 })
  W.chan = { [FWD] = 15, [DRILL] = 15 }
  W.onTick = function()
    if W.t > 1 and W.t < 3 then assert(W.L == 64 and W.R == 64, "hold off: no correction") end
    if W.t > 3 then W.chan[HOLD] = 15 end
    if W.t > 1 then assert(W.drill > 0, "a spinning drill keeps spinning") end
  end
  run(8)
end)

test("drive: inverted controllers, and a button works as a toggle", function()
  world()
  local cfg = config()
  cfg.controllers.left.invert = true
  cfg.inputs.drill.toggle = true
  W.chan = { [FWD] = 15 }
  W.onTick = function()
    W.chan[DRILL] = (W.t > 1 and W.t < 1.5 or W.t > 4 and W.t < 4.5) and 15 or 0
    if W.t > 0.3 then assert(W.L == -64 and W.R == 64) end
    if W.t > 2 and W.t < 4 then assert(W.drill > 0, "on") end
    if W.t > 5 then eq(W.drill, 0, "off again") end
  end
  run(6, cfg)
  eq(W.last.left, 64, "reported the right way round")
end)

test("drive: a lost cable bus or controller stops it; it carries on when it is back", function()
  for _, name in ipairs({ BUS, "c1" }) do
    world()
    W.chan = { [FWD] = 15 }
    W.onTick = function()
      if W.t > 2 and W.t < 6 then W.gone[name], W.chan[FWD] = true, 8 else W.gone[name] = nil end
      if W.t > 3 and W.t < 6 then eq(W.L, 0, name .. " gone: left") end
      if W.t > 3 and W.t < 6 then assert(W.drive.error, "says so") end
    end
    run(10)
    eq(W.last.error, nil)
    eq(W.last.state, "driving")
  end
end)

test("drive: stops what was left running at boot, and needs setting up first", function()
  world({ L = 64, R = 64, drill = 256 })
  local cfg = config()
  cfg.inputs = {}
  run(1, cfg, function(drive) drive:stop() assert(W.L == 0 and W.R == 0 and W.drill == 0) end)
  eq(W.last.state, "setup") eq(W.last.missing, "controls")
  cfg.controllers = {}
  eq(Drive.new({ cfg = cfg }):status().missing, "tracks")
end)

test("drive: idle only after a while with hands off", function()
  world()
  W.chan = { [FWD] = 15 }
  W.onTick = function()
    if W.t > 2 then W.chan = {} end
    if W.t > 0.5 and W.t < 4.5 then eq(W.drive:idle(), false, "at " .. W.t) end
    if W.t > 6 then eq(W.drive:idle(), true) end
  end
  run(7)
end)

test("drive: pause stops it even in the middle of a step", function()
  world()
  W.chan = { [FWD] = 15, [DRILL] = 15 }
  W.onTick = function()
    if W.t > 2 then W.drive.paused = true end
    if W.t > 2.3 then assert(W.L == 0 and W.R == 0 and W.drill == 0) end
  end
  run(4)
  eq(W.drive.standing, true)
end)

---------------------------------------------------------------------------
-- A directional gearshift and a track brake per track
---------------------------------------------------------------------------

local GEAR, COG = "directional_gearshift", "flanged_cogwheel"

--- Adds gearshifts gL and gR (and gD for the drill) and two cogwheels per track.
local function gearWorld(input, o)
  world(o)
  W.gone = { c0 = true, c1 = true, c2 = true }
  W.brakes, W.modes = {}, 0
  W.gears = { gL = { drives = { "L" }, input = input }, gR = { drives = { "R" }, input = input },
    gD = { drives = { "drill" }, input = input } }
  for name, g in pairs(W.gears) do
    W.extra[name] = { type = GEAR, getSpeed = function() return -g.input end,
      setMode = function(m)
        assert(m == "forward" or m == "reverse" or m == "stop", m)
        g.mode, g.held, W.modes = m, true, W.modes + 1
      end, releaseSignal = function() g.held = false end }
  end
  for _, side in ipairs({ "L", "R" }) do
    for i = 1, 2 do
      W.extra["cog" .. side .. i] = { type = COG, getSpeed = function() return W[side] end,
        isInTrack = function() return true end,
        setBrake = function(n) assert(n >= 0 and n <= 15 and n == math.floor(n), "brake") W.brakes[side] = n end }
    end
  end
end
local function gearConfig(input, extra)
  local cfg = config(extra)
  cfg.controllers = { left = { gearshift = "gL", brake = "cogL1", rpm = input },
    right = { gearshift = "gR", brake = "cogR1", rpm = input }, drill = { gearshift = "gD", rpm = input } }
  return cfg
end

local geared = { d = 0, drift = 0 }
test("gearshift + brake: tunnel hold lines up and stays on the line", function()
  for _, input in ipairs({ 32, 64, 256 }) do
    for _, start in ipairs({ { 0.45, 8 }, { 0.3, -20 } }) do
      for _, build in ipairs({ { 5, 0.35, 0.04 }, { 9, 0.2, 0.02 }, { 3, 0.8, 0.06 }, { 5, 0.35, 0.12 } }) do
        for _, pull in ipairs({ 0, 6, -6 }) do
          for _, way in ipairs({ FWD, BACK }) do
            local label = ("input %d start %.2f/%d build %d/%.2f/%.2f pull %d way %d"):format(input, start[1], start[2],
              build[1], build[2], build[3], pull, way)
            gearWorld(input, { x = -20.5 + start[1], z = -30.5, h = start[2] % 360, size = build[1], slip = build[2],
              perRpm = build[3], pull = pull })
            W.chan = { [way] = 15, [HOLD] = 15, [DRILL] = 15 }
            local lined, path, px, pz = nil, 0, W.x, W.z
            W.onTick = function()
              path = path + math.sqrt((W.x - px) ^ 2 + (W.z - pz) ^ 2)
              px, pz = W.x, W.z
              if W.drill > 0 and not lined then lined = path end
              if lined then geared.drift = math.max(geared.drift, off(W.x)) end
            end
            run(input == 32 and 200 or 120, gearConfig(input))
            assert(lined, "never lined up: " .. label)
            geared.d = math.max(geared.d, lined)
            assert(angleOff(W.h, 0) < 2 and off(W.x) < 0.15, "left the line: " .. label)
          end
        end
      end
    end
  end
  assert(geared.drift < 0.2, "drifts: " .. geared.drift)
end)

test("gearshift + brake: drives like speed controllers, and parks with the brakes on", function()
  gearWorld(256)
  W.chan = { [FWD] = 15 }
  W.onTick = function()
    if W.t > 0.5 and W.t < 2 then assert(math.abs(W.L - 64) < 9 and W.L == W.R, "straight at " .. W.L) end
    if W.t > 2 then W.chan = { [RIGHT] = 15 } end
    if W.t > 2.5 and W.t < 4 then assert(W.L > 40 and W.R < -40, "turns on the spot") end
    if W.t > 4 then W.chan = {} end
    if W.t > 4.5 then
      assert(W.L == 0 and W.R == 0 and W.gears.gL.mode == "stop" and W.brakes.L == 15 and W.brakes.R == 15, "parked")
    end
  end
  run(6, gearConfig(256))
  assert(W.modes < 20, "the gearshifts are only set when the direction changes: " .. W.modes)
  -- Full throttle and full steering with a slow engine: it still turns.
  gearWorld(32)
  W.chan = { [FWD] = 15, [LEFT] = 8 }
  W.onTick = function() if W.t > 0.5 then assert(W.R - W.L > 25 and W.R > 0, W.L .. "/" .. W.R) end end
  run(2, gearConfig(32))
  eq(W.last.right, 32)
end)

test("gearshift + brake: mounted backwards, engine off, a lost cogwheel", function()
  gearWorld(64)
  W.gears.gL.sign = -1
  local cfg = gearConfig(64)
  cfg.controllers.left.invert = true
  W.chan = { [FWD] = 15 }
  W.onTick = function()
    if W.t > 2 and W.t < 6 then W.gone.cogL1 = true else W.gone.cogL1 = nil end
    if W.t > 0.5 and W.t < 2 then assert(W.L == 64 and W.R == 64, "both pull forward") end
    if W.t > 3 and W.t < 6 then assert(W.L == 0 and W.R == 0 and W.drive.error:find("cogL1"), "stops") end
  end
  run(10, cfg)
  eq(W.last.state, "driving") eq(W.last.left, 64)
  gearWorld(0)
  cfg = gearConfig(nil)
  W.chan = { [FWD] = 15 }
  run(1, cfg)
  assert(W.last.note:find("engine"), W.last.note)
end)

---------------------------------------------------------------------------
-- Setup screens
---------------------------------------------------------------------------

local function console()
  print = function(...) W.log[#W.log + 1] = table.concat({ ... }, " ") end
  write = function(s) W.prompt = s end
  read = function()
    W.reads = (W.reads or 0) + 1
    assert(W.reads < 100, "keeps asking: " .. tostring(W.prompt))
    return table.remove(W.answers, 1) or ""
  end
end

--- Plays someone at the setup screen (a real ui/menu.lua page on a 51x19
--- terminal). steps: "text" clicks the row or button with that text, ">x" types
--- a letter, "<" goes back, a number waits so long, a function is called.
local function play(screen, cfg, steps)
  local rows, cx, cy, step, timer = {}, 1, 1, 0, 0
  local saved = { term, os.pullEvent, os.startTimer, sleep }
  local function shot() local o = {} for y = 1, 19 do o[y] = rows[y] or "" end return table.concat(o, "\n") end
  term = { getSize = function() return 51, 19 end, clear = function() rows = {} end,
    setCursorPos = function(x, y) cx, cy = x, y end, setTextColor = function() end,
    setBackgroundColor = function() end, setCursorBlink = function() end,
    write = function(t)
      local r = rows[cy] or (" "):rep(51)
      rows[cy] = (r:sub(1, cx - 1) .. t .. r:sub(cx + #t)):sub(1, 51)
      cx = cx + #t
    end }
  W.shots, W.wait = {}, 0
  sleep = function(t) W.shots[#W.shots + 1] = shot() physics(t) end
  os.startTimer = function() timer = timer + 1 return timer end
  os.pullEvent = function()
    W.shots[#W.shots + 1] = shot()
    if W.wait > 0 then
      physics(0.25)
      W.wait = W.wait - 0.25
      return "timer", timer
    end
    step = step + 1
    local s = steps[step]
    assert(s ~= nil, "still open after the last step:\n" .. shot())
    if type(s) == "function" then s(shot()) return "timer", timer end
    if type(s) == "number" then W.wait = s return "timer", timer end
    if s == "<" then return "key", "backspace" end
    if s == "enter" then return "key", "enter" end
    if s:sub(1, 1) == ">" then return "char", s:sub(2) end
    for y = 1, 19 do
      local x = (rows[y] or ""):find(s, 1, true)
      if x then return "mouse_click", 1, x, y end
    end
    error("no " .. s .. " on:\n" .. shot(), 0)
  end
  local ok, changed = pcall(screen, cfg)
  term, os.pullEvent, os.startTimer, sleep = unpack(saved)
  assert(ok, changed)
  eq(step, #steps, "every step was needed")
  return changed
end
--- Something that was on screen at any moment.
local function shown(text)
  for _, s in ipairs(W.shots) do if s:find(text, 1, true) then return true end end
  error("never shown: " .. text .. "\n" .. W.shots[#W.shots], 2)
end
local function sees(text) return function(s) assert(s:find(text, 1, true), "no " .. text .. " on:\n" .. s) end end
local FORWARD, BACKWARD = "miner forward", "miner backward"

test("setup: speed controllers, one slot at a time", function()
  world()
  W.extra.c3 = { type = SPEED, setTargetSpeed = function(v) W.pump = v end, getTargetSpeed = function() return 96 end }
  -- c0 is the right track (mounted backwards), c1 the left one, c2 the drill, c3 a pump.
  local cfg = config({ controllers = {} })
  eq(play(Setup.parts, cfg, { sees("not set"),
    "Right track", ">t", "c0", "turn it again", BACKWARD,
    "Left track", "c1", FORWARD,
    "Drill", "c3", "Something else", "c2", "wrong way", sees("c2 (reversed)"), "<" }), true)
  local c = cfg.controllers
  eq(c.right.name, "c0") eq(c.right.invert, true)
  eq(c.left.name, "c1") eq(c.left.invert, false)
  eq(c.drill.name, "c2") eq(c.drill.invert, true)
  eq(cfg.forward, false, "measured again")
  eq(W.pump, 96, "other controllers get their speed back")
  assert(W.L == 0 and W.R == 0 and W.drill == 0)
end)

test("setup: changing one part leaves everything else as it was", function()
  world()
  W.extra.c3 = controller("other")
  local cfg = config({ forward = 90 })
  local before = util.copy(cfg)
  eq(play(Setup.parts, cfg, { "< Back" }), false, "only looked")
  eq(play(Setup.parts, cfg, { "Drill  ", sees("in use here"), "c3", "right way", "<" }), true)
  eq(cfg.controllers.drill.name, "c3") eq(cfg.controllers.left.name, "c0") eq(cfg.controllers.right.name, "c1")
  eq(cfg.forward, 90, "the tracks didn't change") eq(cfg.inputs.left.channel, before.inputs.left.channel)
  -- Left and right mixed up: picking the other one swaps them.
  play(Setup.parts, cfg, { "Left track", sees("Right track"), "c1", ">x", "<" })
  eq(cfg.controllers.left, nil, "unbound: the row picked last is still selected") eq(cfg.controllers.right.name, "c0")
  play(Setup.parts, cfg, { "Left track", "c1", FORWARD, ">r", sees("c1 (reversed)"), "<" })
  eq(cfg.controllers.left.invert, true) eq(cfg.forward, false)
end)

test("setup: a test turns only that part, and Ctrl+T stops it", function()
  world()
  local cfg, most = config(), {}
  W.onTick = function() for _, k in ipairs({ "L", "R", "drill" }) do most[k] = math.max(most[k] or 0, W[k]) end end
  play(Setup.parts, cfg, { "Drill  ", "<", ">t", "<" })
  eq(most.drill, 256, "at the drill speed") eq(most.L, 0) eq(most.R, 0) eq(W.drill, 0)
  local ok = pcall(play, Setup.parts, cfg, { "Left track", "<", function() sleep = function() error("Terminated", 0) end end, ">t" })
  eq(ok, false) eq(W.L, 0)
end)

test("setup: finds which track runs on which gearshift", function()
  gearWorld(64)
  W.gears.gL.sign = -1
  W.extra.gX = { type = GEAR, getSpeed = function() return 64 end,
    setMode = function() end, releaseSignal = function() W.released = true end }
  local cfg = config({ controllers = {} })
  eq(play(Setup.parts, cfg, { "Left track", "gX", "<", "gL", BACKWARD, "Right track", "gR", FORWARD,
    "Drill", "gD", "right way", "<" }), true)
  local c = cfg.controllers
  shown("Can't set that track's speed")
  eq(c.left.gearshift, "gL") eq(c.left.brake, "cogL1") eq(c.left.invert, true) eq(c.left.rpm, 64)
  eq(c.right.gearshift, "gR") eq(c.right.brake, "cogR1") eq(c.right.invert, false)
  eq(c.drill.gearshift, "gD") eq(c.drill.brake, nil)
  eq(W.released, true, "the other one follows redstone again")
  for _, g in pairs(W.gears) do eq(g.mode, "stop") end
  eq(W.brakes.L, 15) eq(W.brakes.R, 15)
end)

test("setup: says what is wrong with a gearshift", function()
  local function problem(text, prepare)
    gearWorld(64)
    prepare()
    local cfg = config({ controllers = {} })
    eq(play(Setup.parts, cfg, { "Left track", "gL", "<", "<", "<" }), false)
    shown(text)
    eq(next(cfg.controllers), nil)
  end
  problem("gL turns more than one track", function() W.gears.gL.drives, W.gears.gR.drives = { "L", "R" }, {} end)
  problem("No rotation reaches gL", function() for _, g in pairs(W.gears) do g.input = 0 end end)
  problem("Avionics 0.8.2", function() W.extra.gL.setMode = function() error("no such method") end end)
  world()
  W.gone = { c0 = true, c1 = true, c2 = true }
  play(Setup.parts, config({ controllers = {} }), { "Left track", sees("Put an Avionics Controller"), "<", "<" })
end)

--- The drill on a clutch instead of gearshift gD. cuts: it's in front of the gearshifts, too.
local function clutchWorld(cuts)
  gearWorld(64)
  W.gone.gD, W.gears.gD = true, nil
  W.engaged, W.calls = true, 0
  W.extra.clutch = { type = "create:clutch", getSpeed = function() return -64 end,
    setEngaged = function(on)
      W.engaged, W.calls = on, W.calls + 1
      if cuts then W.gears.gL.input, W.gears.gR.input = on and 64 or 0, on and 64 or 0 else W.drill = on and 64 or 0 end
    end,
    releaseSignal = function() W.released = true W.extra.clutch.setEngaged(true) end }
end

local TRACKS = { "Left track", "gL", FORWARD, "Right track", "gR", FORWARD }
local function steps(more)
  local out = util.copy(TRACKS)
  for _, s in ipairs(more) do out[#out + 1] = s end
  return out
end

test("clutch: runs the drill, and setup finds it", function()
  clutchWorld()
  local cfg = config({ controllers = {} })
  eq(play(Setup.parts, cfg, steps({ "Drill", "clutch", sees("the engine's"), "<" })), true)
  eq(cfg.controllers.drill.clutch, "clutch") eq(cfg.controllers.drill.rpm, 64) eq(cfg.controllers.left.gearshift, "gL")
  eq(W.engaged, false, "off after setup")
  W.chan, W.calls = { [DRILL] = 15 }, 0
  local from = W.t
  W.onTick = function()
    if W.t > from + 1 and W.t < from + 2 then eq(W.engaged, true) end
    if W.t > from + 2 then W.chan = {} end
    if W.t > from + 2.5 then eq(W.engaged, false) end
  end
  run(4, cfg)
  assert(W.calls <= 5, "only set when it changes: " .. W.calls)
end)

test("clutch: one per drill head, switched together", function()
  clutchWorld()
  local on = {}
  for _, name in ipairs({ "clutch", "clutch2" }) do
    on[name] = true
    W.extra[name] = { type = "create:clutch", getSpeed = function() return 64 end,
      setEngaged = function(v) on[name] = v end, releaseSignal = function() on[name] = true end }
  end
  W.extra.odd = { type = "create_connected:inverted_clutch", getSpeed = function() return 64 end }
  local cfg = config({ controllers = {} })
  eq(play(Setup.parts, cfg, steps({ "Drill", sees("redstone only"), "clutch ", "Add a drill", "clutch2", "<" })), true)
  eq(cfg.controllers.drill.clutch, "clutch") eq(cfg.controllers.drill2.clutch, "clutch2")
  eq(on.clutch or on.clutch2, false, "both off after setup")
  W.chan = { [DRILL] = 15 }
  local from = W.t
  W.onTick = function()
    if W.t > from + 1 and W.t < from + 2 then eq(on.clutch and on.clutch2, true, "both on") end
    if W.t > from + 2 then W.gone.clutch = true end   -- one breaks off: the other stops
    if W.t > from + 3 then eq(on.clutch2, false) assert(W.drive.error:find("clutch"), "says so") end
  end
  run(4, cfg)
  -- Without the first one the second takes its place.
  W.onTick, W.gone.clutch = nil, nil
  play(Setup.parts, cfg, { "Drill  ", "Unbind", "<" })
  eq(cfg.controllers.drill.clutch, "clutch2") eq(cfg.controllers.drill2, nil) eq(on.clutch, true, "left to redstone")
end)

test("clutch: one in front of the tracks is left alone, and can't drive a track", function()
  clutchWorld(true)
  local cfg = config({ controllers = {} })
  eq(play(Setup.parts, cfg, steps({ "Drill", "clutch", "<", "<", "<" })), true)
  eq(cfg.controllers.drill, nil) eq(W.released, true) eq(W.engaged, true)
  shown("clutch cuts off the other")
  eq(Drive.new({ cfg = config({ controllers = { left = { clutch = "clutch" }, right = { clutch = "clutch" } } }) }):status().missing, "tracks")
end)

--- A drill on an Analog Transmission. cog: the engine turns its cogwheel. As in the mod: slower
--- towards the cogwheel, faster towards the shaft, and it lets go over 256 rpm. cuts: see clutchWorld.
local function transmissionWorld(names, cog, cuts)
  gearWorld(64)
  W.gone.gD, W.gears.gD = true, nil
  W.input, W.signal, W.calls = 64, {}, 0
  local function drill(name)
    local s = W.signal[name]
    if s == 15 then return 0 end
    local ratio = s == 0 and 1 or 1 - (s + 1) / 16
    local v = cog and W.input / ratio or W.input * ratio
    return v <= 256 and v or 0
  end
  local function update()
    W.drill = 0
    for name in pairs(W.signal) do W.drill = math.max(W.drill, drill(name)) end
    if cuts then W.gears.gL.input, W.gears.gR.input = W.drill, W.drill end
  end
  W.update, W.speed = update, drill
  for _, name in ipairs(names) do
    W.signal[name] = 0
    local function engine() return -W.input end
    local function output() return drill(name) end
    W.extra[name] = { type = "analog_transmission",
      getSpeed = cog and output or engine, getOutputSpeed = cog and engine or output,
      setSignal = function(n)
        assert(n >= 0 and n <= 15 and n == math.floor(n), "signal")
        W.signal[name], W.calls = n, W.calls + 1
        update()
      end,
      releaseSignal = function() W.released = true W.extra[name].setSignal(0) end }
  end
  update()
end

test("transmission: setup finds it and which side the engine is on; the speed can be set", function()
  for _, case in ipairs({ { cog = true, full = 256, pick = "93 rpm", get = 93.1 }, { cog = false, full = 64, pick = "28 rpm", get = 28 } }) do
    transmissionWorld({ "gbox" }, case.cog)
    local cfg = config({ controllers = {} })
    eq(play(Setup.parts, cfg, steps({ "Drill", "gbox", "<" })), true)
    eq(cfg.controllers.drill.transmission, "gbox") eq(cfg.controllers.drill.cog, case.cog) eq(cfg.controllers.drill.rpm, 64)
    eq(W.signal.gbox, 15, "off after setup")
    W.chan, W.calls = { [DRILL] = 15 }, 0
    run(6, cfg, function() W.onTick = function() assert(W.drill <= 256) end end)
    eq(W.last.drill, case.full) eq(W.last.state, "drilling")
    assert(W.calls <= 18, "only set when it changes: " .. W.calls)
    eq(play(Setup.drillSpeed, cfg, { sees(case.full .. " rpm"), case.pick }), true)
    local seen
    run(6, cfg, function() W.onTick = function() if W.drill > 0 then seen = W.drill end end end)
    assert(math.abs(seen - case.get) < 0.1, "runs at " .. tostring(seen))
    W.onTick = nil
  end
end)

test("setup: the drill speed of a speed controller is typed", function()
  world()
  local cfg = config()
  eq(play(Setup.parts, cfg, { "Drill speed", ">9", ">6", "enter", sees("96 rpm"), "<" }), true)
  eq(cfg.drillRpm, 96)
end)

test("transmission: follows the engine's speed, and stops when one goes missing", function()
  transmissionWorld({ "gbox", "gbox2" }, true)
  local cfg = config({ controllers = {} })
  eq(play(Setup.parts, cfg, steps({ "Drill", "gbox ", "Add a drill", "gbox2", "<" })), true)
  eq(cfg.controllers.drill2.transmission, "gbox2")
  eq(W.signal.gbox, 15) eq(W.signal.gbox2, 15)
  W.chan = { [DRILL] = 15 }
  local from = W.t
  W.onTick = function()
    local t = W.t - from
    if t > 4.5 and t < 5 then eq(W.speed("gbox"), 256) eq(W.speed("gbox2"), 256) end
    if t > 5 and W.input == 64 then W.input = 128 W.update() end   -- 256 / 128: another ratio
    if t > 5.5 and t < 6 then eq(W.speed("gbox"), 256) end
    if t > 6 then W.gone.gbox = true end
    if t > 7 then eq(W.signal.gbox2, 15) assert(W.drive.error:find("gbox"), "says so") end
    if t > 7.9 then W.gone.gbox = nil end
  end
  run(8, cfg)
end)

test("transmission: one in front of the tracks is left alone, and an engine that's off is noticed", function()
  transmissionWorld({ "gbox" }, false, true)
  local cfg = config({ controllers = {} })
  play(Setup.parts, cfg, steps({ "Drill", "gbox", "<", "<", "<" }))
  eq(cfg.controllers.drill, nil) eq(W.signal.gbox, 0) eq(W.released, true)
  shown("gbox cuts off the other")
  transmissionWorld({ "gbox" }, true)
  W.input = 0
  play(Setup.parts, cfg, { "Drill", "gbox", "<", "<", "<" })
  eq(cfg.controllers.drill, nil) eq(W.released, true)
  shown("No rotation reaches gbox")
end)

test("setup: a control is bound by moving it; buttons and switches told apart", function()
  world()
  local cfg = config({ inputs = {} })
  local function move(...) local c = { ... } return function() W.chan = {} for _, n in ipairs(c) do W.chan[n] = 12 end end end
  eq(play(Setup.controls, cfg, {
    "Steer left", move(11), 0.5, sees("Channel 11  on 12"), "enter", move(),
    "Steer right", move(12), 0.5, "enter", move(),
    "Throttle forward", ">", "Type a channel", ">1", ">3", "enter",
    "Drill on", move(20), 0.5, move(), 0.5, "enter", "Yes, a button",
    "Tunnel hold", move(21), 0.5, "enter", "No, a switch",
    sees("ON 12  channel 21"), move(), 0.5, sees("channel 20, button"), "<" }), true)
  local i = cfg.inputs
  eq(i.left.channel, 11) eq(i.right.channel, 12) eq(i.forward.channel, 13) eq(i.back, nil) eq(i.left.bus, BUS)
  eq(i.drill.channel, 20) eq(i.drill.toggle, true) eq(i.hold.channel, 21) eq(i.hold.toggle, nil)
end)

test("setup: a channel that's in use changes places, and one control can be unbound", function()
  world()
  local cfg = config()
  play(Setup.controls, cfg, { "Steer left", sees("Steer right"), "Channel 2", "Throttle back", "Unbind", sees("not set (optional)"), "<" })
  local i = cfg.inputs
  eq(i.left.channel, 2) eq(i.right.channel, 1) eq(i.back, false) eq(i.forward.channel, 3) eq(cfg.controllers.left.name, "c0")
  W.gone[BUS] = true
  play(Setup.controls, cfg, { sees("the cable bus is missing"), "Steer left", "<", "<" })
  shown("No Multi-Channel Cable Bus")
end)

---------------------------------------------------------------------------
-- Sensors
---------------------------------------------------------------------------

local Sensors = require("services.miner_sensors")
local function sensorParts()
  return {
    chest = { type = "inventory", size = function() return 27 end, list = function() return { {}, {}, [9] = {} } end },
    tank1 = { type = "fluid_storage", tanks = function() return { { name = "x:diesel", amount = 1500 } } end },
    tank2 = { type = "fluid_storage", tanks = function() return { { name = "x:diesel", amount = 500 }, {} } end },
    gimbal = { type = "gimbal_sensor", getAngles = function() return { 3, -20 } end },
    meter = { type = "Create_Stressometer", getStress = function() return 90 end, getStressCapacity = function() return 100 end },
    engine = { type = "portable_engine", isLit = function() return false end },
    w1 = { type = "wheel_mount", getExtension = function() return 0.5 end, isLiftedUp = function() return false end,
      getTouchingFriction = function() return 1 end },
    w2 = { type = "wheel_mount", isLiftedUp = function() return true end },
    broken = { type = "inventory", size = function() error("gone") end },
  }
end

test("sensors: read what is there, warn about what matters", function()
  world({ x = -3.2, z = 7.9 })
  W.extra = sensorParts()
  local r = Sensors.read()
  eq(r.pos.x, -4) eq(r.pos.z, 7)
  eq(r.cargo.used, 3) eq(r.cargo.size, 27)
  eq(#r.fluids, 1) eq(r.fluids[1].name, "Diesel") eq(r.fluids[1].amount, 2000)
  eq(r.tracks.down, 1) eq(r.tracks.total, 2) eq(r.roll, -20) eq(r.stress, 0.9) eq(r.energy, nil)
  local function texts(status)
    local out = {}
    for _, w in ipairs(Sensors.warnings(r, status)) do out[#out + 1] = w.text end
    return table.concat(out, "; ")
  end
  eq(texts({ state = "stopped" }), "Leaning 20 degrees; Stress at 90%")
  eq(texts({ state = "driving" }), "Leaning 20 degrees; Stress at 90%; Engine is off; Tracks off the ground")
  world({ noShip = true })
  eq(#Sensors.warnings(Sensors.read(), { state = "stopped" }), 0)
end)

---------------------------------------------------------------------------
-- Main: the service, map, monitor page, glasses
---------------------------------------------------------------------------

local Miners = require("services.miners")
local REPORT = { name = "Mole", state = "drilling", holding = true, drill = 256, waiting = false,
  hold = { dir = "north", off = -0.041, angle = 0.3, lined = true }, pos = { x = 10, y = 20, z = -30 }, heading = 92,
  cargo = { used = 27, size = 54 }, fluids = { { name = "Diesel", amount = 12000 } }, warnings = {} }

test("miners: join, go quiet, survive a restart, forget", function()
  local saved, events, now = nil, {}, 0
  local store = { load = function(_, d) return saved or d end, save = function(_, d) saved = util.copy(d) end }
  local function new()
    return Miners.new({ config = store, clock = function() return now end,
      onEvent = function(kind, m) events[#events + 1] = kind .. " " .. m.report.name end })
  end
  local miners = new()
  miners:report(7, REPORT)
  now = 30 miners:tick()
  now = 40 miners:tick() miners:tick()
  miners:report(7, { name = "Mole", pos = { x = 11, y = 20, z = -31 } })
  now = 80 miners:tick()
  eq(table.concat(events, ","), "joined Mole,offline Mole,online Mole,offline Mole")
  local m = new():list()[1]
  eq(m.name, "Mole") eq(m.online, false) eq(m.pos.x, 11) eq(Miners.stateText(m), "offline")
  miners:forget(7)
  eq(new():count(), 0)
  miners:report(8, { name = 5, hold = "x", cargo = 3, warnings = 1 })   -- nonsense doesn't break it
  eq(miners:list()[1].name, "Miner 8")
end)

local function mole(change)
  local miners = Miners.new({ clock = function() return 0 end })
  local r = util.copy(REPORT)
  for k, v in pairs(change or {}) do r[k] = v end
  miners:report(7, r)
  return miners
end

test("miners: wording and status", function()
  local m = mole():list()[1]
  eq(Miners.stateText(m), "drilling north") eq(Miners.lineText(m), "0.04 left of the line") eq(Miners.status(m), "ok")
  m = mole({ state = "driving", hold = { dir = "east", off = 0.3, angle = 5, lined = false } }):list()[1]
  eq(Miners.stateText(m), "lining up east") eq(Miners.lineText(m), "0.30 right of the line")
  eq(Miners.status(mole({ warnings = { { text = "x", level = "bad" } } }):list()[1]), "crit")
end)

test("map: an arrow the way it faces; far away it doesn't shrink the factory", function()
  os.getComputerID, os.getComputerLabel = function() return 1 end, function() return "Main" end
  local Map, MapDraw = require("services.map"), require("ui.map_draw")
  local miners = mole()
  local map = Map.new({ miners = miners, cfg = { pos = { x = 0, y = 64, z = 0 } } })
  local e = map:entities()[2]
  eq(e.kind, "miner") eq(e.x, 10) eq(e.status, "ok")
  local ch = MapDraw.marker({}, e)
  eq(ch, "\16", "east")
  local near = MapDraw.layout({}, { map:entities()[1] }, 30, 12)
  e.x = 5000
  local lay = MapDraw.layout({}, { map:entities()[1], e }, 30, 12)
  eq(lay.view.bpc, near.view.bpc)
  eq(lay.placed[#lay.placed].col, 30, "at the east edge")
end)

test("monitor page: fits every size, pages through miners", function()
  local MinersView, Screen = require("views.miners_view"), require("ui.screen")
  local theme = require("ui.theme")
  os.date = function() return "12:00" end
  local miners = mole({ warnings = { { text = "Cargo is full", level = "bad" } }, tracks = { down = 6, total = 8 },
    speed = 1.2, stress = 0.5 })
  miners:report(9, { name = "Second" })
  local rows
  for _, size in ipairs({ { 50, 19 }, { 29, 12 }, { 18, 8 }, { 15, 5 }, { 7, 5 } }) do
    rows = {}
    local cx, cy = 1, 1
    local t = { getSize = function() return size[1], size[2] end, clear = function() rows = {} end,
      setCursorPos = function(a, b) cx, cy = a, b end, setVisible = function() end,
      setTextColor = function() end, setBackgroundColor = function() end,
      write = function(s)
        local r = rows[cy] or (" "):rep(size[1])
        rows[cy] = r:sub(1, cx - 1) .. s .. r:sub(cx + #s)
        assert(#rows[cy] <= size[1] and cy <= size[2], "off the edge")
        cx = cx + #s
      end }
    window = { create = function() return t end }
    package.loaded["ui.scale"] = { apply = function() return 1 end }
    local screen = Screen.new(t, { theme = theme })
    local view = MinersView.new({ miners = miners })
    screen:frame(function(s) view:draw(s) end)
    if os.getenv("DUMP") then for y = 1, size[2] do realPrint("|" .. (rows[y] or "") .. "|") end end
    if size[1] == 50 then
      local all = table.concat(rows, "\n", 1, 1) .. table.concat({ rows[4], rows[5], rows[6], rows[7] }, "\n")
      for _, text in ipairs({ "Mole", "drilling north", "Cargo is full", "0.04 left of the line" }) do
        assert(all:find(text, 1, true), text .. " missing in\n" .. all)
      end
    end
    eq(view:touch("miner:next"), true)
    screen:frame(function(s) view:draw(s) end)
    if size[1] == 50 then assert(rows[4]:find("Second"), rows[4]) end
  end
end)

test("glasses: the miner next to you, not one far away", function()
  local hud = require("ui.hud")
  local cfg = util.copy(hud.DEFAULTS)
  local data = { online = true, miners = mole({ waiting = true, warnings = { { text = "Cargo is full", level = "bad" } } }):list() }
  local function texts(eye)
    local out = {}
    for _, l in ipairs(hud.lines(data, cfg, eye)) do out[#out + 1] = l.text end
    return table.concat(out, "|")
  end
  eq(texts({ x = 10, y = 22, z = -30 }), "All good|Mole: drilling north|  0.04 left of the line|"
    .. "  Drill waits until lined up|  Cargo 50%, Diesel 12.0k mB|  Cargo is full")
  eq(texts({ x = 200, y = 22, z = -30 }), "All good")
  cfg.miners = false
  eq(texts({ x = 10, y = 22, z = -30 }), "All good")
end)

---------------------------------------------------------------------------
-- Installing
---------------------------------------------------------------------------

local function ioFs(files)
  local F = {}
  function F.combine(a, b) return ((a .. "/" .. b):gsub("//+", "/"):gsub("/$", "")) end
  function F.getDir(p) return p:match("^(.*)/[^/]*$") or "" end
  function F.exists(p) return files[p:gsub("^/", "")] ~= nil end
  function F.isDir() return false end
  function F.makeDir() end
  function F.delete(p) files[p:gsub("^/", "")] = nil end
  function F.open(p, mode)
    p = p:gsub("^/", "")
    if mode == "r" then return files[p] and { readAll = function() return files[p] end, close = function() end } end
    local b = {}
    return { write = function(s) b[#b + 1] = s end, close = function() files[p] = table.concat(b) end }
  end
  return F
end
local function readReal(p) local f = io.open(p) local s = f and f:read("*a") if f then f:close() end return s end
local load_ = loadstring or load
local function encode(v)
  if type(v) == "table" then
    local o = {}
    for k, x in pairs(v) do o[#o + 1] = "[" .. encode(k) .. "]=" .. encode(x) end
    return "{" .. table.concat(o, ",") .. "}"
  end
  return type(v) == "string" and ("%q"):format(v) or tostring(v)
end
textutils = { serialize = encode, unserialize = function(s) local f = load_("return " .. s) return f and f() end }

test("every remote app finds all its modules in the node file set", function()
  local nodefiles, pocketfiles = require("core.nodefiles"), require("core.pocketfiles")
  local have = {}
  for _, p in ipairs(nodefiles.FILES) do have[p] = true assert(readReal("factoryos/" .. p), "missing file " .. p) end
  for _, p in ipairs(nodefiles.FILES) do
    for _, name in ipairs(pocketfiles.requires(readReal("factoryos/" .. p))) do
      local path = name:gsub("%.", "/") .. ".lua"
      assert(have[path] or not readReal("factoryos/" .. path), p .. " needs " .. path)
    end
  end
  for role, app in pairs(nodefiles.APPS) do assert(have[app], role) end
end)

local function install(role, answers, app)
  local files = { ["startup.lua"] = 'shell.run("/borehud/router")', ["disk/auth.cfg"] = "x" }
  fs = ioFs(files)
  local key = { id = "f1", name = "Fac", secret = "s" }
  package.loaded["core.auth"] = { load = function(p) return p == "disk/auth.cfg" and key or nil end,
    protocol = function() return "p" end, hostname = function() return "h" end, sign = function(m) return m end,
    verify = function() return true end, save = function(p) files[p:gsub("^/", "")] = "key" return true end }
  local nodefiles = require("core.nodefiles")
  local replies = {}
  rednet = { open = function() end, lookup = function() return 1 end, broadcast = function() end,
    send = function(_, m)
      local data = {}
      if m.op == "code.manifest" then
        data = { version = "v9", files = {} }
        for i, p in ipairs(nodefiles.FILES) do
          local s = readReal("factoryos/" .. p)
          data.files[i] = { path = p, size = #s, sum = nodefiles.checksum(s) }
        end
      elseif m.op == "code.file" then data = { content = readReal("factoryos/" .. m.args.path) } end
      replies[#replies + 1] = { kind = "res", id = m.id, ok = true, data = data }
    end,
    receive = function() return 1, table.remove(replies, 1) end }
  world()
  W.extra.modem = { type = "modem", isWireless = function() return true end }
  console()
  os.getComputerID, os.getComputerLabel = function() return 12 end, function() return nil end
  local label, ran
  os.setComputerLabel = function(l) label = l end
  term.isColour = function() return true end
  shell = { getRunningProgram = function() return "disk/startup.lua" end, run = function(p) ran = p end }
  W.answers = answers
  local ok, err = pcall(assert(loadfile("factoryos/installer/disk_startup.lua")))
  print = realPrint
  assert(ok, err)
  eq(label, "Mole")
  eq(ran, "/factoryos/" .. app)
  eq(files["factoryos/ROLE"], role .. "\n")
  assert(files["startup.lua"]:find(app, 1, true))
  eq(textutils.unserialize(files["factoryos/config/" .. role .. ".cfg"]).name, "Mole")
  assert(files["factoryos/services/tunnel_hold.lua"])
  package.loaded["core.auth"] = nil
end

test("installer: a miner gets its name, startup and code", function()
  install("miner", { "y", "3", "Mole" }, "apps/miner.lua")
end)

test("installer: a vein miner only on a turtle", function()
  turtle = {}
  install("vein", { "y", "4", "Mole" }, "apps/vein.lua")
  turtle = nil
  install("miner", { "y", "4", "3", "Mole" }, "apps/miner.lua")
end)

test("main leaves a miner's computer in its disk drive alone", function()
  fs = ioFs({ ["disk/factoryos/ROLE"] = "miner\n" })
  fs.list = function() return { "factoryos" } end
  package.loaded["core.auth"] = { fingerprint = function() end }
  eq(require("services.provision").computerState("disk").state, "node")
end)

---------------------------------------------------------------------------
-- The whole app
---------------------------------------------------------------------------

-- CC's pcall can yield, plain Lua 5.1's can't: run the function in a coroutine
-- and pass its yields on.
local function yieldingPcall(fn, ...)
  local co = coroutine.create(fn)
  local r = table.pack(coroutine.resume(co, ...))
  while r[1] and coroutine.status(co) == "suspended" do
    r = table.pack(coroutine.resume(co, coroutine.yield(unpack(r, 2, r.n))))
  end
  return unpack(r, 1, r.n)
end

--- Runs apps/miner.lua with real coroutines. play(run, env) drives it.
local function app(opts, play)
  world(opts.world)
  local files = opts.files or {}
  fs = ioFs(files)
  local env = { requests = {}, rebooted = 0, rows = {}, files = files }
  W.extra.ender = { type = "modem", isWireless = function() return true end }
  W.extra.avionics = { type = "modem", isWireless = function() return false end }
  local queue, timers, nextTimer, cx, cy = {}, {}, 0, 1, 1
  term = { getSize = function() return 51, 19 end, clear = function() env.rows = {} end,
    setCursorPos = function(a, b) cx, cy = a, b end, getCursorPos = function() return cx, cy end,
    setTextColor = function() end, setBackgroundColor = function() end,
    write = function(s)
      local r = env.rows[cy] or (" "):rep(51)
      env.rows[cy] = (r:sub(1, cx - 1) .. s .. r:sub(cx + #s)):sub(1, 51)
      cx = cx + #s
    end }
  shell = { getRunningProgram = function() return "factoryos/apps/miner.lua" end }
  os.getComputerID, os.getComputerLabel = function() return 12 end, function() return "Mole" end
  os.setComputerLabel = function() end
  os.reboot = function() env.rebooted = env.rebooted + 1 env.atReboot = { W.L, W.R, W.drill } end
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
  local oldSleep, oldPcall = sleep, pcall
  pcall = yieldingPcall
  sleep = function(s)
    local id = os.startTimer(s)
    repeat local _, i = os.pullEvent("timer") until i == id
  end
  console()
  printError = function(s) env.printed = s end
  local tasks
  parallel = { waitForAll = function(...) for _, f in ipairs({ ... }) do f() end end,
    waitForAny = function(...)
      tasks = {}
      for i, fn in ipairs({ ... }) do tasks[i] = coroutine.create(fn) end
      local ev = {}
      while true do
        for _, t in ipairs(tasks) do
          local ok, err = coroutine.resume(t, unpack(ev))
          if not ok then error(err, 0) end
          if coroutine.status(t) == "dead" then return end
        end
        ev = { coroutine.yield() }
      end
    end }
  local ops = opts.ops or { ["miners.report"] = true, ["code.manifest"] = true }
  local NetMock = {}
  NetMock.new = function()
    local c = { state = "offline", server = 1 }
    env.client = c
    function c:open(name) env.modem = name return true end
    function c:connect() self.state = "online" self.onState("online") end
    function c:supports(op) return ops[op] end
    function c:tick() end
    function c:onMessage() end
    function c:request(op, args, cb)
      env.requests[#env.requests + 1] = { op = op, args = args, t = W.t }
      if op == "code.manifest" then return cb(true, { version = env.version or "v1", files = env.update or {} }) end
      if op == "code.file" then return cb(true, { content = env.content }) end
      cb(true, true)
    end
    return c
  end
  package.loaded["core.net"] = { Client = NetMock }
  package.loaded["core.auth"] = { init = function() if opts.unpaired then return nil, "no key" end return {} end }
  for _, name in ipairs({ "core.app", "core.config", "core.devices", "core.nodesync" }) do package.loaded[name] = nil end

  local co = coroutine.create(assert(loadfile("factoryos/apps/miner.lua")))
  local function send(...)
    if coroutine.status(co) == "dead" then return end
    local ok, err = coroutine.resume(co, ...)
    assert(ok, err)
  end
  send()
  function env.run(seconds)
    local stop = W.t + seconds
    while W.t < stop - 1e-6 do
      tick()
      local due = {}
      for id, at in pairs(timers) do if at <= W.t + 1e-6 then due[#due + 1] = id end end
      table.sort(due)
      for _, id in ipairs(due) do if timers[id] then timers[id] = nil send("timer", id) end end
      while #queue > 0 do send(unpack(table.remove(queue, 1))) end
    end
  end
  env.send = send
  env.dead = function() return coroutine.status(co) == "dead" end
  function env.screen()
    local out = {}
    for y = 1, 19 do out[y] = env.rows[y] or "" end
    return table.concat(out, "\n")
  end
  local ok, err = pcall(play, env)
  print, sleep, pcall = realPrint, oldSleep, oldPcall
  parallel = { waitForAll = parallel.waitForAll }
  assert(ok, err)
end

local function installed(cfg) return { ["factoryos/config/miner.cfg"] = encode(cfg or config({ name = "Mole" })) } end

test("app: drives, reports, and stops everything on Ctrl+T", function()
  app({ files = installed(), world = { L = 64, R = 64, drill = 256 } }, function(env)
    assert(W.L == 0 and W.R == 0 and W.drill == 0, "stopped at once at boot")
    eq(env.modem, "ender", "not the Avionics Controller")
    W.chan = { [FWD] = 15, [HOLD] = 15, [DRILL] = 15 }
    env.run(20)
    assert(W.L > 40 and W.drill == 256, "driving")
    local reports = {}
    for _, r in ipairs(env.requests) do if r.op == "miners.report" then reports[#reports + 1] = r end end
    local last = reports[#reports]
    eq(last.args.name, "Mole") eq(last.args.state, "drilling") eq(last.args.hold.dir, "north") eq(last.args.pos.y, 60)
    assert(#reports >= 8 and #reports <= 12, "every 2 s: " .. #reports)
    local screen = env.screen()
    if os.getenv("DUMP") then realPrint(screen) end
    assert(screen:find("drilling") and screen:find("of the line") and screen:find("online #1"), screen)
    env.send("terminate")
    eq(env.dead(), true)
    assert(W.L == 0 and W.R == 0 and W.drill == 0, "off")
  end)
end)

test("app: Q stops it too, and it drives without a factory key", function()
  app({ files = installed(), unpaired = true }, function(env)
    W.chan = { [FWD] = 15 }
    env.run(3)
    eq(W.L, 64)
    assert(env.screen():find("not paired"), env.screen())
    env.send("char", "q")
    eq(env.dead(), true)
    assert(W.L == 0 and W.R == 0, "off")
  end)
end)

test("app: an update waits until the miner stands still", function()
  app({ files = installed() }, function(env)
    env.run(8)
    W.chan = { [FWD] = 15, [DRILL] = 15 }
    env.version, env.content = "v2", "new"
    env.update = { { path = "core/x.lua", size = 3, sum = require("core.nodefiles").checksum("new") } }
    env.run(60)
    eq(env.files["factoryos/core/x.lua"], nil, "nothing downloaded while driving")
    env.send("char", "u")          -- asked for by hand
    env.run(5)
    eq(env.files["factoryos/core/x.lua"], "new")
    eq(env.rebooted, 0)
    assert(env.screen():find("restarts once you stop"), env.screen())
    W.chan = {}
    env.run(5)
    assert(env.rebooted > 0, "restarts")
    eq(env.atReboot[1] + env.atReboot[2] + env.atReboot[3], 0)
  end)
end)

test("app: a new miner says what to do; a setup screen holds it still", function()
  app({}, function(env)
    env.run(3)
    assert(env.screen():find("Press T"), env.screen())
  end)
  app({ files = installed() }, function(env)
    W.chan = { [FWD] = 15 }
    env.run(2)
    env.send("char", "c")
    env.run(3)
    assert(W.L == 0 and W.R == 0, "still during setup")
  end)
end)

print(("%d passed, %d failed. Slowest line-up %.0f s over %.1f blocks, worst drift while drilling %.3f blocks")
  :format(passed, failed, worst.t, worst.d, worst.drift))
if failed > 0 then os.exit(1) end
