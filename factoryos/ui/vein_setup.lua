-- ui/vein_setup.lua
-- Setup page of a vein miner (apps/vein.lua): which ore, where it is, and
-- what is still missing. One page; open a row to change only that.
--
--   VeinSetup.page(cfg, save)     -- returns when the player goes back

local Menu = require("ui.menu")
local NumberField = require("ui.number_field")
local Picker = require("ui.picker")
local Miner = require("services.vein_miner")

local VeinSetup = {}

VeinSetup.ORES = {
  { "first", "The first it finds" }, { "iron", "Iron" }, { "copper", "Copper" }, { "zinc", "Zinc" },
  { "gold", "Gold" }, { "coal", "Coal" }, { "redstone", "Redstone" }, { "lapis", "Lapis" },
  { "diamond", "Diamond" }, { "emerald", "Emerald" }, { "quartz", "Quartz" }, { "any", "Every ore" },
}
VeinSetup.LOOK = {
  { "around", "Next to the turtle" }, { "up", "Above it" }, { "down", "Below it" },
  { "left", "To its left" }, { "right", "To its right" }, { "ahead", "Ahead of it" },
}

local function nameOf(list, value)
  for _, e in ipairs(list) do if e[1] == value then return e[2] end end
  return tostring(value)
end

local function pick(title, list, current)
  local entries = {}
  for i, e in ipairs(list) do entries[i] = { value = e[1], text = e[2] } end
  return Picker.choose({ title = title, entries = entries, current = current, search = false })
end

function VeinSetup.page(cfg, save)
  local checks, readAt
  local function rows()
    if not readAt or os.clock() - readAt >= 2 then checks, readAt = Miner.checklist(), os.clock() end
    local out = {
      { text = "Ore", key = "o", detail = nameOf(VeinSetup.ORES, cfg.ore), run = function()
        cfg.ore = pick("Ore", VeinSetup.ORES, cfg.ore) or cfg.ore
        save()
      end },
      { text = "Where it is", key = "w", detail = nameOf(VeinSetup.LOOK, cfg.look), run = function()
        cfg.look = pick("Where is the ore?", VeinSetup.LOOK, cfg.look) or cfg.look
        save()
      end },
      { text = "Furthest from start", key = "r", detail = cfg.range .. " blocks", run = function()
        cfg.range = NumberField.ask({ title = "Furthest", label = "Blocks", value = cfg.range, min = 8, max = 200,
          step = 1, bigStep = 16 }) or cfg.range
        save()
      end },
      { text = "Search past gaps of", key = "g", detail = cfg.gap .. " blocks", run = function()
        cfg.gap = NumberField.ask({ title = "Gaps", label = "Blocks without ore", value = cfg.gap, min = 1, max = 6,
          step = 1 }) or cfg.gap
        save()
      end },
      { text = "Stone, tuff, granite", key = "s", detail = cfg.keepStone and "to the depot" or "thrown away",
        run = function()
          cfg.keepStone = not cfg.keepStone
          save()
        end },
      { heading = true, text = "In the turtle" },
    }
    for _, c in ipairs(checks) do
      out[#out + 1] = { text = c.label, detail = c.text,
        detailColour = c.ok and colors.lime or c.ok == false and colors.red or nil }
    end
    return out
  end
  return Menu.page({ title = "Setup", rows = rows })
end

return VeinSetup
