-- services/craft.lua
-- Recipe helpers for "craft" actions (services/actions.lua). A craft action
-- has a Redstone Requester order a 3x3 recipe's ingredients as one package
-- carrying the recipe, so Create's packager-fed crafters make the output:
--
--   { kind = "craft", label = "Pistons", output = "minecraft:piston",
--     recipe = { "minecraft:oak_planks", "minecraft:oak_planks", "minecraft:oak_planks",
--                "minecraft:cobblestone", "minecraft:iron_ingot", "minecraft:cobblestone",
--                "minecraft:cobblestone", "minecraft:redstone", "minecraft:cobblestone" },
--     crafts = 4, address = "crafter", via = "requester", every = 0 }
--
-- recipe: 9 slots, row-major; false or "" = empty. crafts: 1-256 (one
-- request slot's limit). output: optional, only used for display.
-- Pure functions, no peripherals: adapters/requester.lua does the sending.

local util = require("core.util")

local Craft = {}

Craft.SLOTS = 9
Craft.MAX_CRAFTS = 256

local function trim(s)
  return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

--- "cobblestone" -> "minecraft:cobblestone"; "" stays "".
function Craft.normaliseItem(item)
  item = trim(item):lower()
  if item ~= "" and not item:find(":", 1, true) then item = "minecraft:" .. item end
  return item
end

--- Always 9 entries: an item id, or false for an empty slot.
function Craft.normaliseRecipe(recipe)
  local out = {}
  for i = 1, Craft.SLOTS do
    local v = type(recipe) == "table" and recipe[i] or nil
    local id = (type(v) == "string") and Craft.normaliseItem(v) or ""
    out[i] = id ~= "" and id or false
  end
  return out
end

--- Ingredients the order takes from the network, most used first:
--- { { name = id, count = slots * crafts }, ... }
function Craft.ingredients(recipe, crafts)
  crafts = math.max(0, math.floor(tonumber(crafts) or 0))
  local totals, order = {}, {}
  for i = 1, Craft.SLOTS do
    local id = recipe and recipe[i]
    if type(id) == "string" and id ~= "" then
      if not totals[id] then order[#order + 1] = id; totals[id] = 0 end
      totals[id] = totals[id] + crafts
    end
  end
  local out = {}
  for i, id in ipairs(order) do out[i] = { name = id, count = totals[id] } end
  table.sort(out, function(a, b)
    if a.count ~= b.count then return a.count > b.count end
    return a.name < b.name
  end)
  return out
end

--- Check the craft-specific fields of an action and fill `clean` with them.
--- Returns clean, or nil, err.
function Craft.validate(act, clean)
  clean.kind = "craft"
  clean.recipe = Craft.normaliseRecipe(act.recipe)
  clean.crafts = math.floor(tonumber(act.crafts) or 0)
  local output = Craft.normaliseItem(act.output)
  clean.output = output ~= "" and output or nil
  clean.item, clean.count, clean.keep = nil, nil, nil
  if clean.via == "" then clean.via = "requester" end

  if #Craft.ingredients(clean.recipe, 1) == 0 then
    return nil, "recipe needs at least one item"
  end
  if clean.crafts < 1 or clean.crafts > Craft.MAX_CRAFTS then
    return nil, ("crafts must be 1-%d"):format(Craft.MAX_CRAFTS)
  end
  if clean.via == "ticker" then
    return nil, "craft actions need a Redstone Requester (via requester)"
  end
  return clean
end

--- What gets made: "Piston", or "Oak Planks + 2 more" without an output.
function Craft.outputName(act)
  if act.output and act.output ~= "" then return util.prettyName(act.output) end
  local parts = Craft.ingredients(Craft.normaliseRecipe(act.recipe), 1)
  if #parts == 0 then return "nothing" end
  local name = util.prettyName(parts[1].name)
  if #parts > 1 then name = ("%s + %d more"):format(name, #parts - 1) end
  return name
end

--- "Craft 4x Piston"
function Craft.summary(act)
  return ("Craft %dx %s"):format(tonumber(act.crafts) or 0, Craft.outputName(act))
end

--- First ingredient the network doesn't hold enough of, as "need 12 Iron
--- Ingot, have 3"; nil when all are there. `available(id)` -> count or nil
--- (unknown counts are skipped: the requester's strict mode still guards).
function Craft.shortfall(ingredients, available)
  for _, ing in ipairs(ingredients) do
    local have = available(ing.name)
    if have and have < ing.count then
      return ("need %s %s, have %s"):format(util.formatCount(ing.count),
        util.prettyName(ing.name), util.formatCount(have))
    end
  end
  return nil
end

return Craft
