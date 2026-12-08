-- core/updater.lua
-- Restarts the computer when FactoryOS is updated.
--
-- Installers write a new token into <root>/VERSION after copying files
-- (see bump-version.sh in the save's computercraft folder). Each computer
-- remembers the token it booted with and polls the file; when it changes
-- the computer shows a notice and reboots, so startup.lua loads the new code.
--
--   local updater = Updater.new({
--     root = ROOT,
--     isBusy = function() return actions:busy() end,   -- optional
--     notify = function(version) ... end,              -- optional, draw a notice
--   })
--   app:every(Updater.CHECK_SECONDS, function()
--     if updater:check() then app:after(Updater.NOTICE_SECONDS, os.reboot) end
--   end)
--
-- A restart waits while isBusy() is true (an action mid-send, someone in the
-- terminal editor), but never longer than maxWaitSeconds.

local log = require("core.log")

local Updater = {}
Updater.__index = Updater

Updater.CHECK_SECONDS = 10    -- how often to look at VERSION
Updater.NOTICE_SECONDS = 3    -- how long the "updating" notice shows
Updater.MAX_WAIT_SECONDS = 300

local function readVersion(path)
  if not fs.exists(path) then return nil end
  local handle = fs.open(path, "r")
  if not handle then return nil end
  local raw = handle.readAll() or ""
  handle.close()
  raw = raw:match("^%s*(.-)%s*$")
  if raw == "" then return nil end
  return raw
end

function Updater.new(opts)
  local self = setmetatable({
    path = opts.path or fs.combine(opts.root or "/factoryos", "VERSION"),
    isBusy = opts.isBusy,
    notify = opts.notify,
    maxWait = opts.maxWaitSeconds or Updater.MAX_WAIT_SECONDS,
    clock = opts.clock or os.clock,
    pendingSince = nil,
    restarting = false,
  }, Updater)
  self.version = readVersion(self.path)
  return self
end

--- The version this computer booted with (nil when no VERSION file).
function Updater:current()
  return self.version
end

--- Look for a new version. Returns true (once) when the caller should reboot.
function Updater:check()
  if self.restarting then return false end
  local latest = readVersion(self.path)
  if latest == nil or latest == self.version then
    self.pendingSince = nil
    return false
  end

  local now = self.clock()
  if not self.pendingSince then
    self.pendingSince = now
    log.info("update %s found (running %s)", latest, tostring(self.version))
  end

  local ok, busy = pcall(function() return self.isBusy and self.isBusy() end)
  busy = ok and busy
  if busy and now - self.pendingSince < self.maxWait then return false end

  self.restarting = true
  self.latest = latest
  log.info("restarting for update %s%s", latest, busy and " (gave up waiting)" or "")
  if self.notify then
    local nok, err = pcall(self.notify, latest)
    if not nok then log.warn("update notice: %s", tostring(err)) end
  end
  return true
end

return Updater
