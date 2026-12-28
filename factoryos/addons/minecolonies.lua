-- addons/minecolonies.lua
-- MineColonies (optional), read through the Advanced Peripherals Colony
-- Integrator (0.7 and 0.8; capability in addons/advancedperipherals.lua).
-- The integrator must sit inside the colony, so it may be on main or on any
-- building node (`nodes = true`).

local caps = require("core.peripherals")

caps.provider({ id = "minecolonies", label = "MineColonies", short = "Colonies", order = 20,
  namespaces = { "minecolonies" } })

caps.feature({
  id = "mc.colony", label = "Colony", provider = "minecolonies", order = 60,
  needs = { "colony_integrator" }, nodes = true,
  about = "Colony requests against factory stock, construction, citizens, raids.",
  start = function(env) return require("services.colony").new(env) end,
})

return true
