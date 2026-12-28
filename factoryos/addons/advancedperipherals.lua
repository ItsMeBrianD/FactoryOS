-- addons/advancedperipherals.lua
-- Advanced Peripherals (docs.advanced-peripherals.de, 1.21.1 builds 0.7.x).
-- Peripheral types are snake_case on 1.21.1 ("chat_box") and camelCase on
-- older versions ("chatBox"); core/peripherals.lua ignores case and "_",
-- so both match.
--
-- Features (each runs on main while its peripheral is attached):
--   ap.chat         Chat Box: notices to game chat + "$fos" chat commands (services/chat.lua)
--   ap.players      Player Detector: online / nearby players (services/players.lua)
--   ap.environment  Environment Detector: weather, daylight, moon (services/environment.lua)
--   ap.storage      ME / RS Bridge: AE2 / RS storage as a stock page (services/bridge.lua)

local caps = require("core.peripherals")

local ID = "advancedperipherals"

caps.provider({ id = ID, label = "Advanced Peripherals", short = "AdvPeriph", order = 10,
  namespaces = { "advancedperipherals" } })

local function cap(id, label, methods, order)
  caps.capability({ id = id, provider = ID, label = label, types = { id }, methods = methods, order = order })
end

cap("chat_box", "Chat Box", { "sendMessage", "sendMessageToPlayer" }, 10)
cap("player_detector", "Player Detector", { "getOnlinePlayers", "getPlayersInRange" }, 20)
cap("environment_detector", "Environment Detector", { "getMoonName", "isRaining", "getBiome" }, 30)
cap("me_bridge", "ME Bridge", nil, 40)
cap("rs_bridge", "RS Bridge", nil, 41)
-- Detected (so the mod counts as installed) but no feature yet:
cap("energy_detector", "Energy Detector", { "getTransferRate", "getTransferRateLimit" }, 50)
cap("inventory_manager", "Inventory Manager", nil, 51)
cap("geo_scanner", "Geo Scanner", nil, 52)
cap("block_reader", "Block Reader", nil, 53)
cap("redstone_integrator", "Redstone Integrator", nil, 54)
cap("nbt_storage", "NBT Storage", nil, 55)
cap("colony_integrator", "Colony Integrator", nil, 56)

caps.feature({
  id = "ap.chat", label = "Chat alerts + commands", provider = ID, order = 10,
  needs = { "chat_box" }, events = { "chat" },
  about = "Notices go to game chat; $fos commands answer in chat.",
  start = function(env) return require("services.chat").new(env) end,
  stop = function(inst) inst:stop() end,
})

caps.feature({
  id = "ap.players", label = "Players", provider = ID, order = 20,
  needs = { "player_detector" },
  about = "Who is online and near the factory (World pages).",
  start = function(env) return require("services.players").new(env) end,
})

caps.feature({
  id = "ap.environment", label = "Weather + daylight", provider = ID, order = 30,
  needs = { "environment_detector" },
  about = "Weather, daylight and moon (World pages).",
  start = function(env) return require("services.environment").new(env) end,
})

caps.feature({
  id = "ap.storage", label = "ME / RS storage", provider = ID, order = 40,
  any = { "me_bridge", "rs_bridge" },
  about = "AE2 / Refined Storage contents on the Storage page.",
  start = function(env) return require("services.bridge").new(env) end,
})

return true
