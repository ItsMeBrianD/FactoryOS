-- apps/glasses.lua
-- FactoryOS on Advanced Peripherals smart glasses (Overlay Module + ender
-- modem): markers over buildings in trouble and a corner display with
-- problems, low stock, orders and a miner close by. With a Geo Scanner they also show ores
-- and other blocks (services/block_finder.lua) and ore-rich chunks
-- (services/prospector.lua). Read-only: it never changes the factory.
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
local BlockFinder = require("services.block_finder")
local FinderPage = require("ui.glasses_finder")
local Prospector = require("services.prospector")
local ProspectPage = require("ui.glasses_prospect")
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
local SCAN_SECONDS = 2.5       -- between Geo Scanner scans of any kind (the mod: 2)
local SAVE_SECONDS = 30        -- between saves of the chunk counts
local KEEP_SECONDS = 30        -- keep showing the last data this long without main

local defaults = util.copy(hud.DEFAULTS)
defaults.server = false        -- main computer id, or false = discover
defaults.modem = false         -- peripheral name, or false = auto
local cfg = config.load("glasses", defaults)
local function save() config.save("glasses", cfg) end
if cfg.debris ~= nil then      -- the finder's only setting before it had a page
  cfg.finder.on, cfg.debris = cfg.debris, nil
  save()
end

local app = App.new()
local screen = Screen.new(term.current(), { theme = theme })
local data = { online = false }
local view = {}                -- { worn, dimension } from watchWearer()
local since = {}               -- building id -> os.clock() its trouble began
local canvas, overlayModule, drawError
local lastOnline
local finder = BlockFinder.new()
local finding = false          -- looking for blocks right now
local prospects = config.load("prospects", {})
local prospector = Prospector.new(prospects)
local prospecting = false      -- counting ores per chunk right now
local page = "settings"        -- or a key of `pages`
local message                  -- update notice on the bottom line

local pages = {}               -- pages opened from the settings
local settings = Settings.new({
  cfg = cfg, save = save,
  dimension = function() return view.dimension end,
  open = function(name)
    page = name
    pages[name]:open()
  end,
})
local function back() page = "settings" end
pages.finder = FinderPage.new({ cfg = cfg.finder, finder = finder, save = save, back = back })
pages.prospect = ProspectPage.new({
  cfg = cfg.prospect, finder = cfg.finder, prospector = prospector, save = save, back = back,
  eye = function() return overlayModule and glasses.eye(overlayModule) end,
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
    finder = finding and eye and { finds = finder:nearest(eye), error = finder.error,
      several = #finder.active > 1 } or nil,
    prospect = prospecting and eye and prospector:view(eye, cfg.prospect) or nil,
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

-- Looks for the finder's blocks and counts ores per chunk; its own coroutine
-- too, because scans wait. The mod allows one scan of either kind per 2 s, so
-- when both are due they take turns.
-- With the finder page open it also scans once to know what's around for the
-- search, even when nothing is switched on.
local function scanLoop()
  local dimension
  local lastScan, lastKind, lastSave = -math.huge, nil, os.clock()
  while true do
    local scanner = overlayModule and glasses.scanner()
    local targets = scanner and view.worn and BlockFinder.active(cfg.finder, view.dimension) or {}
    if view.dimension ~= dimension or #targets == 0 then
      if next(finder.found) then finder:clear() end
      dimension = view.dimension
    end
    finder:look(targets, tonumber(cfg.finder.distance))
    finding = #targets > 0
    prospector:enter(view.worn and view.dimension or nil)
    prospecting = scanner ~= nil and scanner.chunkAnalyze ~= nil and view.worn == true
      and view.dimension ~= nil and Prospector.active(cfg.prospect)
    local eye = scanner and glasses.eye(overlayModule)
    if eye then finder:forget(eye) end
    local now = os.clock()
    local ready = eye and now - lastScan >= SCAN_SECONDS
    -- Hidden with the hotkey: no scans, but keep what was found.
    local findDue = ready and ((finding and cfg.show) or page == "finder") and finder:due(eye, now)
    local countDue = ready and prospecting and (cfg.show or page == "prospect") and prospector:due(eye, now)
    if countDue and not (findDue and lastKind == "count") then
      local had = prospector.error
      prospector:scan(scanner, function() return overlayModule and glasses.eye(overlayModule) end,
        function() return glasses.wearer().dimension end, now)
      lastScan, lastKind = os.clock(), "count"
      if page == "prospect" then app:invalidate() end
      if prospector.error and prospector.error ~= had then log.warn("geo scanner: %s", prospector.error) end
    elseif findDue then
      local module, had = overlayModule, finder.error
      finder:scan(scanner, function() return glasses.eye(module) end, now)
      lastScan, lastKind = os.clock(), "find"
      -- Went through a portal meanwhile: those finds are somewhere else.
      if view.worn and glasses.wearer().dimension ~= dimension then finder:clear() end
      if page == "finder" then app:invalidate() end   -- more to search
      if finder.error and finder.error ~= had then log.warn("geo scanner: %s", finder.error) end
    end
    if prospector.changed and now - lastSave >= SAVE_SECONDS then
      prospector.changed, lastSave = false, now
      config.save("prospects", prospects)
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
    local text, colour = statusLine()
    if pages[page] then
      pages[page]:draw(s)
      if not message then
        if glasses.scanner() then text, colour = pages[page]:hint(), theme.muted
        else text, colour = "Add a Geo Scanner to the glasses", theme.down end
      end
    else
      settings:draw(s)
    end
    s:text(2, s.h, util.truncate(text, s.w - 2), colour)
  end)
end)

local function refresh()
  drawOverlay()
  app:invalidate()
end

app:on("mouse_click", function(_, x, y)
  local id = screen:hitTest(x, y)
  if not id then return end
  if pages[page] then pages[page]:touch(id) else settings:change(id) end
  refresh()
end)
app:on("mouse_scroll", function(by)
  (pages[page] or settings):move(by)
  app:invalidate()
end)
app:on("char", function(ch)
  if pages[page] then pages[page]:char(ch) app:invalidate() end
end)
app:on("key", function(code, held)
  if pages[page] then pages[page]:key(code, held)
  elseif code == keys.up then settings:move(-1)
  elseif code == keys.down then settings:move(1)
  elseif code == keys.enter then settings:change(settings.selected) end
  refresh()
end)
app:on("term_resize", function() screen:resize() app:invalidate() end)

-- Hotkey Module: show / hide everything.
app:on("glasses_key_pressed", function()
  cfg.show = not cfg.show
  save()
  refresh()
end)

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
parallel.waitForAny(function() app:run() end, watchWearer, scanLoop)

if canvas then canvas:reset() end
term.setBackgroundColor(colors.black)
term.setTextColor(colors.white)
term.clear()
term.setCursorPos(1, 1)
print("FactoryOS glasses stopped.")
