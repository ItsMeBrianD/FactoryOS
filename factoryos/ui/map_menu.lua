-- ui/map_menu.lua
-- Main computer terminal entries for the factory map (services/map.lua),
-- under G GPS:
--   E Map entities   every building / GPS host / main with its coordinates
--   P Main position  type main's own position (used when it has no GPS fix)
-- Needs ctx.map (apps/main.lua menuCtx).
--
--   require("ui.map_menu").register()

local registry = require("ui.menu_registry")
local Menu = require("ui.menu")
local Position = require("core.position")
local util = require("core.util")

local MapMenu = {}

local STATUS_COLOURS = { ok = "lime", warn = "orange", crit = "red", offline = "red" }
local KIND_TEXT = { main = "Main", building = "Bldg", gps = "GPS", miner = "Mine" }

--- Rows for the entities page (exposed for tests).
function MapMenu.rows(map)
  local rows = {}
  local unknown = 0
  for _, e in ipairs(map:entities()) do
    local where = e.x and ("%d %d %d"):format(e.x, e.y or 0, e.z) or "no position"
    if not e.x then unknown = unknown + 1 end
    rows[#rows + 1] = {
      text = ("%-4s %s"):format(KIND_TEXT[e.kind] or e.kind, util.truncate(e.name, 18)),
      detail = where .. (e.source and (" " .. e.source) or "") .. "  " .. tostring(e.status),
      colour = e.x and colors[STATUS_COLOURS[e.status] or "white"] or colors.lightGray,
    }
  end
  if unknown > 0 then
    rows[#rows + 1] = { text = "" }
    rows[#rows + 1] = { text = "No position: press C on that building's computer", colour = colors.lightGray }
    rows[#rows + 1] = { text = "(or give it a GPS fix: 4+ GPS hosts).", colour = colors.lightGray }
  end
  return rows
end

--- Ask for main's position; returns true when it changed.
--- With a GPS fix, typing main's real position stores the difference to
--- the fix as main.cfg posOffset (the fix is the modem's block).
function MapMenu.editMainPos(map)
  while true do
    local raw = map:rawFix()
    local current = map:mainPos()
    local offset = Position.normalize(map.cfg.posOffset)
    local text = Menu.prompt({ title = "Main position",
      text = {
        raw and ("GPS fix " .. Position.text(raw) .. " (the modem's block), offset "
          .. (offset and Position.text(offset) or "none") .. ".")
          or "Main has no GPS fix: the position you type is used as-is.",
        raw and "Type main's real x y z to store the difference as the offset."
          or "Type x y z (F3, \"Targeted Block\" on this computer).",
        "\"o dx dy dz\" sets only the offset, - clears both.",
      },
      label = "x y z", default = current and Position.text(current) or nil })
    if not text then return false end
    if map:applyTyped(text) then return true end
    Menu.message({ title = "Main position", text = "Type three whole numbers, e.g. 120 64 -40" })
  end
end

function MapMenu.register()
  registry.register({ section = "GPS", id = "map.entities", label = "Map entities", key = "e", order = 20,
    available = function(ctx) return ctx.map ~= nil end,
    detail = function(ctx)
      local placed, unknown = ctx.map:counts()
      return ("%d placed%s"):format(placed, unknown > 0 and (", " .. unknown .. " unknown") or "")
    end,
    run = function(ctx)
      return Menu.page({ title = "Map entities", rows = function() return MapMenu.rows(ctx.map) end,
        status = function() return "Monitor page \"Factory map\"; pocket: Buildings > Map" end })
    end })
  registry.register({ section = "GPS", id = "map.mainpos", label = "Main position", key = "p", order = 30,
    available = function(ctx) return ctx.map ~= nil end,
    detail = function(ctx)
      local p, source = ctx.map:mainPos()
      return p and (Position.text(p) .. " " .. source) or "unknown"
    end,
    run = function(ctx)
      if MapMenu.editMainPos(ctx.map) and ctx.redraw then ctx.redraw() end
    end })
end

return MapMenu
