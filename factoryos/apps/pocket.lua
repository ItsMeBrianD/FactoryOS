-- apps/pocket.lua
-- FactoryOS pocket controller (advanced pocket computer + ender modem).
-- Talks to the main computer over rednet (core/protocol.lua) and works by
-- touch or keyboard. Settings: /factoryos/config/pocket.cfg
--
-- Layout and keys: ui/pocket_shell.lua (header with the page name and an
-- "=" menu button, the page, send bar, status line). Pages: registry
-- ui/pocket_pages.lua, built-ins views/pocket_pages.lua. Press ? for keys.

local ROOT = "/" .. fs.getDir(fs.getDir(shell.getRunningProgram()))
package.path = ROOT .. "/?.lua;" .. ROOT .. "/?/init.lua;" .. package.path

local log = require("core.log")
local config = require("core.config")
local devices = require("core.devices")
local util = require("core.util")
local App = require("core.app")
local net = require("core.net")
local Screen = require("ui.screen")
local baseTheme = require("ui.theme")
local Speaker = require("adapters.speaker")
local Sound = require("services.sound")
local Updater = require("core.updater")
local PocketLink = require("core.pocketlink")
local Runs = require("views.pocket_runs")
local Shell = require("ui.pocket_shell")
local pages = require("views.pocket_pages")

log.init({ dir = fs.combine(ROOT, "logs"), file = "pocket.log", level = "info" })
config.init(fs.combine(ROOT, "config"))

-- Factory key (config/auth.cfg, written when main made this remote).
local auth = require("core.auth")
do
  local key, why = auth.init(ROOT)
  if not key then
    log.warn("not paired (%s)", tostring(why))
    auth.showNotPaired("pocket remote", why)
    return
  end
end

local cfg = config.load("pocket", {
  server = false,          -- main computer id to talk to, or false = discover
  modem = false,           -- peripheral name to force, or false = auto
  refreshSeconds = 5,      -- poll interval if pushed updates stop arriving
  timeout = 3,             -- seconds before a request counts as failed
  sort = "count",          -- "count" | "name"
  orderCount = 64,         -- starting count on the order form (last used)
  page = "stock",          -- page shown at start (last used)
})

local theme = util.copy(baseTheme)
theme.selectedBg = theme.selectedBg or colors.cyan
theme.selectedFg = theme.selectedFg or colors.black
theme.statusBg = theme.statusBg or colors.gray
theme.warn = theme.warn or colors.orange

local app = App.new()
local screen = Screen.new(term.current(), { theme = theme })
local pocketUi   -- ui/pocket_shell.lua, made once the context is ready

-- Speaker: only if this pocket has a speaker upgrade (config/sound.cfg).
local soundCfg = config.load("sound", Sound.defaults())
local sound = Sound.new({
  cfg = soundCfg,
  after = function(seconds, fn) app:after(seconds, fn) end,
  save = function() config.save("sound", soundCfg) end,
})
-- Toast levels that get a sound (action results from the Actions tab).
local TOAST_CUES = { ok = "actionOk", error = "actionFail" }

---------------------------------------------------------------------------
-- Shared context for the pages
---------------------------------------------------------------------------

local ctx = {
  cfg = cfg,
  data = { stock = nil, actions = nil },
  sound = sound,
}

function ctx.saveConfig() config.save("pocket", cfg) end
function ctx.invalidate() app:invalidate() end
function ctx.toast(text, level, seconds, quiet)
  pocketUi:toast(text, level, seconds)
  if TOAST_CUES[level] and not quiet then sound:play(TOAST_CUES[level]) end
  app:invalidate()
end

local function forEachPage(fn)
  pocketUi:forEach(function(page) fn(page) end)
end

local client = net.Client.new({
  server = cfg.server or nil,
  timeout = cfg.timeout,
  staleAfter = math.max(10, cfg.refreshSeconds * 3),
  topics = { "stock", "notice", "health", "runs", "caps" },
  onEvent = function(topic, data)
    if topic == "stock" and type(data) == "table" then
      ctx.data.stock = data
      ctx.data.stockAt = os.clock()
      forEachPage(function(p) if p.onData then p:onData() end end)
    elseif topic == "runs" and type(data) == "table" then
      ctx.runs:setRuns(data.runs or {})
    elseif topic == "caps" and type(data) == "table" then
      -- Main's optional peripherals (core/peripherals.lua): pages like
      -- World show or hide with them (views/pocket_pages.lua).
      ctx.data.caps = data
    elseif topic == "health" and type(data) == "table" then
      ctx.data.health = data
      ctx.data.healthAt = os.clock()
    elseif topic == "notice" and type(data) == "table" then
      ctx.toast(data.text, data.level, 6, true)
      sound:play(type(data.sound) == "string" and data.sound or "notice")
      local alerts = ctx.page("alerts")
      if alerts then alerts:refresh(true) end
    end
    app:invalidate()
  end,
})
ctx.client = client
-- Live status of sends (actions and orders): bar above the status line.
ctx.runs = Runs.new(ctx)

local function requestStock()
  client:request("stock.list", {}, function(ok, data)
    if ok and type(data) == "table" then
      ctx.data.stock = data
      ctx.data.stockAt = os.clock()
      forEachPage(function(p) if p.onData then p:onData() end end)
    end
    app:invalidate()
  end)
end

local function requestCaps()
  if not client:supports("caps.list") then ctx.data.caps = nil return end
  client:request("caps.list", {}, function(ok, data)
    if ok and type(data) == "table" then ctx.data.caps = data end
    app:invalidate()
  end)
end

local function refreshAll()
  requestStock()
  requestCaps()
  forEachPage(function(p) if p.refresh then p:refresh(true) end end)
  ctx.runs:refresh()
end

local function quit()
  app:stop()
end

pocketUi = Shell.new({
  ctx = ctx,
  pages = pages,
  cfg = cfg,
  save = ctx.saveConfig,
  onRefresh = refreshAll,
  onQuit = quit,
})

client.onState = function(state)
  if state == "online" then
    log.info("connected to #%s", tostring(client.server))
    refreshAll()
  end
  app:invalidate()
end

local function attachModem()
  local _, name = devices.find("modem", cfg.modem or nil)
  client:open(name)
  if name then client:connect() end
  app:invalidate()
end

local function attachSpeaker()
  local spk, name = devices.find("speaker", soundCfg.speaker or nil)
  sound:setSpeaker(spk and Speaker.new(spk, name))
end

local function onPeripheralChange()
  attachModem()
  attachSpeaker()
end

function ctx.reconnect()
  attachModem()
  ctx.toast("Reconnecting...", "info", 2)
end

---------------------------------------------------------------------------
-- Drawing + input (ui/pocket_shell.lua)
---------------------------------------------------------------------------

app:setRenderer(function()
  screen:frame(function(s) pocketUi:draw(s) end)
end)

app:on("mouse_click", function(_, x, y)
  pocketUi:touch(screen:hitTest(x, y))
  app:invalidate()
end)

app:on("mouse_scroll", function(dir)
  pocketUi:scroll(dir)
  app:invalidate()
end)

app:on("key", function(code)
  pocketUi:key(code)
  app:invalidate()
end)

app:on("char", function(ch)
  pocketUi:char(ch)
  app:invalidate()
end)

app:on("rednet_message", function(sender, msg, proto)
  if client:onMessage(sender, msg, proto) then app:invalidate() end
end)

app:on("term_resize", function()
  screen:resize()
  app:invalidate()
end)

app:on("peripheral", onPeripheralChange)
app:on("peripheral_detach", onPeripheralChange)

app:every(1, function()
  client:tick()
  ctx.runs:tick()
  forEachPage(function(p) if p.tick then p:tick() end end)
  -- Fall back to polling when pushed updates stop arriving.
  if client.state == "online" then
    local age = ctx.data.stockAt and (os.clock() - ctx.data.stockAt) or math.huge
    if age > cfg.refreshSeconds * 2 and not ctx.stockPending then
      ctx.stockPending = true
      requestStock()
      app:after(cfg.timeout, function() ctx.stockPending = false end)
    end
  end
  app:invalidate()
end)

-- Auto-restart when an installer bumps /factoryos/VERSION (core/updater.lua).
local updater = Updater.new({
  root = ROOT,
  notify = function(version)
    ctx.toast("Updating (" .. version .. "), restarting...", "warn", Updater.NOTICE_SECONDS + 2)
  end,
})
ctx.version = function() return updater:current() end

-- Check in with main (services/remotes.lua) and keep this pocket's code in
-- step with main's copy (core/pocketlink.lua, core/nodesync.lua).
local link = PocketLink.new({
  client = client,
  root = ROOT,
  updater = updater,
  after = function(seconds, fn) app:after(seconds, fn) end,
  toast = function(text, level, seconds) ctx.toast(text, level, seconds, true) end,
})
ctx.link = link
app:every(1, function() link:tick() end)
app:every(Updater.CHECK_SECONDS, function()
  if updater:check() then app:after(Updater.NOTICE_SECONDS, os.reboot) end
end)

---------------------------------------------------------------------------
-- Run
---------------------------------------------------------------------------

log.info("pocket starting (#%d)", os.getComputerID())
attachModem()
attachSpeaker()
-- The map's "@" (views/pocket_map.lua): gps.locate runs in its own coroutine
-- so the UI never waits on GPS. Without the map module the app runs alone.
local hasMap, PocketMap = pcall(require, "views.pocket_map")
if hasMap and type(PocketMap) == "table" and PocketMap.locatorLoop then
  parallel.waitForAny(function() app:run() end, PocketMap.locatorLoop)
else
  app:run()
end

client:request("unsub", { topics = client.topics })
term.setBackgroundColor(colors.black)
term.setTextColor(colors.white)
term.clear()
term.setCursorPos(1, 1)
print("FactoryOS pocket stopped.")
log.info("pocket stopped")
