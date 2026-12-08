-- ui/action_editor.lua
-- Actions and the address book on the main computer's terminal, as
-- ui/menu.lua pages: click (or arrow + Enter) a row, click a button or press
-- its letter. Fields open pickers (ui/picker.lua: type to filter, click to
-- choose) or a one-line prompt; a craft action's recipe opens the clickable
-- 3x3 grid (ui/recipe_grid.lua). The monitor keeps updating meanwhile.
--
--   ActionEditor.actions(actionsService, { stock = stock })
--   ActionEditor.addresses(actionsService)
--
-- Actions list: click / Enter edits, N new, R run, E edit, D delete,
-- U / J move up / down, Backspace back.
-- Action form: click a field or press its letter (K kind, I item, N count or
-- crafts, R recipe, O output, A address, L label, V via, P keep, E every),
-- + / - change the count, S saves, X or Backspace cancels.
-- Addresses: click a row for rename / default / delete, A add, R rename,
-- D delete, F toggle default, I import from a clipboard.

local util = require("core.util")
local Menu = require("ui.menu")
local Picker = require("ui.picker")
local RecipeGrid = require("ui.recipe_grid")
local NumberField = require("ui.number_field")
local Clipboard = require("adapters.clipboard")
local Craft = require("services.craft")

local ActionEditor = {}

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------

--- "64 Cobblestone > crusher" / "Craft 4x Piston > crafter"
function ActionEditor.summary(a)
  local what = a.kind == "craft" and Craft.summary(a)
    or ("%s %s"):format(tostring(a.count or "?"), util.prettyName(a.item or "?"))
  return ("%s > %s"):format(what, tostring(a.address or "?"))
end

--- Ask for a whole number (ui/number_field.lua); nil when cancelled.
local function askNumber(title, label, current, min, max, step, bigStep)
  return NumberField.ask({ title = title, label = label, value = current, min = min, max = max,
    step = step, bigStep = bigStep })
end

--- Names of attached Redstone Requesters (for the "via" picker).
local function requesterNames()
  local ok, devices = pcall(require, "core.devices")
  if not ok or type(devices.findAll) ~= "function" then return {} end
  local okList, list = pcall(devices.findAll, "redstone_requester")
  local out = {}
  if okList and type(list) == "table" then
    for _, r in ipairs(list) do if r.name then out[#out + 1] = r.name end end
  end
  return out
end

local function pickVia(act)
  local entries = {}
  if act.kind ~= "craft" then
    entries[#entries + 1] = { value = "ticker", text = "ticker", detail = "Stock Ticker" }
  end
  entries[#entries + 1] = { value = "requester", text = "requester", detail = "first Redstone Requester" }
  for _, name in ipairs(requesterNames()) do entries[#entries + 1] = { value = name, text = name } end
  return Picker.choose({ title = act.kind == "craft" and "Craft through" or "Send via",
    entries = entries, current = act.via, custom = { label = 'Use peripheral "%s"' } })
end

local function selectedRow(page)
  return page.rowList and page.sel and page.rowList[page.sel]
end

---------------------------------------------------------------------------
-- Action form
---------------------------------------------------------------------------

local function formRows(svc, opts, act)
  local rows = {}
  local function add(key, text, detail, run)
    rows[#rows + 1] = { key = key, text = text, detail = detail, run = run }
  end
  local craft = act.kind == "craft"

  add("k", "Kind", craft and "craft (3x3 recipe)" or "send items", function()
    act.kind = craft and "send" or "craft"
    if act.kind == "craft" and (act.via == nil or act.via == "ticker") then act.via = "requester" end
  end)

  if craft then
    local ings = Craft.ingredients(Craft.normaliseRecipe(act.recipe), 1)
    local parts = {}
    for _, ing in ipairs(ings) do parts[#parts + 1] = ing.count .. " " .. util.prettyName(ing.name) end
    add("r", "Recipe", #parts > 0 and table.concat(parts, ", ") or "empty: click to set", function()
      local recipe = RecipeGrid.edit(act.recipe, { stock = opts.stock, title = "Recipe" })
      if recipe then act.recipe = recipe end
    end)
    add("n", "Crafts per run", tostring(act.crafts or 1), function()
      local n = askNumber("Crafts per run", "Crafts each run", act.crafts, 1, Craft.MAX_CRAFTS, 1, 16)
      if n then act.crafts = n end
    end)
    add("o", "Output (display)", act.output and util.prettyName(act.output) or "-", function()
      local v = Picker.item({ stock = opts.stock, current = act.output, clear = "(no output name)",
        title = "What the recipe makes" })
      if v ~= nil then act.output = v or nil end
    end)
  else
    add("i", "Item", act.item and act.item ~= "" and util.prettyName(act.item) or "-", function()
      local v = Picker.item({ stock = opts.stock, current = act.item, title = "Item to send" })
      if v then act.item = v end
    end)
    add("n", "Count", tostring(act.count or 64), function()
      local n = askNumber("Count", "Items per run", act.count, 1, nil, 1, 64)
      if n then act.count = n end
    end)
  end

  add("a", "Address", act.address and act.address ~= "" and act.address or "-", function()
    local v = Picker.address(svc, { current = act.address,
      title = craft and "Crafter address" or "Send to address" })
    if v then act.address = v end
  end)
  add("l", "Label", act.label and act.label ~= "" and act.label or "(automatic)", function()
    local v = Menu.prompt({ title = "Label", label = "Label ('-' = automatic)", default = act.label })
    if v == "-" then act.label = "" elseif v then act.label = v end
  end)
  add("v", craft and "Requester" or "Send via", act.via or (craft and "requester" or "ticker"), function()
    local v = pickVia(act)
    if v then act.via = v end
  end)
  if not craft then
    add("p", "Keep at least", (tonumber(act.keep) or 0) > 0 and util.formatCount(act.keep) or "off", function()
      local n = askNumber("Keep at least", "Never take stock below (0 = off)", act.keep or 0, 0, nil, 1, 64)
      if n then act.keep = n end
    end)
  end
  add("e", "Repeat every", (tonumber(act.every) or 0) > 0 and (act.every .. "s") or "manual only", function()
    local n = askNumber("Repeat every", "Seconds between runs (0 = manual)", act.every or 0, 0, nil, 5, 60)
    if n then act.every = n end
  end)
  return rows
end

--- +/- buttons: crafts by 1, counts by a stack.
local function nudge(act, dir)
  if act.kind == "craft" then
    act.crafts = math.min(Craft.MAX_CRAFTS, math.max(1, (tonumber(act.crafts) or 1) + dir))
  else
    local n = tonumber(act.count) or 64
    act.count = math.max(1, dir > 0 and (math.floor(n / 64) + 1) * 64 or (math.ceil(n / 64) - 1) * 64)
  end
end

--- The edit form. Returns the saved action, or nil when cancelled.
function ActionEditor.form(svc, opts, existing)
  opts = opts or {}
  local act = util.copy(existing or { kind = "send", count = 64, via = "ticker", keep = 0, every = 0, label = "" })
  act.lastResult = nil
  act.kind = act.kind == "craft" and "craft" or "send"
  act.crafts = act.crafts or 1
  local saved
  Menu.page({
    title = existing and ("Edit: " .. tostring(existing.label)) or "New action",
    rows = function() return formRows(svc, opts, act) end,
    buttons = {
      { label = "Save", key = "s", run = function()
        local result, err = svc:saveAction(act)
        if not result then
          Menu.message({ title = "Not saved", text = tostring(err), colour = colors.red })
          return nil
        end
        saved = result
        return Menu.BACK
      end },
      { label = "-", run = function() nudge(act, -1) end },
      { label = "+", run = function() nudge(act, 1) end },
      { label = "Cancel", key = "x", run = function() return Menu.BACK end },
    },
    shortcuts = {
      { key = "-", run = function() nudge(act, -1) end },
      { key = "+", run = function() nudge(act, 1) end },
    },
    status = function()
      local clean, err = svc:validate(act)
      if not clean then return "! " .. tostring(err) end
      return ActionEditor.summary(clean)
    end,
    hints = { "Click a field  S save  Bksp cancel", "S save", "" },
  })
  return saved
end

---------------------------------------------------------------------------
-- Actions list
---------------------------------------------------------------------------

function ActionEditor.actionRows(svc, opts)
  local list = svc:list()
  if #list == 0 then
    return { { text = "No actions yet: click New (or press N)", colour = colors.lightGray } }
  end
  local rows = {}
  for i, a in ipairs(list) do
    local tag = (a.every or 0) > 0 and ("@" .. a.every .. "s ") or ""
    local failed = a.lastResult and a.lastResult.state == "failed"
    local summary = ActionEditor.summary(a)
    -- an automatic label already is the summary
    local detail = tag .. (a.label == summary and "" or summary)
    rows[i] = { act = a, text = a.label, detail = detail ~= "" and detail or nil,
      colour = failed and colors.orange or nil,
      run = function() ActionEditor.form(svc, opts, a) end }
  end
  return rows
end

local function onSelected(fn)
  return function(_, page)
    local row = selectedRow(page)
    if row and row.act then return fn(row.act, page) end
  end
end

function ActionEditor.actionsSpec(svc, opts)
  opts = opts or {}
  return {
    title = "Actions",
    rows = function() return ActionEditor.actionRows(svc, opts) end,
    buttons = {
      { label = "New", key = "n", run = function() ActionEditor.form(svc, opts, nil) end },
      { label = "Run", key = "r", run = onSelected(function(act)
        local ok, message = svc:run(act.id)
        Menu.message({ title = "Run: " .. act.label, text = tostring(message),
          colour = ok and colors.lime or colors.red })
      end) },
      { label = "Edit", key = "e", run = onSelected(function(act) ActionEditor.form(svc, opts, act) end) },
      { label = "Del", key = "d", run = onSelected(function(act)
        if Menu.confirm({ title = "Delete action", text = "Delete '" .. act.label .. "'?",
            yes = "Delete", danger = true }) then
          svc:deleteAction(act.id)
        end
      end) },
      { label = "Up", key = "u", run = onSelected(function(act, page)
        if svc:moveAction(act.id, -1) then page.sel = page.sel - 1 end
      end) },
      { label = "Dn", key = "j", run = onSelected(function(act, page)
        if svc:moveAction(act.id, 1) then page.sel = page.sel + 1 end
      end) },
    },
    status = function()
      local n = #svc:list()
      return n .. " action" .. (n == 1 and "" or "s")
    end,
    hints = { "Click/Enter edit  Bksp=back", "Bksp", "" },
  }
end

function ActionEditor.actions(svc, opts)
  Menu.page(ActionEditor.actionsSpec(svc, opts))
end

---------------------------------------------------------------------------
-- Addresses
---------------------------------------------------------------------------

--- Lines starting with "#" are treated as addresses when present (Create's
-- clipboard convention); otherwise every line is offered.
local function addressCandidates(lines)
  local tagged = {}
  for _, line in ipairs(lines) do
    local a = line:match("^#%s*(.+)$")
    if a then tagged[#tagged + 1] = a end
  end
  return #tagged > 0 and tagged or lines
end

local function importClipboard(svc)
  local title = "Import addresses"
  local lines, scan = Clipboard.readAll()
  if #scan == 0 then
    return Menu.message({ title = title, colour = colors.red, text = {
      "No clipboard found.", "",
      "Put the clipboard in a chest or barrel touching this computer "
        .. "(or on its wired network), then try again." } })
  end
  if #lines == 0 then
    return Menu.message({ title = title, colour = colors.orange, text = {
      ("Found %d clipboard(s), but no readable text."):format(#scan), "",
      "Run /factoryos/tools/clipboard for details." } })
  end
  local candidates = addressCandidates(lines)
  local fresh = {}
  for _, a in ipairs(candidates) do
    if not svc:hasAddress(a) then fresh[#fresh + 1] = a end
  end
  if #fresh == 0 then
    return Menu.message({ title = title, text = ("Found %d line(s), nothing new."):format(#candidates) })
  end
  local text = { ("Found %d line(s), %d new:"):format(#candidates, #fresh) }
  for i, a in ipairs(fresh) do
    if i > 8 then text[#text + 1] = ("...and %d more"):format(#fresh - 8); break end
    text[#text + 1] = "  " .. a
  end
  if Menu.confirm({ title = title, text = text, yes = "Import" }) then
    Menu.message({ title = title, text = ("Imported %d address(es)."):format(svc:addAddress(fresh)) })
  end
end

local function renameAddress(svc, address)
  local new = Menu.prompt({ title = "Rename address", label = "New name for '" .. address .. "'", default = address })
  if new and new ~= address then
    local ok, err = svc:renameAddress(address, new)
    if not ok then Menu.message({ title = "Rename address", text = tostring(err), colour = colors.red }) end
  end
end

local function toggleDefault(svc, address)
  if svc:defaultAddress() == address then svc:setDefaultAddress(nil) else svc:setDefaultAddress(address) end
end

local function deleteAddress(svc, address)
  if Menu.confirm({ title = "Delete address", text = "Delete '" .. address .. "'?", yes = "Delete", danger = true }) then
    svc:removeAddress(address)
  end
end

--- Click on an address: choose what to do with it.
local function addressMenu(svc, address)
  local isDefault = svc:defaultAddress() == address
  local choice = Picker.choose({
    title = "Address: " .. address, search = false,
    entries = {
      { value = "rename", text = "Rename" },
      { value = "default", text = isDefault and "Stop using as default" or "Make default",
        detail = "reset to after actions" },
      { value = "delete", text = "Delete" },
    },
  })
  if choice == "rename" then renameAddress(svc, address)
  elseif choice == "default" then toggleDefault(svc, address)
  elseif choice == "delete" then deleteAddress(svc, address)
  end
end

function ActionEditor.addressesSpec(svc)
  local function onAddress(fn)
    return function(_, page)
      local row = selectedRow(page)
      if row and row.address then return fn(svc, row.address) end
    end
  end
  return {
    title = "Addresses",
    rows = function()
      local list, def = svc:addresses(), svc:defaultAddress()
      if #list == 0 then return { { text = "No addresses yet: A adds, I imports", colour = colors.lightGray } } end
      local rows = {}
      for i, a in ipairs(list) do
        rows[i] = { address = a, text = a, detail = a == def and "default" or nil,
          detailColour = a == def and colors.lime or nil,
          run = function() addressMenu(svc, a) end }
      end
      return rows
    end,
    buttons = {
      { label = "Add", key = "a", run = function()
        local name = Menu.prompt({ title = "Add address", label = "New address" })
        if name then svc:addAddress(name) end
      end },
      { label = "Rename", key = "r", run = onAddress(renameAddress) },
      { label = "Del", key = "d", run = onAddress(deleteAddress) },
      { label = "Default", key = "f", run = onAddress(toggleDefault) },
      { label = "Import", key = "i", run = function() importClipboard(svc) end },
    },
    status = function()
      return "Default (reset to after actions): " .. (svc:defaultAddress() or "none")
    end,
    hints = { "Click a row  Bksp=back", "Bksp", "" },
  }
end

function ActionEditor.addresses(svc)
  Menu.page(ActionEditor.addressesSpec(svc))
end

return ActionEditor
