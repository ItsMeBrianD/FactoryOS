-- core/addons.lua
-- Loads every optional-peripheral add-on: each one registers its provider
-- (mod), capabilities (peripheral kinds) and features with core/peripherals.lua.
-- A broken or missing add-on is skipped, never fatal.
--
-- New add-on: write addons/<mod>.lua (copy addons/toms.lua) and add its
-- name to LIST.

local log = require("core.log")

local addons = {}

addons.LIST = { "advancedperipherals", "minecolonies", "toms" }

local loaded = false

--- Load every add-on once. Returns the names that loaded.
function addons.load()
  local out = {}
  for _, name in ipairs(addons.LIST) do
    local ok, err = pcall(require, "addons." .. name)
    if ok then out[#out + 1] = name else log.warn("addon %s: %s", name, tostring(err)) end
  end
  loaded = true
  return out
end

function addons.isLoaded() return loaded end

return addons
