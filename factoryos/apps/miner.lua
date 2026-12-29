-- apps/miner.lua
-- FactoryOS miner: the computer on a tracked Create: Offroad miner. It drives
-- the tracks and the drill from the driver's control desk, keeps the tunnel on
-- the block grid (tunnel hold), and reports to main, which shows it on the
-- monitors, the map and smart glasses.
--
-- Driving (services/miner_drive.lua) runs on its own and needs neither main nor
-- a modem. Installed by the installer disk (installer/disk_startup.lua) and
-- updated from main like a building node; updates wait until it stands still.
--
-- Needs on the miner: Create: Avionics' Avionics Controller touching this
-- computer, and a Multi-Channel Cable Bus (Drive-By-Sable) for the controls.
-- Tunnel hold also needs Create Propulsion: Simulated (its `ship` API).
--
-- Settings: /factoryos/config/miner.cfg. Terminal: T setup (C: at the desk
-- controls), D drill speed, N rename, S suspension report, U check for updates, Q quit.

local ROOT = "/" .. fs.getDir(fs.getDir(shell.getRunningProgram()))
package.path = ROOT .. "/?.lua;" .. ROOT .. "/?/init.lua;" .. package.path

local log = require("core.log")
local config = require("core.config")
local devices = require("core.devices")
local App = require("core.app")
local net = require("core.net")
local NodeSync = require("core.nodesync")
local nodefiles = require("core.nodefiles")
local util = require("core.util")
local Drive = require("services.miner_drive")
local Sensors = require("services.miner_sensors")
local Suspension = require("services.suspension")
local Setup = require("ui.miner_setup")

log.init({ dir = fs.combine(ROOT, "logs"), level = "info" })
config.init(fs.combine(ROOT, "config"))

local defaults = util.copy(Drive.DEFAULTS)
defaults.name = false        -- the miner's name (the installer asks for it)
defaults.server = false      -- main computer id, or false = find it automatically
defaults.modem = false       -- peripheral name, or false = auto (wireless / ender only)
local cfg = config.load("miner", defaults)
local function save() config.save("miner", cfg) end
if not cfg.name then
  cfg.name = os.getComputerLabel() or ("Miner " .. os.getComputerID())
  save()
end

-- First of all: the tracks and the drill keep their last speed while the
-- computer is off.
local drive = Drive.new({ cfg = cfg, save = save })
drive:stop()

-- Factory key: without one it still drives, it just can't talk to main.
local auth = require("core.auth")
local paired, pairError = auth.init(ROOT)
if not paired then log.warn("not paired (%s): driving only", tostring(pairError)) end

local VERSION = nodefiles.readToken(fs.combine(ROOT, "VERSION")) or "?"
local MOVING_SECONDS, STILL_SECONDS = 2, 10   -- between reports

local app = App.new()
local editing = false        -- a setup screen has the terminal
local restarting = nil       -- text while an update waits for the miner to stop
local modemName
local lastReport, reportedAt, reportError = nil, nil, nil
local reporting = false
local readings = {}          -- services/miner_sensors.lua
local suspension = Suspension.new()

local client = net.Client.new({
  server = cfg.server or nil,
  staleAfter = 3 * STILL_SECONDS + 5,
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

local function report()
  if reporting or client.state ~= "online" or not client:supports("miners.report") then return end
  local st, r = drive:status(), readings
  reporting, reportedAt = true, os.clock()
  local fluids = {}
  for i = 1, math.min(3, #(r.fluids or {})) do fluids[i] = r.fluids[i] end
  client:request("miners.report", {
    name = cfg.name, version = VERSION,
    state = st.state, holding = st.holding, hold = st.hold, note = st.note or st.error, waiting = st.waiting,
    drill = math.abs(st.drill), pos = r.pos, heading = r.heading, speed = r.speed,
    cargo = r.cargo, fluids = fluids, energy = r.energy, stress = r.stress,
    pitch = r.pitch, roll = r.roll, tracks = r.tracks, warnings = Sensors.warnings(r, st),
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

-- The Avionics Controller is a (wired) modem too: only a wireless or ender
-- modem reaches main.
local function attachModem()
  local found
  for _, m in ipairs(devices.findAll("modem")) do
    if (not cfg.modem or m.name == cfg.modem) and m.device.isWireless and m.device.isWireless() then
      found = m.name
      break
    end
  end
  if found ~= modemName then
    modemName = found
    client:open(found)
    if found then client:connect() end
  end
  app:invalidate()
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------

local STATES = {
  setup = { "needs setup", colors.orange }, error = { "stopped", colors.red },
  stopped = { "standing still", colors.white }, driving = { "driving", colors.lime },
  drilling = { "drilling", colors.lime },
}
local SETUP_TEXT = { tracks = "Press T to set up the tracks", controls = "Press C to set up the controls" }

local function line(label, text, colour)
  local w = term.getSize()
  term.setTextColor(colors.lightGray)
  term.write(label)
  term.setTextColor(colour or colors.white)
  term.write(util.truncate(text, w - #label))
  local _, y = term.getCursorPos()
  term.setCursorPos(1, y + 1)
end

local function linkText()
  if not paired then return "not paired: boot with an installer disk", colors.red end
  if not modemName then return "no wireless or ender modem", colors.orange end
  if client.state ~= "online" then return "looking for main...", colors.orange end
  if not client:supports("miners.report") then return "main needs an update", colors.orange end
  if reportError then return reportError, colors.red end
  return ("online #%d"):format(client.server)
    .. (lastReport and (", reported " .. util.formatAge(os.clock() - lastReport) .. " ago") or ""), colors.lime
end

local function drawTerminal()
  if editing then return end
  local st, r = drive:status(), readings
  term.setBackgroundColor(colors.black)
  term.clear()
  term.setCursorPos(1, 1)
  term.setTextColor(colors.cyan)
  term.write("FactoryOS miner")
  term.setTextColor(colors.lightGray)
  term.write(("  v%s  #%d"):format(VERSION, os.getComputerID()))
  term.setCursorPos(1, 3)
  line("Miner     ", cfg.name, colors.yellow)
  local state = STATES[st.state]
  line("State     ", st.error or SETUP_TEXT[st.missing] or state[1], state[2])
  line("Speeds    ", ("left %d  right %d  drill %d rpm"):format(st.left, st.right, st.drill))
  if st.holding then
    if st.hold and not st.hold.lost then
      line("Tunnel    ", ("%s, %.2f %s of the line, %.1f deg"):format(st.hold.dir, math.abs(st.hold.off),
        st.hold.off < 0 and "left" or "right", st.hold.angle), st.hold.lined and colors.lime or colors.orange)
    else
      line("Tunnel    ", st.note or "on", st.hold and colors.red or colors.orange)
    end
  else
    line("Tunnel    ", "hold is off", colors.lightGray)
  end
  if st.waiting then line("Drill     ", "waits until it is lined up", colors.orange) end
  if r.pos then
    line("Position  ", ("%d %d %d"):format(r.pos.x, r.pos.y, r.pos.z))
  elseif r.fluids then
    line("Position  ", "unknown (not assembled, or no ship API)", colors.lightGray)
  end
  if r.cargo then line("Cargo     ", ("%d of %d slots"):format(r.cargo.used, r.cargo.size)) end
  local text, colour = linkText()
  line("Main      ", text, colour)
  local stext, sok = sync:status()
  if paired then line("Updates   ", stext, sok and colors.white or colors.red) end
  for _, w in ipairs(Sensors.warnings(r, { state = st.state, hold = st.hold })) do
    line("! ", w.text, w.level == "bad" and colors.red or colors.orange)
  end

  local _, h = term.getSize()
  term.setCursorPos(1, h)
  term.setTextColor(colors.yellow)
  term.write(restarting and (restarting .. ": restarts once you stop") or "T setup D drill speed N name S susp. U update Q")
  term.setTextColor(colors.white)
end
app:setRenderer(drawTerminal)

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

app:on("rednet_message", function(sender, msg, proto) client:onMessage(sender, msg, proto) end)
app:on("peripheral", attachModem)
app:on("peripheral_detach", attachModem)
app:every(1, function()
  client:tick()
  local still = drive:idle()
  if not reportedAt or os.clock() - reportedAt >= (still and STILL_SECONDS or MOVING_SECONDS) then report() end
  if restarting and still and not editing then
    log.info("%s: restarting", restarting)
    drive:pause()
    os.reboot()
  end
end)
app:every(0.5, function() app:invalidate() end)
-- Signing downloads takes a while, so look for updates only while standing.
app:every(NodeSync.CHECK_SECONDS, function() if drive:idle() then sync:check() end end)
app:after(5, function() sync:check() end)

local function sensorLoop()
  while true do
    local ok, r = pcall(Sensors.read)
    if ok then
      readings = r
      if r.wheels then suspension:add(r.wheels, r.roll, r.pitch, os.clock(), (r.speed or 0) > 0.2) end
    else
      if tostring(r):find("Terminated", 1, true) then error(r, 0) end
      log.warn("sensors: %s", tostring(r))
    end
    sleep(0.5)
  end
end

---------------------------------------------------------------------------
-- Terminal keys
---------------------------------------------------------------------------

--- A setup screen: the miner stands still while it's open.
local function setup(screen)
  editing = true
  drive:pause()
  local draft = util.copy(cfg)     -- only kept when the screen finishes
  local ok, changed = pcall(screen, draft)
  if ok and changed then
    for k in pairs(Drive.DEFAULTS) do cfg[k] = draft[k] end
    save()
  end
  drive:resume()
  editing = false
  app:invalidate()
  if not ok then error(changed, 0) end
end

local function rename()
  editing = true
  term.clear()
  term.setCursorPos(1, 1)
  print("Rename miner")
  write("> ")
  local name = (read(nil, nil, nil, cfg.name) or ""):match("^%s*(.-)%s*$")
  if name ~= "" and name ~= cfg.name then
    cfg.name = name
    save()
    pcall(os.setComputerLabel, name)
    report()
  end
  editing = false
  app:invalidate()
end

local function suspensionReport()
  editing = true
  term.clear()
  term.setCursorPos(1, 1)
  for _, text in ipairs(suspension:lines()) do print(text) end
  print()
  write("Enter = back, R = start a new test drive ")
  if (read() or ""):lower():sub(1, 1) == "r" then suspension = Suspension.new() end
  editing = false
  app:invalidate()
end

local function terminalLoop()
  while true do
    local _, ch = os.pullEvent("char")
    ch = ch:lower()
    if ch == "q" then return end
    if ch == "t" then setup(Setup.parts) end
    if ch == "c" then setup(Setup.controls) end
    if ch == "d" then setup(Setup.drillSpeed) end
    if ch == "n" then rename() end
    if ch == "s" then suspensionReport() end
    if ch == "u" then sync:check() app:invalidate() end
  end
end

---------------------------------------------------------------------------
-- Run
---------------------------------------------------------------------------

log.info("miner %q starting (version %s)", cfg.name, VERSION)
attachModem()
local ok, err = pcall(parallel.waitForAny, function() app:run() end, terminalLoop, sensorLoop,
  function() drive:loop() end)
local left = drive:stop()

term.setBackgroundColor(colors.black)
term.clear()
term.setCursorPos(1, 1)
if left then printError("Could not stop " .. left .. ": stop it by hand!") end
if not ok and not tostring(err):find("Terminated", 1, true) then
  log.error("stopped: %s", tostring(err))
  printError(tostring(err))
end
print("FactoryOS miner stopped, tracks and drill are off.")
log.info("stopped")
