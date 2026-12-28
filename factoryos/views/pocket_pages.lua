-- views/pocket_pages.lua
-- The pocket remote's built-in pages (registry: ui/pocket_pages.lua).
-- Menu order follows `order`; the number keys 1-9 jump to the first nine.
-- Views are require()d here (not given as path strings) so main's pocket
-- installer (core/pocketfiles.lua) finds them in apps/pocket.lua's requires.

local pages = require("ui.pocket_pages")
local Stock = require("views.pocket_stock")

pages.register({ id = "stock", label = "Stock", order = 10, view = Stock })
-- Order: the stock list where one tap opens the order form.
pages.register({ id = "order", label = "Order", order = 20,
  view = { new = function(ctx) return Stock.new(ctx, { quickOrder = true }) end } })
pages.register({ id = "actions", label = "Actions", order = 30, view = require("views.pocket_actions") })
pages.register({ id = "runs", label = "Runs", order = 40, view = require("views.pocket_runlist") })
pages.register({ id = "buildings", label = "Buildings", order = 50, view = require("views.pocket_buildings") })
-- Map: the factory map (views/pocket_map.lua, when installed). Opening a
-- building from it switches to the Buildings page with that building open.
local hasMap, PocketMap = pcall(require, "views.pocket_map")
if hasMap and type(PocketMap) == "table" then
  pages.register({ id = "map", label = "Map", order = 55, view = { new = function(ctx)
    return PocketMap.new(ctx, { onOpenBuilding = function(id)
      local buildings = ctx.page("buildings")
      if buildings and ctx.showPage("buildings") then buildings:openBuilding(id) end
    end })
  end } })
end
pages.register({ id = "health", label = "Health", order = 60, view = require("views.pocket_health") })
pages.register({ id = "alerts", label = "Alerts", order = 70, view = require("views.pocket_alerts") })
pages.register({ id = "net", label = "Net", order = 80, view = require("views.pocket_net") })

-- Optional pages: only while main runs the feature (main's core/peripherals.lua,
-- sent as ctx.data.caps by the "caps" topic / caps.list op).
local function mainHas(ctx, ...)
  local f = ctx and ctx.data and ctx.data.caps and ctx.data.caps.features
  if type(f) ~= "table" then return false end
  for _, id in ipairs({ ... }) do if f[id] then return true end end
  return false
end
pages.register({ id = "world", label = "World", order = 75, view = require("views.pocket_world"),
  available = function(ctx) return mainHas(ctx, "ap.players", "ap.environment") end })
pages.register({ id = "colony", label = "Colony", order = 77, view = require("views.pocket_colony"),
  available = function(ctx) return mainHas(ctx, "mc.colony") end })

return pages
