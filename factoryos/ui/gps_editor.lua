-- ui/gps_editor.lua
-- Main computer terminal page (press G): GPS status and the known GPS hosts,
-- as a ui/menu.lua page. Click a host (or highlight it and press R) to
-- remove it, for a host that's gone for good: one that's still running
-- registers again with its next heartbeat. # removes a host by its id.
--
--   GpsEditor.run(gps)   -- services/gps.lua instance; Backspace goes back

local Gps = require("services.gps")
local Menu = require("ui.menu")
local NumberField = require("ui.number_field")

local GpsEditor = {}

local function remove(gps, id)
  if not Menu.confirm({ title = "Remove GPS host", yes = "Remove", danger = true,
      text = { ("Remove GPS host #%d?"):format(id), "",
        "A host that is still running registers again with its next heartbeat." } }) then
    return
  end
  if not gps:forget(id) then
    Menu.message({ title = "GPS", text = ("No GPS host #%d."):format(id), colour = colors.red })
  end
end

function GpsEditor.rows(gps)
  local p = gps:payload()
  local rows = {
    { heading = true, text = ("%s  %s%s"):format(Gps.BADGES[p.status] or p.status, p.text,
      p.fix and (" at %d %d %d"):format(p.fix.x, p.fix.y, p.fix.z) or "") },
  }
  if #p.hosts == 0 then
    rows[#rows + 1] = { text = "None yet. Install a GPS host with the installer", colour = colors.lightGray }
    rows[#rows + 1] = { text = "disk; it shows up here once it reports in.", colour = colors.lightGray }
  end
  for _, host in ipairs(p.hosts) do
    rows[#rows + 1] = { host = host,
      text = ("#%-4d %s"):format(host.id, host.label),
      detail = Gps.coordText(host) .. "  " .. (host.coordsOff and "coords off" or Gps.hostState(host)),
      colour = host.online and colors.white or colors.red,
      detailColour = host.coordsOff and colors.orange or nil,
      run = function() remove(gps, host.id) end }
  end
  return rows, p
end

function GpsEditor.spec(gps)
  local function removeSelected(_, page)
    local r = page.rowList and page.sel and page.rowList[page.sel]
    if r and r.host then remove(gps, r.host.id) end
  end
  local function removeById()
    local id = NumberField.ask({ title = "Remove GPS host", label = "Computer id of the host", value = 0, min = 0 })
    if id then remove(gps, id) end
  end
  return {
    title = "GPS hosts",
    rows = function() return (GpsEditor.rows(gps)) end,
    buttons = {
      { label = "Remove", key = "r", run = removeSelected },
      { label = "By id", key = "#", run = removeById },
    },
    status = function()
      local p = gps:payload()
      return ("%d hosts, %d online"):format(#p.hosts, p.online or 0)
    end,
    hints = { "Click a host to remove  Bksp", "Bksp", "" },
  }
end

function GpsEditor.run(gps)
  Menu.page(GpsEditor.spec(gps))
end

return GpsEditor
