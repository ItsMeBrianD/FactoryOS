-- ui/health_editor.lua
-- Machine health gauges (Stressometers / Speedometers) on the main
-- computer's terminal, as ui/menu.lua pages (press H; the monitor keeps
-- updating meanwhile).
--
--   HealthEditor.run(healthService, soundService)
--
-- List: one row per line (a gauge, or a linked Speedometer + Stressometer),
-- live status and reading. Click / Enter opens the line's page. Buttons (and
-- keys) act on the highlighted row: R rename, S min RPM, L link with another
-- gauge (picker), T test sound; keys only: I ignore, W always on, U unlink,
-- F forget.
-- Line page: the same as clickable rows with letters; Backspace goes back.

local util = require("core.util")
local Menu = require("ui.menu")
local Picker = require("ui.picker")
local NumberField = require("ui.number_field")

local HealthEditor = {}

local STATUS_COLOUR = { [0] = colors.white, [1] = colors.orange, [2] = colors.red }
local KIND_NAME = { speed = "Speedometer", stress = "Stressometer", line = "line" }

local function flags(g)
  local out = {}
  if g.ignore then out[#out + 1] = "ignored" end
  if g.alwaysOn then out[#out + 1] = "always on" end
  if (tonumber(g.minRpm) or 0) > 0 then out[#out + 1] = ">=" .. g.minRpm .. "rpm" end
  return out
end

local function membersOf(row) return row.members or { row.name } end

local function each(health, row, fn)
  for _, name in ipairs(membersOf(row)) do fn(name) end
end

local function speedMember(health, row)
  for _, name in ipairs(membersOf(row)) do
    if health.gauges[name] and health.gauges[name].kind == "speed" then return name end
  end
end

--- The current row for a line key (lines change as gauges come and go).
local function findRow(health, key)
  for _, row in ipairs(health:list()) do
    if row.key == key then return row end
    for _, m in ipairs(membersOf(row)) do if m == key then return row end end
  end
end

---------------------------------------------------------------------------
-- Operations (shared by the list buttons and the line page)
---------------------------------------------------------------------------

function HealthEditor.rename(health, row)
  local label = Menu.prompt({ title = "Name", label = "Name for " .. table.concat(membersOf(row), " + "),
    default = row.label })
  if label then each(health, row, function(name) health:configure(name, { label = label }) end) end
end

function HealthEditor.toggle(health, row, field)
  local v = not health:gaugeCfg(row.name)[field]
  each(health, row, function(name) health:configure(name, { [field] = v }) end)
end

function HealthEditor.minRpm(health, row)
  local speed = speedMember(health, row)
  if not speed then
    return Menu.message({ title = "Min RPM", text = "Min RPM needs a Speedometer in this line.", colour = colors.red })
  end
  local v = NumberField.ask({ title = "Min RPM: " .. row.label, label = "Alert below this speed (RPM)",
    value = health:gaugeCfg(speed).minRpm or 0, min = 0, max = 256, step = 1, bigStep = 16,
    help = "0 = off" })
  if v then health:configure(speed, { minRpm = v }) end
end

--- Pick another single gauge to link `row` with (Speedometer + Stressometer).
function HealthEditor.link(health, row)
  if #membersOf(row) ~= 1 then
    return Menu.message({ title = "Link", text = "This line is already a linked pair. Unlink it first.",
      colour = colors.red })
  end
  local mine = health.gauges[row.name] and health.gauges[row.name].kind
  local entries = {}
  for _, other in ipairs(health:list()) do
    if other.key ~= row.key and #membersOf(other) == 1 then
      local kind = health.gauges[other.name] and health.gauges[other.name].kind
      entries[#entries + 1] = { value = other.name, text = other.label,
        detail = (KIND_NAME[kind] or kind or "?") .. (kind == mine and " (same kind)" or ""),
        search = other.name }
    end
  end
  if #entries == 0 then
    return Menu.message({ title = "Link", text = "No other single gauge to link with." })
  end
  local other = Picker.choose({ title = "Link " .. row.label .. " with", entries = entries })
  if not other then return end
  local otherRow = findRow(health, other)
  local default = row.label ~= row.name and row.label or (otherRow and otherRow.label) or row.label
  local label = Menu.prompt({ title = "Name the line", label = "Name for the line", default = default }) or default
  local ok, err = health:link(row.name, other, label)
  if not ok then Menu.message({ title = "Link", text = tostring(err), colour = colors.red }) end
end

function HealthEditor.unlink(health, row)
  local members = membersOf(row)
  if #members < 2 then
    return Menu.message({ title = "Unlink", text = "That line isn't linked.", colour = colors.red })
  end
  health:unlink(row.name)
  -- keep them apart even though they share a label
  local a, b = members[1], members[2]
  health:configure(b, { label = health:label(b) .. " (2)" })
  health:configure(a, { label = health:label(a) })
end

function HealthEditor.forget(health, row)
  if Menu.confirm({ title = "Forget", danger = true, yes = "Forget",
      text = { "Forget " .. row.label .. "?", "",
        "Its settings are dropped; an attached gauge shows up again as new." } }) then
    each(health, row, function(name) health:forget(name) end)
    return true
  end
end

local function testSound(sound)
  if not (sound and sound:play("machineAlarm", true)) then
    Menu.message({ title = "Sound", text = "No speaker attached", colour = colors.red })
  end
end

---------------------------------------------------------------------------
-- Line page
---------------------------------------------------------------------------

function HealthEditor.lineSpec(health, sound, key)
  local function current() return findRow(health, key) end
  local function act(fn)
    return function()
      local row = current()
      if row then return fn(row) end
    end
  end
  return {
    title = function()
      local row = current()
      return "Health: " .. (row and row.label or "gone")
    end,
    rows = function()
      local row = current()
      if not row then return { { text = "This gauge is no longer known.", colour = colors.lightGray } } end
      local g = health:gaugeCfg(row.name)
      local speed = speedMember(health, row)
      local rows = {
        { heading = true, text = (row.status or "?"):upper() .. "  " .. health.readingText(row) },
      }
      for _, m in ipairs(membersOf(row)) do
        local kind = health.gauges[m] and health.gauges[m].kind
        rows[#rows + 1] = { text = "  " .. m, detail = KIND_NAME[kind] or kind, colour = colors.lightGray }
      end
      local function add(k, text, detail, run) rows[#rows + 1] = { key = k, text = text, detail = detail, run = run } end
      add("r", "Name", row.label, act(function(r) HealthEditor.rename(health, r) end))
      add("i", "Ignore", g.ignore and "yes: no alerts" or "no", act(function(r) HealthEditor.toggle(health, r, "ignore") end))
      add("w", "Always on", g.alwaysOn and "yes: stopped = alert" or "no",
        act(function(r) HealthEditor.toggle(health, r, "alwaysOn") end))
      if speed then
        local min = tonumber(health:gaugeCfg(speed).minRpm) or 0
        add("s", "Min RPM", min > 0 and (min .. " RPM") or "off", act(function(r) HealthEditor.minRpm(health, r) end))
      end
      if #membersOf(row) == 1 then
        add("l", "Link with another gauge", nil, act(function(r) HealthEditor.link(health, r) end))
      else
        add("u", "Unlink", nil, act(function(r) HealthEditor.unlink(health, r) end))
      end
      add("f", "Forget", nil, act(function(r) if HealthEditor.forget(health, r) then return Menu.BACK end end))
      return rows
    end,
    status = function()
      local row = current()
      if not row then return "" end
      local f = flags(health:gaugeCfg(row.name))
      return (row.text or row.status or "") .. (#f > 0 and ("  [" .. table.concat(f, ", ") .. "]") or "")
    end,
    hints = { "Click a row  Bksp=back", "Bksp", "" },
  }
end

---------------------------------------------------------------------------
-- List page
---------------------------------------------------------------------------

function HealthEditor.listRows(health, sound)
  local rows = {}
  if not health:isEnabled() then
    rows[#rows + 1] = { heading = true, text = "Alerts are off (enabled = false in health.cfg)" }
  end
  local list = health:list()
  if #list == 0 then
    rows[#rows + 1] = { text = "No Stressometers/Speedometers found.", colour = colors.lightGray }
    rows[#rows + 1] = { text = "Wire them to this computer with wired modems", colour = colors.lightGray }
    rows[#rows + 1] = { text = "(right-click each modem).", colour = colors.lightGray }
  end
  for _, row in ipairs(list) do
    local f = flags(health:gaugeCfg(row.name))
    local detail = (row.status or "?") .. "  " .. health.readingText(row)
    if #f > 0 then detail = "[" .. table.concat(f, ", ") .. "] " .. detail end
    rows[#rows + 1] = { line = row, text = row.label, detail = detail,
      colour = STATUS_COLOUR[row.severity or 0], detailColour = (row.severity or 0) > 0 and STATUS_COLOUR[row.severity] or nil,
      run = function() Menu.page(HealthEditor.lineSpec(health, sound, row.key)) end }
  end
  return rows
end

function HealthEditor.spec(health, sound)
  local function onSelected(fn)
    return function(_, page)
      local r = page.rowList and page.sel and page.rowList[page.sel]
      if r and r.line then return fn(r.line) end
    end
  end
  return {
    title = "Machine health",
    rows = function() return HealthEditor.listRows(health, sound) end,
    -- buttons that fit 39 columns; I / W / U / F work as keys too (and are
    -- rows on each line's page)
    buttons = {
      { label = "Rename", key = "r", run = onSelected(function(r) HealthEditor.rename(health, r) end) },
      { label = "RPM", key = "s", run = onSelected(function(r) HealthEditor.minRpm(health, r) end) },
      { label = "Link", key = "l", run = onSelected(function(r) HealthEditor.link(health, r) end) },
      { label = "Test", key = "t", run = function() testSound(sound) end },
    },
    shortcuts = {
      { key = "i", run = onSelected(function(r) HealthEditor.toggle(health, r, "ignore") end) },
      { key = "w", run = onSelected(function(r) HealthEditor.toggle(health, r, "alwaysOn") end) },
      { key = "u", run = onSelected(function(r) HealthEditor.unlink(health, r) end) },
      { key = "f", run = onSelected(function(r) HealthEditor.forget(health, r) end) },
    },
    status = function()
      local s = health:summary()
      return ("%d lines: %d ok, %d warn, %d stalled"):format(s.total or 0, s.ok or 0, s.warn or 0, s.bad or 0)
    end,
    hints = { "Click a row  Bksp=back", "Bksp", "" },
  }
end

function HealthEditor.run(health, sound)
  Menu.page(HealthEditor.spec(health, sound))
end

return HealthEditor
