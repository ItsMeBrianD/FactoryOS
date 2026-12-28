-- test/peripherals_test.lua
-- Optional peripherals (core/peripherals.lua, addons/*.lua): capability
-- matching (1.21.1 snake_case and older camelCase types), attach / detach
-- starting and stopping features, mod detection (blocks, items, building
-- nodes, mods.cfg override, remembered in data/mods.dat), optional monitor
-- and pocket pages showing / hiding, and the first Advanced Peripherals
-- features: chat alerts + commands, players, environment, ME / RS storage.
-- Run from the repo root (computer/1):  lua test/peripherals_test.lua
package.path = "./factoryos/?.lua;./factoryos/?/init.lua;" .. package.path

---------------------------------------------------------------------------
-- Minimal CC mocks
---------------------------------------------------------------------------

colors = setmetatable({}, { __index = function(_, k) return k end })
colours = colors
keys = setmetatable({}, { __index = function() return 0 end })
os.getComputerID = function() return 1 end
os.epoch = function() return 1000 end

local files = {}
fs = {
  exists = function(p) return files[p] ~= nil end,
  getDir = function(p) return (p:match("^(.*)/[^/]*$") or "") end,
  makeDir = function(p) files[p] = files[p] or { dir = true } end,
  combine = function(a, b) return a .. "/" .. b end,
  open = function(p, mode)
    if mode == "r" then
      local f = files[p]
      if not f or f.dir then return nil end
      return { readAll = function() return f.data end, close = function() end }
    end
    local buf = {}
    return { write = function(s) buf[#buf + 1] = s end,
      close = function() files[p] = { data = table.concat(buf) } end }
  end,
}

-- Lua-only serialize / unserialize good enough for flat config tables.
local function ser(v)
  if type(v) == "table" then
    local out = {}
    for k, x in pairs(v) do out[#out + 1] = "[" .. ser(k) .. "]=" .. ser(x) end
    return "{" .. table.concat(out, ",") .. "}"
  elseif type(v) == "string" then return ("%q"):format(v) end
  return tostring(v)
end
textutils = {
  serialize = ser,
  unserialize = function(s) local f = loadstring("return " .. s); return f and f() end,
}

-- Attached peripherals: name -> { types = {...}, methods table }
local attached = {}
peripheral = {
  getNames = function()
    local out = {}
    for n in pairs(attached) do out[#out + 1] = n end
    table.sort(out)
    return out
  end,
  getType = function(n) return unpack(attached[n] and attached[n].types or {}) end,
  hasType = function(n, t)
    for _, x in ipairs(attached[n] and attached[n].types or {}) do if x == t then return true end end
    return false
  end,
  isPresent = function(n) return attached[n] ~= nil end,
  wrap = function(n) return attached[n] and attached[n].p end,
  getMethods = function(n)
    local out = {}
    for k, v in pairs(attached[n] and attached[n].p or {}) do if type(v) == "function" then out[#out + 1] = k end end
    return out
  end,
}

local function attach(name, types, p) attached[name] = { types = types, p = p or {} } end
local function detach(name) attached[name] = nil end

-- A fake config module backed by the fake fs.
local cfgStore = {}
local config = {
  load = function(name, defaults)
    local c = cfgStore[name] or {}
    for k, v in pairs(defaults or {}) do if c[k] == nil then c[k] = v end end
    cfgStore[name] = c
    return c
  end,
  save = function(name, data) cfgStore[name] = data end,
}

---------------------------------------------------------------------------
-- Harness
---------------------------------------------------------------------------

local passed, failed = 0, 0
local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then passed = passed + 1 else failed = failed + 1; print("FAIL " .. name .. ": " .. tostring(err)) end
end
local function eq(a, b, msg)
  if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. ", got " .. tostring(a), 2) end
end

local caps = require("core.peripherals")
local devices = require("core.devices")
local addons = require("core.addons")
local loaded = addons.load()
local api = require("services.api")

-- Chat Box mock: records what was sent.
local function chatBox()
  local box = { sent = {} }
  function box.sendMessage(msg, prefix) box.sent[#box.sent + 1] = { to = "*", msg = msg, prefix = prefix }; return true end
  function box.sendMessageToPlayer(msg, user) box.sent[#box.sent + 1] = { to = user, msg = msg }; return true end
  function box.sendToastToPlayer(msg, title, user) box.sent[#box.sent + 1] = { to = user, msg = msg, toast = title }; return true end
  return box
end

local function playerDetector(online, near)
  return {
    getOnlinePlayers = function() return online end,
    getPlayersInRange = function() return near end,
  }
end

local function newCaps(extraEnv)
  local notices = {}
  local env = { config = config, onNotice = api.onNotice,
    notice = function(level, text) notices[#notices + 1] = { level = level, text = text } end }
  for k, v in pairs(extraEnv or {}) do env[k] = v end
  local changes = {}
  local inst = caps.new({ config = config, statePath = "/fos/data/mods.dat", env = env,
    onChange = function(_, info) changes[#changes + 1] = info end })
  env.onItems = function(items) inst:noteItems(items) end
  return inst, notices, changes
end

local function reset()
  attached, files, cfgStore = {}, {}, {}
end

---------------------------------------------------------------------------
-- Registry + matching
---------------------------------------------------------------------------

test("add-ons load and register providers, capabilities and features", function()
  eq(#loaded, 3, "add-ons loaded")
  assert(caps.getProvider("advancedperipherals"), "AP provider")
  assert(caps.getProvider("toms_peripherals"), "Tom's provider")
  for _, id in ipairs({ "chat_box", "player_detector", "environment_detector", "me_bridge", "rs_bridge", "tm_gpu" }) do
    assert(caps.getCapability(id), id)
  end
  for _, id in ipairs({ "ap.chat", "ap.players", "ap.environment", "ap.storage" }) do assert(caps.getFeature(id), id) end
  local evs = caps.eventNames()
  eq(evs[1], "chat", "chat event wanted")
end)

test("1.21.1 snake_case and older camelCase types both match", function()
  reset()
  attach("chat_box_0", { "chat_box" })
  attach("left", { "chatBox" })
  attach("meBridge_1", { "meBridge" })
  attach("monitor_0", { "monitor" })
  eq(#devices.findAll("chat_box"), 2)
  eq(#devices.findAll("me_bridge"), 1)
  eq(#devices.findAll("player_detector"), 0)
  eq(caps.capabilityForType("Player Detector").id, "player_detector", "node typeLabel form")
  eq(caps.capabilityForType("advancedperipherals:chat_box"), nil)
  eq(caps.providerForItem("advancedperipherals:chat_box").id, "advancedperipherals")
  eq(caps.providerForItem("minecraft:iron_ingot"), nil)
end)

test("methods fallback matches a renamed type", function()
  reset()
  attach("weird_0", { "ap_player_detector_v2" }, playerDetector({}, {}))
  eq(#devices.findAll("player_detector"), 1)
end)

---------------------------------------------------------------------------
-- Attach / detach
---------------------------------------------------------------------------

test("features start on attach and stop on detach", function()
  reset()
  local inst, _, changes = newCaps()
  inst:scan()
  eq(inst:active("ap.chat"), nil)
  eq(inst:has("chat_box"), false)
  attach("chat_box_0", { "chat_box" }, chatBox())
  assert(inst:scan(), "scan reports a change")
  assert(inst:active("ap.chat"), "chat started")
  eq(changes[#changes].added[1], "chat_box")
  eq(changes[#changes].started[1], "ap.chat")
  eq(inst:scan(), false, "nothing changed")
  detach("chat_box_0")
  assert(inst:scan())
  eq(inst:active("ap.chat"), nil, "chat stopped")
  eq(changes[#changes].stopped[1], "ap.chat")
end)

test("ME or RS bridge starts storage; feature switch in mods.cfg", function()
  reset()
  local inst = newCaps()
  attach("rs_bridge_0", { "rs_bridge" }, { listItems = function() return {} end })
  inst:scan()
  assert(inst:active("ap.storage"), "RS bridge is enough")
  inst:setFeatureEnabled("ap.storage", false)
  eq(inst:active("ap.storage"), nil, "switched off")
  eq(cfgStore.mods.features["ap.storage"], false)
  inst:setFeatureEnabled("ap.storage", true)
  assert(inst:active("ap.storage"), "back on")
end)

test("a feature that fails to start is reported, not fatal", function()
  reset()
  caps.feature({ id = "test.broken", needs = { "tm_gpu" }, start = function() error("boom") end })
  local inst = newCaps()
  attach("gpu_0", { "tm_gpu" })
  inst:scan()
  eq(inst:active("test.broken"), nil)
  assert(tostring(inst.errors["test.broken"]):find("boom"))
  -- clean up so later tests don't see it
  local list = caps.features()
  for i, f in ipairs(list) do if f.id == "test.broken" then table.remove(list, i) break end end
end)

---------------------------------------------------------------------------
-- Mod detection
---------------------------------------------------------------------------

test("mod installed: nothing seen, then items in stock, remembered", function()
  reset()
  local inst = newCaps()
  inst:scan()
  eq((inst:modInstalled("advancedperipherals")), false)
  inst:noteItems({ { name = "minecraft:iron_ingot" } })
  eq((inst:modInstalled("advancedperipherals")), false)
  assert(inst:noteItems({ { name = "advancedperipherals:chat_box" } }), "new provider found")
  local on, source = inst:modInstalled("advancedperipherals")
  eq(on, true); eq(source, "item")
  assert(files["/fos/data/mods.dat"], "remembered")
  -- A fresh instance (main restarted) still knows.
  local again = newCaps()
  eq((again:modInstalled("advancedperipherals")), true)
  eq(again:installedMods().advancedperipherals, true)
  eq(again:installedMods().toms_peripherals, nil)
end)

test("mod installed: block attached, building node, override", function()
  reset()
  local inst = newCaps()
  attach("environment_detector_0", { "environment_detector" }, { isRaining = function() return true end })
  inst:scan()
  local on, source = inst:modInstalled("advancedperipherals")
  eq(on, true); eq(source, "peripheral")
  inst:noteTypes({ "Stressometer", "tm_gpu" }, "node")
  on, source = inst:modInstalled("toms_peripherals")
  eq(on, true); eq(source, "node")
  inst:setMod("advancedperipherals", false)
  eq((inst:modInstalled("advancedperipherals")), false, "forced off")
  inst:setMod("toms_peripherals", true)
  inst:forgetMods()
  eq((inst:modInstalled("toms_peripherals")), true, "forced on survives forget")
  inst:setMod("advancedperipherals", "auto")
  eq((inst:modInstalled("advancedperipherals")), true, "still attached")
  local p = inst:payload()
  eq(p.mods.advancedperipherals.installed, true)
  eq(p.capabilities.environment_detector, 1)
  eq(p.features["ap.environment"], true)
end)

---------------------------------------------------------------------------
-- Chat Box
---------------------------------------------------------------------------

local function stockWith(items) return { items = items } end

test("chat: warn / error notices go to chat, info doesn't, one per tick", function()
  reset()
  local box = chatBox()
  attach("chat_box_0", { "chat_box" }, box)
  local inst = newCaps({ stock = stockWith({}) })
  inst:scan()
  local server = { publish = function() end }
  api.notice(server, "info", "Remote joined")
  api.notice(server, "warn", "Iron Ingot is low")
  api.notice(server, "error", "Crusher stopped")
  eq(#box.sent, 0, "queued, not sent yet")
  inst:tick(); inst:tick(); inst:tick()
  eq(#box.sent, 2)
  eq(box.sent[1].msg, "Iron Ingot is low"); eq(box.sent[1].to, "*"); eq(box.sent[1].prefix, "FactoryOS")
  eq(box.sent[2].msg, "Crusher stopped")
  -- Detached: the listener is gone.
  detach("chat_box_0"); inst:scan()
  api.notice(server, "warn", "after detach")
  inst:tick()
  eq(#box.sent, 2)
end)

test("chat: player-only and toast", function()
  reset()
  local box = chatBox()
  attach("chat_box_0", { "chat_box" }, box)
  cfgStore.chat = { player = "Brian", toast = true }
  local inst = newCaps()
  inst:scan()
  api.notice({ publish = function() end }, "warn", "Low copper")
  inst:tick()
  eq(box.sent[1].to, "Brian"); eq(box.sent[1].toast, "FactoryOS")
  inst:active("ap.chat"):stop()
end)

test("chat: a failed send is retried once, then dropped", function()
  reset()
  local box = chatBox()
  local calls = 0
  box.sendMessage = function() calls = calls + 1; return nil, "cooldown" end
  attach("chat_box_0", { "chat_box" }, box)
  local inst = newCaps()
  inst:scan()
  local chat = inst:active("ap.chat")
  chat:send("hello")
  inst:tick(); eq(#chat.queue, 1); inst:tick(); eq(#chat.queue, 0)
  eq(calls, 2)
  assert(chat:statusText():find("cooldown"))
  chat:stop()
end)

test("chat commands: $fos stock / status / help, private answers, allow list", function()
  reset()
  local box = chatBox()
  attach("chat_box_0", { "chat_box" }, box)
  local stock = stockWith({
    { name = "minecraft:iron_ingot", displayName = "Iron Ingot", count = 12345 },
    { name = "create:iron_sheet", displayName = "Iron Sheet", count = 40 },
    { name = "minecraft:cobblestone", displayName = "Cobblestone", count = 9 },
  })
  local inst = newCaps({ stock = stock,
    health = { summary = function() return { ok = 3, warn = 1, bad = 0 } end },
    nodes = { counts = function() return 2, 1 end } })
  inst:scan()
  local chat = inst:active("ap.chat")
  local a = chat:answer("stock iron")
  eq(#a, 2); eq(a[1], "Iron Ingot: 12.3k"); eq(a[2], "Iron Sheet: 40")
  eq(chat:answer("stock zzz")[1], 'No items match "zzz".')
  local st = table.concat(chat:answer("status"), "|")
  assert(st:find("3 ok, 1 warn") and st:find("1/2 online") and st:find("3 kinds"), st)
  assert(chat:answer("")[1]:find("%$fos stock"))
  -- The event: hidden "$fos" message, answered privately.
  inst:event("chat", "Steve", "$fos stock cobble", "uuid", true)
  inst:event("chat", "Steve", "hello everyone", "uuid", false)
  inst:event("chat", "Steve", "!FOS stock cobble", "uuid", false)
  inst:tick(); inst:tick(); inst:tick()
  eq(#box.sent, 2)
  eq(box.sent[1].to, "Steve"); eq(box.sent[1].msg, "Cobblestone: 9")
  chat.cfg.allow = { "Brian" }
  inst:event("chat", "Steve", "$fos status", "uuid", true)
  inst:tick()
  eq(box.sent[3].msg, "You are not allowed to use FactoryOS commands.")
  chat:stop()
end)

test("Advanced Peripherals 0.8: chat options tables, uuid-first event, getMoon", function()
  reset()
  local sent = {}
  attach("chat_box_0", { "chat_box" }, {
    sendMessage = function(msg, o) assert(type(o) == "table"); sent[#sent + 1] = { msg = msg, o = o }; return true end,
    sendToast = function(o) sent[#sent + 1] = { toast = true, o = o }; return true end,
  })
  attach("environment_detector_0", { "environment_detector" }, { getMoon = function() return 4, "New moon" end })
  cfgStore.chat = { range = 50 }
  local inst = newCaps({ stock = stockWith({ { name = "minecraft:cobblestone", displayName = "Cobblestone", count = 9 } }) })
  inst:scan()
  local chat = inst:active("ap.chat")
  chat:notice("error", "Oakton is under raid!"); inst:tick()
  eq(sent[1].msg, "Oakton is under raid!"); eq(sent[1].o.prefix, "FactoryOS"); eq(sent[1].o.range, 50)
  eq(sent[1].o.player, nil)
  inst:event("chat", "some-uuid", "Steve", "$fos stock cobble", true); inst:tick()
  eq(sent[2].msg, "Cobblestone: 9"); eq(sent[2].o.player, "Steve")
  chat.cfg.player, chat.cfg.toast = "Brian", true
  chat:notice("warn", "Low copper"); inst:tick()
  eq(sent[3].toast, true); eq(sent[3].o.message, "Low copper"); eq(sent[3].o.player, "Brian")
  eq(inst:active("ap.environment"):snapshot().moon, "New moon")
  chat:stop()
end)

---------------------------------------------------------------------------
-- Players, environment, storage
---------------------------------------------------------------------------

test("players: online / nearby lists, join and leave notices", function()
  reset()
  local online, near = { "Steve", "alex" }, { "alex" }
  attach("player_detector_0", { "player_detector" }, playerDetector(online, near))
  local inst, notices = newCaps()
  inst:scan()
  local p = inst:active("ap.players")
  local snap = p:snapshot()
  eq(snap.online[1], "alex"); eq(snap.online[2], "Steve"); eq(snap.nearby[1], "alex"); eq(snap.range, 32)
  eq(#notices, 0, "no notices for the first read")
  online[3] = "Brian"; table.remove(online, 1)   -- Steve left, Brian joined
  p:poll()
  eq(#notices, 2)
  eq(notices[1].text, "Brian joined the game"); eq(notices[2].text, "Steve left the game")
end)

test("environment: weather, daylight, moon; missing methods are skipped", function()
  reset()
  attach("environment_detector_0", { "environment_detector" }, {
    isRaining = function() return true end, isThunder = function() return false end,
    getDayLightLevel = function() return 4 end, getMoonName = function() return "Full moon" end,
    getBiome = function() return "minecraft:plains" end,
  })
  local inst = newCaps()
  inst:scan()
  local d = inst:active("ap.environment"):snapshot()
  eq(d.weather, "rain"); eq(d.daylight, 4); eq(d.moon, "Full moon"); eq(d.biome, "plains"); eq(d.dimension, nil)
  eq(require("services.environment").describe(d), "Rain, night (4)")
end)

test("storage: ME bridge listItems (amount) and getItems (count), stats, mod items", function()
  reset()
  attach("me_bridge_0", { "me_bridge" }, {
    listItems = function() return {
      { name = "ae2:certus_quartz_crystal", displayName = "[Certus Quartz Crystal]", amount = 64 },
      { name = "ae2:certus_quartz_crystal", amount = 6 },
      { name = "advancedperipherals:chat_box", displayName = "Chat Box", amount = 1 },
    } end,
    getUsedItemStorage = function() return 250 end, getTotalItemStorage = function() return 1000 end,
  })
  local inst = newCaps()
  inst:scan()
  local b = inst:active("ap.storage")
  eq(b:title(), "ME storage")
  assert(b:refresh(), "refresh")
  eq(#b.stock.items, 2)
  eq(b.stock.byKey["ae2:certus_quartz_crystal"].count, 70)
  eq(b.stock.byKey["ae2:certus_quartz_crystal"].displayName, "Certus Quartz Crystal")
  eq(b:statusText(), "2 kinds, 25% full")
  local _, source = inst:modInstalled("advancedperipherals")
  eq(source, "peripheral")
  -- newer API shape
  local Bridge = require("services.bridge")
  local list = Bridge.Adapter.new({ getItems = function() return { { name = "x:y", count = 3 } } end }):getStock()
  eq(list[1].count, 3); eq(list[1].displayName, "Y")
  local _, err = Bridge.Adapter.new({ listItems = function() return nil, "not connected" end }):getStock()
  eq(err, "not connected")
end)

---------------------------------------------------------------------------
-- Pages
---------------------------------------------------------------------------

-- A fake ui/screen.lua surface that records the text drawn.
local function fakeScreen(w, h)
  local s = { w = w, h = h, theme = require("ui.theme"), rows = {} }
  local function put(x, y, str)
    if y < 1 or y > h then return end
    local row = s.rows[y] or (" "):rep(w)
    str = tostring(str)
    s.rows[y] = (row:sub(1, x - 1) .. str .. row:sub(x + #str)):sub(1, w)
  end
  function s:header(t, sub) put(2, 1, t .. "  " .. (sub or "")) end
  function s:body() return 3, h - 1 end
  function s:text(x, y, str) put(x, y, str) end
  function s:fill() end
  function s:pair(y, l, _, r)
    l = type(l) == "table" and l[1] or l
    r = type(r) == "table" and r[1] or r
    put(2, y, l); if r and r ~= "" then put(w - #r, y, r) end
  end
  function s:button() return 0 end
  function s:all() local out = {}; for y = 1, h do out[#out + 1] = s.rows[y] or "" end; return table.concat(out, "\n") end
  return s
end

test("monitor pages: World and Storage only while their feature runs", function()
  reset()
  local pages = require("views.pages")
  local inst = newCaps()
  inst:scan()
  local ctx = { caps = inst, cfg = { sort = "count", page = "stock" } }
  local function ids()
    local out = {}
    for _, p in ipairs(pages.list(ctx)) do out[p.id] = true end
    return out
  end
  assert(not ids().world and not ids().storage, "hidden with nothing attached")
  attach("player_detector_0", { "player_detector" }, playerDetector({ "Steve", "alex" }, { "alex" }))
  attach("environment_detector_0", { "environment_detector" }, { isThunder = function() return true end,
    getDayLightLevel = function() return 12 end })
  inst:scan()
  assert(ids().world and not ids().storage, "World shown")
  local view = pages.get("world").create(ctx)
  local s = fakeScreen(51, 19)
  view:draw(s)
  local text = s:all()
  assert(text:find("thunder") and text:find("day 12/15") and text:find("Online %(2%)") and text:find("%* alex")
    and text:find("  Steve"), text)
  attach("me_bridge_0", { "me_bridge" }, { listItems = function() return {} end })
  inst:scan()
  assert(ids().storage, "Storage shown")
  local tabs = {}
  for _, t in ipairs(pages.tabs(ctx)) do tabs[t.id] = t end
  assert(tabs.world and tabs.world.optional, "World tab is optional (dropped on small monitors)")
  detach("player_detector_0"); detach("environment_detector_0"); inst:scan()
  assert(not ids().world, "World hidden again")
end)

test("tabs page falls back when its open tab disappears", function()
  reset()
  local pages = require("views.pages")
  local inst = newCaps()
  attach("player_detector_0", { "player_detector" }, playerDetector({}, {}))
  inst:scan()
  local ctx = { caps = inst, cfg = { sort = "count", page = "world" }, saveCfg = function() end,
    stock = { items = {} }, actions = {} }
  -- Only the pure-logic parts: which tab is open.
  local Tabs = pages.get("tabs")
  local saved = pages.get("stock").create
  local fakeInst = {}
  for _, p in ipairs(pages.list()) do if p.tab then p._create = p.create; p.create = function() return fakeInst end end end
  local t = Tabs.create(ctx)
  eq(t.currentId, "world")
  detach("player_detector_0"); inst:scan()
  ctx.cfg.page = "actions"
  t:current()
  eq(t.currentId, "actions", "saved tab when the open one went away")
  for _, p in ipairs(pages.list()) do if p._create then p.create = p._create; p._create = nil end end
  assert(pages.get("stock").create == saved)
end)

test("pocket World page shows only when main runs players / environment", function()
  local pp = require("views.pocket_pages")
  local reg = require("ui.pocket_pages")
  local function has(ctx)
    for _, p in ipairs(reg.list(ctx)) do if p.id == "world" then return true end end
    return false
  end
  assert(pp, "pocket pages load")
  eq(has({ data = {} }), false, "older main / no caps")
  eq(has({ data = { caps = { features = { ["ap.chat"] = true } } } }), false)
  eq(has({ data = { caps = { features = { ["ap.players"] = true } } } }), true)
  -- The page draws the world.info answer.
  local World = require("views.pocket_world")
  local page = World.new({ invalidate = function() end })
  page.info = { players = { online = { "alex", "Steve" }, nearby = { "alex" }, range = 32 },
    environment = { weather = "clear", daylight = 15, moon = "New moon" } }
  local s = fakeScreen(26, 20)
  page:draw(s, 2, 17)
  local text = s:all()
  assert(text:find("clear") and text:find("Online 2, near 1") and text:find("%* alex"), text)
end)

test("terminal menu: Peripherals section rows", function()
  reset()
  local registry = require("ui.menu_registry")
  registry.clear()
  local menu = require("ui.peripherals_menu")
  menu.register()
  local sec = registry.getSection("peripherals")
  eq(sec.key, "x"); eq(sec.label, "Peripherals")
  local inst = newCaps()
  attach("chat_box_0", { "chat_box" }, chatBox())
  inst:noteItems({ { name = "toms_peripherals:gpu" } })
  inst:scan()
  local rows = menu.rows({ caps = inst })
  local byText = {}
  for _, r in ipairs(rows) do byText[r.text] = r end
  assert(byText["Advanced Peripherals"].detail:find("block attached"), byText["Advanced Peripherals"].detail)
  assert(byText["Tom's Peripherals"].detail:find("items in stock"))
  eq(byText["Chat Box"].detail, "chat_box_0")
  eq(byText["Chat alerts + commands"].detail, "running")
  eq(byText["Players"].detail, "needs Player Detector")
  eq(byText["ME / RS storage"].detail, "needs ME Bridge or RS Bridge")
  byText["Advanced Peripherals"].run()   -- auto -> on
  eq(cfgStore.mods.advancedperipherals, true)
  byText["Chat alerts + commands"].run() -- off
  eq(inst:active("ap.chat"), nil)
  rows = menu.rows({ caps = inst })
  for _, r in ipairs(rows) do byText[r.text] = r end
  eq(byText["Chat alerts + commands"].detail, "off")
end)

print(("%d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
