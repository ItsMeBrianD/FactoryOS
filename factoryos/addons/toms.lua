-- addons/toms.lua
-- Tom's Peripherals (GPU, keyboard, redstone port, ...). Detection only for
-- now: the mod counts as installed when one of its blocks is attached or
-- its items are in stock, so pages and the guidebook can depend on it.
--
-- To add a feature later (e.g. a big-screen dashboard on the GPU):
--   caps.feature({ id = "toms.gpu", label = "GPU dashboard", provider = "toms_peripherals",
--     needs = { "tm_gpu" },
--     start = function(env) return require("services.gpu_dashboard").new(env) end })
-- then a page with available = function(ctx) return ctx.caps:active("toms.gpu") ~= nil end.

local caps = require("core.peripherals")

local ID = "toms_peripherals"

caps.provider({ id = ID, label = "Tom's Peripherals", short = "Tom's", order = 20,
  namespaces = { "toms_peripherals" } })

caps.capability({ id = "tm_gpu", provider = ID, label = "GPU", types = { "tm_gpu" }, order = 10 })
caps.capability({ id = "tm_keyboard", provider = ID, label = "Keyboard", types = { "tm_keyboard" }, order = 20 })
caps.capability({ id = "tm_redstone_port", provider = ID, label = "Redstone Port",
  types = { "tm_redstonePort", "tm_redstone_port" }, order = 30 })

return true
