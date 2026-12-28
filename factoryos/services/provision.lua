-- services/provision.lua
-- Turns blank floppies into FactoryOS node installer disks, and pocket
-- computers into FactoryOS pocket remotes.
--
-- Put a disk drive next to the main computer and insert a blank floppy. The
-- main computer writes the network installer (installer/disk_startup.lua ->
-- <disk>/startup.lua, about 10 KB) onto it and labels it "FactoryOS
-- Installer". Boot a fresh computer with that disk in an attached drive and
-- it asks whether to install a building node or a GPS host, then downloads
-- the node files (core/nodefiles.lua) from main over the modem, the same way
-- nodes update (services/codeserver.lua). So the disk stays small whatever
-- the size of FactoryOS; the new computer needs a wireless/ender modem.
--
-- Disks that already hold other files are never touched. An installer disk
-- left in the drive is refreshed whenever main's version or factory key
-- changes, so it never installs stale code or an old key.
--
-- PAIRING (core/auth.lua): main is the only computer that hands out the
-- factory key. Installer disks carry it (<disk>/auth.cfg, with
-- lib/core/auth.lua + lib/core/sha256.lua for the installer to sign with),
-- and pocket remotes get <pocket>/factoryos/config/auth.cfg. Anyone holding
-- an installer disk can join the factory, so keep them safe; rotating the
-- key (Factory menu) makes old disks useless.
--
-- POCKET REMOTES: put a pocket computer (advanced, with an ender/wireless
-- modem) into the same drive. CC:Tweaked mounts a computer's own drive when
-- the computer item is in a disk drive, just like a floppy. Main copies the
-- pocket files (core/pocketfiles.lua) to /factoryos on it, writes ROLE
-- "pocket", SYNCED/VERSION, a REMOTE install token and /startup.lua, labels
-- it ("Remote 3") and records it in services/remotes.lua. config/ on the
-- pocket (pocket.cfg, sound.cfg) is never touched (except config/auth.cfg,
-- the factory key, which is always brought up to date), and nothing on the pocket
-- is ever deleted: only the pocket's code files are (over)written, and only
-- after every one of them has been read from main (if main is missing one,
-- nothing on the pocket changes). After that it updates itself over the
-- modem (core/nodesync.lua, set "pocket").
--
-- A pocket that already has FactoryOS (ROLE pocket, or apps/pocket.lua) is
-- not changed when it's put in the drive; reinstall it from main's terminal
-- (I Installer disk > pick the drive > Install), which calls
-- check(side, { force = true }).
--
-- Floppy or computer? disk.getID() is the floppy's disk id and nil for any
-- computer item (pocket, computer, turtle: the drive's getDiskID only reads a
-- floppy's id). The drive can't say which kind of computer it holds, so a
-- computer is only made a remote when its drive is blank or already a
-- remote; FactoryOS nodes / GPS hosts / main and anything with other files
-- are left alone.
--
--   local provision = Provision.new({ root = ROOT, version = fn,
--     remotes = remotes,   -- services/remotes.lua (optional)
--     onEvent = function(level, text, kind) ... end })   -- kind: "remote" for remotes
--   app:on("disk", function(side) provision:check(side) end)

local nodefiles = require("core.nodefiles")
local pocketfiles = require("core.pocketfiles")
local auth = require("core.auth")
local log = require("core.log")

local Provision = {}
Provision.__index = Provision

Provision.LABEL = "FactoryOS Installer"
Provision.MARKER = ".factoryos-installer"   -- holds the version written
Provision.INSTALLER = "installer/disk_startup.lua"
Provision.LIB = { "core/auth.lua", "core/sha256.lua" }   -- copied to <disk>/lib/ for the installer

--- Marker text: the version and the key the disk was written with.
function Provision.markerToken(version)
  return version .. "|" .. (auth.fingerprint() or "nokey")
end
local markerToken = Provision.markerToken

--- Give the pocket mounted at `mount` main's factory key if it doesn't have
--- it yet. Returns true when it was written.
local function pairPocket(mount)
  local key = auth.key()
  if not key then return false end
  local path = fs.combine(mount, "factoryos/" .. auth.FILE)
  local have = auth.load(path)
  if have and have.id == key.id and have.secret == key.secret and have.name == key.name then return false end
  return auth.save(path, key)
end

function Provision.new(opts)
  return setmetatable({
    root = opts.root or "/factoryos",
    version = opts.version,
    remotes = opts.remotes,
    onEvent = opts.onEvent,
    last = nil,   -- last status text, for the terminal
  }, Provision)
end

function Provision:emit(level, text, kind)
  self.last = text
  if level == "error" then log.warn("provision: %s", text) else log.info("provision: %s", text) end
  if self.onEvent then pcall(self.onEvent, level, text, kind) end
end

--- What is in drive `side`: "floppy", "computer" (a pocket / computer /
--- turtle item, whose own drive is mounted) or nil (empty, music disc...).
function Provision.mediaKind(side)
  if not disk or not disk.isPresent(side) or not disk.hasData(side) then return nil end
  local ok, id = pcall(disk.getID, side)
  if ok and id ~= nil then return "floppy" end
  return "computer"
end

local IGNORED = { [".settings"] = true }   -- CC writes this on any computer

--- What a computer's drive (mounted at `mount`) holds:
--- { state = "blank"|"remote"|"node"|"main"|"other", synced, uid }
function Provision.computerState(mount)
  local root = fs.combine(mount, "factoryos")
  local role = nodefiles.readToken(fs.combine(root, nodefiles.ROLE_FILE))
  local st = {
    synced = nodefiles.readToken(fs.combine(root, nodefiles.SYNCED_FILE)),
    uid = nodefiles.readToken(fs.combine(root, pocketfiles.REMOTE_FILE)),
  }
  if role == pocketfiles.ROLE or (role == nil and fs.exists(fs.combine(root, pocketfiles.APP))) then
    st.state = "remote"
  elseif nodefiles.APPS[role] then
    st.state = "node"
  elseif fs.exists(fs.combine(root, "apps/main.lua")) then
    st.state = "main"
  else
    st.state = "blank"
    for _, name in ipairs(fs.list(mount)) do
      if not IGNORED[name] then st.state = "other" end
    end
  end
  return st
end

local SKIP_TEXT = {
  node = "That computer is a FactoryOS building node, GPS host or miner, left alone.",
  main = "That computer runs FactoryOS main, left alone.",
  other = "That computer has other files, left alone. Use a new pocket computer.",
}

--- Install or refresh the pocket remote on the computer in drive `side`.
--- Returns "remote", "remote-refreshed", "remote-current", "remote-exists"
--- (installed already, needs force), "skipped" or nil (error, nothing changed).
function Provision:checkRemote(side, mount, force)
  local version = (self.version and self.version()) or "dev"
  local st = Provision.computerState(mount)
  if SKIP_TEXT[st.state] then
    self:emit("warn", SKIP_TEXT[st.state], "remote")
    return "skipped"
  end
  if not auth.key() then
    self:emit("error", "Main has no factory key (config/auth.cfg), can't pair a remote.", "remote")
    return nil
  end
  local known = self.remotes and st.uid and self.remotes:findUid(st.uid)
  if st.state == "remote" and not force then
    local name = known and known.label or disk.getLabel(side) or "This pocket"
    if pairPocket(mount) then
      self:emit("info", ('Remote "%s" paired with %s (factory key written). Take it out.')
        :format(name, auth.name()), "remote")
      return "remote-paired"
    end
    if st.synced == version then
      self:emit("info", ('Remote "%s" is up to date (v%s). Take it out.'):format(name, version), "remote")
      return "remote-current"
    end
    self:emit("warn", ('"%s" already has FactoryOS (v%s), left as is: it updates over the modem. To reinstall, use I Installer disk on main.')
      :format(name, tostring(st.synced or "?")), "remote")
    return "remote-exists"
  end

  -- Read everything first: a file main can't read aborts with nothing changed.
  local manifest = nodefiles.manifest(self.root, pocketfiles.list(self.root))
  if #manifest.missing > 0 then
    self:emit("error", "Can't install a remote: main is missing " .. manifest.missing[1]
      .. ". Nothing on the pocket was changed.", "remote")
    return nil
  end
  local contents = {}
  for _, f in ipairs(manifest.files) do
    contents[f.path] = nodefiles.read(fs.combine(self.root, f.path))
    if not contents[f.path] then
      self:emit("error", "Can't install a remote: can't read " .. f.path .. ". Nothing on the pocket was changed.", "remote")
      return nil
    end
  end
  local free = fs.getFreeSpace(mount)
  if type(free) == "number" then
    -- Files being replaced free their space first.
    for _, f in ipairs(manifest.files) do
      local old = fs.combine(mount, "factoryos/" .. f.path)
      if fs.exists(old) then free = free + (fs.getSize(old) or 0) end
    end
    if free < manifest.bytes + 1024 then
      self:emit("error", ("Not enough space on that pocket (%d KB free, need %d KB)")
        :format(math.floor(free / 1024), math.ceil((manifest.bytes + 1024) / 1024)), "remote")
      return nil
    end
  end

  local dest = fs.combine(mount, "factoryos")
  for _, f in ipairs(manifest.files) do
    if not nodefiles.write(fs.combine(dest, f.path), contents[f.path]) then
      self:emit("error", "Installing the remote failed at " .. f.path, "remote")
      return nil
    end
  end
  local uid = st.uid or (self.remotes and self.remotes.newUid and self.remotes.newUid())
    or ("%x"):format(os.epoch("utc"))
  nodefiles.write(fs.combine(dest, nodefiles.ROLE_FILE), pocketfiles.ROLE .. "\n")
  nodefiles.write(fs.combine(dest, nodefiles.SYNCED_FILE), version .. "\n")
  nodefiles.write(fs.combine(dest, "VERSION"), version .. "\n")
  nodefiles.write(fs.combine(dest, pocketfiles.REMOTE_FILE), uid .. "\n")
  pairPocket(mount)
  local startupPath = fs.combine(mount, "startup.lua")
  local startup = nodefiles.read(startupPath)
  if not startup or startup:find("factoryos/apps/pocket.lua", 1, true) then
    nodefiles.write(startupPath, pocketfiles.STARTUP)
  end

  -- Name it: the registry's label for a remote main knows, else the
  -- pocket's own label, else the next "Remote N".
  local diskLabel = disk.getLabel(side)
  local label = (known and known.label) or diskLabel
  local entry = self.remotes and self.remotes:installed(uid, label, version)
  label = (entry and entry.label) or label or "FactoryOS Remote"
  if diskLabel ~= label then pcall(disk.setLabel, side, label) end

  local refreshed = st.state == "remote"
  self:emit("info", ('Remote "%s" %s (v%s). Take it out of %s.')
    :format(label, refreshed and "updated" or "installed", version, side), "remote")
  return refreshed and "remote-refreshed" or "remote"
end

local function deleteTree(path)
  if fs.exists(path) then fs.delete(path) end
end

--- Look at the disk in drive `side`. Returns "written", "refreshed",
--- "current", "skipped" or nil (no floppy) for floppies, and the
--- checkRemote() results for a pocket computer. opts.force: reinstall a
--- pocket that already has FactoryOS (terminal menu only).
function Provision:check(side, opts)
  local kind = Provision.mediaKind(side)
  if not kind then return nil end
  local mount = disk.getMountPath(side)
  if not mount then return nil end
  if kind == "computer" then return self:checkRemote(side, mount, opts and opts.force) end

  local marker = fs.combine(mount, Provision.MARKER)
  local isInstaller = fs.exists(marker)
  local version = (self.version and self.version()) or "dev"

  if not isInstaller and #fs.list(mount) > 0 then
    local label = disk.getLabel(side)
    local what = label and ('Disk "' .. label .. '"') or "Disk"
    self:emit("warn", ("%s in %s has files, left alone. Use a blank floppy."):format(what, side))
    return "skipped"
  end
  local key = auth.key()
  if not key then
    self:emit("error", "Can't make installer: main has no factory key (config/auth.cfg)")
    return nil
  end
  if isInstaller and nodefiles.readToken(marker) == markerToken(version) then return "current" end

  local installer = nodefiles.read(fs.combine(self.root, Provision.INSTALLER))
  if not installer then
    self:emit("error", "Can't make installer: main is missing " .. Provision.INSTALLER)
    return nil
  end
  local lib, libBytes = {}, 0
  for _, path in ipairs(Provision.LIB) do
    lib[path] = nodefiles.read(fs.combine(self.root, path))
    if not lib[path] then
      self:emit("error", "Can't make installer: main is missing " .. path)
      return nil
    end
    libBytes = libBytes + #lib[path]
  end
  local keyText = auth.serialize(key)

  -- Older installer disks also carried a copy of the node files; this
  -- disk is ours (marker), so drop that copy.
  if isInstaller then deleteTree(fs.combine(mount, "factoryos")) end
  local free = fs.getFreeSpace(mount)
  local old = 0
  if isInstaller then
    for _, path in ipairs({ "startup.lua", auth.DISK_FILE, "lib/" .. Provision.LIB[1], "lib/" .. Provision.LIB[2] }) do
      local p = fs.combine(mount, path)
      if fs.exists(p) then old = old + (fs.getSize(p) or 0) end
    end
  end
  local need = #installer + libBytes + #keyText + 512
  if type(free) == "number" and free + old < need then
    self:emit("error", ("Disk in %s is too small (%d KB free, need %d KB)")
      :format(side, math.floor(free / 1024), math.ceil(need / 1024)))
    return nil
  end

  nodefiles.write(fs.combine(mount, "startup.lua"), installer)
  for path, content in pairs(lib) do nodefiles.write(fs.combine(mount, "lib/" .. path), content) end
  nodefiles.write(fs.combine(mount, auth.DISK_FILE), keyText)
  nodefiles.write(marker, markerToken(version) .. "\n")
  pcall(disk.setLabel, side, Provision.LABEL)

  if isInstaller then
    log.info("provision: refreshed installer disk in %s to %s", side, version)
    self.last = ("Installer disk in %s updated to %s"):format(side, version)
    return "refreshed"
  end
  self:emit("info", ("Installer disk ready in %s. Put it in a drive next to a new computer (building node, GPS host or miner, with a wireless modem) and turn it on. It holds the factory key: keep it safe.")
    :format(side))
  return "written"
end

--- Check every attached disk drive.
function Provision:scan(driveNames)
  for _, name in ipairs(driveNames or {}) do
    local ok, err = pcall(self.check, self, name)
    if not ok then self:emit("error", "Disk in " .. name .. ": " .. tostring(err)) end
  end
end

return Provision
