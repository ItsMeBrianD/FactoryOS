-- core/nodesync.lua
-- Keeps a remote computer's code in step with the main computer: building
-- nodes and GPS hosts (file set "node", core/nodefiles.lua) and pocket
-- remotes (set "pocket", core/pocketfiles.lua).
--
-- The main computer serves its copy of each set (services/codeserver.lua):
--   code.manifest { set? } -> { version, set, files = { {path, size, sum}, ... } }
--   code.file { path, set? } -> { path, content }
-- check() asks for the manifest; when main's version differs from the one this
-- computer last synced, it downloads every file whose size or checksum differs,
-- writes them all once every download has arrived, then records the version
-- (SYNCED and VERSION). If anything changed, onUpdate(version, count) is called
-- so the app can restart into the new code (the same notice + reboot as
-- core/updater.lua). onSynced(version) runs whenever a sync completes, before
-- onUpdate (the pocket uses it to tell its updater about the VERSION it wrote).
--
--   local sync = NodeSync.new({ client = client, root = ROOT, set = "pocket",
--     onUpdate = function(version, n) ... reboot ... end })
--   app:every(NodeSync.CHECK_SECONDS, function() sync:check() end)

local nodefiles = require("core.nodefiles")
local log = require("core.log")

local NodeSync = {}
NodeSync.__index = NodeSync

NodeSync.CHECK_SECONDS = 30

function NodeSync.new(opts)
  return setmetatable({
    client = opts.client,
    root = opts.root or "/factoryos",
    set = opts.set,          -- nil = the node set (old mains only know that one)
    onUpdate = opts.onUpdate,
    onSynced = opts.onSynced,
    onStatus = opts.onStatus,
    busy = false,
    text = "waiting for main",
    ok = true,
  }, NodeSync)
end

function NodeSync:setStatus(text, ok)
  self.text, self.ok = text, ok ~= false
  if self.onStatus then pcall(self.onStatus, text, self.ok) end
end

--- Short status line for screens.
function NodeSync:status()
  return self.text, self.ok
end

function NodeSync:path(name)
  return fs.combine(self.root, name)
end

function NodeSync:fail(text)
  self.busy = false
  log.warn("sync: %s", text)
  self:setStatus("update failed: " .. text, false)
end

--- Ask main for its manifest and fetch what changed. Non-blocking.
function NodeSync:check()
  local client = self.client
  if self.busy or client.state ~= "online" then return false end
  if not client:supports("code.manifest") then
    self:setStatus("main can't send updates", false)
    return false
  end
  self.busy = true
  client:request("code.manifest", { set = self.set }, function(ok, m)
    if not ok then return self:fail(tostring(m)) end
    if type(m) ~= "table" or not m.version or type(m.files) ~= "table" then
      return self:fail("bad manifest")
    end
    -- A main from before file sets answers with the node files: never
    -- install those on a pocket.
    if self.set and m.set ~= self.set then
      return self:fail("main can't send " .. self.set .. " updates")
    end
    self:apply(m)
  end)
  return true
end

function NodeSync:apply(m)
  local synced = nodefiles.readToken(self:path(nodefiles.SYNCED_FILE))
  if m.version == synced then
    self.busy = false
    self:setStatus("up to date", true)
    return
  end

  local needed = {}
  for _, f in ipairs(m.files) do
    if not nodefiles.safePath(f.path) then return self:fail("bad path " .. tostring(f.path)) end
    if not nodefiles.matches(self.root, f) then needed[#needed + 1] = f end
  end

  if #needed == 0 then
    self:finish(m.version, 0)
    return
  end

  log.info("sync: %d file(s) changed on main (%s)", #needed, m.version)
  local got = {}
  local function fetch(i)
    if i > #needed then
      for _, f in ipairs(needed) do
        if not nodefiles.write(self:path(f.path), got[f.path]) then
          return self:fail("could not write " .. f.path)
        end
      end
      return self:finish(m.version, #needed)
    end
    local f = needed[i]
    self:setStatus(("downloading %d/%d"):format(i, #needed), true)
    self.client:request("code.file", { path = f.path, set = self.set }, function(ok, d)
      if not ok then return self:fail(f.path .. ": " .. tostring(d)) end
      local content = type(d) == "table" and d.content
      if type(content) ~= "string" or #content ~= f.size or nodefiles.checksum(content) ~= f.sum then
        return self:fail(f.path .. " arrived damaged")
      end
      got[f.path] = content
      fetch(i + 1)
    end)
  end
  fetch(1)
end

function NodeSync:finish(version, count)
  nodefiles.write(self:path(nodefiles.SYNCED_FILE), version .. "\n")
  local versionPath = self:path("VERSION")
  local before = nodefiles.readToken(versionPath)
  if before ~= version then nodefiles.write(versionPath, version .. "\n") end
  self.busy = false
  if self.onSynced then pcall(self.onSynced, version) end
  if count > 0 then
    log.info("sync: updated %d file(s) to %s", count, version)
    self:setStatus(("updated %d file(s), restarting"):format(count), true)
    if self.onUpdate then self.onUpdate(version, count) end
  else
    self:setStatus("up to date", true)
  end
end

return NodeSync
