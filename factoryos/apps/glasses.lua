-- apps/glasses.lua
-- FactoryOS on Advanced Peripherals smart glasses (Overlay Module + ender
-- modem): markers over buildings in trouble and a corner display with
-- problems, low stock, orders and a miner close by. With a Geo Scanner they also show ancient
-- debris in the Nether (services/ore_finder.lua). Read-only: it never changes the factory.
--
-- Installed, paired and updated like a pocket remote (core/pocketfiles.lua:
-- same file set; /startup.lua picks this app on glasses).
-- Settings: config/glasses.cfg, on the glasses' own screen
-- (ui/glasses_settings.lua). What is shown: ui/hud.lua.

local ROOT = "/" .. fs.getDir(fs.getDir(shell.getRunningProgram()))
package.path = ROOT .. "/?.lua;" .. ROOT .. "/?/init.lua;" .. package.path

local log = require("core.log")
local config = require("core.config")
local devices = require("core.devices")
local App = require("core.app")
local net = require("core.net")
local Updater = require("core.updater")
local PocketLink = require("core.pocketlink")
local glasses = require("adapters.glasses")
local Overlay = require("ui.overlay")
local Screen = require("ui.screen")
local hud = require("ui.hud")
local Settings = require("ui.glasses_settings")
local OreFinder = require("services.ore_finder")
local theme = require("ui.theme")
local util = require("core.util")

log.init({ dir = fs.combine(ROOT, "logs"), file = "glasses.log", level = "info" })
config.init(fs.combine(ROOT, "config"))

if not glasses.present() then
  print("This only runs on Advanced Peripherals smart glasses.")
  return
end

local auth = require("core.auth")
do
  local key, why = auth.init(ROOT)
  if not key then
    log.warn("not paired (%s)", tostring(why))
    auth.showNotPaired("pair of smart glasses", why)
    return
  end
end

local DRAW_SECONDS = 0.25
local POLL_SECONDS = 5
local MAX_ORES = 24            -- debris drawn at once, closest first
local KEEP_SECONDS = 30        -- keep showing the last data this long without main

local defaults = util.copy(hud.DEFAULTS)
defaults.server = false        -- main computer id, or false = discover
defaults.modem = false         -- peripheral name, or false = auto
local cfg = config.load("glasses", defaults)
local function save() config.save("glasses", cfg) end

local app = App.new()
local screen = Screen.new(term.current(), { theme = theme })
local data = { online = false }
local view = {}                -- { worn, dimension } from watchWearer()
local since = {}               -- building id -> os.clock() its trouble began
local canvas, overlayModule, drawError
local lastOnline
local finder = OreFinder.new()
local finding = false          -- looking for debris right now
local message                  -- update notice on the bottom line

local settings = Settings.new({
  cfg = cfg, save = save,
  dimension = function() return view.dimension end,
})

---------------------------------------------------------------------------
-- Data from main
---------------------------------------------------------------------------

local poll
local client
client = net.Client.new({
  server = cfg.server or nil,
  staleAfter = POLL_SECONDS * 4,
  topics = { "health", "runs", "miners", "notice" },
  onEvent = function(topic, payload)
    if type(payload) ~= "table" then return end
    if topic == "health" then
      data.health = payload
    elseif topic == "runs" then
      data.runs = payload.runs or {}
    elseif topic == "miners" then
      data.miners = payload.miners or {}
    elseif topic == "notice" then
      -- A building went offline, an item ran low...: look now, not in 5 s.
      app:after(0.5, function() poll() end)
    end
  end,
})

local function ask(op, field, pick)
  if not client:supports(op) then return end
  client:request(op, {}, function(ok, reply)
    if ok and type(reply) == "table" then data[field] = pick and reply[pick] or reply end
  end)
end

function poll()
  if client.state ~= "online" then return end
  ask("map.list", "map")
  ask("alerts.list", "alerts")
  ask("miners.list", "miners", "miners")
end

client.onState = function(state)
  if state == "online" then
    poll()
    ask("health.list", "health")
    ask("runs.list", "runs", "runs")
  end
  app:invalidate()
end

---------------------------------------------------------------------------
-- Overlay
---------------------------------------------------------------------------

local function attach()
  local _, modem = devices.find("modem", cfg.modem or nil)
  if modem ~= client.modem or not client:isOpen() then
    client:open(modem)
    if modem then client:connect() end
  end
  overlayModule = glasses.overlay()
  canvas = overlayModule and Overlay.new(overlayModule) or nil
  app:invalidate()
end

local function drawOverlay()
  local now = os.clock()
  if client.state == "online" then lastOnline = now end
  data.online = lastOnline ~= nil and now - lastOnline < KEEP_SECONDS
  local buildings = hud.settled(hud.troubled(data), since, now, tonumber(cfg.markerDelay) or 6)
  if not canvas or not view.worn then return end
  local w, h = glasses.screen(overlayModule)
  local eye = glasses.eye(overlayModule)
  local ok, err = pcall(canvas.draw, canvas, hud.items(data, cfg, {
    eye = eye, dimension = view.dimension, w = w, h = h,
    finder = finding and eye and { ores = finder:nearest(eye, MAX_ORES), error = finder.error } or nil,
  }, buildings))
  err = not ok and tostring(err) or nil
  if err ~= drawError then
    if err then log.error("overlay: %s", err) end
    drawError = err
    app:invalidate()
  end
  if err then pcall(canvas.reset, canvas) end
end

-- Runs in its own coroutine: these calls wait for the server.
local function watchWearer()
  while true do
    local now = glasses.wearer()
    if now.worn ~= view.worn or now.dimension ~= view.dimension then
      view.worn, view.dimension = now.worn, now.dimension
      os.queueEvent("glasses_wearer")
    end
    sleep(1)
  end
end

-- Looks for ancient debris; its own coroutine too, because scans wait.
local function findDebris()
  while true do
    local scanner = cfg.debris and overlayModule and view.worn
      and view.dimension == OreFinder.DIMENSION and glasses.scanner() or nil
    if not scanner then
      if finding then finder:clear() end
      finding = false
    else
      finding = true
      local eye = glasses.eye(overlayModule)
      -- Hidden with the hotkey: no scans, but keep what was found.
      if eye and cfg.show and finder:due(eye, os.clock()) then
        local module, had = overlayModule, finder.error
        finder:scan(scanner, function() return glasses.eye(module) end, os.clock())
        if finder.error and finder.error ~= had then log.warn("geo scanner: %s", finder.error) end
      end
    end
    sleep(0.5)
  end
end

---------------------------------------------------------------------------
-- The glasses' own screen
---------------------------------------------------------------------------

local function statusLine()
  if message then return message, theme.up end
  if not canvas then return "Add an Overlay Module to the glasses", theme.down end
  if not client.modem then return "Add an ender modem to the glasses", theme.down end
  if drawError then return "Can't draw (needs mod 0.8.2+): see logs", theme.down end
  if client.state ~= "online" then return "Looking for main...", theme.muted end
  if not view.worn then return "Connected. Put the glasses on.", theme.muted end
  return glasses.hasHotkey() and "Connected. Hotkey: show / hide" or "Connected", theme.up
end

app:setRenderer(function()
  screen:frame(function(s)
    s:header("FactoryOS", "glasses")
    settings:draw(s)
    local text, colour = statusLine()
    s:text(2, s.h, util.truncate(text, s.w - 2), colour)
  end)
end)

local function change(index)
  settings:change(index)
  drawOverlay()
  app:invalidate()
end

app:on("mouse_click", function(_, x, y)
  local row = screen:hitTest(x, y)
  if row then change(row) end
end)
app:on("mouse_scroll", function(by) settings:move(by) app:invalidate() end)
app:on("key", function(code)
  if code == keys.up then settings:move(-1)
  elseif code == keys.down then settings:move(1)
  elseif code == keys.enter or code == keys.space then change(settings.selected) end
  app:invalidate()
end)
app:on("term_resize", function() screen:resize() app:invalidate() end)

-- Hotkey Module: show / hide everything.
app:on("glasses_key_pressed", function() change(1) end)

app:on("rednet_message", function(sender, msg, proto) client:onMessage(sender, msg, proto) end)
app:on("glasses_wearer", function() app:invalidate() end)
for _, event in ipairs({ "peripheral", "peripheral_detach", "glasses_module", "glasses_module_detach" }) do
  app:on(event, attach)
end

app:every(DRAW_SECONDS, drawOverlay)
app:every(POLL_SECONDS, poll)

---------------------------------------------------------------------------
-- Updates (same as pocket remotes)
---------------------------------------------------------------------------

local updater = Updater.new({
  root = ROOT,
  notify = function(version) message = "Updating (" .. version .. ")..." app:invalidate() end,
})
local link = PocketLink.new({
  client = client, root = ROOT, updater = updater,
  after = function(seconds, fn) app:after(seconds, fn) end,
  toast = function(text) message = text app:invalidate() end,
})
app:every(1, function() client:tick() link:tick() end)
app:every(Updater.CHECK_SECONDS, function()
  if updater:check() then app:after(Updater.NOTICE_SECONDS, os.reboot) end
end)

log.info("glasses starting (#%d)", os.getComputerID())
attach()
parallel.waitForAny(function() app:run() end, watchWearer, findDebris)

if canvas then canvas:reset() end
term.setBackgroundColor(colors.black)
term.setTextColor(colors.white)
term.clear()
term.setCursorPos(1, 1)
print("FactoryOS glasses stopped.")
