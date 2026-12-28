-- ui/peripherals_menu.lua
-- Main computer terminal section "X Peripherals": optional peripheral mods
-- (core/peripherals.lua, addons/*.lua). Shows which mods are installed and
-- how that was found, which of their peripherals are attached, and which
-- optional features run. Pick a mod to cycle its setting (Auto / On / Off,
-- config/mods.cfg), a feature to switch it off or on.
-- Needs ctx.caps (apps/main.lua menuCtx).
--
--   require("ui.peripherals_menu").register()

local registry = require("ui.menu_registry")
local Menu = require("ui.menu")
local caps = require("core.peripherals")

local PeripheralsMenu = {}

local SOURCE = { peripheral = "block attached", item = "items in stock", node = "on a building",
  config = "set in mods.cfg", remote = "seen elsewhere" }

--- "installed (block attached)" / "not found".
function PeripheralsMenu.modText(inst, providerId)
  local on, source = inst:modInstalled(providerId)
  local setting = inst.cfg[providerId]
  local text = on and ("installed (" .. (SOURCE[source] or tostring(source)) .. ")") or "not found"
  if setting == true then text = "On: " .. text elseif setting == false then text = "Off" end
  return text, on
end

--- A feature's state: "running", "off", "needs Chat Box", "error: ...".
function PeripheralsMenu.featureText(inst, def)
  if inst:active(def.id) then return "running", colors.lime end
  if inst:featureDisabled(def.id) then return "off", colors.lightGray end
  if inst.errors[def.id] then return "error: " .. inst.errors[def.id], colors.red end
  local missing = {}
  for _, id in ipairs(def.needs or {}) do
    if not inst:has(id) then
      local c = caps.getCapability(id)
      missing[#missing + 1] = (c and c.label or id) .. (def.nodes and " (here or on a building)" or "")
    end
  end
  if def.any and not inst:has(def.any) then
    local labels = {}
    for _, id in ipairs(def.any) do
      local c = caps.getCapability(id)
      labels[#labels + 1] = c and c.label or id
    end
    missing[#missing + 1] = table.concat(labels, " or ")
  end
  return "needs " .. table.concat(missing, ", "), colors.lightGray
end

local NEXT = { auto = true, [true] = false, [false] = "auto" }

--- Rows for the page (exposed for tests).
function PeripheralsMenu.rows(ctx)
  local inst = ctx.caps
  local rows = {}
  if not inst then return { { text = "Optional peripherals are not loaded." } } end
  rows[#rows + 1] = { heading = true, text = "Mods (Enter: Auto / On / Off)" }
  for _, p in ipairs(caps.providers()) do
    local text, on = PeripheralsMenu.modText(inst, p.id)
    rows[#rows + 1] = { text = p.label, detail = text, detailColour = on and colors.lime or colors.lightGray,
      run = function()
        local cur = inst.cfg[p.id]
        if cur ~= true and cur ~= false then cur = "auto" end
        inst:setMod(p.id, NEXT[cur])
        if ctx.onModsChanged then ctx.onModsChanged() end
      end }
  end
  rows[#rows + 1] = { heading = true, text = "Attached here" }
  local any = false
  for _, c in ipairs(caps.capabilities()) do
    local names = inst:names(c.id)
    if #names > 0 then
      any = true
      rows[#rows + 1] = { text = c.label, detail = table.concat(names, ", ") }
    end
  end
  if not any then rows[#rows + 1] = { text = "None. Attach one to this computer or a wired modem.", colour = colors.lightGray } end
  rows[#rows + 1] = { heading = true, text = "Features (Enter: off / on)" }
  for _, def in ipairs(caps.features()) do
    local text, colour = PeripheralsMenu.featureText(inst, def)
    rows[#rows + 1] = { text = def.label, detail = text, detailColour = colour,
      run = function()
        inst:setFeatureEnabled(def.id, inst:featureDisabled(def.id))
        if ctx.redraw then ctx.redraw() end
      end }
  end
  return rows
end

local function page(ctx)
  local buttons = {
    { label = "Rescan", key = "r", run = function() ctx.caps:scan() end },
    { label = "Forget mods", key = "f", run = function()
      if Menu.confirm({ title = "Peripherals", text = "Forget which mods were detected? They are found again "
          .. "as soon as one of their blocks or items shows up. mods.cfg On / Off stays." }) then
        ctx.caps:forgetMods()
        if ctx.onModsChanged then ctx.onModsChanged() end
      end
    end },
  }
  local chat = ctx.caps:active("ap.chat")
  if chat then
    buttons[#buttons + 1] = { label = "Test chat", key = "t", run = function()
      local inst = ctx.caps:active("ap.chat")
      if inst then inst:send("Test message from FactoryOS.") end
    end }
  end
  return Menu.page({
    title = "Peripherals",
    rows = function() return PeripheralsMenu.rows(ctx) end,
    buttons = buttons,
    status = function()
      local inst = ctx.caps:active("ap.chat")
      return inst and ("Chat: " .. inst:statusText()) or "config/mods.cfg, chat.cfg, players.cfg"
    end,
  })
end

function PeripheralsMenu.register()
  registry.section({ id = "peripherals", label = "Peripherals", key = "x", order = 85,
    detail = function(ctx)
      if not ctx.caps then return nil end
      local n = 0
      for _ in pairs(ctx.caps.running) do n = n + 1 end
      return n > 0 and (n .. " running") or nil
    end,
    run = page })
end

return PeripheralsMenu
