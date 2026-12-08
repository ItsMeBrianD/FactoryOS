-- apps/pocket_update.lua
-- Recovery for a pocket remote: fetch the pocket code from main and restart.
-- /startup.lua runs this when apps/pocket.lua stops with an error (e.g. it
-- needs a module this pocket doesn't have yet); you can also run it by hand.
-- Uses only core/ modules (net, nodesync), so it works when the app doesn't.

local ROOT = "/" .. fs.getDir(fs.getDir(shell.getRunningProgram()))
package.path = ROOT .. "/?.lua;" .. ROOT .. "/?/init.lua;" .. package.path

local log = require("core.log")
local devices = require("core.devices")
local net = require("core.net")
local NodeSync = require("core.nodesync")
local pocketfiles = require("core.pocketfiles")

log.init({ dir = fs.combine(ROOT, "logs"), file = "pocket.log", level = "info" })

local auth = require("core.auth")
local paired, why = auth.init(ROOT)
if not paired then
  auth.showNotPaired("pocket remote", why)
  return
end

local TIMEOUT = 20
local _, modem = devices.find("modem")
if not modem then
  print("No wireless modem: can't reach main.")
  return
end

local client = net.Client.new({ timeout = 3 })
local result
local sync = NodeSync.new({
  client = client, root = ROOT, set = pocketfiles.SET,
  onUpdate = function(version, n) result = ("updated %d file(s) to %s"):format(n, version) end,
})
client:open(modem)
client:connect()
print("Looking for main...")

local deadline = os.clock() + TIMEOUT
local timer = os.startTimer(1)
local started = false
while os.clock() < deadline and not result do
  local ev, a, b, c = os.pullEvent()
  if ev == "rednet_message" then client:onMessage(a, b, c) end
  if ev == "timer" and a == timer then
    client:tick()
    timer = os.startTimer(1)
  end
  if client.state == "online" and not started then
    started = true
    print("Connected to main #" .. tostring(client.server) .. ", checking code...")
    sync:check()
  end
  if started and not sync.busy then
    local text = sync:status()
    if not result then result = text end
  end
end

print(result or "Main didn't answer.")
if result and result:find("^updated") then
  print("Restarting...")
  sleep(2)
  os.reboot()
end
