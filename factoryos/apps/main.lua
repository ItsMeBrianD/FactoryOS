-- apps/main.lua
-- FactoryOS main computer (Advanced Computer only): network stock and
-- inventory actions on the monitors, plus a clickable management menu on the
-- terminal (views/term_menu.lua).
-- Devices are auto-detected; pin specific ones in /factoryos/config/main.cfg.
-- Actions and addresses live in /factoryos/config/actions.cfg.

-- Resolve the install root from this file's location (<root>/apps/main.lua)
-- so FactoryOS works wherever it is installed.
local ROOT = "/" .. fs.getDir(fs.getDir(shell.getRunningProgram()))
package.path = ROOT .. "/?.lua;" .. ROOT .. "/?/init.lua;" .. package.path

-- The main computer must be an Advanced Computer: its management menu uses
-- colour and mouse clicks. Stop before starting anything on a basic one.
if not (term.isColour or term.isColor)() then
  print("FactoryOS main requires an Advanced Computer (gold).")
  print("Replace this computer and copy /factoryos over.")
  return
end

local log = require("core.log")
local config = require("core.config")
local devices = require("core.devices")
local App = require("core.app")
local theme = require("ui.theme")
local pages = require("views.pages")      -- registers the monitor pages (ui/pages.lua)
local Displays = require("ui.displays")
local StockTicker = require("adapters.stock_ticker")
local Stock = require("services.stock")
local net = require("core.net")
local api = require("services.api")
local History = require("services.history")
local Requester = require("adapters.requester")
local Actions = require("services.actions")
local ActionEditor = require("ui.action_editor")
local Speaker = require("adapters.speaker")
local Sound = require("services.sound")
local Alerts = require("services.alerts")
local AlertEditor = require("ui.alert_editor")
local Updater = require("core.updater")
local Menu = require("ui.menu")
local TermMenu = require("views.term_menu")
local Kinetic = require("adapters.kinetic")
local Health = require("services.health")
local HealthEditor = require("ui.health_editor")
local Gps = require("services.gps")
local GpsEditor = require("ui.gps_editor")
local Nodes = require("services.nodes")
local Map = require("services.map")
local Fuel = require("services.fuel")
local Miners = require("services.miners")
local util = require("core.util")
local CodeServer = require("services.codeserver")
local Provision = require("services.provision")
local Remotes = require("services.remotes")
local Reset = require("services.reset")
local Github = require("services.github")
local Peripherals = require("core.peripherals")
require("core.addons").load()   -- optional peripheral add-ons (addons/*.lua)

log.init({ dir = fs.combine(ROOT, "logs"), level = "info" })
config.init(fs.combine(ROOT, "config"))

-- Factory key (core/auth.lua): made on the first start, then handed to every
-- node, GPS host and pocket remote by services/provision.lua.
local auth = require("core.auth")
do
  local key, err = auth.init(ROOT, { create = true })
  if not key then
    printError("FactoryOS: can't load or create the factory key (config/auth.cfg): " .. tostring(err))
    return
  end
  log.info("factory %q (%s), key %s", key.name, key.id, auth.fingerprint())
end
-- Monitor headers show the factory's name instead of "FactoryOS".
require("ui.screen").brand = function() return auth.name() end

local cfg = config.load("main", {
  monitor = false,          -- main monitor (gets "tabs" unless assigned), or false = the biggest
  stockTicker = false,      -- peripheral name to force, or false = auto
  textScale = "auto",       -- "auto" = pick from the monitor size, or a number 0.5 - 5
  refreshSeconds = 5,
  trendWindowSeconds = 60,
  sort = "count",           -- "count" | "name"
  page = "stock",           -- open tab on the "tabs" page: "stock" | "actions" | "health" | ...
  monitors = {},            -- page per monitor: { monitor_0 = "tabs", monitor_3 = "stock" } (ui/displays.lua)
  history = true,           -- record stock history for charts (data/history)
  chartFromZero = true,     -- charts start the count axis at 0 (false = zoom to fit)
  pos = false,              -- main's map position { x =, y =, z = } when it has no GPS fix
  posOffset = false,        -- { x =, y =, z = } added to main's GPS fix (modem block -> computer)
})

local app = App.new()
local stock = Stock.new({ trendWindow = cfg.trendWindowSeconds })
local tickerAdapter

local actions = Actions.new({
  config = config,
  stock = stock,
  getTicker = function() return tickerAdapter end,
  getRequester = function(name)
    local p, pName = devices.find("redstone_requester", name)
    if name and pName ~= name then return nil end
    return p and Requester.new(p, pName)
  end,
})
actions:onChange(function() app:invalidate() end)

local history = cfg.history and History.new({ dir = fs.combine(ROOT, "data/history") })
-- Monitors: every attached monitor shows a page (views/pages.lua). Pages set
-- in main.cfg `monitors` are locked; other monitors are picked by touching
-- the monitor's title or with display.set, and those picks are kept in
-- data/displays.dat. The shared services go in `pageCtx`.
local DISPLAYS_STATE = fs.combine(ROOT, "data/displays.dat")
local updateNotice   -- set once a restart is coming; drawn over every monitor
local driveNotice, currentDriveNotice   -- disk drive message (pocket remotes, below)
local reset          -- services/reset.lua (below)
local pageCtx = {
  cfg = cfg,
  saveCfg = function() config.save("main", cfg) end,
  stock = stock,
  history = history or nil,
  actions = actions,
}
local displays = Displays.new({
  pages = pages,
  theme = theme,
  cfg = cfg,
  save = pageCtx.saveCfg,
  ctx = pageCtx,
  -- Pages picked on unlocked monitors (main.cfg `monitors` locks a monitor).
  loadState = function()
    local h = fs.exists(DISPLAYS_STATE) and fs.open(DISPLAYS_STATE, "r")
    if not h then return nil end
    local data = textutils.unserialize(h.readAll())
    h.close()
    return data
  end,
  saveState = function(state)
    local dir = fs.getDir(DISPLAYS_STATE)
    if not fs.exists(dir) then fs.makeDir(dir) end
    local h = fs.open(DISPLAYS_STATE, "w")
    if not h then return log.warn("could not write %s", DISPLAYS_STATE) end
    h.write(textutils.serialize(state))
    h.close()
  end,
  after = function(seconds, fn) app:after(seconds, fn) end,
  invalidate = function() app:invalidate() end,
  overlay = function(s)
    local dn = not updateNotice and currentDriveNotice()
    if dn then
      local bg = dn.level == "info" and s.theme.accent or colors.orange
      s:fill(1, s.h, s.w, 1, bg)
      s:textCenter(s.h, { dn.text, "Disk drive: " .. dn.level }, colors.black, bg)
      return
    end
    if not updateNotice then return end
    local y = math.floor(s.h / 2)
    s:fill(1, y - 1, s.w, 3, s.theme.accent)
    local word = reset and reset:isPending() and "Resetting" or "Updating"
    s:textCenter(y, { updateNotice .. " - restarting...", word .. ", restarting...", word .. "..." },
      colors.black, s.theme.accent)
  end,
})

-- Network API for the pocket controller (protocol: core/protocol.lua).
-- Other modules add ops with server:handle("area.verb", fn).
local server = net.Server.new({ name = "main" })
api.install(server, { stock = stock, actions = actions })
local editing = false     -- true while the terminal editor owns the terminal

---------------------------------------------------------------------------
-- Sound + low-stock alerts (config/sound.cfg, config/alerts.cfg)
---------------------------------------------------------------------------

local soundCfg = config.load("sound", Sound.defaults())
local sound = Sound.new({
  cfg = soundCfg,
  after = function(seconds, fn) app:after(seconds, fn) end,
  save = function() config.save("sound", soundCfg) end,
})

-- Low stock: beep here and push a notice (with a cue) to pocket controllers.
local alerts = Alerts.new({
  config = config,
  onEvent = function(ev)
    local text = Alerts.describe(ev)
    local cue = ev.kind == "low" and "lowStock" or "restocked"
    log.info("alert: %s", text)
    sound:play(cue)
    api.notice(server, ev.kind == "low" and "warn" or "info", text, cue)
  end,
})

-- Action cues for runs from any source (monitor, pocket, terminal, timers):
-- a click when a send starts, a blip each time more items leave storage, a
-- chime when it's done and a buzz if it fails (services/actions.lua events).
local ACTION_CUES = {
  start = "actionStart", progress = "actionProgress",
  done = "actionOk", failed = "actionFail",
}
actions:onEvent(function(kind, id, st)
  if st.auto and not soundCfg.autoActions then return end
  if ACTION_CUES[kind] then sound:play(ACTION_CUES[kind]) end
end)

---------------------------------------------------------------------------
-- Machine health (config/health.cfg): Stressometers / Speedometers on wired
-- modems. A stalled, slow or overstressed line beeps here and pops up on
-- pocket controllers; it beeps again when it's running.
---------------------------------------------------------------------------

local HEALTH_CUES = { problem = "machineAlarm", warn = "machineWarn", recovered = "machineOk" }
local HEALTH_LEVELS = { problem = "error", warn = "warn", recovered = "info" }
local health = Health.new({
  config = config,
  onEvent = function(ev)
    local text = ev.gauge.text
    log.info("health: %s%s", text, ev.reminder and " (reminder)" or "")
    sound:play(HEALTH_CUES[ev.kind])
    api.notice(server, HEALTH_LEVELS[ev.kind], text, HEALTH_CUES[ev.kind])
  end,
})

---------------------------------------------------------------------------
-- GPS (services/gps.lua): GPS hosts (apps/gps_host.lua) send heartbeats
-- here, and main pings the GPS channel every 15 s to check it gets a fix.
-- Shown on the Health page; status changes beep like machine health.
---------------------------------------------------------------------------

local GPS_CUES = { bad = "machineAlarm", warn = "machineWarn", ok = "machineOk" }
local GPS_LEVELS = { bad = "error", warn = "warn", ok = "info" }
local gps = Gps.new({
  config = config,
  onEvent = function(kind, info)
    if kind == "status" then
      sound:play(GPS_CUES[info.status])
      api.notice(server, GPS_LEVELS[info.status] or "info", "GPS: " .. info.text, GPS_CUES[info.status])
    elseif kind == "offline" or kind == "joined" or kind == "moved" then
      local what = { offline = "went offline", joined = "joined", moved = "moved to" }
      api.notice(server, kind == "offline" and "warn" or "info", ("%s %s%s"):format(Gps.hostName(info),
        what[kind], kind == "moved" and (" " .. Gps.coordText(info)) or ""))
    end
  end,
})
Gps.install(server, gps)

--- health.list / "health" topic payload, with the GPS status as `gps`.
local function healthPayload()
  local p = health:payload()
  p.gps = gps:payload()
  return p
end

pageCtx.health, pageCtx.gps = health, gps
api.installHealth(server, health, healthPayload)

---------------------------------------------------------------------------
-- Auto-restart when an installer bumps /factoryos/VERSION (core/updater.lua).
-- Waits for running actions and the terminal editor to finish first.
---------------------------------------------------------------------------

local updater = Updater.new({
  root = ROOT,
  isBusy = function() return editing or actions:busy() end,
  notify = function(version)
    updateNotice = "Updating FactoryOS (" .. version .. ")"
    if editing then   -- an editor gave up waiting; the menu shows it in its footer
      term.setTextColor(colors.yellow)
      print()
      print(updateNotice .. ", restarting...")
      term.setTextColor(colors.white)
    end
    os.queueEvent(Menu.REDRAW_EVENT)
    app:invalidate()
  end,
})

---------------------------------------------------------------------------
-- Updates from GitHub (services/github.lua, config/github.cfg): new commits
-- are downloaded, swapped in once nothing is busy, and VERSION is bumped so
-- the updater above restarts main and nodes / remotes sync from here.
-- /startup.lua rolls an update back if main then fails to start.
---------------------------------------------------------------------------

local githubFetch, githubLoop = Github.ccFetch(app)
local github = Github.new({
  root = ROOT,
  config = config,
  fetch = githubFetch,
  isBusy = function() return editing or actions:busy() end,
  onApplied = function()
    if updater:check() then app:after(Updater.NOTICE_SECONDS, os.reboot) end
  end,
})
require("ui.github_menu").register()
require("ui.guidebook_menu").register()

---------------------------------------------------------------------------
-- Building nodes (apps/node.lua): they report in over the modem and pull
-- code updates from here. A blank floppy in a disk drive next to this
-- computer becomes a node installer disk (services/provision.lua).
---------------------------------------------------------------------------

-- Ask the terminal menu (views/term_menu.lua) to redraw now, e.g. when a
-- building joins; it also refreshes itself every second.
local function drawHome() os.queueEvent(Menu.REDRAW_EVENT) end
local NODE_LEVELS = { joined = "info", online = "info", renamed = "info", offline = "warn" }
local NODE_TEXT = { joined = "joined", online = "is back online", renamed = "renamed",
                    offline = "went offline" }
local nodes = Nodes.new({
  config = config,
  -- Machine health of a building's gauge (they join the Health page below).
  healthOf = function(name)
    local ok, row = pcall(health.row, health, name)
    if not ok or type(row) ~= "table" then return nil end
    return row.severity >= 2 and "bad" or row.severity == 1 and "warn" or "ok"
  end,
  onEvent = function(kind, node)
    local text = ('Building "%s" %s'):format(node.name, NODE_TEXT[kind] or kind)
    if kind == "offline" then sound:play("notice") end
    api.notice(server, NODE_LEVELS[kind] or "info", text, kind == "offline" and "notice" or nil)
    if not editing and drawHome then drawHome() end
  end,
  -- Generator fuel (services/fuel.lua): sounds and notices like machine health.
  onFuel = function(node, tank, kind)
    local event = kind == "empty" and "problem" or kind == "low" and "warn" or "recovered"
    local text = ("%s: %s %s"):format(kind == "empty" and "Out of fuel" or kind == "low" and "Fuel low" or "Fuel is back",
      node.name, tank.name)
    if kind ~= "empty" then text = text .. " " .. util.fit(Fuel.wordings(tank), 24) end
    log.info("fuel: %s", text)
    sound:play(HEALTH_CUES[event])
    api.notice(server, HEALTH_LEVELS[event], text, HEALTH_CUES[event])
  end,
})
---------------------------------------------------------------------------
-- Reset all data (services/reset.lua): main's terminal menu only (Data);
-- not on the monitor or the network. Wipes history, actions + addresses,
-- alerts, gauge names, known buildings and monitor picks (data/displays.dat),
-- then restarts; nodes wipe their in/out counts when they see the new reset
-- token in their report reply.
---------------------------------------------------------------------------

reset = Reset.new({
  root = ROOT,
  config = config,
  after = function(seconds, fn) app:after(seconds, fn) end,
  onReset = function(deleted, source)
    updateNotice = "Resetting all data"
    term.setTextColor(colors.red)
    print()
    print(("Reset all data (from %s), restarting..."):format(tostring(source)))
    term.setTextColor(colors.white)
    sound:play("notice")
    api.notice(server, "warn", "All FactoryOS data was reset. Main is restarting.", "notice")
    app:invalidate()
  end,
})
pageCtx.reset = reset
pageCtx.version = function() return updater:current() end
pageCtx.github = github

Nodes.install(server, nodes, { resetToken = function() return reset:token() end })
pageCtx.nodes = nodes

-- Miners (apps/miner.lua, services/miners.lua): tracked miners report what
-- they are doing; the Miners page and map follow them.
local MINER_TEXT = { joined = "joined", online = "is back", offline = "is out of reach" }
local miners = Miners.new({
  config = config,
  onEvent = function(kind, m)
    api.notice(server, "info", ('Miner "%s" %s'):format(m.report.name, MINER_TEXT[kind] or kind))
    displays:refreshAvailability()
    if not editing then drawHome() end
  end,
  onChange = function() app:invalidate() end,
})
Miners.install(server, miners)
pageCtx.miners = miners

-- Factory map (services/map.lua): buildings, miners, GPS hosts and main by position.
-- Main's own position is its GPS fix, else main.cfg `pos` (terminal: G GPS).
local map = Map.new({ nodes = nodes, miners = miners, gps = gps, cfg = cfg, save = pageCtx.saveCfg })
Map.install(server, map)
pageCtx.map = map
require("ui.map_menu").register()
Displays.install(server, displays)

-- Gauges wired to this computer plus every building's gauges (remote
-- adapters from services/nodes.lua) all go to the health service.
local localGauges, localLogistics = {}, {}
local function applyHealthDevices()
  local all = {}
  for _, g in ipairs(localGauges) do all[#all + 1] = g end
  local remote = nodes:gaugeAdapters()
  for _, g in ipairs(remote) do all[#all + 1] = g end
  health:setDevices(all, localLogistics)
  -- Name new building gauges after their building ("Iron Works Stressometer").
  for _, g in ipairs(remote) do
    local cfgEntry = health.cfg.gauges[g.name]
    if type(cfgEntry) == "table" and (cfgEntry.label == g.name or cfgEntry.label == nil) then
      pcall(health.configure, health, g.name, { label = g.defaultLabel })
    end
  end
end
CodeServer.install(server, CodeServer.new({ root = ROOT, version = function() return updater:current() end }))

-- Pocket remotes (services/remotes.lua): a pocket computer put in the disk
-- drive becomes a remote (services/provision.lua); remotes send heartbeats
-- and pull code updates (code.* set "pocket").
local remotes = Remotes.new({
  config = config,
  onEvent = function(kind, r)
    if kind == "joined" then api.notice(server, "info", ('Remote "%s" (#%s) joined'):format(r.label, tostring(r.id))) end
    if not editing and drawHome then drawHome() end
  end,
})
Remotes.install(server, remotes)
require("ui.remotes_menu").register()
require("ui.factory_menu").register()

---------------------------------------------------------------------------
-- Optional peripherals (core/peripherals.lua, addons/*.lua): features such
-- as chat alerts or the World page start when their peripheral (an Advanced
-- Peripherals Chat Box, Player Detector, ...) is attached and stop when it
-- is removed; their pages and menu entries show and hide with them. Mods
-- count as installed once their blocks or items have been seen
-- (data/mods.dat, override in config/mods.cfg); the printed guidebook
-- includes their pages.
---------------------------------------------------------------------------

local caps
local function publishCaps()
  if caps then server:publish("caps", caps:payload()) end
end
caps = Peripherals.new({
  config = config,
  statePath = fs.combine(ROOT, "data/mods.dat"),
  env = {
    config = config, stock = stock, alerts = alerts, health = health, nodes = nodes,
    sound = sound, onNotice = api.onNotice,
    notice = function(level, text, cue) api.notice(server, level, text, cue) end,
    onItems = function(items) if caps then caps:noteItems(items) end end,
  },
  onChange = function(_, info)
    for _, id in ipairs(info.started) do log.info("feature %s started", id) end
    for _, id in ipairs(info.stopped) do log.info("feature %s stopped", id) end
    displays:refreshAvailability()
    publishCaps()
    app:invalidate()
    if not editing then drawHome() end
  end,
  onMod = function(id, source)
    local p = Peripherals.getProvider(id)
    log.info("mod detected: %s (%s)", id, tostring(source))
    api.notice(server, "info", (p and p.label or id) .. " detected")
    publishCaps()
  end,
})
pageCtx.caps = caps
server:topic("caps")
server:handle("caps.list", function() return caps:payload() end)
-- world.info: Player Detector + Environment Detector readings (pocket World page).
server:handle("world.info", function()
  local players, env = caps:active("ap.players"), caps:active("ap.environment")
  return { players = players and players:snapshot() or nil, environment = env and env:snapshot() or nil }
end)
-- colony.info: MineColonies colonies against factory stock (services/colony.lua).
server:handle("colony.info", function()
  local colony = caps:active("mc.colony")
  return colony and colony:info() or { colonies = {} }
end)
for _, ev in ipairs(Peripherals.eventNames()) do
  app:on(ev, function(...) caps:event(ev, ...) end)
end
require("ui.peripherals_menu").register()

-- Short-lived message from the disk drive ("Remote 2 installed, take it
-- out"): terminal footer + a bar on every monitor until the disk comes out.
-- driveNotice = { text, level, untilAt, remote }
local DRIVE_NOTICE_SECONDS = 30

local provision = Provision.new({
  root = ROOT,
  version = function() return updater:current() end,
  remotes = remotes,
  onEvent = function(level, text, kind)
    sound:play(level == "info" and "actionOk" or "actionFail")
    api.notice(server, level, text)
    driveNotice = { text = text, level = level, untilAt = os.clock() + DRIVE_NOTICE_SECONDS,
                    remote = kind == "remote" }
    if not editing and drawHome then drawHome() end
    app:invalidate()
  end,
})

--- The drive message while it's fresh, else nil.
function currentDriveNotice()
  if driveNotice and os.clock() > driveNotice.untilAt then driveNotice = nil end
  return driveNotice
end
local driveNames = {}

---------------------------------------------------------------------------
-- Device wiring
---------------------------------------------------------------------------

local statusLines = {}

local function status(label, kind, name, text)
  text = text or (name and devices.describe(kind, name)) or "not found"
  statusLines[#statusLines + 1] = { label = label, text = text, ok = name ~= nil }
  log.info("%s: %s", label, text)
end

local function attachDevices()
  statusLines = {}
  caps:scan()   -- first, so optional pages are known before monitors pick theirs

  local count = displays:scan()
  local names = {}
  for i, d in ipairs(displays:each()) do names[i] = d.name .. " (" .. d.spec.title .. ")" end
  status(count > 1 and "Monitors" or "Monitor", "monitor", names[1] and displays:each()[1].name,
    count > 0 and table.concat(names, ", ") or nil)

  local ticker, tickerName = devices.find("stock_ticker", cfg.stockTicker or nil)
  tickerAdapter = ticker and StockTicker.new(ticker, tickerName)
  stock:setAdapter(tickerAdapter)
  status("Stock ticker", "stock_ticker", tickerName)

  local requesters = devices.findAll("redstone_requester")
  local names = {}
  for i, r in ipairs(requesters) do names[i] = r.name end
  status("Requesters", "redstone_requester", names[1],
    #names > 0 and table.concat(names, ", ") or "none (optional)")
  statusLines[#statusLines].ok = true

  local _, modemName = devices.find("modem")
  status("Modem", "modem", modemName)
  if modemName then server:open(modemName) end
  gps:setModem(modemName and peripheral.wrap(modemName), modemName)

  local gauges, logistics = {}, {}
  for _, kind in ipairs({ "stressometer", "speedometer" }) do
    for _, found in ipairs(devices.findAll(kind)) do
      gauges[#gauges + 1] = Kinetic.new(found.device, found.name, kind == "stressometer" and "stress" or "speed")
    end
  end
  for _, found in ipairs(devices.findAll("logistics")) do
    local adapter = Kinetic.new(found.device, found.name, "logistics")
    adapter.typeLabel = devices.typeLabel(found.name)
    logistics[#logistics + 1] = adapter
  end
  localGauges, localLogistics = gauges, logistics
  applyHealthDevices()
  status("Gauges", "stressometer", gauges[1] and gauges[1].name,
    (#gauges > 0 and (#gauges .. " found") or "none (optional)")
      .. (#logistics > 0 and (", " .. #logistics .. " logistics") or ""))
  statusLines[#statusLines].ok = true

  driveNames = {}
  for i, d in ipairs(devices.findAll("drive")) do driveNames[i] = d.name end
  status("Disk drive", "drive", driveNames[1],
    #driveNames > 0 and (table.concat(driveNames, ", ") .. " (blank floppy = node installer, pocket = remote)")
      or "none (optional, for node installer disks and pocket remotes)")
  statusLines[#statusLines].ok = true
  provision:scan(driveNames)

  local spk, spkName = devices.find("speaker", soundCfg.speaker or nil)
  sound:setSpeaker(spk and Speaker.new(spk, spkName))
  status("Speaker", "speaker", spkName, spkName
    and (spkName .. (sound:isMuted() and " (muted)" or "")) or "none (optional)")
  statusLines[#statusLines].ok = true

  local optional = {}
  for _, c in ipairs(Peripherals.capabilities()) do
    if caps:has(c.id) then optional[#optional + 1] = c.label end
  end
  if #optional > 0 then
    status("Peripherals", nil, nil, table.concat(optional, ", "))
    statusLines[#statusLines].ok = true
  end
  displays:refreshAvailability()

  if not editing then drawHome() end
  app:invalidate()
end

-- Status for the pocket's Info tab (sound is reported live, not from the
-- boot-time status line, so mute changes show up straight away).
api.installSystem(server, {
  version = function() return updater:current() end,
  github = github,
  sound = sound,
  alerts = alerts,
  devices = function()
    local out = {}
    for _, line in ipairs(statusLines) do
      if line.label ~= "Speaker" and line.label ~= "Disk drive" then out[#out + 1] = line end
    end
    for _, n in ipairs(nodes:list()) do
      out[#out + 1] = { label = n.name, ok = n.online,
        text = n.online and ("online #" .. n.id) or ("offline #" .. n.id) }
    end
    return out
  end,
})

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

app:setRenderer(function() displays:render() end)

app:every(cfg.refreshSeconds, function()
  local ok = stock:refresh()
  if not ok then log.warn("stock refresh failed: %s", tostring(stock.error)) end
  server:publish("stock", api.stockPayload(stock))
  if ok and history then history:record(os.epoch("utc") / 1000, stock.items) end
  if ok then alerts:check(stock) end
  if ok then actions:track() end
  if ok then caps:noteItems(stock.items) end
  app:invalidate()
end)

-- Keep the clock and "updated Xs ago" ticking, and run automatic actions.
app:every(1, function()
  actions:tick()
  caps:tick()
  app:invalidate()
end)

app:every(Updater.CHECK_SECONDS, function()
  if updater:check() then app:after(Updater.NOTICE_SECONDS, os.reboot) end
end)
app:every(Github.TICK_SECONDS, function() github:tick() end)

-- Pick up hand edits to config/actions.cfg, alerts.cfg and health.cfg.
app:every(3, function()
  actions:reloadIfChanged()
  alerts:reloadIfChanged()
  health:reloadIfChanged()
end)

-- Read the kinetic gauges; push to pocket controllers when anything changed.
app:every(health:pollSeconds(), function()
  if nodes:takeGaugeSetChanged() then applyHealthDevices() end
  if health:poll() then
    server:publish("health", healthPayload())
    app:invalidate()
  end
end)

app:on("monitor_touch", function(side, x, y)
  if displays:touch(side, x, y) then app:invalidate() end
end)

app:on("rednet_message", function(sender, msg, proto)
  server:onMessage(sender, msg, proto)
end)

-- A floppy went into a drive: make it a node installer if it's blank. A
-- pocket computer becomes a remote.
app:on("disk", function(side)
  local ok, err = pcall(provision.check, provision, side)
  if not ok then log.error("provision: %s", tostring(err)) end
end)
app:on("disk_eject", function()
  if driveNotice then
    driveNotice = nil
    app:invalidate()
    if not editing then drawHome() end
  end
end)

app:every(5, function()
  nodes:tick()
  miners:tick()
  -- Optional-peripheral blocks on building nodes also mean their mod is installed.
  -- Some features (the Colony page) also run on a building's block.
  local types = {}
  for _, node in pairs(nodes.nodes or {}) do
    for _, p in ipairs(node.peripherals or {}) do types[#types + 1] = p.type end
  end
  caps:noteTypes(types, "node")
  caps:setRemote(types)
  app:invalidate()
end)

-- GPS: host timeouts, and our own non-blocking locate (answers arrive as
-- modem_message on the GPS channel). Health subscribers get the result.
local function gpsLocate()
  if gps:startLocate() then
    app:after(Gps.LISTEN_SECONDS, function()
      local before = gps:status()
      gps:finishLocate()
      server:publish("health", healthPayload())
      app:invalidate()
      if gps:status() ~= before and not editing then drawHome() end
    end)
  else
    server:publish("health", healthPayload())
  end
end
app:every(5, function()
  if gps:tick() then
    server:publish("health", healthPayload())
    if not editing then drawHome() end
  end
  app:invalidate()
end)
app:every(Gps.LOCATE_SECONDS, gpsLocate)
app:after(3, gpsLocate)
app:on("modem_message", function(side, channel, replyChannel, message, distance)
  gps:onModemMessage(side, channel, replyChannel, message, distance)
end)

app:on("monitor_resize", function(side)
  if displays:resized(side) then app:invalidate() end
end)

local function onPeripheralChange()
  attachDevices()
  stock:refresh()
end
app:on("peripheral", onPeripheralChange)
app:on("peripheral_detach", onPeripheralChange)

---------------------------------------------------------------------------
-- Terminal: management menu (views/term_menu.lua): status, config editors,
-- buildings, installer disk, monitors, GPS, data, logs, system. Runs
-- alongside the app loop, so the monitors keep updating while you use it.
-- Other modules add entries: require("ui.menu_registry").register{...}.
---------------------------------------------------------------------------

local menuCtx = {
  root = ROOT, app = app, server = server, config = config, cfg = cfg,
  stock = stock, actions = actions, alerts = alerts, sound = sound, health = health,
  nodes = nodes, miners = miners, provision = provision, remotes = remotes, updater = updater, history = history,
  gps = gps, displays = displays, reset = reset, map = map, github = github, caps = caps,
  onModsChanged = function() publishCaps(); app:invalidate() end,
  statusLines = function() return statusLines end,
  drives = function() return driveNames end,
  notice = function()
    if updateNotice then return updateNotice end
    local dn = currentDriveNotice()
    return dn and dn.text or nil
  end,
  redraw = function() app:invalidate() end,
  -- Run a line editor; the updater waits while one is open (isBusy above).
  edit = function(fn)
    editing = true
    local ok, err = pcall(fn)
    editing = false
    app:invalidate()
    if not ok then
      if tostring(err):find("Terminated", 1, true) then error(err, 0) end
      log.error("editor: %s", tostring(err))
    end
  end,
}

-- Returns (stopping FactoryOS) on System > Exit to shell or Ctrl+T; a bug in
-- a menu page is logged and the menu starts again.
local function terminalUI()
  while true do
    local ok, err = pcall(TermMenu.run, menuCtx)
    if ok or tostring(err):find("Terminated", 1, true) then return end
    log.error("terminal menu: %s", tostring(err))
    sleep(1)
  end
end

---------------------------------------------------------------------------
-- Run
---------------------------------------------------------------------------

log.info("starting (version %s)", tostring(updater:current()))
if history then history:load() end
attachDevices()
stock:refresh()
parallel.waitForAny(function() app:run() end, terminalUI, function()
  while true do caps:background(); sleep(1) end
end, githubLoop)

displays:clear()
term.setTextColor(colors.white)
print("FactoryOS stopped.")
log.info("stopped")
