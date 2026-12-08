-- ui/alert_editor.lua
-- Low-stock alert thresholds and the speaker, as a ui/menu.lua page on the
-- main computer's terminal (the monitor keeps updating meanwhile). Items are
-- chosen with the ui/picker.lua item picker (type to filter, click to pick).
--
--   AlertEditor.run(alertsService, soundService, { stock = stock })
--
-- Click / Enter on an alert edits it; A add, E edit, D delete, M mute or
-- unmute, T test sound, Backspace back.

local util = require("core.util")
local Menu = require("ui.menu")
local Picker = require("ui.picker")
local NumberField = require("ui.number_field")

local AlertEditor = {}

local function soundLine(sound)
  if not sound then return "Sound: not set up" end
  if not sound:available() then return "Sound: no speaker attached" end
  if sound:isMuted() then return "Sound: muted (M to unmute)" end
  return "Sound: on (" .. tostring(sound.speaker.name) .. ")"
end

--- Pick an item (or keep `old`) and its threshold. 0 removes the alert.
function AlertEditor.editThreshold(alerts, opts, old, current)
  local item = old
  if not old then
    item = Picker.item({ stock = opts.stock, title = "Alert for which item?" })
    if not item then return end
  end
  local value = NumberField.ask({ title = "Alert: " .. util.prettyName(item),
    label = "Alert when stock is below", value = current or 64, min = 0, step = 1, bigStep = 64,
    help = "0 removes the alert" })
  if not value then return end
  local ok, saved = alerts:setThreshold(item, value)
  if not ok then return Menu.message({ title = "Alert", text = "Not saved", colour = colors.red }) end
  if old and saved ~= old then alerts:setThreshold(old, 0) end
end

--- Change which item an existing alert watches.
local function changeItem(alerts, opts, entry)
  local item = Picker.item({ stock = opts.stock, current = entry.item, title = "Alert for which item?" })
  if item and item ~= entry.item then
    alerts:setThreshold(item, entry.threshold)
    alerts:setThreshold(entry.item, 0)
  end
end

local function entryMenu(alerts, opts, entry)
  local choice = Picker.choose({
    title = "Alert: " .. util.prettyName(entry.item), search = false,
    entries = {
      { value = "threshold", text = "Change threshold", detail = util.formatCount(entry.threshold) },
      { value = "item", text = "Change item", detail = util.prettyName(entry.item) },
      { value = "delete", text = "Delete" },
    },
  })
  if choice == "threshold" then AlertEditor.editThreshold(alerts, opts, entry.item, entry.threshold)
  elseif choice == "item" then changeItem(alerts, opts, entry)
  elseif choice == "delete" then alerts:setThreshold(entry.item, 0)
  end
end

function AlertEditor.spec(alerts, sound, opts)
  opts = opts or {}
  local function onSelected(fn)
    return function(_, page)
      local row = page.rowList and page.sel and page.rowList[page.sel]
      if row and row.entry then return fn(row.entry) end
    end
  end
  return {
    title = "Low-stock alerts",
    rows = function()
      local rows = {}
      if not alerts:isEnabled() then
        rows[#rows + 1] = { heading = true, text = "Alerts are off (enabled = false in alerts.cfg)" }
      end
      local list = alerts:list()
      if #list == 0 then
        rows[#rows + 1] = { text = "No alerts yet: click Add (or press A)", colour = colors.lightGray }
      end
      for _, e in ipairs(list) do
        local have = e.count and util.formatCount(e.count) or "?"
        rows[#rows + 1] = { entry = e, text = util.prettyName(e.item),
          detail = ("%s / %s%s"):format(have, util.formatCount(e.threshold), e.low and "  LOW" or ""),
          colour = e.low and colors.orange or nil, detailColour = e.low and colors.orange or nil,
          run = function() entryMenu(alerts, opts, e) end }
      end
      return rows
    end,
    buttons = {
      { label = "Add", key = "a", run = function() AlertEditor.editThreshold(alerts, opts, nil, nil) end },
      { label = "Edit", key = "e", run = onSelected(function(e)
        AlertEditor.editThreshold(alerts, opts, e.item, e.threshold)
      end) },
      { label = "Del", key = "d", run = onSelected(function(e) alerts:setThreshold(e.item, 0) end) },
      { label = "Mute", key = "m", run = function()
        if sound then sound:setMuted(not sound:isMuted()) end
      end },
      { label = "Test", key = "t", run = function()
        if not sound or not sound:play("test", true) then
          Menu.message({ title = "Sound", text = "No speaker attached", colour = colors.red })
        end
      end },
    },
    status = function() return soundLine(sound) end,
    hints = { "Click a row  Bksp=back", "Bksp", "" },
  }
end

function AlertEditor.run(alerts, sound, opts)
  Menu.page(AlertEditor.spec(alerts, sound, opts))
end

return AlertEditor
