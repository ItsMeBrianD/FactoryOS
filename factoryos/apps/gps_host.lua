-- apps/gps_host.lua
-- FactoryOS GPS host: answers GPS pings like the built-in `gps host x y z`
-- (so any computer can call gps.locate()) and sends a heartbeat to the main
-- computer every 10 s, which shows GPS health on its Health page
-- (services/gps.lua). Code updates come from main like a building node's
-- (core/nodesync.lua).
--
-- Needs a wireless or ender modem (found automatically). Its position is in
-- /factoryos/config/gps.cfg ({ x = .., y = .., z = .. }); when that's missing
-- it asks the other GPS hosts (works once 4 exist) and otherwise asks you.
-- Terminal: C change coordinates, U check for updates now, Q quit.
-- Installed by the installer disk (installer/disk_startup.lua, "GPS host").
-- Without a factory key (config/auth.cfg) it still answers GPS pings, but
-- can't talk to main until it's paired (boot it with an installer disk).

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

log.init({ dir = fs.combine(ROOT, "logs"), level = "info" })
config.init(fs.combine(ROOT, "config"))

local auth = require("core.auth")
local paired, pairError = auth.init(ROOT)
if not paired then log.warn("not paired (%s): answering GPS only", tostring(pairError)) end

local CHANNEL_GPS = gps and gps.CHANNEL_GPS or 65534
local HEARTBEAT_SECONDS = 10
local VERSION = nodefiles.readToken(fs.combine(ROOT, "VERSION")) or "?"

local cfg = config.load("gps_host", {
  server = false,        -- main computer id, or false = find it automatically
  modem = false,         -- peripheral name to force, or false = auto (wireless/ender only)
})

local app = App.new()
local editing = false
local restarting = nil
local modem, modemName
local pos = nil                 -- { x, y, z }
local served, lastPingAt = 0, nil
local lastBeat, beatError = nil, nil

local client = net.Client.new({
  server = cfg.server or nil,
  staleAfter = 3 * HEARTBEAT_SECONDS + 5,
})

local sync = NodeSync.new({
  client = client,
  root = ROOT,
  onStatus = function() app:invalidate() end,
  onUpdate = function(version)
    restarting = "Updating FactoryOS (" .. version .. ")"
    app:invalidate()
    app:after(3, os.reboot)
  end,
})

---------------------------------------------------------------------------
-- Position (config/gps.cfg)
---------------------------------------------------------------------------

local function loadPos()
  local path = fs.combine(ROOT, "config/gps.cfg")
  if not fs.exists(path) then return nil end
  local raw = nodefiles.read(path)
  local t = raw and textutils.unserialize(raw)
  if type(t) ~= "table" then return nil end
  local x, y, z = tonumber(t.x or t[1]), tonumber(t.y or t[2]), tonumber(t.z or t[3])
  if x and y and z then return { x = x, y = y, z = z } end
  return nil
end

local function savePos(p)
  config.save("gps", { x = p.x, y = p.y, z = p.z })
end

--- Ask on the terminal. Returns { x, y, z } or nil when left empty.
local function askPos(current)
  term.setBackgroundColor(colors.black)
  term.clear()
  term.setCursorPos(1, 1)
  term.setTextColor(colors.cyan)
  print("GPS host position")
  term.setTextColor(colors.white)
  print("Type this computer's own block position.")
  print("Close this screen, look at the computer with")
  print("F3 open and read \"Targeted Block\" (right")
  print("side). Or stand on top of it: your Block X")
  print("and Z, and Y minus 1.")
  print()
  local default = current and ("%d %d %d"):format(current.x, current.y, current.z) or nil
  while true do
    write("x y z> ")
    local line = read(nil, nil, nil, default) or ""
    local x, y, z = line:match("^%s*(%-?%d+)[%s,]+(%-?%d+)[%s,]+(%-?%d+)%s*$")
    if x then return { x = tonumber(x), y = tonumber(y), z = tonumber(z) } end
    if line:match("^%s*$") then return current end
    term.setTextColor(colors.red)
    print("Type three whole numbers, e.g. 120 96 -40")
    term.setTextColor(colors.white)
  end
end

--- Position from config, else from the other GPS hosts, else ask.
local function findPos()
  local p = loadPos()
  if p then return p end
  if modemName and gps then
    print("No position saved, asking other GPS hosts...")
    local x, y, z = gps.locate(2)
    if x then
      p = { x = math.floor(x + 0.5), y = math.floor(y + 0.5), z = math.floor(z + 0.5) }
      print(("Found %d %d %d"):format(p.x, p.y, p.z))
      savePos(p)
      return p
    end
    print("No answer (needs 4 other GPS hosts).")
    sleep(1)
  end
  p = askPos(nil)
  if p then savePos(p) end
  return p
end

---------------------------------------------------------------------------
-- Modem + GPS answers
---------------------------------------------------------------------------

local function attachModem()
  local found
  for _, m in ipairs(devices.findAll("modem")) do
    if (not cfg.modem or m.name == cfg.modem) and m.device.isWireless and m.device.isWireless() then
      found = m
      break
    end
  end
  local name = found and found.name
  if name ~= modemName then
    modem, modemName = found and found.device, name
    client:open(name)
    if name then client:connect() end
  end
  if modem and not modem.isOpen(CHANNEL_GPS) then modem.open(CHANNEL_GPS) end
  app:invalidate()
end

-- Same as `gps host`: answer "PING" on the GPS channel with our position.
app:on("modem_message", function(side, channel, replyChannel, message, distance)
  if side ~= modemName or channel ~= CHANNEL_GPS or message ~= "PING" or not distance or not pos then
    return
  end
  modem.transmit(replyChannel, CHANNEL_GPS, { pos.x, pos.y, pos.z })
  served = served + 1
  lastPingAt = os.clock()
  app:invalidate()
end)

---------------------------------------------------------------------------
-- Heartbeat to main
---------------------------------------------------------------------------

local function heartbeat()
  if client.state ~= "online" or not client:supports("gps.heartbeat") or not pos then return end
  client:request("gps.heartbeat", {
    label = os.getComputerLabel(),
    x = pos.x, y = pos.y, z = pos.z,
    served = served,
    uptime = math.floor(os.clock()),
    version = VERSION,
  }, function(ok, data)
    if ok then lastBeat, beatError = os.clock(), nil else beatError = tostring(data) end
    app:invalidate()
  end)
end

client.onState = function(state)
  if state == "online" then
    heartbeat()
    sync:check()
  end
  app:invalidate()
end

---------------------------------------------------------------------------
-- Terminal
---------------------------------------------------------------------------

local function line(label, text, colour)
  term.setTextColor(colors.lightGray)
  term.write(label)
  term.setTextColor(colour or colors.white)
  term.write(text)
  local _, y = term.getCursorPos()
  term.setCursorPos(1, y + 1)
end

local function draw()
  if editing then return end
  term.setBackgroundColor(colors.black)
  term.clear()
  term.setCursorPos(1, 1)
  term.setTextColor(colors.cyan)
  term.write("FactoryOS GPS host")
  term.setTextColor(colors.lightGray)
  term.write(("  v%s  #%d"):format(VERSION, os.getComputerID()))
  term.setCursorPos(1, 3)
  line("Position  ", pos and ("%d %d %d"):format(pos.x, pos.y, pos.z) or "not set (press C)",
    pos and colors.yellow or colors.red)
  line("Modem     ", modemName or "no wireless/ender modem", modemName and colors.white or colors.red)
  if not paired then
    line("Main      ", "not paired: boot with an installer disk", colors.red)
  elseif not modemName then
    line("Main      ", "-", colors.lightGray)
  elseif client.state == "online" then
    line("Main      ", ("online #%d"):format(client.server), colors.lime)
  elseif client.state == "searching" then
    line("Main      ", "looking for main...", colors.orange)
  else
    line("Main      ", "offline", colors.red)
  end
  if beatError then
    line("Heartbeat ", beatError, colors.red)
  elseif lastBeat then
    line("Heartbeat ", util.formatAge(os.clock() - lastBeat) .. " ago", colors.white)
  else
    line("Heartbeat ", client.state == "online" and not client:supports("gps.heartbeat")
      and "main needs an update" or "not yet", colors.lightGray)
  end
  line("Answered  ", ("%d ping%s%s"):format(served, served == 1 and "" or "s",
    lastPingAt and (", last " .. util.formatAge(os.clock() - lastPingAt) .. " ago") or ""), colors.white)
  local stext, sok = sync:status()
  line("Updates   ", stext, sok and colors.white or colors.red)

  local _, h = term.getSize()
  term.setCursorPos(1, h)
  term.setTextColor(colors.yellow)
  term.write(restarting and (restarting .. ", restarting...") or "C coords  U update  Q quit")
  term.setTextColor(colors.white)
end
app:setRenderer(draw)

local function changePos()
  editing = true
  local p = askPos(pos)
  if p and (not pos or p.x ~= pos.x or p.y ~= pos.y or p.z ~= pos.z) then
    log.info("position %d %d %d", p.x, p.y, p.z)
    pos = p
    savePos(p)
    heartbeat()
  end
  editing = false
  app:invalidate()
end

local function terminalLoop()
  while true do
    local _, ch = os.pullEvent("char")
    ch = ch:lower()
    if ch == "q" then return end
    if ch == "c" then changePos() end
    if ch == "u" then sync:check(); app:invalidate() end
  end
end

local function terminalUI()
  local ok, err = pcall(terminalLoop)
  if not ok and not tostring(err):find("Terminated", 1, true) then
    log.error("terminal: %s", tostring(err))
  end
end

---------------------------------------------------------------------------
-- Run
---------------------------------------------------------------------------

app:on("rednet_message", function(sender, msg, proto)
  client:onMessage(sender, msg, proto)
end)
app:every(1, function()
  client:tick()
  app:invalidate()
end)
app:every(HEARTBEAT_SECONDS, heartbeat)
app:every(NodeSync.CHECK_SECONDS, function() sync:check() end)
app:on("peripheral", attachModem)
app:on("peripheral_detach", attachModem)

attachModem()
pos = findPos()
log.info("GPS host starting at %s (version %s)",
  pos and ("%d %d %d"):format(pos.x, pos.y, pos.z) or "unknown position", VERSION)
attachModem()   -- reopen the GPS channel (gps.locate above closes it)
parallel.waitForAny(function() app:run() end, terminalUI)

if modem and modem.isOpen(CHANNEL_GPS) then modem.close(CHANNEL_GPS) end
term.setBackgroundColor(colors.black)
term.clear()
term.setCursorPos(1, 1)
print("FactoryOS GPS host stopped.")
log.info("stopped")
