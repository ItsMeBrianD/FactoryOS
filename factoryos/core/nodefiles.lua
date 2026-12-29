-- core/nodefiles.lua
-- What a building node runs, and helpers to copy / compare those files.
--
-- One list is shared by everything that moves node code around (pocket
-- remotes have their own list in core/pocketfiles.lua, same helpers):
--   services/codeserver.lua   (main computer serves these files over rednet)
--   services/provision.lua    (main computer writes them onto installer disks)
--   core/nodesync.lua         (node downloads the ones that changed)
--
-- The same files serve every remote role: building nodes (apps/node.lua), GPS
-- hosts (apps/gps_host.lua), miners (apps/miner.lua) and vein mining turtles
-- (apps/vein.lua); /factoryos/ROLE says which one a computer is.
-- Paths are relative to the FactoryOS root (/factoryos). Add a file here when
-- one of those apps starts requiring a new module.

local nodefiles = {}

--- Entry program for each remote role (installer/disk_startup.lua mirrors this).
nodefiles.APPS = { node = "apps/node.lua", gps = "apps/gps_host.lua", miner = "apps/miner.lua",
  vein = "apps/vein.lua" }

nodefiles.FILES = {
  "adapters/colony_integrator.lua",
  "adapters/kinetic.lua",
  "adapters/stock_ticker.lua",
  "apps/gps_host.lua",
  "apps/miner.lua",
  "apps/node.lua",
  "apps/vein.lua",
  "core/app.lua",
  "core/auth.lua",
  "core/config.lua",
  "core/devices.lua",
  "core/log.lua",
  "core/net.lua",
  "core/nodefiles.lua",
  "core/nodesync.lua",
  "core/position.lua",
  "core/protocol.lua",
  "core/sha256.lua",
  "core/updater.lua",
  "core/util.lua",
  "services/building.lua",
  "services/colony_reader.lua",
  "services/flow.lua",
  "services/fuel.lua",
  "services/generators.lua",
  "services/miner_controls.lua",
  "services/miner_drive.lua",
  "services/miner_motors.lua",
  "services/miner_sensors.lua",
  "services/reset.lua",
  "services/stock.lua",
  "services/suspension.lua",
  "services/tunnel_hold.lua",
  "services/vein_body.lua",
  "services/vein_map.lua",
  "services/vein_miner.lua",
  "ui/generator_setup.lua",
  "ui/menu.lua",
  "ui/miner_setup.lua",
  "ui/node_status.lua",
  "ui/number_field.lua",
  "ui/picker.lua",
  "ui/scale.lua",
  "ui/vein_setup.lua",
}

nodefiles.ROLE_FILE = "ROLE"      -- <root>/ROLE holds "node" (building), "gps" (GPS host), "miner" or "vein"
nodefiles.SYNCED_FILE = "SYNCED"  -- version a node last synced from main

--- Adler-32 of a string (pure arithmetic, no bit library needed).
function nodefiles.checksum(s)
  local a, b = 1, 0
  for i = 1, #s do
    a = (a + s:byte(i)) % 65521
    b = (b + a) % 65521
  end
  return b * 65536 + a
end

--- Only plain relative paths inside the root (no "..", no leading "/").
function nodefiles.safePath(path)
  return type(path) == "string" and path ~= "" and not path:find("..", 1, true)
    and not path:find("^/") and not path:find("\\", 1, true)
end

function nodefiles.read(path)
  if not fs.exists(path) or fs.isDir(path) then return nil end
  local handle = fs.open(path, "r")
  if not handle then return nil end
  local data = handle.readAll() or ""
  handle.close()
  return data
end

--- Write a file, creating its folder. Returns true on success.
function nodefiles.write(path, data)
  local dir = fs.getDir(path)
  if dir ~= "" and not fs.exists(dir) then fs.makeDir(dir) end
  local handle = fs.open(path, "w")
  if not handle then return false end
  handle.write(data)
  handle.close()
  return true
end

--- First line of a small text file, trimmed (VERSION, ROLE, ...), or nil.
function nodefiles.readToken(path)
  local raw = nodefiles.read(path)
  if not raw then return nil end
  raw = raw:match("^%s*(.-)%s*$")
  return raw ~= "" and raw or nil
end

--- { files = { {path, size, sum}, ... }, bytes = total, missing = {path, ...} }
--- `list` defaults to nodefiles.FILES (core/pocketfiles.lua has the pocket's).
function nodefiles.manifest(root, list)
  local out = { files = {}, bytes = 0, missing = {} }
  for _, path in ipairs(list or nodefiles.FILES) do
    local data = nodefiles.read(fs.combine(root, path))
    if data then
      out.files[#out.files + 1] = { path = path, size = #data, sum = nodefiles.checksum(data) }
      out.bytes = out.bytes + #data
    else
      out.missing[#out.missing + 1] = path
    end
  end
  return out
end

--- Does the local copy of manifest entry `f` (under `root`) match?
function nodefiles.matches(root, f)
  local data = nodefiles.read(fs.combine(root, f.path))
  return data ~= nil and #data == f.size and nodefiles.checksum(data) == f.sum
end

return nodefiles
