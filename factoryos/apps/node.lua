-- apps/node.lua
-- FactoryOS building node: a computer in one factory building that reports
-- to the main computer over an ender/wireless modem and keeps its own code
-- up to date from main (core/nodesync.lua).
--
-- It reports what it can reach (directly or over wired modem), see
-- services/building.lua: kinetic gauges (main alerts on them like its own),
-- the building's Stock Ticker, and what goes in / out through its Packagers
-- (package_received / package_created events). A Colony Integrator (Advanced
-- Peripherals) adds its MineColonies colony (services/colony_reader.lua).
--
-- It can also switch generators on and off by the stress on their network
-- (services/generators.lua), over Redstone Relays, and watch their fuel tanks (services/fuel.lua).
--
-- Installed by the installer disk (installer/disk_startup.lua); settings in
-- /factoryos/config/node.cfg (name = building name, server = pin main's id).
-- Terminal: N rename the building, C set coordinates (map), L locate now,
-- G generators, U check for updates now, Q quit.
-- Position for the factory map (core/position.lua): gps.locate() at start,
-- every 60 s and on L; without a GPS fix the coordinates typed with C
-- (node.cfg `pos`) are used. GPS finds the block the modem is mounted on, so
-- `posOffset` is added to every fix (C works it out). Sent with every report.
-- "Reset all data" on main wipes this node's data/ too (services/reset.lua).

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
local Position = require("core.position")
local Building = require("services.building")
local ColonyReader = require("services.colony_reader")
local Fuel = require("services.fuel")
local Generators = require("services.generators")
local GeneratorSetup = require("ui.generator_setup")
local Reset = require("services.reset")
local NodeStatus = require("ui.node_status")
local scale = require("ui.scale")

log.init({ dir = fs.combine(ROOT, "logs"), level = "info" })
config.init(fs.combine(ROOT, "config"))

-- Factory key (config/auth.cfg, written by the installer disk): no key, no network.
local auth = require("core.auth")
do
  local key, why = auth.init(ROOT)
  if not key then
    log.warn("not paired (%s)", tostring(why))
    auth.showNotPaired("building node", why)
    return
  end
end

local cfg = config.load("node", {
  name = false,          -- building name (the installer asks for it)
  server = false,        -- main computer id, or false = find it automatically
  modem = false,         -- peripheral name to force, or false = auto
  monitor = false,       -- peripheral name to force, or false = auto
  textScale = "auto",    -- "auto" = pick from the monitor size, or a number 0.5 - 5
  resetToken = false,    -- main's last "reset all data" token (services/reset.lua)
  pos = false,           -- manual map position { x =, y =, z = } when GPS can't find this computer
  posOffset = false,     -- { x =, y =, z = } added to GPS fixes (modem block -> computer), set with C
})
if not cfg.name then
  cfg.name = os.getComputerLabel() or ("Building " .. os.getComputerID())
  config.save("node", cfg)
end

local VERSION = nodefiles.readToken(fs.combine(ROOT, "VERSION")) or "?"
local REPORT_SECONDS = 10
local GAUGE_SECONDS = 2        -- gauges are sent this often when they change

local app = App.new()
local editing = false          -- terminal is busy with a prompt
local restarting = nil         -- text while an update restart is pending
local lastReport, reportError = nil, nil
local modemName, monitor, monitorName
local applyScale   -- defined with the devices below
local building = Building.new({ root = ROOT })
local colony = ColonyReader.new()
local generators = Generators.new({
  cfg = config.load("generators", Generators.DEFAULTS),
  gauges = function() return building.gauges end,
})
local function saveGenerators() config.save("generators", generators.cfg) end
local fuel = Fuel.new({ cfg = generators.cfg, save = saveGenerators })
local colonySent, colonySentAt = 0, 0   -- reader revision main has, and when it got it
local lastGauges, lastGaugesAt = nil, 0
local report   -- defined below; the position re-reports when it changes
local position = Position.new({
  manual = cfg.pos,
  offset = cfg.posOffset,
  onChange = function(p, source)
    log.info("position %s (%s)", Position.text(p), tostring(source or "unknown"))
    if report then report() end
  end,
})

local client = net.Client.new({
  server = cfg.server or nil,
  staleAfter = 3 * REPORT_SECONDS + 5,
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
-- Reporting
---------------------------------------------------------------------------

local function peripheralList()
  local out = {}
  for _, name in ipairs(peripheral.getNames()) do
    out[#out + 1] = { name = name, type = devices.typeLabel(name) }
  end
  return out
end

function report()
  if client.state ~= "online" or not client:supports("nodes.report") then return end
  building:refreshStock()
  local gauges = building:readGauges()
  lastGauges, lastGaugesAt = textutils.serialize(gauges), os.clock()
  local pos, posSource = position:payload()
  client:request("nodes.report", {
    pos = pos,
    posSource = posSource,
    name = cfg.name,
    version = VERSION,
    uptime = math.floor(os.clock()),
    peripherals = peripheralList(),
    gauges = gauges,
    stock = building:stockPayload(),
    flow = building:flowPayload(),
    packagers = building.packagers,
    generators = generators:payload(),
    fuel = fuel:payload(),
  }, function(ok, data)
    if ok then
      lastReport, reportError = os.clock(), nil
      -- Main was reset ("Reset all data"): wipe this building's data too.
      if type(data) == "table" and Reset.applyToken(data.resetToken, {
        cfg = cfg, root = ROOT, save = function() config.save("node", cfg) end,
      }) == "reset" then
        restarting = "Data reset by main"
      end
    else
      reportError = tostring(data)
    end
    app:invalidate()
  end)
end

--- Send gauge readings between reports when they change, so main notices a
--- stalled line within a couple of seconds.
local function sendGauges()
  if client.state ~= "online" or not client:supports("nodes.gauges") then return end
  if #building.gauges == 0 then return end
  local gauges = building:readGauges()
  local text = textutils.serialize(gauges)
  if text == lastGauges and os.clock() - lastGaugesAt < REPORT_SECONDS then return end
  lastGauges, lastGaugesAt = text, os.clock()
  client:request("nodes.gauges", { gauges = gauges })
end

--- Send colony data when it changed, and every 30 s so main knows it's fresh.
local COLONY_SECONDS = 30
local colonyPending = false
local function sendColony()
  if not colony.fastAt or colonyPending then return end   -- nothing read yet
  if client.state ~= "online" or not client:supports("nodes.colony") then return end
  local revision = colony.revision
  if revision == colonySent and (not colony.data or os.clock() - colonySentAt < COLONY_SECONDS) then return end
  colonyPending = true
  client:request("nodes.colony", { colony = colony.data or false }, function(ok)
    colonyPending = false
    if ok then colonySent, colonySentAt = revision, os.clock() end
  end)
end

-- Report and look for updates as soon as main is found.
client.onState = function(state)
  if state == "online" then
    colonySent = -1   -- main may have restarted: send the colony again
    report()
    sync:check()
  end
  app:invalidate()
end

---------------------------------------------------------------------------
-- Devices
---------------------------------------------------------------------------

--- Text scale for the status monitor (re-run when the monitor is resized).
function applyScale()
  if not monitor then return end
  local ok, err = pcall(scale.apply, monitor, cfg.textScale, NodeStatus.MIN_W, NodeStatus.MIN_H)
  if not ok then log.warn("monitor scale: %s", tostring(err)) end
end

local function attachDevices()
  local _, mName = devices.find("modem", cfg.modem or nil)
  if mName ~= modemName then
    modemName = mName
    client:open(mName)
    if mName then client:connect() end
  end
  building:attach()
  monitor, monitorName = devices.find("monitor", cfg.monitor or nil)
  applyScale()
  app:invalidate()
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------

--- Link state as wordings (longest first) and a colour.
local function linkText()
  if not modemName then return { "no modem attached", "no modem" }, colors.red end
  if client.state == "online" then
    local ms = client.latency and (" " .. math.floor(client.latency * 1000) .. "ms") or ""
    return { ("online, main #%d%s"):format(client.server, ms),
      ("online, main #%d"):format(client.server), ("online #%d"):format(client.server), "online" },
      colors.lime
  end
  if client.state == "searching" then return { "looking for main...", "searching..." }, colors.orange end
  return { "offline" }, colors.red
end

local function line(target, label, text, colour)
  target.setTextColor(colors.lightGray)
  target.write(label)
  target.setTextColor(colour or colors.white)
  target.write(text)
  local _, y = target.getCursorPos()
  target.setCursorPos(1, y + 1)
end

local function drawTerminal()
  term.setBackgroundColor(colors.black)
  term.clear()
  term.setCursorPos(1, 1)
  term.setTextColor(colors.cyan)
  term.write("FactoryOS node")
  term.setTextColor(colors.lightGray)
  term.write(("  v%s  #%d"):format(VERSION, os.getComputerID()))
  term.setCursorPos(1, 3)
  line(term, "Building  ", cfg.name, colors.yellow)
  local text, colour = linkText()
  line(term, "Main      ", text[1], colour)
  if reportError then
    line(term, "Report    ", reportError, colors.red)
  elseif lastReport then
    line(term, "Report    ", util.formatAge(os.clock() - lastReport) .. " ago", colors.white)
  else
    line(term, "Report    ", "not yet", colors.lightGray)
  end
  local stext, sok = sync:status()
  line(term, "Updates   ", stext, sok and colors.white or colors.red)
  local p, source = position:get()
  line(term, "Position  ", p and (Position.text(p) .. (source == "gps" and "  (GPS)" or "  (typed in, C)"))
    or (position.located and "unknown: no GPS fix, press C" or "locating..."),
    p and colors.white or colors.lightGray)

  local f = building.flow:summary(10)
  line(term, "Packagers ", #building.packagers == 0 and "none (no in/out counts)"
    or ("%d   last 10m: in %s, out %s"):format(#building.packagers,
      util.formatCount(f.inTotal), util.formatCount(f.outTotal)),
    #building.packagers == 0 and colors.lightGray or colors.white)
  local s = building:stockPayload()
  line(term, "Stock     ", s and (s.error and ("error: " .. s.error)
    or ("%d kinds, %s items"):format(s.kinds, util.formatCount(s.total))) or "no Stock Ticker",
    s and not s.error and colors.white or colors.lightGray)
  line(term, "Gauges    ", #building.gauges == 0 and "none" or tostring(#building.gauges),
    #building.gauges == 0 and colors.lightGray or colors.white)

  local gens = generators:payload()
  if gens then
    line(term, "Generators ", ("%d of %d running"):format(gens.running, gens.total)
      .. (gens.problem and ", " .. gens.problem or gens.percent and (", load %d%%"):format(gens.percent) or ""),
      gens.problem and colors.red or colors.white)
  end

  local tank = Fuel.worst(fuel:payload())
  if tank then
    line(term, "Fuel      ", util.fit(Fuel.wordings(tank), 30) .. (#generators.cfg.tanks > 1 and " (" .. util.truncate(tank.name, 8) .. ")" or ""),
      (tank.state == "ok" or tank.state == "reading") and colors.white or tank.state == "low" and colors.orange or colors.red)
  end

  if colony.data then
    line(term, "Colony    ", colony.data.error or ("%s, %d requests"):format(colony.data.name,
      colony.data.requestTotal or 0), colony.data.error and colors.orange or colors.white)
  end

  local list = peripheralList()
  local _, y = term.getCursorPos()
  term.setCursorPos(1, y + 1)
  line(term, "Peripherals ", tostring(#list), colors.white)
  local _, h = term.getSize()
  for i, p in ipairs(list) do
    local _, cy = term.getCursorPos()
    if cy > h - 2 then
      line(term, "  ", ("... %d more"):format(#list - i + 1), colors.lightGray)
      break
    end
    line(term, "  ", ("%-22s %s"):format(util.truncate(p.name, 22), p.type), colors.white)
  end

  term.setCursorPos(1, h)
  term.setTextColor(colors.yellow)
  term.write(restarting and (restarting .. ", restarting...") or "N name C xyz L locate G generators U update Q quit")
  term.setTextColor(colors.white)
end

local function drawMonitor()
  if not monitor then return end
  local link, linkColour = linkText()
  local flow
  if #building.packagers > 0 then
    local f = building.flow:summary(10)
    flow = { inPerMin = f.inTotal / 10, outPerMin = f.outTotal / 10 }
  end
  NodeStatus.draw(monitor, {
    name = cfg.name, link = link, linkColour = linkColour, flow = flow, restarting = restarting,
    generators = generators:payload(), fuel = Fuel.worst(fuel:payload()),
  })
end

app:setRenderer(function()
  if not editing then drawTerminal() end
  local ok, err = pcall(drawMonitor)
  if not ok then log.warn("monitor: %s", tostring(err)) end
end)

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

app:on("rednet_message", function(sender, msg, proto)
  client:onMessage(sender, msg, proto)
end)

app:every(1, function()
  client:tick()
  app:invalidate()
end)
app:every(REPORT_SECONDS, report)
app:every(GAUGE_SECONDS, sendGauges)
app:every(GAUGE_SECONDS, sendColony)
app:every(60, function() building.flow:save() end)
app:every(1, function()
  if generators:step() then report() end
end)

-- Packager events: (attachmentName, package). In = unpacked here, out = packed here.
app:on("package_received", function(source, pkg)
  building:onPackage("in", source, pkg)
  app:invalidate()
end)
app:on("package_created", function(source, pkg)
  building:onPackage("out", source, pkg)
  app:invalidate()
end)
app:every(NodeSync.CHECK_SECONDS, function() sync:check() end)

local function onPeripheralChange()
  attachDevices()
  report()
end
app:on("peripheral", onPeripheralChange)
app:on("peripheral_detach", onPeripheralChange)
app:on("monitor_resize", function(side)
  if side == monitorName then applyScale() end
  app:invalidate()
end)

---------------------------------------------------------------------------
-- Terminal keys (runs alongside the app loop)
---------------------------------------------------------------------------

local function rename()
  editing = true
  term.setBackgroundColor(colors.black)
  term.clear()
  term.setCursorPos(1, 1)
  term.setTextColor(colors.cyan)
  print("Rename building")
  term.setTextColor(colors.white)
  write("> ")
  local name = (read(nil, nil, nil, cfg.name) or ""):match("^%s*(.-)%s*$")
  if name ~= "" and name ~= cfg.name then
    log.info("renamed %s -> %s", cfg.name, name)
    cfg.name = name
    config.save("node", cfg)
    pcall(os.setComputerLabel, name)
    report()
  end
  editing = false
  app:invalidate()
end

--- C: this building's real coordinates for the map. With a GPS fix the
--- difference to the fix becomes `posOffset` (GPS finds the block the
--- wireless modem is on, not the computer); without one they are used as-is.
local function setCoords()
  editing = true
  term.setBackgroundColor(colors.black)
  term.clear()
  term.setCursorPos(1, 1)
  term.setTextColor(colors.cyan)
  print("Building position (factory map)")
  term.setTextColor(colors.white)
  local raw = position.raw
  if raw then
    print(("GPS fix: %s (the modem's block)"):format(Position.text(raw)))
    print(("Offset now: %s"):format(cfg.posOffset and Position.text(cfg.posOffset) or "none"))
    print("Type this computer's real x y z to")
    print("store the difference as its offset.")
  else
    print("No GPS fix: the position you type is")
    print("used as-is.")
  end
  print("F3 + look at the computer: \"Targeted Block\".")
  print("\"o dx dy dz\" sets only the offset,")
  print("\"-\" clears, Enter keeps.")
  print()
  local current = position:get()
  while true do
    write("x y z> ")
    local text = read(nil, nil, nil, current and Position.text(current) or nil) or ""
    local res, why = Position.interpret(text, raw)
    if res then
      if res.manual ~= nil then
        cfg.pos = res.manual or false
        position:setManual(res.manual or nil)
      end
      if res.offset ~= nil then
        cfg.posOffset = res.offset or false
        position:setOffset(res.offset or nil)
      end
      config.save("node", cfg)
      log.info("position set: manual %s, offset %s", cfg.pos and Position.text(cfg.pos) or "none",
        cfg.posOffset and Position.text(cfg.posOffset) or "none")
      break
    end
    if why == "empty" then break end
    term.setTextColor(colors.red)
    print("Type three whole numbers, e.g. 120 64 -40")
    term.setTextColor(colors.white)
  end
  editing = false
  app:invalidate()
end

--- G: the generator setup page. Switching goes on while it's open.
local function generatorSetup()
  editing = true
  GeneratorSetup.run(generators, fuel, saveGenerators)
  editing = false
  report()
  app:invalidate()
end

local function terminalLoop()
  while true do
    local _, ch = os.pullEvent("char")
    ch = ch:lower()
    if ch == "q" then return end
    if ch == "n" then rename() end
    if ch == "c" then setCoords() end
    if ch == "l" then Position.requestLocate(); app:invalidate() end
    if ch == "g" then generatorSetup() end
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

log.info("node %q starting (version %s)", cfg.name, VERSION)
app:on("terminate", function() building.flow:save() end)
attachDevices()
-- The locate runs in its own coroutine: gps.locate waits for modem
-- messages and would otherwise hold up the app loop for 2 s.
local ran, failure = pcall(parallel.waitForAny, function() app:run() end, terminalUI, function()
  position:loop(Position.EVERY, function(err) log.warn("locate: %s", tostring(err)) end)
end, function()
  fuel:loop(function() report() app:invalidate() end)   -- waits for the server too
end, function()
  -- Colony reads wait for the server too, so they get their own coroutine.
  while true do
    local ok, err = pcall(colony.step, colony)
    if not ok then
      if tostring(err):find("Terminated", 1, true) then error(err, 0) end
      log.warn("colony: %s", tostring(err))
    end
    sleep(1)
  end
end)

generators:stop()   -- whatever ended it: relays would keep generators off
if not ran and not tostring(failure):find("Terminated", 1, true) then
  log.error("stopped: %s", tostring(failure))
  error(failure, 0)
end
if monitor then monitor.clear() end
term.setBackgroundColor(colors.black)
term.clear()
term.setCursorPos(1, 1)
print("FactoryOS node stopped.")
log.info("stopped")
