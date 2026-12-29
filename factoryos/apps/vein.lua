-- apps/vein.lua
-- FactoryOS vein miner: a mining turtle that digs out a whole ore vein and
-- unloads into a Create contraption through a Portable Storage Interface.
-- What it does and how is in services/vein_miner.lua.
--
-- Mining runs on its own and needs neither main nor a modem; with a wireless
-- or ender modem it reports to main like the tracked miner (Miners page, map,
-- glasses). Installed by the installer disk, updated from main like a node.
-- After a restart (or when its chunk is loaded again) it carries on.
--
-- Settings: /factoryos/config/vein.cfg. Terminal: Enter start, B come back
-- now, T setup, F forget the job, N rename, U check for updates, Q quit.

local ROOT = "/" .. fs.getDir(fs.getDir(shell.getRunningProgram()))
package.path = ROOT .. "/?.lua;" .. ROOT .. "/?/init.lua;" .. package.path

if not turtle then
  printError("The vein miner runs on a mining turtle.")
  return
end

local log = require("core.log")
local config = require("core.config")
local devices = require("core.devices")
local App = require("core.app")
local net = require("core.net")
local NodeSync = require("core.nodesync")
local nodefiles = require("core.nodefiles")
local util = require("core.util")
local Menu = require("ui.menu")
local Miner = require("services.vein_miner")
local Setup = require("ui.vein_setup")

log.init({ dir = fs.combine(ROOT, "logs"), level = "info" })
config.init(fs.combine(ROOT, "config"))

local defaults = util.copy(Miner.DEFAULTS)
defaults.name = false        -- its name (the installer asks for it)
defaults.server = false      -- main computer id, or false = find it automatically
defaults.modem = false       -- peripheral name, or false = auto (wireless / ender only)
local cfg = config.load("vein", defaults)
local function save() config.save("vein", cfg) end
if not cfg.name then
  cfg.name = os.getComputerLabel() or ("Vein miner " .. os.getComputerID())
  save()
end
if not os.getComputerLabel() then pcall(os.setComputerLabel, cfg.name) end   -- keeps its files when broken

local auth = require("core.auth")
local paired, pairError = auth.init(ROOT)
if not paired then log.warn("not paired (%s): mining only", tostring(pairError)) end

local VERSION = nodefiles.readToken(fs.combine(ROOT, "VERSION")) or "?"
local BUSY_SECONDS, IDLE_SECONDS = 5, 15     -- between reports

local app = App.new()
local editing = false        -- a dialog has the terminal
local restarting = nil       -- text while an update waits for the next step
local modemName
local reportedAt, lastReport, reportError
local reporting = false

local client = net.Client.new({
  server = cfg.server or nil,
  staleAfter = 3 * IDLE_SECONDS + 5,
})

local miner = Miner.new({
  cfg = cfg, dir = fs.combine(ROOT, "data"),
  onChange = function() app:invalidate() end,
  -- Between two steps everything is saved, so an update can restart it here.
  between = function() if restarting and not editing then os.reboot() end end,
})

local sync = NodeSync.new({
  client = client,
  root = ROOT,
  onStatus = function() app:invalidate() end,
  onUpdate = function(version)
    restarting = "Update " .. version
    app:invalidate()
  end,
})

---------------------------------------------------------------------------
-- Main
---------------------------------------------------------------------------

local ATTENTION = { waiting = "warn", error = "bad" }

local function report()
  if reporting or client.state ~= "online" or not client:supports("miners.report") then return end
  local st = miner:status()
  reporting, reportedAt = true, os.clock()
  local warnings = {}
  if ATTENTION[st.state] and st.note then warnings[1] = { text = st.note, level = ATTENTION[st.state] } end
  client:request("miners.report", {
    name = cfg.name, version = VERSION, state = st.state, pos = st.pos, heading = st.heading,
    cargo = { used = st.used, size = st.size }, fluids = {}, warnings = warnings,
    vein = { kind = st.kind, mined = st.mined, left = st.left, depot = st.depot, fuel = st.fuel },
  }, function(ok, data)
    reporting = false
    if ok then lastReport, reportError = os.clock(), nil else reportError = tostring(data) end
    app:invalidate()
  end)
end

client.onState = function(state)
  reporting = false
  if state == "online" then report() end
  app:invalidate()
end

-- Swapping in the Geo Scanner takes the modem off for a moment: the link
-- itself survives that.
local function attachModem()
  local found
  for _, m in ipairs(devices.findAll("modem")) do
    if (not cfg.modem or m.name == cfg.modem) and m.device.isWireless and m.device.isWireless() then
      found = m.name
      break
    end
  end
  if found and found ~= modemName then
    client:open(found)
    if client.state ~= "online" then client:connect() end
  end
  modemName = found
  app:invalidate()
end

---------------------------------------------------------------------------
-- Drawing (39 x 13 on a turtle)
---------------------------------------------------------------------------

local STATES = {
  idle = { "ready, Enter starts", colors.white }, placing = { "placing its interface", colors.lime },
  searching = { "looking for ore", colors.lime }, mining = { "mining", colors.lime },
  unloading = { "unloading", colors.lime }, returning = { "coming back", colors.lime },
  waiting = { "waiting", colors.orange }, error = { "stopped", colors.red }, done = { "done", colors.lime },
}

local function linkText()
  if not paired then return "not paired", colors.lightGray end
  if not modemName then return "no wireless or ender modem", colors.lightGray end
  if client.state ~= "online" then return "looking for main...", colors.orange end
  if not client:supports("miners.report") then return "main needs an update", colors.orange end
  if reportError then return reportError, colors.red end
  return ("online #%d"):format(client.server)
    .. (lastReport and (", %s ago"):format(util.formatAge(os.clock() - lastReport)) or ""), colors.lime
end

local function drawTerminal()
  if editing then return end
  local st = miner:status()
  local w, h = term.getSize()
  term.setBackgroundColor(colors.black)
  term.clear()
  local y = 1
  local function put(text, colour)
    if y >= h then return end
    term.setCursorPos(1, y)
    term.setTextColor(colour)
    term.write(util.truncate(text, w))
    y = y + 1
  end
  local function line(label, text, colour)
    if y >= h then return end
    term.setCursorPos(1, y)
    term.setTextColor(colors.lightGray)
    term.write(label)
    term.setTextColor(colour or colors.white)
    term.write(util.truncate(text, w - #label))
    y = y + 1
  end
  put(("%s  v%s"):format(cfg.name, VERSION), colors.cyan)
  local state = STATES[st.state] or { st.state, colors.white }
  line("State  ", state[1], state[2])
  for _, text in ipairs(st.note and Menu.wrap(st.note, w - 7) or {}) do line("       ", text, state[2]) end
  if st.kind then
    line("Ore    ", ("%s: %d mined, %d in sight"):format(util.prettyName(st.kind), st.mined, st.left))
  end
  if st.outside > 0 then line("       ", ("%d more out of its reach"):format(st.outside), colors.orange) end
  if st.depot and st.depot.size > 0 then
    line("Depot  ", ("%d of %d slots"):format(st.depot.used, st.depot.size))
  end
  line("Cargo  ", ("%d of %d slots"):format(st.used, st.size))
  line("Fuel   ", st.fuel and tostring(st.fuel) or "not needed", st.fuel and st.fuel < 100 and colors.orange or nil)
  line("Main   ", linkText())
  local text, ok = sync:status()
  if paired and modemName then line("Update ", restarting or text, ok and colors.white or colors.red) end
  term.setCursorPos(1, h)
  term.setTextColor(colors.yellow)
  term.write(util.truncate(st.running and (st.comingBack and "Coming back  Q quit" or "B come back  Q quit")
    or st.phase and st.phase ~= "done" and "Enter go on  F forget  T setup  Q quit"
    or "Enter start  T setup  N name  Q quit", w))
  term.setTextColor(colors.white)
end
app:setRenderer(drawTerminal)

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

app:on("rednet_message", function(sender, msg, proto) client:onMessage(sender, msg, proto) end)
app:on("peripheral", attachModem)
app:on("peripheral_detach", attachModem)
app:on("turtle_inventory", function() app:invalidate() end)
app:every(1, function()
  client:tick()
  if not reportedAt or os.clock() - reportedAt >= (miner.running and BUSY_SECONDS or IDLE_SECONDS) then report() end
  if restarting and not miner.running and not editing then os.reboot() end
end)
app:every(5, function() app:invalidate() end)
app:every(NodeSync.CHECK_SECONDS, function() sync:check() end)
app:after(5, function() sync:check() end)

--- Run a dialog that has the terminal for itself.
local function dialog(fn)
  editing = true
  local ok, err = pcall(fn)
  editing = false
  app:invalidate()
  os.queueEvent(Menu.REDRAW_EVENT)      -- wakes the app loop to draw
  if not ok then error(err, 0) end
end

local function rename()
  local name = Menu.prompt({ title = "Rename", label = "Name", default = cfg.name })
  if not name then return end
  cfg.name = name
  save()
  pcall(os.setComputerLabel, name)
  report()
end

local function forget()
  if not Menu.confirm({ title = "Forget the job", yes = "Forget", danger = true,
    text = "It forgets this vein and the way back. Put it in front of the contraption's interface before you start again." }) then
    return
  end
  miner:forget()
end

local function terminalLoop()
  while true do
    local ev, a = os.pullEvent()
    if ev == "key" and (a == keys.enter or a == keys.numPadEnter) then
      miner:start()
      app:invalidate()
    elseif ev == "char" then
      a = a:lower()
      if a == "q" then return end
      if a == "b" then miner:comeBack() app:invalidate() end
      if a == "u" then sync:check() app:invalidate() end
      if a == "n" then dialog(rename) end
      if not miner.running then
        if a == "t" then dialog(function() Setup.page(cfg, save) end) end
        if a == "f" and miner.job then dialog(forget) end
      end
    end
  end
end

---------------------------------------------------------------------------
-- Run
---------------------------------------------------------------------------

log.info("vein miner %q starting (version %s)", cfg.name, VERSION)
attachModem()
local ok, err = pcall(parallel.waitForAny, function() app:run() end, terminalLoop, function() miner:loop() end)

term.setBackgroundColor(colors.black)
term.clear()
term.setCursorPos(1, 1)
if not ok and not tostring(err):find("Terminated", 1, true) then
  log.error("stopped: %s", tostring(err))
  printError(tostring(err))
end
print("FactoryOS vein miner stopped.")
if miner.running then print("It carries on when this program starts again.") end
log.info("stopped")
