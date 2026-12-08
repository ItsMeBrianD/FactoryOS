-- core/pocketlink.lua
-- A pocket remote's link with the main computer, apart from the UI:
--   * heartbeat: remotes.heartbeat { uid, label, version, uptime } every 30 s
--     (services/remotes.lua). Main owns the remote's name: when the reply's
--     label differs, the pocket relabels itself.
--   * code sync: pulls the "pocket" file set from main (core/nodesync.lua)
--     when it connects and every NodeSync.CHECK_SECONDS; reboots into new
--     code when files changed.
--
--   local link = PocketLink.new({ client = client, root = ROOT, updater = updater,
--     after = function(s, fn) app:after(s, fn) end,
--     toast = function(text, level, seconds) ... end })
--   app:every(1, function() link:tick() end)

local NodeSync = require("core.nodesync")
local nodefiles = require("core.nodefiles")
local pocketfiles = require("core.pocketfiles")
local log = require("core.log")

local PocketLink = {}
PocketLink.__index = PocketLink

PocketLink.HEARTBEAT_SECONDS = 30
PocketLink.RESTART_SECONDS = 3

function PocketLink.new(opts)
  local self = setmetatable({
    client = opts.client,
    root = opts.root or "/factoryos",
    updater = opts.updater,
    after = opts.after,
    toast = opts.toast,
    reboot = opts.reboot or os.reboot,
    clock = opts.clock or os.clock,
    heartbeatSeconds = PocketLink.HEARTBEAT_SECONDS,
    lastBeat = nil,
    lastSync = nil,
    wasOnline = false,
  }, PocketLink)
  self.uid = nodefiles.readToken(fs.combine(self.root, pocketfiles.REMOTE_FILE))
  self.sync = NodeSync.new({
    client = self.client,
    root = self.root,
    set = pocketfiles.SET,
    onSynced = function(version)
      -- The sync just wrote VERSION itself: the updater needn't restart for it.
      if self.updater then self.updater.version = version end
    end,
    onUpdate = function(version, count)
      if self.updater then self.updater.restarting = true end
      if self.toast then
        pcall(self.toast, ("Updated %d file(s) (%s), restarting..."):format(count, version), "warn",
          PocketLink.RESTART_SECONDS + 2)
      end
      if self.after then self.after(PocketLink.RESTART_SECONDS, self.reboot) else self.reboot() end
    end,
  })
  return self
end

function PocketLink:version()
  return nodefiles.readToken(fs.combine(self.root, "VERSION"))
end

--- Send a heartbeat now (when main supports it).
function PocketLink:heartbeat()
  local client = self.client
  if client.state ~= "online" or not client:supports("remotes.heartbeat") then return false end
  self.lastBeat = self.clock()
  client:request("remotes.heartbeat", {
    uid = self.uid,
    label = os.getComputerLabel and os.getComputerLabel() or nil,
    version = self:version(),
    uptime = self.clock(),
  }, function(ok, reply)
    if not ok or type(reply) ~= "table" then return end
    if tonumber(reply.heartbeatSeconds) then self.heartbeatSeconds = tonumber(reply.heartbeatSeconds) end
    local label = reply.label
    if type(label) == "string" and label ~= "" and os.getComputerLabel
        and os.getComputerLabel() ~= label then
      log.info("main renamed this remote to %s", label)
      pcall(os.setComputerLabel, label)
    end
  end)
  return true
end

--- Call every second: heartbeat + sync on connect and on their schedules.
function PocketLink:tick()
  local online = self.client.state == "online"
  local now = self.clock()
  if online and not self.wasOnline then
    self:heartbeat()
    self.sync:check()
    self.lastSync = now
  elseif online then
    if not self.lastBeat or now - self.lastBeat >= self.heartbeatSeconds then self:heartbeat() end
    if not self.lastSync or now - self.lastSync >= NodeSync.CHECK_SECONDS then
      self.lastSync = now
      self.sync:check()
    end
  end
  self.wasOnline = online
end

--- Short status of code updates ("up to date", "downloading 2/5", ...).
function PocketLink:status()
  return self.sync:status()
end

return PocketLink
