-- services/codeserver.lua
-- Main computer side of remote updates: serves this computer's copy of the
-- code each kind of remote runs, so they update themselves over the modem
-- (core/nodesync.lua). File sets:
--   node    building nodes + GPS hosts (core/nodefiles.lua)
--   pocket  pocket remotes (core/pocketfiles.lua)
--
-- Ops (set defaults to "node", which is all older nodes ask for):
--   code.manifest { set? }      -> { version, set, files = { {path, size, sum}, ... }, bytes }
--   code.file { path, set? }    -> { path, content }   (only paths in that set)

local nodefiles = require("core.nodefiles")
local pocketfiles = require("core.pocketfiles")

local CodeServer = {}
CodeServer.__index = CodeServer

CodeServer.DEFAULT_SET = "node"

--- opts.root: FactoryOS root; opts.version(): running version token;
--- opts.sets: { name = {paths...} or function(root) -> {paths...} }
--- (default: node + pocket, the pocket's list worked out from main's files).
function CodeServer.new(opts)
  return setmetatable({
    root = opts.root or "/factoryos",
    version = opts.version,
    sets = opts.sets or { node = nodefiles.FILES, [pocketfiles.SET] = pocketfiles.list },
    cached = {},     -- set -> manifest
    cachedFor = {},  -- set -> version it was made for
  }, CodeServer)
end

--- The manifest of `set` (default "node"), recomputed when the version
--- changes. Returns nil + error for an unknown set.
function CodeServer:manifest(set)
  set = set or CodeServer.DEFAULT_SET
  local list = self.sets[set]
  if not list then return nil, "unknown file set: " .. tostring(set) end
  local version = self.version and self.version() or nil
  if not self.cached[set] or self.cachedFor[set] ~= version then
    local m = nodefiles.manifest(self.root, type(list) == "function" and list(self.root) or list)
    m.version, m.set = version, set
    self.cached[set], self.cachedFor[set] = m, version
  end
  return self.cached[set]
end

function CodeServer:file(path, set)
  local m, err = self:manifest(set)
  if not m then return nil, err end
  for _, f in ipairs(m.files) do
    if f.path == path then
      local content = nodefiles.read(fs.combine(self.root, path))
      if not content then return nil, "missing on main: " .. path end
      return { path = path, content = content }
    end
  end
  return nil, ("not a %s file: %s"):format(m.set, tostring(path))
end

function CodeServer.install(server, cs)
  server:handle("code.manifest", function(args)
    local m, err = cs:manifest(args.set)
    if not m then return nil, err end
    if not m.version then return nil, "main has no VERSION yet" end
    return { version = m.version, set = m.set, files = m.files, bytes = m.bytes }
  end)
  server:handle("code.file", function(args)
    return cs:file(args.path, args.set)
  end)
end

return CodeServer
