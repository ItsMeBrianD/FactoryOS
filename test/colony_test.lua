-- test/colony_test.lua
-- MineColonies (addons/minecolonies.lua): the Colony Integrator adapter on
-- Advanced Peripherals 0.8 and 0.7 field names, the reader's schedule and
-- change detection, requests against factory stock, raid notices, the
-- feature running from main or a building node, and the monitor / pocket
-- pages at every size. Field names in the mocks follow the mod's source.
-- Run from the repo root (computer/1):  lua test/colony_test.lua
package.path = "./factoryos/?.lua;./factoryos/?/init.lua;" .. package.path

colors = setmetatable({}, { __index = function(_, k) return k end })
colours = colors
keys = setmetatable({}, { __index = function(_, k) return k end })
os.getComputerID = function() return 1 end
os.epoch = function() return 1000 end
local now = 0
os.clock = function() return now end
fs = { exists = function() return false end, getDir = function() return "" end, open = function() return nil end,
  combine = function(a, b) return a .. "/" .. b end, makeDir = function() end }

-- Like CC's: refuses a table that appears twice, and functions.
local function ser(v, seen)
  if type(v) == "table" then
    assert(not seen[v], "Cannot serialize table with repeated entries")
    seen[v] = true
    local names = {}
    for k in pairs(v) do names[#names + 1] = k end
    table.sort(names, function(a, b) return tostring(a) < tostring(b) end)
    local out = {}
    for _, k in ipairs(names) do out[#out + 1] = "[" .. ser(k, seen) .. "]=" .. ser(v[k], seen) end
    return "{" .. table.concat(out, ",") .. "}"
  end
  assert(type(v) ~= "function", "Cannot serialize function")
  return type(v) == "string" and ("%q"):format(v) or tostring(v)
end
textutils = { serialize = function(v) return ser(v, {}) end, unserialize = function() return nil end }

local attached = {}
peripheral = {
  getNames = function() local o = {}; for n in pairs(attached) do o[#o + 1] = n end; table.sort(o); return o end,
  getType = function(n) return attached[n] and attached[n].type end,
  hasType = function(n, t) return attached[n] ~= nil and attached[n].type == t end,
  isPresent = function(n) return attached[n] ~= nil end,
  wrap = function(n) return attached[n] and attached[n].p end,
  getMethods = function(n) local o = {}; for k in pairs(attached[n] and attached[n].p or {}) do o[#o + 1] = k end; return o end,
}

local passed, failed = 0, 0
local function test(name, fn)
  attached, now = {}, 0
  local ok, err = xpcall(fn, debug.traceback)
  if ok then passed = passed + 1 else failed = failed + 1; print("FAIL " .. name .. ": " .. tostring(err)) end
end
local function eq(a, b, msg)
  if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. ", got " .. tostring(a), 2) end
end
local function const(v) return function() return v end end

---------------------------------------------------------------------------
-- Mock integrators
---------------------------------------------------------------------------

local function item(name, dn) return { name = name, displayName = dn, count = 1 } end
local P1, P2 = { x = 1, y = 64, z = 1 }, { x = 9, y = 64, z = -9 }

local function requests(v8)
  local function req(id, label, count, items, target)
    return { id = id, count = count, minCount = 1, state = "IN_PROGRESS", items = items,
      [v8 and "displayName" or "name"] = label, target = target }
  end
  return {
    req("a", "64 Oak Planks", 64, { item("minecraft:oak_planks", "[Oak Planks]") }, v8 and P1 or "Builder"),
    req("b", "64 Oak Planks", 64, { item("minecraft:oak_planks", "[Oak Planks]") }, v8 and P1 or "Builder"),
    req("c", "Any Axe", 1, { item("minecraft:iron_axe"), item("minecraft:stone_axe") }, v8 and P2 or "Bob's Trees"),
    req("d", "16 Bricks", 16, { item("minecraft:bricks", "[Bricks]") }, v8 and P2 or "Bob's Trees"),
  }
end

local function v8()
  local s = { raid = false }
  s.p = {
    isInColony = const(true), getColonyID = const(3), getColonyName = const("Oakton"),
    getCitizenCount = const(12), getCitizenLimit = const(16), getGraveCount = const(1), getHappiness = const(7.25),
    isUnderRaid = function() return s.raid end, isUnderAttack = const(false),
    getRequests = function() return requests(true) end,
    getBuildings = const({ { pos = P1, displayName = "com.minecolonies.building.builder" },
      { pos = P2, displayName = "Bob's Trees" } }),
    getWorkOrders = const({
      { id = 8, displayName = "Bakery", type = "BUILD", targetLevel = 1, isClaimed = false },
      { id = 7, displayName = "Town Hall", type = "UPGRADE", targetLevel = 3, isClaimed = true, stage = "BUILD_SOLID" },
    }),
    getWorkOrderResources = function(id)
      eq(id, 7, "only claimed orders are asked")
      return { { item = item("minecraft:oak_planks", "[Oak Planks]"), needs = 100, available = 20, delivering = 10 },
        { item = item("minecraft:glass", "[Glass]"), needs = 5, available = 5, delivering = 0 } }
    end,
    getCitizens = const({
      { name = "Ann", isChild = false, saturation = 40, homeBuilding = { pos = P1 },
        workBuilding = { displayName = "com.minecolonies.building.baker" }, jobStatus = "WORKING", health = 20, maxHealth = 20 },
      { name = "Bo", isChild = false, saturation = 2, homeBuilding = { pos = P1 },
        workBuilding = { displayName = "com.minecolonies.building.miner" }, jobStatus = "STUCK" },
      { name = "Cy", isChild = true, saturation = 50, disease = "minecolonies:flu" },
    }),
  }
  return s
end

local function v7()
  return { isInColony = const(true), getColonyID = const(3), getColonyName = const("Oakton"),
    amountOfCitizens = const(12), maxOfCitizens = const(16), amountOfGraves = const(0), getHappiness = const(5),
    isUnderRaid = const(false), isUnderAttack = const(false), getRequests = function() return requests(false) end,
    getBuildings = const({ { location = P1, name = "com.minecolonies.building.builder" } }),
    getWorkOrders = const({ { id = 7, buildingName = "Town Hall", type = "WorkOrderBuilding",
      workOrderType = "UPGRADE", targetLevel = 3, isClaimed = true } }),
    getWorkOrderResources = const(nil),
    getCitizens = const({ { name = "Di", isChild = "adult", saturation = 40, home = { type = "x" } },
      { name = "Ed", isChild = "child", saturation = 40, home = { type = "x" } } }) }
end

local Reader = require("services.colony_reader")
local Colony = require("services.colony")
local colonyRows = require("ui.colony_rows")

local function stock(planks)
  return { updatedAt = 1, items = { { name = "minecraft:oak_planks", count = planks },
    { name = "minecraft:stone_axe", count = 3 } } }
end

---------------------------------------------------------------------------
-- Reading
---------------------------------------------------------------------------

test("0.8: names, requests, needs, problems", function()
  attached.left = { type = "colony_integrator", p = v8().p }
  local r = Reader.new()
  assert(r:step())
  local d = r.data
  eq(d.name, "Oakton"); eq(d.citizens, 12); eq(d.maxCitizens, 16); eq(d.graves, 1)
  eq(d.requestTotal, 4)
  eq(d.requests[1].label, "16x Bricks"); eq(d.requests[1].target, "Bob's Trees")
  eq(d.requests[2].label, "64x Oak Planks"); eq(d.requests[2].target, "Builder")
  eq(d.requests[4].label, "Any Axe"); eq(d.requests[4].choices, 2)
  eq(d.orders[1].label, "Town Hall", "claimed first"); eq(d.orders[1].stage, "Build Solid")
  eq(d.orders[1].needTotal, 1); eq(d.orders[1].needs[1].count, 70)
  eq(d.orders[2].claimed, false); eq(d.orders[2].needs, nil)
  eq(#d.problems, 2)
  eq(d.problems[1].name, "Cy"); eq(d.problems[1].what, "sick, no home")
  eq(d.problems[2].what, "hungry, stuck at work"); eq(d.problems[2].job, "Miner")
end)

test("0.7: older names give the same payload", function()
  attached.left = { type = "colonyIntegrator", p = v7() }
  local r = Reader.new()
  r:step()
  local d = r.data
  eq(d.citizens, 12); eq(d.maxCitizens, 16); eq(d.requests[2].target, "Builder")
  eq(d.requests[4].label, "Any Axe"); eq(d.orders[1].label, "Town Hall"); eq(d.orders[1].kind, "upgrade")
  eq(#d.problems, 1); eq(d.problems[1].what, "no job")
end)

test("schedule, revision, one failing call, outside a colony, removed", function()
  local m = v8()
  local lists = 0
  local citizens = m.p.getCitizens
  m.p.getCitizens = function() lists = lists + 1; return citizens() end
  attached.left = { type = "colony_integrator", p = m.p }
  local r = Reader.new()
  r:step()
  eq(r.revision, 1)
  now = 2; eq(r:step(), false, "not due")
  now = 6; eq(r:step(), true); eq(r.revision, 1, "same data"); eq(lists, 1, "big lists wait")
  m.raid = true
  now = 12; r:step(); eq(r.revision, 2); eq(r.data.raid, true)
  m.p.getWorkOrders = function() error("java.lang.NullPointerException") end
  now = 70; r:step(); eq(lists, 2); eq(#r.data.orders, 0); eq(r.data.requestTotal, 4, "the rest still works")
  m.p.isInColony = const(false)
  now = 80; r:step(); assert(r.data.error:find("not inside a colony")); eq(r.data.name, nil)
  attached.left = nil
  now = 90; r:step(); eq(r.data, nil)
end)

---------------------------------------------------------------------------
-- Main: stock comparison, sources, notices
---------------------------------------------------------------------------

local function service(opts)
  local notices, played = {}, {}
  local s = Colony.new({ caps = { has = function() return attached.left ~= nil end }, stock = opts.stock,
    nodes = opts.nodes, sound = { play = function(_, c) played[#played + 1] = c end },
    notice = function(level, text) notices[#notices + 1] = level .. ": " .. text end })
  return s, notices, played
end

test("requests share the stock; choices; no stock data", function()
  attached.left = { type = "colony_integrator", p = v8().p }
  local s = service({ stock = stock(100) })
  s:background()
  local c = s:info().colonies[1]
  eq(c.source, "main")
  eq(c.requests[1].state, "missing")
  eq(c.requests[2].state, "ready")
  eq(c.requests[3].state, "partly"); eq(c.requests[3].have, 36)
  eq(c.requests[4].state, "ready", "any accepted item counts")
  eq(c.orders[1].needs[1].state, "ready")
  s.env.stock = { items = {}, updatedAt = 1, error = "No Stock Ticker found" }
  eq(s:info().colonies[1].requests[2].state, "unknown")
  textutils.serialize(s:info())
end)

test("more accepted items than kept: missing becomes unknown", function()
  local s = service({ stock = stock(0), nodes = { nodes = { { name = "Colony", online = true, colonyAt = 0,
    colony = { id = 1, name = "X", requests = { { label = "Food", count = 1, items = { "a:b" }, choices = 200 } } } } } } })
  eq(s:info().colonies[1].requests[1].state, "unknown")
end)

test("node source, duplicates, stale, raid notices once", function()
  local reader = Reader.new()
  local m = v8()
  attached.left = { type = "colony_integrator", p = m.p }
  reader:step()
  local node = { name = "Town", online = true, colony = reader.data, colonyAt = 0 }
  local s, notices, played = service({ stock = stock(1), nodes = { nodes = { [5] = node } } })
  s:background()
  eq(#s:sources(), 1, "same colony twice shows once")
  attached.left = nil; s:background()
  eq(s:sources()[1].source, "Town")
  s:tick(); eq(#notices, 0)
  node.colony.raid = true
  s:tick(); s:tick()
  eq(#notices, 1); eq(notices[1], "error: Oakton is under raid!"); eq(played[1], "machineAlarm")
  eq(s:inDanger(), true)
  node.online = false
  s:tick(); eq(s:info().colonies[1].stale, true); eq(s:inDanger(), false)
  node.online = true; s:tick(); eq(#notices, 1, "not announced again")
  node.colony.raid = false; s:tick(); eq(notices[2], "info: Oakton is safe again")
end)

test("feature runs from main or a building node", function()
  local caps = require("core.peripherals")
  require("core.addons").load()
  local inst = caps.new({ env = {} })
  inst:scan()
  eq(inst:active("mc.colony"), nil)
  eq(inst:setRemote({ "Stressometer", "Chat Box", "Colony Integrator" }), true)
  assert(inst:active("mc.colony"), "node's integrator is enough")
  eq(inst:active("ap.chat"), nil, "other features still need main")
  eq(inst:payload().features["mc.colony"], true)
  inst:setRemote({}); eq(inst:active("mc.colony"), nil)
  attached.left = { type = "colony_integrator", p = v8().p }
  inst:scan(); inst:background(); inst:tick()
  eq(inst:active("mc.colony"):info().colonies[1].name, "Oakton")
  eq((inst:modInstalled("minecolonies")), true)
end)

test("nodes.colony op", function()
  local Nodes = require("services.nodes")
  local ops = {}
  local nodes = Nodes.new({})
  Nodes.install({ handle = function(_, op, fn) ops[op] = fn end }, nodes)
  local ok, why = ops["nodes.colony"]({ colony = { name = "X" } }, { sender = 5 })
  eq(ok, nil); eq(why, "report first")
  ops["nodes.report"]({ name = "Town" }, { sender = 5 })
  eq(ops["nodes.colony"]({ colony = { name = "X" } }, { sender = 5 }), true)
  eq(nodes.nodes[5].colony.name, "X")
  ops["nodes.report"]({ name = "Town" }, { sender = 5 })
  eq(nodes.nodes[5].colony.name, "X", "reports keep it")
  ops["nodes.colony"]({ colony = false }, { sender = 5 }); eq(nodes.nodes[5].colony, nil)
end)

---------------------------------------------------------------------------
-- Pages, on the real ui/screen.lua
---------------------------------------------------------------------------

local function realScreen(w, h)
  local grid, cx, cy = {}, 1, 1
  local buf = setmetatable({
    clear = function() for y = 1, h do grid[y] = (" "):rep(w) end end,
    setCursorPos = function(x, y) cx, cy = x, y end,
    write = function(str) grid[cy] = (grid[cy]:sub(1, cx - 1) .. str .. grid[cy]:sub(cx + #str)):sub(1, w); cx = cx + #str end,
  }, { __index = function() return function() end end })
  window = { create = function() return buf end }
  local theme = setmetatable({ selectedBg = "selbg", selectedFg = "selfg", warn = "orange" }, { __index = require("ui.theme") })
  local target = setmetatable({ getSize = function() return w, h end }, { __index = function() return function() end end })
  return require("ui.screen").new(target, { theme = theme, scale = 1 }), grid
end

local function colonyService()
  attached.left = { type = "colony_integrator", p = v8().p }
  local s = service({ stock = stock(100) })
  s:background()
  return s
end

test("monitor page at every size: nothing cut off, all rows reachable", function()
  local s = colonyService()
  s.reader.data.raid = true
  local total = #colonyRows.build(s:info())
  for _, size in ipairs({ { 15, 10 }, { 18, 5 }, { 29, 12 }, { 50, 18 }, { 82, 40 } }) do
    local screen, grid = realScreen(size[1], size[2])
    local view = require("views.colony_view").new({ colony = function() return s end })
    local all, pages = "", 0
    repeat
      screen:frame(function(sc) view:draw(sc) end)
      eq(screen.clipped, 0, size[1] .. "x" .. size[2] .. " clipped")
      all = all .. table.concat(grid, "\n") .. "\n"
      pages = pages + 1
      local more = false
      for _, hit in ipairs(screen.hits) do if hit.id == "colony:next" then more = true end end
      if more then view:touch("colony:next") end
    until not more
    assert(all:find("UNDER RAID") and all:find("36/64")
      and all:find(size[1] < 24 and "none" or "missing") and all:find(size[1] < 24 and "ok" or "in stock"), all)
    if os.getenv("DUMP") then print(size[1] .. "x" .. size[2], pages, total); print(all) end
  end
end)

test("monitor page before the first reading", function()
  local screen, grid = realScreen(50, 18)
  local s = service({})
  local view = require("views.colony_view").new({ colony = function() return s end })
  screen:frame(function(sc) view:draw(sc) end)
  assert(table.concat(grid):find("Waiting for the Colony"))
end)

test("pocket page: asks main, lists, details, raid mark", function()
  local s = colonyService()
  local asked
  local page = require("views.pocket_colony").new({ invalidate = function() end, client = {
    state = "online", supports = function() return true end,
    request = function(_, op, _, cb) asked = op; cb(true, s:info()) end } })
  page:tick(); eq(asked, nil, "no polling before it's opened")
  page:onShow(); eq(asked, "colony.info")
  local screen, grid = realScreen(26, 20)
  screen:frame(function(sc) page:draw(sc, 2, 17) end)
  eq(screen.clipped, 0)
  local text = table.concat(grid, "\n")
  if os.getenv("DUMP") then print(text) end
  assert(text:find("Oakton") and text:find("12/16") and text:find("16x Bricks +missing"), text)
  eq(page:status(), "2 in stock, 1 partly, 1 missing")
  for i, row in ipairs(page.list.rows) do
    if row.left:find("Any Axe") then page:touch("col:row:" .. i) end
  end
  eq(page:status(), "Any Axe for Bob's Trees, any of 2 items")
  eq(page:attention(), false)
  s.reader.data.raid = true; page:poll(true); eq(page:attention(), true)
end)

test("node and pocket get the files they need", function()
  local list = {}
  for _, f in ipairs(require("core.nodefiles").FILES) do list[f] = true end
  -- Everything the node's colony modules require must be in the node's list.
  local requires = require("core.pocketfiles").requires
  for _, path in ipairs({ "apps/node.lua", "services/colony_reader.lua", "adapters/colony_integrator.lua" }) do
    assert(list[path], path)
    local h = assert(io.open("factoryos/" .. path)); local src = h:read("*a"); h:close()
    for _, mod in ipairs(requires(src)) do assert(list[mod:gsub("%.", "/") .. ".lua"], path .. " needs " .. mod) end
  end
end)

print(("%d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
