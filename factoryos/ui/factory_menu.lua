-- ui/factory_menu.lua
-- Main computer terminal section "F Factory": this factory's identity and
-- key (core/auth.lua, config/auth.cfg).
--   * name, id and key fingerprint
--   * N rename the factory (only the name changes: nothing needs re-pairing)
--   * K rotate the key: a new secret; every node, GPS host and pocket remote
--     has to be given it again (installer disk / main's disk drive), and old
--     installer disks stop working
--   * computers whose messages main dropped lately (old key, bad signature)
-- Needs ctx.provision + ctx.drives to refresh disks in the drive after a
-- rotation (apps/main.lua menuCtx).
--
--   require("ui.factory_menu").register()

local registry = require("ui.menu_registry")
local Menu = require("ui.menu")
local auth = require("core.auth")

local FactoryMenu = {}

FactoryMenu.ROTATE_TEXT = "Make a new factory key? Every building node, GPS host and pocket remote "
  .. "stops talking to main until it has the new key: boot each node / GPS host with a new installer "
  .. "disk in a drive (it re-pairs by itself), and put each pocket into main's disk drive. "
  .. "Old installer disks stop working."

local function ago(seconds)
  seconds = math.max(0, math.floor(tonumber(seconds) or 0))
  if seconds < 60 then return seconds .. "s ago" end
  if seconds < 3600 then return math.floor(seconds / 60) .. "m ago" end
  return math.floor(seconds / 3600) .. "h ago"
end

--- Rows of the Factory page (exposed for tests).
function FactoryMenu.rows()
  local out = {}
  local key = auth.key()
  if not key then
    out[#out + 1] = { text = "No factory key loaded (config/auth.cfg).", colour = colors.red }
    return out
  end
  local function add(label, text, colour)
    out[#out + 1] = { text = ("%-12s%s"):format(label, text), colour = colour }
  end
  add("Name", key.name)
  add("Factory id", key.id)
  add("Key", auth.fingerprint() .. " (fingerprint)")
  add("Network", auth.protocol(), colors.lightGray)
  local rejected = auth.rejected()
  if #rejected > 0 then
    out[#out + 1] = { heading = true, text = "Dropped messages (wrong or old key?)" }
    for i, r in ipairs(rejected) do
      if i > 8 then break end
      out[#out + 1] = { text = ("#%-5s %s, %s (x%d)"):format(tostring(r.id), r.reason, ago(r.ageSeconds), r.count),
        colour = colors.orange }
    end
  end
  out[#out + 1] = { heading = true, text = "N rename, K new key." }
  out[#out + 1] = { text = "Installer disks and remotes carry this key.", colour = colors.lightGray }
  return out
end

--- Rotate the key and refresh the disks in main's drives. Returns a message.
function FactoryMenu.rotate(ctx)
  local key = auth.rotate()
  if not key then return "Could not write the new key." end
  if ctx.provision and ctx.drives then pcall(ctx.provision.scan, ctx.provision, ctx.drives()) end
  return ("New key %s. Re-pair every node, GPS host and remote."):format(auth.fingerprint())
end

local function page(ctx)
  local message
  return Menu.page({
    title = "Factory",
    rows = function()
      local rows = FactoryMenu.rows()
      if message then table.insert(rows, 1, { text = message, colour = colors.yellow }) end
      return rows
    end,
    status = function() return auth.name() or "not paired" end,
    buttons = {
      { label = "Rename", key = "n", run = function()
        local name = Menu.prompt({ title = "Rename factory", label = "Name", default = auth.name(),
          text = "Shown on the monitors and remotes. Only the name changes: nothing needs re-pairing." })
        if name then
          message = auth.rename(name) and ('Renamed to "' .. name .. '".') or "Could not save the name."
          if ctx.redraw then ctx.redraw() end
        end
      end },
      { label = "New key", key = "k", danger = true, run = function()
        if Menu.confirm({ title = "Rotate factory key", danger = true, yes = "New key",
            text = FactoryMenu.ROTATE_TEXT }) then
          message = FactoryMenu.rotate(ctx)
        end
      end },
    },
  })
end

function FactoryMenu.register()
  registry.section({
    builtin = true, id = "factory", label = "Factory", key = "f", order = 15,
    about = "This factory's name and network key.",
    run = page,
    detail = function() return auth.name() or "not paired" end,
  })
end

return FactoryMenu
