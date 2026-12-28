-- core/pocketfiles.lua
-- What a pocket remote (apps/pocket.lua) runs, and smart glasses
-- (apps/glasses.lua): main can't tell which of the two is in its disk drive,
-- so both get the same files and /startup.lua picks the app. The pocket
-- counterpart of core/nodefiles.lua; the same helpers (checksum, manifest,
-- read/write) work on this list:
--   services/codeserver.lua   (main serves the "pocket" set over rednet)
--   services/provision.lua    (main installs it on a pocket put in its disk drive)
--   core/nodesync.lua         (the pocket downloads the files that changed)
--
-- Paths are relative to the FactoryOS root (/factoryos). FILES is the base
-- list; list(root) adds every module those require, directly or through
-- other modules (require("x.y") calls, comments skipped), so a new pocket
-- view is picked up without editing this file. A module loaded some other
-- way (dofile, a computed name) has to be added to FILES.

local nodefiles = require("core.nodefiles")

local pocketfiles = {}

pocketfiles.SET = "pocket"            -- code.manifest / code.file set name
pocketfiles.ROLE = "pocket"           -- written to <root>/ROLE
pocketfiles.APP = "apps/pocket.lua"
pocketfiles.REMOTE_FILE = "REMOTE"    -- <root>/REMOTE: install token main gave this remote

-- Always sent; everything else comes from the require closure (list()).
-- Add a file here only if nothing require()s it (bump-version.sh reads this
-- list too).
pocketfiles.FILES = {
  "apps/glasses.lua",
  "apps/pocket.lua",
  "apps/pocket_update.lua",
  "core/nodefiles.lua",
  "core/nodesync.lua",
  "core/pocketfiles.lua",
  "core/pocketlink.lua",
}

--- Module names required by Lua source `src` ("views.pocket_stock", ...).
function pocketfiles.requires(src)
  src = src:gsub("%-%-%[(=*)%[.-%]%1%]", "")        -- block comments
  local out, seen = {}, {}
  for line in (src .. "\n"):gmatch("([^\n]*)\n") do
    line = line:gsub("%-%-.*$", "")                   -- line comments
    for name in line:gmatch("require%s*%(?%s*[\"']([%w_%.]+)[\"']") do
      if not seen[name] then seen[name] = true; out[#out + 1] = name end
    end
    for name in line:gmatch("pcall%(%s*require%s*,%s*[\"']([%w_%.]+)[\"']") do
      if not seen[name] then seen[name] = true; out[#out + 1] = name end
    end
  end
  return out
end

--- FactoryOS module folders: a required module in one of these that main
--- doesn't have is listed anyway, so manifests report it missing (others,
--- like CC's own "cc.*" modules, are skipped).
pocketfiles.OWN_DIRS = { adapters = true, apps = true, core = true, services = true,
                         ui = true, views = true }

--- Every file a pocket needs, from main's copy under `root`: FILES plus
--- the require closure of those. Sorted.
function pocketfiles.list(root)
  local set, out = {}, {}
  local function add(path)
    if set[path] then return false end
    set[path] = true
    out[#out + 1] = path
    return true
  end
  local queue = {}
  for _, path in ipairs(pocketfiles.FILES) do
    add(path)
    queue[#queue + 1] = path
  end
  local i = 1
  while i <= #queue do
    local src = nodefiles.read(fs.combine(root, queue[i]))
    i = i + 1
    for _, name in ipairs(src and pocketfiles.requires(src) or {}) do
      local path = name:gsub("%.", "/") .. ".lua"
      if not set[path] then
        if fs.exists(fs.combine(root, path)) then
          add(path)
          queue[#queue + 1] = path
        elseif pocketfiles.OWN_DIRS[path:match("^[^/]+")] then
          add(path)   -- one of ours but not on main: shows up as missing
        end
      end
    end
  end
  table.sort(out)
  return out
end

--- /startup.lua written on a remote.
--- If the app stops with an error (say it needs a module this pocket doesn't
--- have yet), it fetches the code from main (apps/pocket_update.lua).
pocketfiles.STARTUP = [[
-- FactoryOS remote (written by the main computer's disk drive).
local app = pocket and "/factoryos/apps/pocket.lua" or smartglasses and "/factoryos/apps/glasses.lua"
if not app then
  print("This is a FactoryOS remote: it only runs on a pocket computer or smart glasses.")
  return
end
if not shell.run(app) and fs.exists("/factoryos/apps/pocket_update.lua") then
  print("FactoryOS stopped with an error. Getting the code from main...")
  shell.run("/factoryos/apps/pocket_update.lua")
end
]]

return pocketfiles
