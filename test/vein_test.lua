-- test/vein_test.lua
-- Vein miner (apps/vein.lua): a simulated mining turtle in a small block world
-- with ore veins like the game's (tuff with ore sprinkled in, and gaps), a
-- contraption with a Portable Storage Interface, a Geo Scanner, restarts at any
-- moment, and main's side. The rules for the interface and the turtle follow
-- the source of Create 6 and CC: Tweaked 1.123; nothing here ran in the game.
-- Run from the repo root (computer/1):  lua test/vein_test.lua
package.path = "./factoryos/?.lua;" .. package.path

local unpack = table.unpack or unpack
table.pack = table.pack or function(...) return { n = select("#", ...), ... } end

local passed, failed = 0, 0
local realPrint, realPcall = print, pcall
local only = os.getenv("ONLY")
local function test(name, fn)
  if only and not name:find(only, 1, true) then return end
  local ok, err = xpcall(fn, function(e) return debug.traceback(type(e) == "table" and e.stop or e, 2) end)
  if ok then passed = passed + 1 else failed = failed + 1; realPrint("FAIL " .. name .. ": " .. tostring(err)) end
end
local function eq(a, b, msg)
  if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. ", got " .. tostring(a), 2) end
end

-- CC's pcall can yield, plain Lua 5.1's can't.
local function yieldingPcall(fn, ...)
  local co = coroutine.create(fn)
  local r = table.pack(coroutine.resume(co, ...))
  while r[1] and coroutine.status(co) == "suspended" do
    r = table.pack(coroutine.resume(co, coroutine.yield(unpack(r, 2, r.n))))
  end
  return unpack(r, 1, r.n)
end
pcall = yieldingPcall

---------------------------------------------------------------------------
-- Files
---------------------------------------------------------------------------

local files = {}
local function norm(p) return (p:gsub("^/", "")) end
fs = {
  combine = function(a, b) return norm((a .. "/" .. b):gsub("//+", "/")) end,
  getDir = function(p) return p:match("^(.*)/[^/]*$") or "" end,
  exists = function(p) return files[norm(p)] ~= nil end, isDir = function() return false end,
  makeDir = function() end, delete = function(p) files[norm(p)] = nil end,
  open = function(p, mode)
    p = norm(p)
    if mode == "r" then return files[p] and { readAll = function() return files[p] end, close = function() end } end
    local b = { mode == "a" and files[p] or "" }
    return { write = function(s) b[#b + 1] = s end, close = function() files[p] = table.concat(b) end }
  end,
}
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
colors = setmetatable({}, { __index = function(_, k) return k end })
keys = setmetatable({}, { __index = function(_, k) return k end })
local logged = {}
package.loaded["core.log"] = { init = function() end, info = function() end,
  warn = function(f, ...) logged[#logged + 1] = f:format(...) end,
  error = function(f, ...) logged[#logged + 1] = f:format(...) end }

local VeinMap = require("services.vein_map")
local Miner = require("services.vein_miner")
local DIRS, key = VeinMap.DIRS, VeinMap.key

---------------------------------------------------------------------------
-- The world
---------------------------------------------------------------------------

local W
local PICK, SCANNER, MODEM, PSI = "minecraft:diamond_pickaxe", Miner.SCANNER, "computercraft:wireless_modem_advanced", Miner.PSI
local NAMES = { [0] = "north", "east", "south", "west" }
local TAGS = { ["minecraft:stone"] = { ["minecraft:base_stone_overworld"] = true } }
local DROPS = { ["minecraft:stone"] = "minecraft:cobblestone", ["minecraft:iron_ore"] = "minecraft:raw_iron",
  ["minecraft:copper_ore"] = "minecraft:raw_copper", ["minecraft:coal_ore"] = "minecraft:coal" }

--- o.vein = { [key] = name }; everything else is stone. The turtle starts at
--- 0,0,0 with the contraption behind it.
local function world(o)
  o = o or {}
  W = { t = 0, x = 0, y = 0, z = 0, h = o.h or 1, fuel = o.fuel or 5000, inv = {}, sel = 1, blocks = o.vein or {},
    left = PICK, right = o.right or false, depot = {}, depotSize = o.depotSize or 200, gap = o.gap or 0,
    parked = true, spilled = {}, thrown = 0, digs = 0, moves = 0, turns = 0, broken = {}, calls = 0, scans = 0,
    scannedAt = -10, chunks = o.chunks }
  files = {}
  W.blocks[key(0, 0, 0)] = false
  local b = DIRS[(W.h + 2) % 4]
  for i = 1, 6 do for x = -2, 2 do for y = -2, 3 do      -- room for the contraption
    W.blocks[key(b[1] * i + (b[3] ~= 0 and x or 0), y, b[3] * i + (b[1] ~= 0 and x or 0))] = false
  end end end
  W.inv[1] = { name = "minecraft:coal", count = 32 }
  W.inv[2] = { name = PSI, count = 1 }
  if o.scanner then W.inv[3] = { name = SCANNER, count = 1 } end
end
local function at(x, y, z)
  local b = W.blocks[key(x, y, z)]
  if b == nil then return "minecraft:stone" end
  return b
end
local function add(name, count)
  for pass = 1, 2 do
    for s = 1, 16 do
      local i = W.inv[s]
      if pass == 1 and i and i.name == name and i.count < 64 or pass == 2 and not i then
        local n = math.min(count, 64 - (i and i.count or 0))
        W.inv[s] = { name = name, count = (i and i.count or 0) + n }
        count = count - n
        if count == 0 then return end
      end
    end
  end
  W.spilled[name] = (W.spilled[name] or 0) + count
end

--- Slots of the contraption when the interface d away is connected, else nil / 0.
local function connected(x, y, z)
  local b = W.blocks[key(x, y, z)]
  if type(b) ~= "table" or b.name ~= PSI then return nil end
  if not W.parked then return 0 end
  -- The contraption's interface is W.gap + 1 behind the start and faces it;
  -- one or two free blocks may be between the two.
  local f = DIRS[W.h0 or 1]
  local far = x * f[1] + z * f[3] + W.gap + 1
  if y == 0 and x * f[3] == 0 and z * f[1] == 0 and (far == 2 or far == 3) and b.facing == (W.h0 + 2) % 4 then
    return W.depotSize
  end
  return 0
end
local function store(name, count)
  for s = 1, W.depotSize do
    local i = W.depot[s]
    if not i or i.name == name and i.count < 64 then
      local n = math.min(count, 64 - (i and i.count or 0))
      W.depot[s] = { name = name, count = (i and i.count or 0) + n }
      count = count - n
      if count == 0 then break end
    end
  end
  return count
end
local function stored(name)
  local n = 0
  for _, i in pairs(W.depot) do if i.name == name then n = n + i.count end end
  return n
end

-- Every turtle call may be the last before a restart: just before it, or just after.
local function call(fn)
  return function(...)
    W.calls = W.calls + 1
    if W.crashAt == W.calls then coroutine.yield("crash") end
    local r = table.pack(fn(...))
    if W.crashAfter == W.calls then coroutine.yield("crash") end
    if W.calls > 400000 then error("runs forever") end
    return unpack(r, 1, r.n)
  end
end
local function target(d)
  local dir = DIRS[d or W.h]
  return W.x + dir[1], W.y + dir[2], W.z + dir[3]
end
local function detail(name) return name and { name = name, count = 1 } or nil end

local function move(d)
  return call(function()
    W.t = W.t + 0.4
    local x, y, z = target(d == "f" and W.h or d)
    if W.chunks and math.max(math.abs(x), math.abs(z)) > W.chunks then return false, "Cannot leave loaded world" end
    if at(x, y, z) then return false, "Movement obstructed" end
    if W.fuel ~= "unlimited" then
      if W.fuel < 1 then return false, "Out of fuel" end
      W.fuel = W.fuel - 1
    end
    W.x, W.y, W.z, W.moves = x, y, z, W.moves + 1
    return true
  end)
end
local function turn(by) return call(function() W.t = W.t + 0.4 W.h = (W.h + by) % 4 W.turns = W.turns + 1 return true end) end
local function per(d, fn) return call(function(...) return fn(d, ...) end) end
local function inspect(d)
  local b = at(target(d))
  if not b then return false, "No block to inspect" end
  local name = type(b) == "table" and b.name or b
  return true, { name = name, tags = TAGS[name] or {}, state = type(b) == "table" and { facing = NAMES[b.facing] } or {} }
end
local function dig(d)
  W.t = W.t + 0.4
  local x, y, z = target(d)
  local b = at(x, y, z)
  if not b then return false, "Nothing to dig here" end
  if W.left ~= PICK and W.right ~= PICK then return false, "No tool to dig with" end
  local name = type(b) == "table" and b.name or b
  if name == "minecraft:bedrock" then return false, "Cannot break unbreakable block" end
  W.blocks[key(x, y, z)] = false
  W.digs = W.digs + 1
  W.broken[name] = (W.broken[name] or 0) + 1
  if name == "minecraft:gravel" and at(x, y + 1, z) == "minecraft:gravel" then
    W.blocks[key(x, y, z)], W.blocks[key(x, y + 1, z)] = "minecraft:gravel", false
  end
  add(DROPS[name] or name, 1)
  return true
end
local function drop(d)
  local i = W.inv[W.sel]
  if not i then return false, "No items to drop" end
  local size = connected(target(d))
  if size == nil then
    local b = at(target(d))
    assert(not b or type(b) == "string", "dropped into something")
    W.thrown = W.thrown + i.count
    if not VeinMap.isJunk(i.name) then W.spilled[i.name] = (W.spilled[i.name] or 0) + i.count end
    W.inv[W.sel] = nil
    return true
  end
  local left = size == 0 and i.count or store(i.name, i.count)
  if left == i.count then return false, "No space for items" end
  W.inv[W.sel] = left > 0 and { name = i.name, count = left } or nil
  return true
end
local function equip(side)
  return call(function()
    local i = W.inv[W.sel]
    local old = W[side]
    if i and i.name ~= PICK and i.name ~= SCANNER and i.name ~= MODEM then return false, "Not a valid upgrade" end
    W[side] = i and i.name or false
    W.inv[W.sel] = old and { name = old, count = 1 } or nil
    return true
  end)
end
turtle = {
  forward = move("f"), up = move(4), down = move(5), turnLeft = turn(3), turnRight = turn(1),
  inspect = per(nil, inspect), inspectUp = per(4, inspect), inspectDown = per(5, inspect),
  detect = per(nil, function() return at(target()) and true or false end),
  detectUp = per(4, function() return at(target(4)) and true or false end),
  detectDown = per(5, function() return at(target(5)) and true or false end),
  dig = per(nil, dig), digUp = per(4, dig), digDown = per(5, dig),
  drop = per(nil, drop), dropUp = per(4, drop), dropDown = per(5, drop),
  place = call(function()
    local i, x, y, z = W.inv[W.sel], target()
    if not i or i.name ~= PSI or at(x, y, z) then return false, "Cannot place block here" end
    W.blocks[key(x, y, z)] = { name = PSI, facing = (W.h + 2) % 4 }      -- faces the turtle
    W.inv[W.sel] = nil
    return true
  end),
  select = function(s) W.sel = s return true end,
  getItemCount = function(s) local i = W.inv[s or W.sel] return i and i.count or 0 end,
  getItemDetail = function(s) local i = W.inv[s or W.sel] return i and { name = i.name, count = i.count } or nil end,
  getFuelLevel = function() return W.fuel end,
  refuel = call(function(n)
    local i = W.inv[W.sel]
    if not i or i.name ~= "minecraft:coal" then return false, "Items not combustible" end
    n = math.min(n or 64, i.count)
    W.fuel, i.count = W.fuel + 80 * n, i.count - n
    if i.count == 0 then W.inv[W.sel] = nil end
    return true
  end),
  getEquippedLeft = function() return detail(W.left) end, getEquippedRight = function() return detail(W.right) end,
  equipLeft = equip("left"), equipRight = equip("right"),
}

local function scan(r)
  if W.t - W.scannedAt < 2 then return nil, "scanBlocks is on cooldown" end
  assert(r <= 8, "costs fuel")
  W.scannedAt, W.scans = W.t, W.scans + 1
  local out, f, rt = {}, DIRS[W.h], DIRS[(W.h + 1) % 4]
  for x = -r, r do for y = -r, r do for z = -r, r do
    local b = at(W.x + x, W.y + y, W.z + z)
    if b then
      local name = type(b) == "table" and b.name or b
      out[#out + 1] = { x = x, y = y, z = z, f = x * f[1] + z * f[3], r = x * rt[1] + z * rt[3], u = y, name = name, tags = TAGS[name] or {} }
    end
  end end end
  return out
end
peripheral = { call = function(name, method, ...)
  if name == "front" then
    local size = connected(target())
    if size == nil then return nil end
    if method == "size" then return size end
    local list = {}
    if size > 0 then for s, i in pairs(W.depot) do list[s] = i end end
    return list
  end
  if W[name] ~= SCANNER then return nil end
  if method ~= "scanBlocks" then error("No such method " .. method) end
  return scan(...)
end }

os.clock = function() return W.t end
os.queueEvent = function() end
os.pullEvent = function(filter) return coroutine.yield("event", filter) end
sleep = function(s)
  W.t = W.t + s
  W.slept = (W.slept or 0) + s
  if W.onSleep then W.onSleep() end
  if W.slept > 20000 then coroutine.yield("stuck") end
end

---------------------------------------------------------------------------
-- Running it
---------------------------------------------------------------------------

local function config(o)
  local c = {}
  for k, v in pairs(Miner.DEFAULTS) do c[k] = v end
  for k, v in pairs(o or {}) do c[k] = v end
  return c
end

--- Run the miner until it stops by itself, restarting it whenever it crashes.
local function run(cfg, o)
  o = o or {}
  W.h0 = W.h0 or W.h
  local miner = Miner.new({ cfg = cfg, dir = "data", between = o.between })
  if not o.resume then miner:start() end
  local co = coroutine.create(function() miner:loop() end)
  local restarts = 0
  while true do
    local ok, why = coroutine.resume(co)
    assert(ok, type(why) == "table" and why.stop or why)
    if why == "event" then break end
    if why == "stuck" then break end
    assert(why == "crash", tostring(why))
    restarts = restarts + 1
    if o.onCrash then o.onCrash() end
    miner = Miner.new({ cfg = cfg, dir = "data", between = o.between })
    co = coroutine.create(function() miner:loop() end)
  end
  return miner, restarts
end

local random
local function seed(n) local s = n random = function() s = (s * 16807) % 2147483647 return s / 2147483647 end end

--- A large vein: a winding tube, 70% tuff or ore (ore 1 in 4 of that, a bit of
--- raw ore), 30% plain stone. Touches the start's right-hand side.
local function bigVein(n, length, radius)
  seed(n)
  local vein, ores = {}, {}
  local x, y, z, a, tilt = 0, 0, 2, 1.2, 0
  for _ = 1, length do
    a, tilt = a + (random() - 0.5) * 0.6, (random() - 0.5) * 0.8
    x, y, z = x + math.cos(a), y + tilt, z + math.sin(a)
    for dx = -radius, radius do for dy = -radius, radius do for dz = -radius, radius do
      local bx, by, bz = math.floor(x + dx + 0.5), math.floor(y + dy + 0.5), math.floor(z + dz + 0.5)
      local k = key(bx, by, bz)
      if vein[k] == nil and dx * dx + dy * dy + dz * dz <= radius * radius then
        local r = random()
        if r > 0.7 then vein[k] = "minecraft:stone"
        elseif random() < 0.25 then
          vein[k] = random() < 0.02 and "minecraft:raw_iron_block" or "minecraft:iron_ore"
        else vein[k] = "minecraft:tuff" end
      end
    end end end
  end
  vein[key(0, 0, 1)], vein[key(0, 0, 2)] = "minecraft:iron_ore", "minecraft:tuff"
  return vein
end
local function count(vein, test)
  local n = 0
  for _, name in pairs(vein) do if type(name) == "string" and test(name) then n = n + 1 end end
  return n
end
local function isIron(name) return VeinMap.oreKind(name) == "iron" end

--- Everything it dug ended up in the contraption; the turtle is home with its things.
local function checkDone(miner, iron)
  eq(miner.state, "done", miner.note)
  eq(W.x, 0) eq(W.y, 0) eq(W.z, 0)
  local dug = (W.broken["minecraft:iron_ore"] or 0)
  eq(stored("minecraft:raw_iron"), dug, "raw iron in the contraption")
  eq(stored("minecraft:raw_iron_block"), W.broken["minecraft:raw_iron_block"] or 0)
  eq(next(W.spilled), nil, "nothing lost")
  local have = {}
  for _, i in pairs(W.inv) do have[i.name] = (have[i.name] or 0) + i.count end
  eq(have[PSI], 1, "took its interface along")
  if iron then eq(miner:status().mined, iron) end
end

test("blocks: what is ore, filler, natural, or built", function()
  local c = VeinMap.classify
  eq(c("minecraft:deepslate_iron_ore", {}, "iron"), "u") eq(c("minecraft:raw_iron_block", {}, "iron"), "u")
  eq(c("create:zinc_ore", {}, "zinc"), "u") eq(c("minecraft:nether_quartz_ore", {}, "quartz"), "u")
  eq(c("minecraft:iron_ore", {}, "copper"), "s", "another ore may be dug through")
  eq(c("minecraft:tuff", {}, "iron"), "f") eq(c("minecraft:tuff", {}, "copper"), "s")
  eq(c("minecraft:granite", {}, "copper"), "f") eq(c("minecraft:water", {}, "iron"), "a")
  for _, built in ipairs({ "minecraft:rail", "minecraft:chest", "minecraft:oak_planks", "minecraft:stone_bricks",
    "minecraft:bedrock", "minecraft:iron_block", "create:brass_casing", PSI, "minecraft:polished_tuff" }) do
    eq(c(built, {}, "iron"), "w", built)
  end
  eq(c("minecraft:short_grass", { ["minecraft:replaceable"] = true }, "iron"), "a")
end)

test("a small vein: mined, unloaded, packed up, in every direction", function()
  for h = 0, 3 do
    local vein, r = {}, DIRS[(h + 1) % 4]
    local f = DIRS[h]
    for i = 1, 4 do vein[key(r[1] * i, 0, r[3] * i)] = "minecraft:iron_ore" end
    vein[key(r[1] * 4 + f[1], 1, r[3] * 4 + f[3])] = "minecraft:stone"
    vein[key(r[1] * 4, 1, r[3] * 4)] = "minecraft:deepslate_iron_ore"
    DROPS["minecraft:deepslate_iron_ore"] = "minecraft:raw_iron"
    world({ h = h, vein = vein, gap = h % 2 })
    local miner = run(config())
    eq(miner.state, "done", miner.note) eq(stored("minecraft:raw_iron"), 5) eq(miner:status().kind, "iron")
    eq(W.x .. W.y .. W.z, "000")
  end
end)

--- Share of the ore it could have reached that is gone.
local function share(miner, total)
  local missed, outside = 0, 0
  for k, name in pairs(W.blocks) do
    if type(name) == "string" and isIron(name) then
      if miner.map:allowed(VeinMap.cell(k)) then missed = missed + 1 else outside = outside + 1 end
    end
  end
  return 1 - missed / (total - outside)
end

local function stats(what, n, miner, total)
  if not os.getenv("STATS") then return end
  realPrint(("%s %d: %3.0f%% of %d ore, %d digs, %d moves, %d turns, %d scans, %.0f min"):format(what, n,
    share(miner, total) * 100, total, W.digs, W.moves, W.turns, W.scans, W.t / 60))
end

test("a large vein with gaps: nearly all of it, nothing lost", function()
  for n = 1, 3 do
    local vein = bigVein(n, 22, 3)
    local total = count(vein, isIron)
    world({ vein = vein })
    local miner = run(config())
    checkDone(miner, (W.broken["minecraft:iron_ore"] or 0) + (W.broken["minecraft:raw_iron_block"] or 0))
    stats("plain", n, miner, total)
    assert(share(miner, total) > 0.95, "only " .. share(miner, total))
  end
end)

test("with a Geo Scanner: all of it, with less digging; the modem goes back on", function()
  for n = 1, 3 do
    local vein = bigVein(n, 22, 3)
    local total = count(vein, isIron)
    world({ vein = vein, scanner = true, right = MODEM })
    local miner = run(config())
    checkDone(miner)
    eq(W.right, MODEM)
    stats("scanner", n, miner, total)
    eq(share(miner, total), 1)
  end
end)

test("restarted at any moment: carries on, loses nothing", function()
  local runs, lost = {}, 0
  for n = 1, 24 do runs[n] = n % 2 == 0 and { scanner = true, right = MODEM } or {} end
  for n = 25, 28 do runs[n] = { fuel = "unlimited" } end
  for n, o in ipairs(runs) do
    seed(n + 10)
    local total
    local function fresh()
      local vein = bigVein(4, 12, 2)
      total = count(vein, isIron)
      world({ vein = vein, scanner = o.scanner, right = o.right, fuel = o.fuel })
    end
    fresh()
    seed(n + 10)
    local function plan()
      W.crashAt, W.crashAfter = nil, nil
      W[random() < 0.5 and "crashAt" or "crashAfter"] = W.calls + 5 + math.floor(random() * 60)
    end
    plan()
    local miner, restarts = run(config(), { onCrash = plan })
    if miner.state == "error" and miner.note:find("lost track") then
      -- Cut off in the middle of a turn where every side looks the same, or of a move without fuel
      -- use (that leaves no trace). It must say so instead of guessing.
      if W.fuel ~= "unlimited" then lost = lost + 1 end
    else
      checkDone(miner)
      stats("restarts", restarts, miner, total)
      assert(restarts > 5, restarts)
      assert(share(miner, total) > 0.9, share(miner, total))
    end
  end
  if os.getenv("STATS") then realPrint("lost track in " .. lost .. " of 24") end
  assert(lost <= 2, "lost track " .. lost .. " times in about 700 restarts")
end)

test("picked up and put down elsewhere: stops instead of digging", function()
  world({ vein = bigVein(5, 12, 2) })
  W.crashAt = 300
  local digs
  local miner = run(config(), { onCrash = function()
    W.x, W.y, W.z, W.crashAt, digs = 100, 3, 100, nil, W.digs
    for d = 0, 5 do W.blocks[key(100 + DIRS[d][1], 3 + DIRS[d][2], 100 + DIRS[d][3])] = d ~= 5 and false or nil end
  end })
  eq(miner.state, "error") assert(miner.note:find("lost track"), miner.note) eq(W.digs, digs)
end)

test("the contraption leaves, comes back, and fills up: waits, spills nothing", function()
  world({ vein = bigVein(1, 14, 3), depotSize = 2 })
  local notes, away = {}, 0
  local miner
  W.onSleep = function()
    if stored("minecraft:raw_iron") > 0 and away < 60 then
      W.parked, away = false, away + 1
      if away == 60 then W.parked = true end
    end
    if W.slept > 400 then W.depotSize = 100 end
  end
  local new = Miner.new
  Miner.new = function(o)
    miner = new(o)
    miner.onChange = function() if miner.note then notes[miner.note] = true end end
    return miner
  end
  W.slept = 0
  run(config({ keepStone = true }))
  Miner.new = new
  checkDone(miner)
  assert(notes["No contraption at the interface"], "waited for it")
  eq(W.thrown, 0)
  assert(stored("minecraft:tuff") > 20, "kept the stone")
end)

test("no contraption there: says so before it digs anything; B stops it", function()
  world({ vein = { [key(0, 0, 1)] = "minecraft:iron_ore" } })
  W.parked = false
  local miner
  W.onSleep = function() if W.slept > 20 then miner:comeBack() end end
  local new = Miner.new
  Miner.new = function(o) miner = new(o) return miner end
  run(config())
  Miner.new = new
  eq(miner.state, "error") assert(miner.note:find("Stopped while waiting"), miner.note)
  eq(W.digs, 1, "only the block for the interface")
  W.parked, W.onSleep = true, nil
  miner:start()
  run(config(), { resume = true })
  eq(stored("minecraft:raw_iron"), 1, "goes on after that")
end)

test("too far apart: one or two free blocks between the interfaces, not three", function()
  for gap = 0, 2 do
    world({ vein = { [key(0, 0, 1)] = "minecraft:iron_ore" }, gap = gap })
    W.onSleep = function() if W.slept > 30 then coroutine.yield("stuck") end end
    eq(run(config()).state, gap < 2 and "done" or "waiting", "gap " .. gap)
  end
end)

test("never digs what somebody built, and gets around it", function()
  local vein = bigVein(6, 16, 3)
  for x = -1, 14 do for y = -4, 4 do vein[key(x, y, 5)] = "minecraft:stone_bricks" end end
  vein[key(6, 0, 5)] = "minecraft:chest"
  world({ vein = vein })
  local miner = run(config())
  checkDone(miner)
  for name in pairs(W.broken) do
    assert(VeinMap.classify(name, {}, "iron") ~= "w" or name == PSI, "dug " .. name)
  end
end)

test("gravel that keeps falling", function()
  local vein = {}
  for i = 1, 6 do vein[key(0, 0, i)] = "minecraft:iron_ore" end
  for y = 1, 9 do vein[key(0, y, 3)] = "minecraft:gravel" end
  world({ vein = vein })
  checkDone(run(config()), 6)
end)

test("fuel: burns what it mines or carries, waits when it is out, gets home", function()
  world({ vein = bigVein(2, 22, 3), fuel = 0 })
  local miner = run(config())
  checkDone(miner)
  world({ vein = bigVein(2, 22, 3), fuel = 120 })
  W.inv[1] = nil
  W.onSleep = function()
    if W.fuel < 400 and W.slept > 30 then W.slept = 0 add("minecraft:coal", 1) end
  end
  miner = run(config())
  checkDone(miner)
end)

test("finds the ore in the direction it is told", function()
  for look, at_ in pairs({ up = { 0, 9, 0 }, down = { 0, -9, 0 }, right = { 0, 0, 9 }, left = { 0, 0, -9 }, ahead = { 9, 0, 0 } }) do
    world({ vein = { [key(unpack(at_))] = "minecraft:iron_ore" } })
    local miner = run(config({ look = look }))
    eq(miner.state, "done") eq(stored("minecraft:raw_iron"), 1, look)
  end
  world()
  local miner = run(config())
  eq(miner.state, "done") eq(miner.note, "No ore next to it. Set where to look")
  -- A set kind is not mixed up with another one on the way.
  world({ vein = { [key(0, 0, 1)] = "minecraft:coal_ore", [key(0, 1, 2)] = "minecraft:iron_ore" } })
  miner = run(config({ ore = "iron", look = "right" }))
  eq(miner:status().kind, "iron") eq(stored("minecraft:raw_iron"), 1)
end)

test("stays in range and says what is left; comes back when told", function()
  world({ vein = bigVein(1, 40, 3) })
  local far = 0
  local miner = run(config({ range = 10 }), { between = function()
    far = math.max(far, math.abs(W.x), math.abs(W.y), math.abs(W.z))
  end })
  checkDone(miner)
  assert(far <= 10, far) assert(miner:status().outside > 0, "tells about the rest")

  world({ vein = bigVein(1, 40, 3) })
  local new = Miner.new
  Miner.new = function(o) miner = new(o) return miner end
  run(config(), { between = function() if miner.job.mined > 20 then miner:comeBack() end end })
  Miner.new = new
  checkDone(miner)
  assert(miner:status().mined < 40, miner:status().mined)
end)

test("an unloaded chunk: waits at the edge", function()
  local vein = {}
  for i = 1, 12 do vein[key(0, 0, i)] = "minecraft:iron_ore" end
  world({ vein = vein, chunks = 6 })
  W.onSleep = function() if W.slept > 60 then W.chunks = nil end end
  checkDone(run(config()), 12)
end)

test("missing things are named before anything happens", function()
  world() W.left = false
  eq(run(config()).note, "It has no pickaxe. Give it a diamond pickaxe")
  add(PICK, 1)
  world() W.left = false add(PICK, 1)
  assert(run(config()).state == "done", "puts it on by itself")
  world() W.inv[2] = nil
  assert(run(config()).note:find("no Portable Storage Interface"))
  world() W.blocks[key(1, 0, 0)] = "minecraft:chest"
  assert(run(config()).note:find("won't dig: minecraft:chest"))
end)

---------------------------------------------------------------------------
-- Main: the service and the Miners page
---------------------------------------------------------------------------

test("main: a vein miner on the Miners page", function()
  local Miners, MinersView = require("services.miners"), require("views.miners_view")
  local miners = Miners.new({ clock = function() return 0 end })
  miners:report(5, { name = "Veiny", state = "mining", cargo = { used = 4, size = 16 }, pos = { x = 1, y = 2, z = 3 },
    vein = { kind = "iron", mined = 120, left = 7, depot = { used = 10, size = 54 }, fuel = 900 }, warnings = {} })
  local m = miners:list()[1]
  eq(Miners.stateText(m), "mining iron") eq(Miners.status(m), "ok")
  local rows = {}
  for _, r in ipairs(MinersView.rows(m, require("ui.theme"))) do rows[type(r[1]) == "table" and r[1][1] or r[1]] = r[2] end
  eq(rows["Ore mined"], "120") eq(rows["Ore in sight"], "7") eq(rows.Depot, "10/54") eq(rows.Fuel, "900")
  miners:report(5, { name = "Veiny", state = "waiting", vein = { depot = 3, kind = {} },
    warnings = { { text = "The contraption is full", level = "warn" } } })
  eq(Miners.stateText(miners:list()[1]), "waiting") eq(Miners.status(miners:list()[1]), "warn")
end)

---------------------------------------------------------------------------
-- The whole app on a turtle's 39 x 13 screen
---------------------------------------------------------------------------

--- Runs apps/vein.lua. play(env): env.run(seconds), env.send(event, ...), env.screen().
local function app(play)
  local env = { requests = {}, rows = {} }
  local timers, nextTimer, cx, cy = {}, 0, 1, 1
  local TW, TH = 39, 13
  term = { getSize = function() return TW, TH end, clear = function() env.rows = {} end,
    setCursorPos = function(a, b) cx, cy = a, b end, getCursorPos = function() return cx, cy end,
    setTextColor = function() end, setBackgroundColor = function() end, setCursorBlink = function() end,
    write = function(t)
      t = tostring(t)
      assert(cy >= 1 and cy <= TH and cx + #t - 1 <= TW, "off the screen: " .. t)
      local r = env.rows[cy] or (" "):rep(TW)
      env.rows[cy] = r:sub(1, cx - 1) .. t .. r:sub(cx + #t)
      cx = cx + #t
    end }
  local saved = { os.queueEvent, os.pullEvent, sleep, print, peripheral.getNames, peripheral.hasType }
  local queue = {}
  os.queueEvent = function(...) queue[#queue + 1] = { ... } end
  os.getComputerID, os.getComputerLabel = function() return 12 end, function() return "Veiny" end
  os.setComputerLabel = function() end
  os.reboot = function() env.rebooted = true coroutine.yield("reboot") end
  os.startTimer = function(t) nextTimer = nextTimer + 1 timers[nextTimer] = W.t + t return nextTimer end
  os.cancelTimer = function(id) timers[id] = nil end
  os.pullEventRaw = coroutine.yield
  os.pullEvent = function(filter)
    while true do
      local e = { coroutine.yield() }
      if e[1] == "terminate" then error("Terminated", 0) end
      if not filter or e[1] == filter then return unpack(e) end
    end
  end
  sleep = function(t)
    local id = os.startTimer(t)
    repeat local _, i = os.pullEvent("timer") until i == id
  end
  print, printError = function() end, function(t) env.printed = t end
  shell = { getRunningProgram = function() return "factoryos/apps/vein.lua" end }
  parallel = { waitForAny = function(...)
    local tasks, ev = {}, {}
    for i, fn in ipairs({ ... }) do tasks[i] = coroutine.create(fn) end
    while true do
      for _, t in ipairs(tasks) do
        local ok, err = coroutine.resume(t, unpack(ev))
        if not ok then error(err, 0) end
        if err == "reboot" then coroutine.yield("reboot") end
        if coroutine.status(t) == "dead" then return end
      end
      ev = { coroutine.yield() }
    end
  end }
  local client = { state = "offline", server = 1 }
  package.loaded["core.net"] = { Client = { new = function() return client end } }
  function client:open(name) env.modem = name return true end
  function client:connect() self.state = "online" self.onState("online") end
  function client:supports() return true end
  function client:tick() end
  function client:onMessage() end
  function client:request(op, args, cb)
    env.requests[#env.requests + 1] = { op = op, args = args }
    if op == "code.manifest" then return cb(true, { version = "v2", files = env.update or {} }) end
    if op == "code.file" then return cb(true, { content = "new" }) end
    cb(true, true)
  end
  package.loaded["core.auth"] = { init = function() return {} end }
  package.loaded["core.devices"] = { findAll = function()
    local side = W.left == MODEM and "left" or W.right == MODEM and "right"
    return side and { { name = side, device = { isWireless = function() return true end } } } or {}
  end }
  local co
  local function send(...)
    if coroutine.status(co) == "dead" then return end
    local ok, why = coroutine.resume(co, ...)
    assert(ok, why)
  end
  function env.boot()
    timers, queue = {}, {}
    co = coroutine.create(assert(loadfile("factoryos/apps/vein.lua")))
    send()
  end
  function env.run(seconds)
    local stop = W.t + seconds
    while W.t < stop and not env.rebooted do
      W.t = W.t + 0.05
      local due = {}
      for id, t in pairs(timers) do if t <= W.t + 1e-6 then due[#due + 1] = id end end
      table.sort(due)
      for _, id in ipairs(due) do if timers[id] then timers[id] = nil send("timer", id) end end
      while #queue > 0 do send(unpack(table.remove(queue, 1))) end
    end
  end
  function env.send(...) send(...) while #queue > 0 do send(unpack(table.remove(queue, 1))) end end
  function env.dead() return coroutine.status(co) == "dead" end
  function env.screen()
    local out = {}
    for y = 1, TH do out[y] = env.rows[y] or "" end
    local text = table.concat(out, "\n")
    if os.getenv("DUMP") then realPrint(("-"):rep(TW) .. "\n" .. text) end
    return text
  end
  function env.sees(text)
    local shot = env.screen()
    assert(shot:find(text, 1, true), text .. " missing in\n" .. shot)
  end
  local ok, err = realPcall(play, env)
  os.queueEvent, os.pullEvent, sleep, print, peripheral.getNames, peripheral.hasType = unpack(saved, 1, 6)
  assert(ok, err)
end

test("app: setup, start, report, done", function()
  world({ vein = { [key(0, 0, 1)] = "minecraft:iron_ore", [key(0, 0, 2)] = "minecraft:iron_ore" }, right = MODEM })
  W.h0 = W.h
  app(function(env)
    env.boot()
    env.run(1)
    env.sees("ready, Enter starts") env.sees("online #1")
    env.send("char", "t")
    env.sees("The first it finds") env.sees("Diamond pickaxe") env.sees("ready")
    env.send("char", "s") env.sees("to the depot") env.send("char", "s") env.sees("thrown away")
    env.send("char", "w") env.sees("Above it")
    env.send("key", "down") env.send("key", "enter")
    env.sees("Above it") env.sees("Furthest from start")
    env.send("char", "r") env.sees("8 to 200") env.send("char", "4") env.send("char", "0") env.send("key", "enter")
    env.sees("40 blocks")
    env.send("key", "backspace")
    env.sees("Enter start")
    eq(textutils.unserialize(files["factoryos/config/vein.cfg"]).look, "up")
    env.send("key", "enter")
    env.run(120)
    env.sees("done") env.sees("Iron: 2 mined")
    eq(stored("minecraft:raw_iron"), 2)
    local last
    for _, r in ipairs(env.requests) do if r.op == "miners.report" then last = r.args end end
    eq(last.state, "done") eq(last.vein.mined, 2) eq(last.name, "Veiny")
    env.send("char", "q")
    eq(env.dead(), true)
  end)
end)

test("app: an update restarts it between two steps and it carries on", function()
  local vein = {}
  for i = 1, 9 do vein[key(0, 0, i)] = "minecraft:iron_ore" end
  world({ vein = vein, right = MODEM })
  W.h0 = W.h
  app(function(env)
    env.boot()
    env.send("key", "enter")
    env.update = { { path = "core/x.lua", size = 3, sum = require("core.nodefiles").checksum("new") } }
    env.run(30)
    eq(env.rebooted, true)
    env.rebooted = false
    env.boot()
    env.run(200)
    env.sees("9 mined") env.sees("done")
    eq(stored("minecraft:raw_iron"), 9)
  end)
end)

test("app: problems are on the screen and on main, Forget asks first", function()
  world() W.right = MODEM W.inv[2] = nil
  W.h0 = W.h
  app(function(env)
    env.boot()
    env.send("key", "enter")
    env.run(20)
    env.sees("stopped") env.sees("It has no Portable Storage") env.sees("F forget")
    local last = env.requests[#env.requests]
    for _, r in ipairs(env.requests) do if r.op == "miners.report" then last = r.args end end
    eq(last.warnings[1].level, "bad")
    env.send("char", "f") env.sees("forgets this vein") env.send("char", "y")
    env.sees("ready, Enter starts")
  end)
end)

test("installer and file set know the vein miner", function()
  local nodefiles = require("core.nodefiles")
  eq(nodefiles.APPS.vein, "apps/vein.lua")
  local have = {}
  for _, p in ipairs(nodefiles.FILES) do have[p] = true end
  for _, p in ipairs({ "apps/vein.lua", "services/vein_miner.lua", "services/vein_map.lua", "services/vein_body.lua",
    "ui/vein_setup.lua", "ui/picker.lua" }) do assert(have[p], p) end
  local f = io.open("factoryos/installer/disk_startup.lua")
  local text = f:read("*a")
  f:close()
  assert(text:find('vein = "apps/vein.lua"', 1, true) and text:find("STARTUP", 1, true))
end)

print(("%d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
