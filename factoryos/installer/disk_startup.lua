-- FactoryOS installer disk (written by the main computer, services/provision.lua).
-- A small network installer: the code itself comes from main over the modem
-- (code.manifest / code.file, services/codeserver.lua), so the disk only holds
-- this file. Needs a wireless or ender modem on the new computer and main running.
--
-- Boot any computer with this disk in an attached disk drive:
--   * a fresh computer: asks what it should be, a building node (asks for the
--     building's name), a GPS host (apps/gps_host.lua) or a miner
--     (apps/miner.lua, asks for its name), downloads it from main, checks every
--     file, and starts it. Updates after that come from main.
--   * a node, GPS host or miner that's already installed: press R to reinstall,
--     rename or change role, otherwise it boots normally after a few seconds.
--   * the main computer or a pocket remote: boots normally.
-- (Pocket remotes are made by putting the pocket into main's disk drive.)
--
-- Pairing: main also writes its factory key onto the disk (auth.cfg, plus
-- lib/core/auth.lua + lib/core/sha256.lua to sign with). The key is copied
-- to /factoryos/config/auth.cfg before anything is downloaded, and every
-- request to main is signed with it (core/auth.lua). An installed node or
-- GPS host of the same factory whose key is missing or out of date (main
-- rotated it) is re-paired just by booting it with the disk in.

local DEST = "/factoryos"
local DISK = fs.getDir(shell.getRunningProgram())
package.path = "/" .. fs.combine(DISK, "lib") .. "/?.lua;" .. package.path
local hasAuth, auth = pcall(require, "core.auth")
if not hasAuth then auth = nil end
local KEY = auth and auth.load(fs.combine(DISK, "auth.cfg"))
local LOCAL_KEY = "/" .. fs.combine(DEST, "config/auth.cfg")
local PROTO = KEY and auth.protocol(KEY.id)
local HOST = KEY and auth.hostname(KEY.id)
local APPS = { node = "apps/node.lua", gps = "apps/gps_host.lua", miner = "apps/miner.lua", vein = "apps/vein.lua" }   -- core/nodefiles.lua APPS
local STARTUP = {
  node = '-- FactoryOS building node (written by the installer disk).\nshell.run("/factoryos/apps/node.lua")\n',
  gps = '-- FactoryOS GPS host (written by the installer disk).\nshell.run("/factoryos/apps/gps_host.lua")\n',
  miner = '-- FactoryOS miner (written by the installer disk).\nshell.run("/factoryos/apps/miner.lua")\n',
  vein = '-- FactoryOS vein miner (written by the installer disk).\nshell.run("/factoryos/apps/vein.lua")\n',
}

local function readFile(path)
  if not fs.exists(path) or fs.isDir(path) then return nil end
  local h = fs.open(path, "r")
  if not h then return nil end
  local data = h.readAll() or ""
  h.close()
  return data
end

local function writeFile(path, data)
  local dir = fs.getDir(path)
  if dir ~= "" and not fs.exists(dir) then fs.makeDir(dir) end
  local h = fs.open(path, "w")
  h.write(data)
  h.close()
end

local function token(path)
  local raw = readFile(path)
  raw = raw and raw:match("^%s*(.-)%s*$")
  return raw ~= "" and raw or nil
end

local function say(colour, text)
  if term.isColour() then term.setTextColor(colour) end
  print(text)
  term.setTextColor(colors.white)
end

local function bootLocal()
  for _, path in ipairs({ "/startup.lua", "/startup" }) do
    if fs.exists(path) and not fs.isDir(path) then
      shell.run(path)
      return
    end
  end
  print("No startup program on this computer.")
end

--- Wait up to `seconds` for a key; returns the char typed or nil.
local function waitKey(seconds)
  local timer = os.startTimer(seconds)
  while true do
    local ev, a = os.pullEvent()
    if ev == "char" then return a:lower() end
    if ev == "timer" and a == timer then return nil end
  end
end

--- Adler-32, as core/nodefiles.lua checksum().
local function checksum(s)
  local a, b = 1, 0
  for i = 1, #s do
    a = (a + s:byte(i)) % 65521
    b = (b + a) % 65521
  end
  return b * 65536 + a
end

local function safePath(p)
  return type(p) == "string" and p ~= "" and not p:find("..", 1, true) and not p:find("^/")
end

---------------------------------------------------------------------------
-- Talking to main (core/protocol.lua messages over rednet)
---------------------------------------------------------------------------

local function openModem()
  for _, name in ipairs(peripheral.getNames()) do
    local isModem = peripheral.hasType and peripheral.hasType(name, "modem") or peripheral.getType(name) == "modem"
    if isModem and peripheral.call(name, "isWireless") then
      rednet.open(name)
      return name
    end
  end
  return nil
end

local nextId = 0
--- Send `op` to `server` and wait for the reply. Returns ok, data.
local function call(server, op, args, timeout)
  nextId = nextId + 1
  local id = nextId
  local msg = auth.sign({ fos = 1, kind = "req", id = id, op = op, args = args or {} }, KEY)
  if server then rednet.send(server, msg, PROTO) else rednet.broadcast(msg, PROTO) end
  local deadline = os.clock() + (timeout or 5)
  while os.clock() < deadline do
    local sender, reply = rednet.receive(PROTO, math.max(0.05, deadline - os.clock()))
    if sender == nil then break end   -- timed out
    if type(reply) == "table" and reply.kind == "res" and reply.id == id
        and auth.verify(reply, sender, KEY) then
      if not server and reply.ok then return true, reply.data, sender end
      if sender == server then return reply.ok, reply.ok and reply.data or reply.err, sender end
    end
  end
  return false, "main didn't answer"
end

local function findMain()
  local id = rednet.lookup and rednet.lookup(PROTO, HOST)
  local ok, _, sender = call(id, "hello", {}, 3)
  if ok then return sender or id end
  if id then
    ok, _, sender = call(nil, "hello", {}, 3)
    if ok then return sender end
  end
  return nil
end

--- Download the `set` files from main into memory, checking each one.
--- Returns { version, files = { path = content } } or nil, error.
local function download(server, set)
  local ok, m = call(server, "code.manifest", { set = set }, 6)
  if not ok then return nil, "manifest: " .. tostring(m) end
  if type(m) ~= "table" or type(m.files) ~= "table" or not m.version then return nil, "bad manifest" end
  local got = {}
  for i, f in ipairs(m.files) do
    if not safePath(f.path) then return nil, "bad path " .. tostring(f.path) end
    write(("\r%d/%d %s"):format(i, #m.files, f.path) .. (" "):rep(10))
    local fok, d = call(server, "code.file", { path = f.path, set = set }, 6)
    if not fok then fok, d = call(server, "code.file", { path = f.path, set = set }, 6) end
    if not fok then print() return nil, f.path .. ": " .. tostring(d) end
    local content = type(d) == "table" and d.content
    if type(content) ~= "string" or #content ~= f.size or checksum(content) ~= f.sum then
      print()
      return nil, f.path .. " arrived damaged"
    end
    got[f.path] = content
  end
  print()
  return { version = m.version, files = got, count = #m.files }
end

---------------------------------------------------------------------------
-- Install
---------------------------------------------------------------------------

-- Roles with a name: the question, the default and the config it goes in.
local NAMED = {
  node = { ask = "What is this building called?", default = "Building ", file = "config/node.cfg" },
  miner = { ask = "What is this miner called?", default = "Miner ", file = "config/miner.cfg" },
  vein = { ask = "What is this vein miner called?", default = "Vein miner ", file = "config/vein.cfg" },
}

local function loadNamed(role)
  local raw = readFile(fs.combine(DEST, NAMED[role].file))
  local cfg = raw and textutils.unserialize(raw)
  return type(cfg) == "table" and cfg or {}
end

local function askRole(current)
  print("What should this computer be?")
  print("  1  Building node (reports a building to main)")
  print("  2  GPS host (needs an ender/wireless modem)")
  print("  3  Miner (drives a tracked Create: Offroad miner)")
  print("  4  Vein miner (a mining turtle)")
  local default = current == "gps" and "2" or current == "miner" and "3" or (current == "vein" or turtle) and "4" or "1"
  while true do
    write("> ")
    local answer = (read(nil, nil, nil, default) or ""):match("^%s*(.-)%s*$"):lower()
    if answer == "" then answer = default end
    if answer == "1" or answer:sub(1, 1) == "b" or answer:sub(1, 1) == "n" then return "node" end
    if answer == "2" or answer:sub(1, 1) == "g" then return "gps" end
    if answer == "3" or answer:sub(1, 1) == "m" then return "miner" end
    if answer == "4" or answer:sub(1, 1) == "v" then
      if turtle then return "vein" end
      print("That needs a mining turtle.")
    else
      print("Type 1, 2, 3 or 4.")
    end
  end
end

--- Find main and download the node files, retrying on request.
local function fetch()
  while true do
    local modem = openModem()
    local result, err
    if not modem then
      err = "No wireless or ender modem on this computer."
    else
      print("Looking for the main computer...")
      local server = findMain()
      if not server then
        err = ('Main computer not found (factory "%s"). Is it running, with a modem in range? An old disk? Make a new one on main.')
          :format(KEY.name)
      else
        print(("Downloading FactoryOS from main #%d..."):format(server))
        result, err = download(server, "node")
      end
    end
    if result then return result end
    say(colors.red, err)
    write("Press R to retry, anything else to cancel. ")
    local k = waitKey(600)
    print()
    if k ~= "r" then return nil end
  end
end

local function install(currentRole)
  term.clear()
  term.setCursorPos(1, 1)
  say(colors.cyan, "FactoryOS installer")
  print(("This is computer #%d"):format(os.getComputerID()))
  print()

  local existing = readFile("/startup.lua") or readFile("/startup")
  local ours = false
  for _, app in pairs(APPS) do ours = ours or (existing and existing:find("factoryos/" .. app, 1, true)) end
  if existing and not ours then
    say(colors.orange, "This computer already has a startup program.")
    write("Replace it with FactoryOS? (y/n) ")
    if read():lower():sub(1, 1) ~= "y" then
      print("Cancelled. Nothing was changed.")
      return false
    end
  end

  local role = askRole(currentRole)
  local name
  local named = NAMED[role]
  if named then
    local default = loadNamed(role).name or os.getComputerLabel() or (named.default .. os.getComputerID())
    print()
    print(named.ask)
    write("> ")
    name = (read(nil, nil, nil, default) or ""):match("^%s*(.-)%s*$")
    if name == "" then name = default end
  end
  print()

  -- Pair first: the download from main is signed with this key.
  auth.save(LOCAL_KEY, KEY)
  local got = fetch()
  if not got then
    print("Cancelled. Nothing was changed.")
    return false
  end
  -- Everything arrived and checked: now write it (config/ and logs/ stay).
  for path, content in pairs(got.files) do writeFile(fs.combine(DEST, path), content) end
  writeFile(fs.combine(DEST, "VERSION"), got.version .. "\n")
  writeFile(fs.combine(DEST, "SYNCED"), got.version .. "\n")
  writeFile(fs.combine(DEST, "ROLE"), role .. "\n")
  if named then
    local cfg = loadNamed(role)
    cfg.name = name
    writeFile(fs.combine(DEST, named.file), textutils.serialize(cfg))
    pcall(os.setComputerLabel, name)
  elseif not os.getComputerLabel() then
    pcall(os.setComputerLabel, "GPS " .. os.getComputerID())
  end
  if fs.exists("/startup") and not fs.isDir("/startup") then fs.delete("/startup") end
  writeFile("/startup.lua", STARTUP[role])

  say(colors.lime, ("Installed %s (%d files, %s)."):format(name and ('"' .. name .. '"') or "the GPS host",
    got.count, got.version))
  print("Take the disk out. It only runs again if you press R")
  print("while this computer starts.")
  sleep(2)
  return role
end

---------------------------------------------------------------------------

--- Give an installed computer of this factory the disk's key when its own
--- is missing or older. Returns false when it belongs to another factory.
local function pair()
  local mine = auth.load(LOCAL_KEY)
  if mine and mine.id ~= KEY.id then
    say(colors.orange, ('This computer belongs to factory "%s", the disk to "%s".'):format(mine.name, KEY.name))
    print("Press R to reinstall it for this disk's factory.")
    return false
  end
  if not mine or mine.secret ~= KEY.secret then
    auth.save(LOCAL_KEY, KEY)
    say(colors.lime, ('Paired with factory "%s"%s.'):format(KEY.name, mine and " (new key)" or ""))
  end
  return true
end

local role = token(fs.combine(DEST, "ROLE"))
local isOther = role == nil and (fs.exists(fs.combine(DEST, "apps/main.lua"))
  or fs.exists(fs.combine(DEST, "apps/pocket.lua")))

if pocket or isOther or (role and not APPS[role]) then
  bootLocal()   -- main / pocket remote: the disk is just passing through
  return
end

if not KEY then
  say(colors.red, "This installer disk has no factory key (or it is damaged).")
  print("Make a new one: put a blank floppy into the main computer's disk drive.")
  if role then
    print("Starting this computer as it is...")
    sleep(2)
    bootLocal()
  end
  return
end

if role then
  pair()
  if NAMED[role] then
    say(colors.cyan, ('FactoryOS %s "%s" is installed.'):format(role, loadNamed(role).name or "?"))
  else
    say(colors.cyan, "FactoryOS GPS host is installed.")
  end
  print("Press R to reinstall, rename or change role, or wait to start...")
  if waitKey(3) ~= "r" then
    bootLocal()
    return
  end
end

local installed = install(role)
if installed then shell.run(fs.combine(DEST, APPS[installed])) end
