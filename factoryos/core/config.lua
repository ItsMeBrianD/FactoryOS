-- core/config.lua
-- Per-program config files stored as Lua tables (textutils.serialize).
-- On first load the defaults are written to disk so they can be edited
-- in-game with `edit /factoryos/config/<name>.cfg`.
--
-- Use `false` (not nil) for "unset / auto-detect" values, so they survive
-- serialization and show up in the file.

local util = require("core.util")
local log = require("core.log")

local config = {}

local dir = "/factoryos/config"

function config.init(configDir)
  dir = configDir
end

local function pathFor(name)
  return fs.combine(dir, name .. ".cfg")
end

function config.dir() return dir end
config.path = pathFor

function config.save(name, data)
  if not fs.exists(dir) then fs.makeDir(dir) end
  local handle = fs.open(pathFor(name), "w")
  if not handle then
    log.warn("config: could not write %s", pathFor(name))
    return false
  end
  handle.write(textutils.serialize(data))
  handle.close()
  return true
end

function config.load(name, defaults)
  local path = pathFor(name)
  local data

  if fs.exists(path) then
    local handle = fs.open(path, "r")
    local raw = handle.readAll()
    handle.close()
    data = textutils.unserialize(raw)
    if type(data) ~= "table" then
      log.warn("config: %s is not a valid table, using defaults", path)
      data = nil
    end
  end

  local fresh = data == nil
  data = util.applyDefaults(data or {}, defaults or {})
  if fresh then config.save(name, data) end
  return data
end

return config
