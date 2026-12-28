-- views/term_menu.lua
-- The main computer's management menu on its own terminal (an Advanced
-- Computer: colour, mouse clicks and keys). Runs next to the monitor app in
-- apps/main.lua (parallel.waitForAny), so the factory keeps running while
-- you use it.
--
--   TermMenu.run(ctx)   -- returns when the user picks System > Exit to shell
--
-- Sections (ui/menu_registry.lua; other modules add entries there):
--   S Status          live overview: version, uptime, modem, monitors, nodes...
--   C Config          Health gauges (H), Low-stock alerts (L), Actions (A),
--                     Addresses (D): clickable editor pages in ui/*_editor.lua
--   B Buildings       building nodes, online state, details, forget
--   I Installer disk  disk drives, write / refresh the node installer floppy;
--                     a pocket computer in the drive becomes a remote
--   P Remotes         pocket remotes (ui/remotes_menu.lua)
--   M Monitors        which page and text size each monitor shows (ui/displays.lua)
--   G GPS             GPS hosts (ui/gps_editor.lua)
--   R Data            reset all data (services/reset.lua)
--   O Logs            logs/latest.log, scrollable, live
--   Y System          version + update check, print guidebook (ui/guidebook_menu.lua),
--                     reboot, exit to shell
-- A, D, L and H also work from the top menu (the old terminal hotkeys).
--
-- ctx (from apps/main.lua): services stock, actions, alerts, sound, health,
-- nodes, provision, updater, server, app, cfg, plus optional gps, displays,
-- reset, and helpers:
--   ctx.edit(fn)          run fn while the updater waits ("editor open")
--   ctx.statusLines()     device lines from main's attachDevices
--   ctx.drives()          disk drive names
--   ctx.notice()          "Updating ..." text once a restart is coming
--   ctx.root              FactoryOS folder (logs in <root>/logs)

local Menu = require("ui.menu")
local registry = require("ui.menu_registry")
local util = require("core.util")
local Miners = require("services.miners")

local TermMenu = {}
TermMenu.registry = registry
TermMenu.register = registry.register   -- shorthand: require("views.term_menu").register{...}

local LOG_LINES = 300

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------

local function call(obj, method, ...)
  if not obj or type(obj[method]) ~= "function" then return nil end
  local ok, a, b = pcall(obj[method], obj, ...)
  if ok then return a, b end
end

local function duration(seconds)
  seconds = math.floor(tonumber(seconds) or 0)
  if seconds < 60 then return seconds .. "s" end
  if seconds < 3600 then return ("%dm %ds"):format(seconds / 60, seconds % 60) end
  if seconds < 86400 then return ("%dh %dm"):format(seconds / 3600, (seconds % 3600) / 60) end
  return ("%dd %dh"):format(seconds / 86400, (seconds % 86400) / 3600)
end
TermMenu.duration = duration

local function version(ctx)
  return tostring(call(ctx.updater, "current") or "?")
end

--- Run one of the editors (ui/*_editor.lua); the updater waits while it's open.
local function editor(ctx, fn)
  if ctx.edit then ctx.edit(fn) else fn() end
end

local function nodeCounts(ctx)
  local total, online = call(ctx.nodes, "counts")
  return total or 0, online or 0
end

local function lowCount(ctx)
  local low = call(ctx.alerts, "lowItems")
  return low and #low or 0
end

local function healthSummary(ctx)
  return call(ctx.health, "summary") or { total = 0, ok = 0, warn = 0, bad = 0 }
end

local function statusLine(ctx, label)
  for _, line in ipairs(ctx.statusLines and ctx.statusLines() or {}) do
    if line.label == label then return line end
  end
end

--- Short footer status shown on every page.
local function footerStatus(ctx)
  local notice = ctx.notice and ctx.notice()
  if notice then return notice end
  local total, online = nodeCounts(ctx)
  local parts = { "v" .. version(ctx) }
  if total > 0 then parts[#parts + 1] = ("%d/%d bldg"):format(online, total) end
  local low = lowCount(ctx)
  if low > 0 then parts[#parts + 1] = low .. " low" end
  local hs = healthSummary(ctx)
  if hs.bad > 0 then parts[#parts + 1] = hs.bad .. " stalled" end
  return table.concat(parts, "  ")
end

--- Monitors attached (from ui/displays.lua when main has it, else peripherals).
local function monitorList(ctx)
  local info = ctx.displays and call(ctx.displays, "info")
  if info and info.monitors then return info.monitors, info.pages end
  local out = {}
  if peripheral and peripheral.getNames then
    for _, name in ipairs(peripheral.getNames()) do
      local ok, isMon = pcall(function()
        if peripheral.hasType then return peripheral.hasType(name, "monitor") end
        return peripheral.getType(name) == "monitor"
      end)
      if ok and isMon then
        local okSize, w, h = pcall(peripheral.call, name, "getSize")
        out[#out + 1] = { name = name, w = okSize and w or nil, h = okSize and h or nil,
          title = (ctx.monitorName and ctx.monitorName() == name) and "in use" or nil }
      end
    end
  end
  return out
end

local function healthColour(st)
  if st == "bad" then return colors.red elseif st == "warn" then return colors.orange end
  return colors.lime
end

---------------------------------------------------------------------------
-- Status (live)
---------------------------------------------------------------------------

function TermMenu.statusRows(ctx)
  local rows = {}
  local function add(label, text, colour)
    rows[#rows + 1] = { text = ("%-13s%s"):format(label, text), colour = colour }
  end
  local function head(text) rows[#rows + 1] = { heading = true, text = text } end

  head("This computer")
  local label = os.getComputerLabel and os.getComputerLabel()
  add("Computer", "#" .. os.getComputerID() .. (label and ('  "' .. label .. '"') or ""))
  add("Version", version(ctx), ctx.notice and ctx.notice() and colors.yellow or nil)
  add("Uptime", duration(os.clock()))

  head("Network")
  local modem = statusLine(ctx, "Modem")
  local open = call(ctx.server, "isOpen")
  add("Modem", modem and modem.text or "not found",
    (modem and modem.ok) and (open == false and colors.orange or colors.lime) or colors.red)
  add("Rednet", open and "open, hosting factoryos-main" or "closed", open and colors.lime or colors.red)
  if ctx.gps then
    local state, text = call(ctx.gps, "status")
    if state and state ~= "none" then
      add("GPS", text or state, state == "ok" and colors.lime or state == "pending" and colors.lightGray
        or state == "warn" and colors.orange or colors.red)
    end
  end

  head("Devices")
  local mons = monitorList(ctx)
  if #mons == 0 then
    add("Monitors", "none", colors.orange)
  else
    for i, m in ipairs(mons) do
      add(i == 1 and "Monitors" or "", ("%s %sx%s%s"):format(m.name, tostring(m.w or "?"), tostring(m.h or "?"),
        m.title and (" - " .. m.title) or ""), colors.lime)
    end
  end
  local ticker = statusLine(ctx, "Stock ticker")
  local items = ctx.stock and ctx.stock.items and #ctx.stock.items or 0
  add("Stock ticker", ticker and ticker.ok and (ticker.text .. ", " .. items .. " items") or "not found",
    ticker and ticker.ok and (ctx.stock and ctx.stock.error and colors.orange or colors.lime) or colors.red)
  for _, l in ipairs({ "Requesters", "Gauges", "Disk drive", "Speaker" }) do
    local line = statusLine(ctx, l)
    if line then add(l, line.text, colors.white) end
  end

  head("Factory")
  local total, online = nodeCounts(ctx)
  add("Buildings", total == 0 and "none yet" or ("%d online, %d offline"):format(online, total - online),
    total == online and colors.lime or colors.orange)
  local low = lowCount(ctx)
  local alertsOn = call(ctx.alerts, "isEnabled") ~= false
  add("Low stock", (low == 0 and "nothing low" or (low .. " below threshold")) .. (alertsOn and "" or " (alerts off)"),
    low == 0 and colors.lime or colors.orange)
  local hs = healthSummary(ctx)
  add("Health", hs.total == 0 and "no gauges" or ("%d ok, %d warn, %d stalled"):format(hs.ok, hs.warn, hs.bad),
    hs.bad > 0 and colors.red or hs.warn > 0 and colors.orange or colors.lime)
  return rows
end

local function statusPage(ctx)
  return Menu.page({ title = "Status", rows = function() return TermMenu.statusRows(ctx) end,
    status = function() return footerStatus(ctx) end, refresh = 1,
    hints = { "Up/Dn scroll  Bksp=back", "Bksp", "" } })
end

---------------------------------------------------------------------------
-- Config editors
---------------------------------------------------------------------------

function TermMenu.openEditor(ctx, which)
  local ActionEditor = require("ui.action_editor")
  editor(ctx, function()
    if which == "health" then
      require("ui.health_editor").run(ctx.health, ctx.sound)
    elseif which == "alerts" then
      require("ui.alert_editor").run(ctx.alerts, ctx.sound, { stock = ctx.stock })
    elseif which == "actions" then
      ActionEditor.actions(ctx.actions, { stock = ctx.stock })
    elseif which == "addresses" then
      ActionEditor.addresses(ctx.actions)
    end
  end)
end

---------------------------------------------------------------------------
-- Buildings
---------------------------------------------------------------------------

local function nodeDetail(ctx, id)
  local function rows()
    local d = call(ctx.nodes, "detail", id)
    if not d then return { { text = "This building is no longer known." } } end
    local out = {}
    local function add(label, text, colour) out[#out + 1] = { text = ("%-12s%s"):format(label, text), colour = colour } end
    add("Status", d.online and "online" or "offline", d.online and colors.lime or colors.red)
    add("Computer", "#" .. d.id)
    add("Last seen", d.ageSeconds and (duration(d.ageSeconds) .. " ago") or "never")
    add("Version", tostring(d.version or "?"), d.version == version(ctx) and nil or colors.orange)
    if d.uptime then add("Uptime", duration(d.uptime)) end
    if d.kinds then add("Stock", ("%d kinds, %s items"):format(d.kinds, util.formatCount(d.total or 0))) end
    if d.inPerMin then add("In / out", ("%.1f / %.1f per min"):format(d.inPerMin, d.outPerMin or 0)) end
    add("Packagers", tostring(#(d.packagers or {})))
    if d.health then add("Health", d.health, healthColour(d.health)) end
    if #(d.gauges or {}) > 0 then
      out[#out + 1] = { heading = true, text = "Gauges" }
      for _, g in ipairs(d.gauges) do
        out[#out + 1] = { text = "  " .. g.name, detail = g.health or g.kind, detailColour = healthColour(g.health) }
      end
    end
    out[#out + 1] = { heading = true, text = "Rename it on the node itself (press N there)." }
    return out
  end
  return Menu.page({
    title = function()
      local d = call(ctx.nodes, "detail", id)
      return "Buildings > " .. (d and d.name or ("#" .. id))
    end,
    rows = rows,
    buttons = { { label = "Forget", key = "f", danger = true, run = function()
      local d = call(ctx.nodes, "detail", id)
      if Menu.confirm({ title = "Forget building", danger = true, yes = "Forget",
        text = ('Forget "%s" (#%d)? It joins again if it reports in.'):format(d and d.name or "?", id) }) then
        call(ctx.nodes, "forget", id)
        return Menu.BACK
      end
    end } },
    status = function() return footerStatus(ctx) end,
  })
end

function TermMenu.buildingRows(ctx)
  local list = call(ctx.nodes, "list") or {}
  local miners = call(ctx.miners, "list") or {}
  if #list == 0 and #miners == 0 then
    return { { text = "No buildings yet. Make an installer disk (Installer disk)", colour = colors.lightGray },
             { text = "and boot a computer in each building with it.", colour = colors.lightGray } }
  end
  local rows = {}
  for _, n in ipairs(list) do
    local seen = n.online and "online" or ("offline" .. (n.ageSeconds and (", " .. duration(n.ageSeconds)) or ""))
    rows[#rows + 1] = {
      text = n.name, detail = seen .. "  #" .. n.id,
      colour = n.online and colors.white or colors.lightGray,
      detailColour = n.online and colors.lime or colors.red,
      run = function() return nodeDetail(ctx, n.id) end,
    }
  end
  if #miners > 0 then rows[#rows + 1] = { heading = true, text = "Miners" } end
  for _, m in ipairs(miners) do
    rows[#rows + 1] = {
      text = m.name, detail = Miners.stateText(m) .. "  #" .. m.id,
      colour = m.online and colors.white or colors.lightGray,
      detailColour = m.online and colors.lime or colors.red,
      run = function()
        if Menu.confirm({ title = "Forget miner", danger = true, yes = "Forget",
          text = ('Forget "%s" (#%d)? It joins again if it reports in.'):format(m.name, m.id) }) then
          call(ctx.miners, "forget", m.id)
        end
      end,
    }
  end
  return rows
end

local function buildingsPage(ctx)
  return Menu.page({ title = "Buildings", rows = function() return TermMenu.buildingRows(ctx) end,
    status = function()
      local total, online = nodeCounts(ctx)
      return ("%d/%d online"):format(online, total)
    end })
end

---------------------------------------------------------------------------
-- Installer disk
---------------------------------------------------------------------------

--- State of the floppy in drive `name`.
function TermMenu.driveState(ctx, name)
  local Provision = require("services.provision")
  local st = { name = name }
  if not disk or not disk.isPresent(name) then st.text = "empty"; return st end
  if not disk.hasData(name) then st.text = "not a floppy"; return st end
  st.present = true
  st.label = disk.getLabel(name)
  local mount = disk.getMountPath(name)
  st.mount = mount
  if mount and Provision.mediaKind and Provision.mediaKind(name) == "computer" then
    -- A pocket computer: services/provision.lua makes it a remote.
    st.computer = true
    local cs = Provision.computerState(mount)
    if cs.state == "remote" then
      st.current = cs.synced == version(ctx)
      st.text = st.current and "remote, up to date" or "remote, old"
    elseif cs.state == "blank" then
      st.text = "new pocket computer"
    else
      st.text = "computer (left alone)"
    end
  elseif mount then
    local marker = fs.combine(mount, Provision.MARKER)
    st.installer = fs.exists(marker)
    if st.installer then
      local h = fs.open(marker, "r")
      st.written = h and (h.readAll() or ""):match("^%s*(.-)%s*$") or "?"
      if h then h.close() end
      st.current = st.written == Provision.markerToken(version(ctx))
      local v = st.written:match("^([^|]*)")
      if st.current then
        st.text = "installer, up to date"
      elseif v == version(ctx) then
        st.text = "installer, old factory key"
      else
        st.text = "installer, old (" .. v .. ")"
      end
    elseif #fs.list(mount) == 0 then
      st.text = "blank floppy"
    else
      st.text = "has other files (left alone)"
    end
  end
  return st
end

--- Write (or refresh) the installer on drive `name`. Returns a message.
function TermMenu.writeInstaller(ctx, name)
  local Provision = require("services.provision")
  local st = TermMenu.driveState(ctx, name)
  if not st.present then return "No floppy in " .. name end
  if st.computer then
    -- Pocket computer: (re)install the remote, even over an existing one.
    if st.text:find("left alone") then return "That computer isn't a blank pocket or remote." end
    local ok, result = pcall(ctx.provision.check, ctx.provision, name, { force = true })
    if not ok then return "Failed: " .. tostring(result) end
    return ctx.provision.last or ("Result: " .. tostring(result))
  end
  if not st.installer and not st.text:find("blank") then
    return "That disk has other files. Use a blank floppy."
  end
  if st.installer then
    -- Make provision see it as out of date so it rewrites everything.
    local h = fs.open(fs.combine(st.mount, Provision.MARKER), "w")
    if h then h.write("stale\n"); h.close() end
  end
  local ok, result = pcall(ctx.provision.check, ctx.provision, name)
  if not ok then return "Failed: " .. tostring(result) end
  if result == "written" or result == "refreshed" then return "Installer written to the disk in " .. name end
  return ctx.provision.last or ("Result: " .. tostring(result))
end

local function installerPage(ctx)
  local message
  local function rows()
    local out = {}
    local drives = ctx.drives and ctx.drives() or {}
    if #drives == 0 then
      out[#out + 1] = { text = "No disk drive. Place one next to this computer,", colour = colors.orange }
      out[#out + 1] = { text = "put a blank floppy in it and it becomes a node", colour = colors.lightGray }
      out[#out + 1] = { text = "installer automatically. A pocket computer put", colour = colors.lightGray }
      out[#out + 1] = { text = "in it becomes a FactoryOS remote.", colour = colors.lightGray }
    end
    for _, name in ipairs(drives) do
      local st = TermMenu.driveState(ctx, name)
      out[#out + 1] = {
        text = name .. (st.label and (' "' .. st.label .. '"') or ""),
        detail = st.text,
        detailColour = st.current and colors.lime or st.present and colors.orange or colors.lightGray,
        run = st.present and function()
          if Menu.confirm({ title = "Installer disk", yes = st.computer and "Install" or "Write",
            text = st.computer
              and ("Install the FactoryOS remote (v%s) on the pocket in %s? Its settings are kept."):format(version(ctx), name)
              or ("Write the FactoryOS installer (v%s) to the disk in %s?%s"):format(version(ctx), name,
              st.installer and " The old installer on it is replaced." or "") }) then
            message = TermMenu.writeInstaller(ctx, name)
          end
        end or nil,
      }
    end
    out[#out + 1] = { text = "" }
    out[#out + 1] = { text = "Installer disks and remotes hold the factory", colour = colors.orange }
    out[#out + 1] = { text = "key: whoever has one can join this factory.", colour = colors.orange }
    if message then out[#out + 1] = { text = message, colour = colors.yellow } end
    if ctx.provision and ctx.provision.last and ctx.provision.last ~= message then
      out[#out + 1] = { text = "Last: " .. ctx.provision.last, colour = colors.lightGray }
    end
    out[#out + 1] = { text = "Pick a drive to (re)write its installer disk.", colour = colors.lightGray }
    out[#out + 1] = { text = "New remote: put a pocket computer in the drive,", colour = colors.lightGray }
    out[#out + 1] = { text = "wait for the message, take it out (P Remotes).", colour = colors.lightGray }
    return out
  end
  return Menu.page({ title = "Installer disk", rows = rows,
    status = function() return "Installer v" .. version(ctx) end })
end

---------------------------------------------------------------------------
-- Monitors (multi-monitor page assignment, ui/displays.lua)
---------------------------------------------------------------------------

local function pickPage(ctx, mon, pageList)
  local rows = {}
  for _, p in ipairs(pageList) do
    rows[#rows + 1] = { text = p.title, detail = p.id == mon.page and "showing" or nil,
      run = function()
        local ok, err = call(ctx.displays, "set", mon.name, p.id)
        if not ok then Menu.message({ title = "Monitors", text = tostring(err or "failed") }) end
        if ctx.redraw then ctx.redraw() end
        return Menu.BACK
      end }
  end
  return Menu.page({ title = "Monitors > " .. mon.name, rows = rows })
end

--- "Auto 0.5 = 57x24 chars (saved)" for a display.list monitor entry.
function TermMenu.textSizeText(m)
  local val = m.scaleSetting == "auto" and ("Auto " .. tostring(m.scale)) or tostring(m.scale)
  local src = m.scaleLocked and "main.cfg, fixed" or (m.scaleSource == "saved" and "set here" or "auto")
  return ("%s = %sx%s chars (%s)"):format(val, tostring(m.w or "?"), tostring(m.h or "?"), src)
end

--- One monitor: its size, page (pick it unless main.cfg locks it) and text
--- size with Bigger / Smaller / Auto, applied to the monitor straight away.
--- Returns the Menu.page spec (tests build it with Menu.newPage).
function TermMenu.monitorPageSpec(ctx, name)
  local function find()
    local mons, pageList = monitorList(ctx)
    for _, m in ipairs(mons) do if m.name == name then return m, pageList end end
  end
  local function act(method, ...)
    local args = { ... }
    return function()
      local ok, err = call(ctx.displays, method, name, util.unpack(args))
      if not ok then Menu.message({ title = "Monitors > " .. name, text = tostring(err or "failed") }) end
      if ctx.redraw then ctx.redraw() end
    end
  end
  local bigger, smaller, auto = act("stepScale", 1), act("stepScale", -1), act("setScale", "auto")
  return {
    title = "Monitors > " .. name,
    rows = function()
      local m, pageList = find()
      if not m then return { { text = "Monitor detached.", colour = colors.orange } } end
      local rows = {
        { text = "Monitor", detail = ("%sx%s blocks"):format(tostring(m.blocksW or "?"), tostring(m.blocksH or "?")) },
        { text = "Page", key = "p", detail = (m.title or "?") .. (m.locked and " (main.cfg)" or ""),
          run = (not m.locked and pageList) and function() return pickPage(ctx, m, pageList) end or nil },
        { text = "Text size", detail = TermMenu.textSizeText(m) },
      }
      if m.scaleLocked then
        rows[#rows + 1] = { text = "  Fixed by textScale in main.cfg", colour = colors.lightGray }
      else
        rows[#rows + 1] = { text = "  Bigger text", key = "+",
          detail = (m.scale or 0) >= (m.maxScale or 5) and "biggest that fits" or nil,
          run = (m.scale or 0) < (m.maxScale or 5) and bigger or nil }
        rows[#rows + 1] = { text = "  Smaller text", key = "-",
          detail = (m.scale or 0) <= 0.5 and "smallest (0.5)" or nil,
          run = (m.scale or 0) > 0.5 and smaller or nil }
        rows[#rows + 1] = { text = "  Auto size", key = "a", run = m.scaleSetting ~= "auto" and auto or nil }
      end
      rows[#rows + 1] = { text = "Identify", key = "i", run = act("identify") }
      return rows
    end,
    shortcuts = { { key = "=", run = bigger } },
    status = function()
      local m = find()
      if m and m.locked then return "Page set in main.cfg; text size changes here" end
      return "+ / - / A text size, P page, I identify"
    end,
  }
end

local function monitorPage(ctx, name)
  return Menu.page(TermMenu.monitorPageSpec(ctx, name))
end

function TermMenu.monitorRows(ctx)
  local mons, pageList = monitorList(ctx)
  local rows = {}
  if #mons == 0 then rows[1] = { text = "No monitors attached.", colour = colors.orange } end
  for _, m in ipairs(mons) do
    local size = m.scale and (" @" .. tostring(m.scale)) or ""
    rows[#rows + 1] = { text = m.name, detail = ("%s%s  %sx%s%s"):format(m.title or "?",
      m.locked and "*" or "", tostring(m.w or "?"), tostring(m.h or "?"), size),
      run = ctx.displays and pageList and function() return monitorPage(ctx, m.name) end or nil }
  end
  return rows
end

local function monitorsPage(ctx)
  return Menu.page({ title = "Monitors", rows = function() return TermMenu.monitorRows(ctx) end,
    buttons = ctx.displays and { { label = "Identify all", key = "i", run = function()
      call(ctx.displays, "identify")
    end } } or nil,
    status = function() return "Pick a monitor: page and text size (* = page in main.cfg)" end })
end

---------------------------------------------------------------------------
-- Logs
---------------------------------------------------------------------------

local LEVEL_COLOURS = { ERROR = "red", WARN = "orange", INFO = "white", DEBUG = "lightGray" }

function TermMenu.logRows(path, width)
  local lines = {}
  if fs.exists(path) then
    local h = fs.open(path, "r")
    if h then
      local all = {}
      while true do
        local line = h.readLine()
        if not line then break end
        all[#all + 1] = line
        if #all > LOG_LINES then table.remove(all, 1) end
      end
      h.close()
      lines = all
    end
  end
  local rows = {}
  if #lines == 0 then rows[1] = { text = "No log lines yet (" .. path .. ")", colour = colors.lightGray } end
  for _, line in ipairs(lines) do
    local level = line:match("^%[[^%]]*%]%s+(%u+)")
    local colour = colors[LEVEL_COLOURS[level] or "white"]
    for i, part in ipairs(Menu.wrap(line, math.max(10, width - 3))) do
      rows[#rows + 1] = { text = i == 1 and part or ("  " .. part), colour = colour }
    end
  end
  return rows
end

local function logsPage(ctx)
  local path = fs.combine(ctx.root or "/factoryos", "logs/latest.log")
  return Menu.page({ title = "Logs", scrollToEnd = true, refresh = 2,
    rows = function() local w = term.getSize(); return TermMenu.logRows(path, w) end,
    status = function() return path end,
    hints = { "Up/Dn PgUp/PgDn Bksp", "Bksp", "" } })
end

---------------------------------------------------------------------------
-- Built-in sections and entries
---------------------------------------------------------------------------

local function comingSoon(section)
  return function()
    Menu.message({ title = section.label, text = { "Coming soon.", "", section.about or "" } })
  end
end

function TermMenu.installBuiltins()
  local S = registry.section
  local E = registry.register

  S({ builtin = true, id = "status", label = "Status", key = "s", order = 10,
    about = "Live overview", run = statusPage,
    detail = function(ctx)
      if ctx.notice and ctx.notice() then return ctx.notice() end
      local parts, low, hs = {}, lowCount(ctx), healthSummary(ctx)
      if low > 0 then parts[#parts + 1] = low .. " low" end
      if hs.bad > 0 then parts[#parts + 1] = hs.bad .. " stalled" end
      if hs.warn > 0 then parts[#parts + 1] = hs.warn .. " warn" end
      return #parts > 0 and table.concat(parts, ", ") or "all good"
    end })

  S({ builtin = true, id = "config", label = "Config", key = "c", order = 20,
    detail = function() return "health, alerts, actions" end })
  E({ builtin = true, section = "config", id = "config.health", label = "Health gauges", key = "h", order = 10,
    detail = function(ctx) local s = healthSummary(ctx); return s.total .. " lines" end,
    run = function(ctx) TermMenu.openEditor(ctx, "health") end })
  E({ builtin = true, section = "config", id = "config.alerts", label = "Low-stock alerts + sound", key = "l",
    order = 20, detail = function(ctx) return lowCount(ctx) .. " low now" end,
    run = function(ctx) TermMenu.openEditor(ctx, "alerts") end })
  E({ builtin = true, section = "config", id = "config.actions", label = "Actions", key = "a", order = 30,
    run = function(ctx) TermMenu.openEditor(ctx, "actions") end })
  E({ builtin = true, section = "config", id = "config.addresses", label = "Addresses", key = "d", order = 40,
    run = function(ctx) TermMenu.openEditor(ctx, "addresses") end })

  S({ builtin = true, id = "buildings", label = "Buildings", key = "b", order = 30, run = buildingsPage,
    detail = function(ctx)
      local total, online = nodeCounts(ctx)
      return total == 0 and "none" or ("%d/%d online"):format(online, total)
    end })

  S({ builtin = true, id = "installer", label = "Installer disk", key = "i", order = 40, run = installerPage,
    detail = function(ctx)
      local drives = ctx.drives and ctx.drives() or {}
      if #drives == 0 then return "no drive" end
      local st = TermMenu.driveState(ctx, drives[1])
      if st.present then return st.text end
      return st.text .. " (floppy=installer, pocket=remote)"
    end })

  -- Multi-monitor page assignment: live once main passes ctx.displays.
  S({ builtin = true, id = "monitors", label = "Monitors", key = "m", order = 50,
    about = "Choose which page each monitor shows.",
    run = monitorsPage,
    detail = function(ctx) local m = monitorList(ctx); return #m .. " attached" end })

  -- GPS health: live once main passes ctx.gps (services/gps.lua).
  S({ builtin = true, id = "gps", label = "GPS", key = "g", order = 60,
    about = "GPS host health and known hosts.",
    detail = function(ctx)
      if not ctx.gps then return "coming soon" end
      local state, text = call(ctx.gps, "status")
      return text or state
    end })
  E({ builtin = true, section = "gps", id = "gps.hosts", label = "GPS hosts", key = "h", order = 10,
    available = function(ctx) return ctx.gps ~= nil end,
    detail = function(ctx) local t, o = call(ctx.gps, "counts"); return t and (o .. "/" .. t .. " online") end,
    run = function(ctx)
      local ok, GpsEditor = pcall(require, "ui.gps_editor")
      if not ok then return Menu.message({ title = "GPS", text = "ui/gps_editor.lua is missing." }) end
      editor(ctx, function() GpsEditor.run(ctx.gps) end)
    end })

  -- Data: reset everything (services/reset.lua via ctx.reset).
  S({ builtin = true, id = "data", label = "Data", key = "r", order = 70,
    about = "Reset all recorded data.",
    detail = function(ctx) return ctx.reset and "reset" or "coming soon" end })
  E({ builtin = true, section = "data", id = "data.reset", label = "Reset all data", key = "r", order = 10,
    available = function(ctx) return ctx.reset ~= nil end,
    run = function(ctx)
      if not Menu.confirm({ title = "Reset all data", danger = true, yes = "Reset everything", text = {
        "Deletes stock history, actions + addresses, low-stock alerts,",
        "gauge names, known buildings and monitor picks (pages, text sizes,",
        "pinned charts) here, and in/out counts on every building, then",
        "restarts. Kept: code, main.cfg, sound, GPS hosts, remotes, key." } }) then return end
      if not Menu.confirm({ title = "Reset all data", danger = true, yes = "Yes, reset",
        text = "Really reset? This cannot be undone." }) then return end
      call(ctx.reset, "run", "terminal")
      Menu.message({ title = "Reset all data", text = "Data wiped. Restarting in a few seconds..." })
    end })

  S({ builtin = true, id = "logs", label = "Logs", key = "o", order = 80, run = logsPage,
    detail = function() return "latest.log" end })

  S({ builtin = true, id = "system", label = "System", key = "y", order = 90,
    detail = function(ctx) return "v" .. version(ctx) end })
  E({ builtin = true, section = "system", id = "system.update", label = "Check for update", key = "u", order = 10,
    detail = function(ctx) return "running v" .. version(ctx) end,
    run = function(ctx)
      if not ctx.updater then return end
      if ctx.updater.restarting or call(ctx.updater, "check") then
        if ctx.app and not ctx.updater.restarting then ctx.app:after(3, os.reboot) end
        Menu.message({ title = "Update", text = "New version " .. tostring(ctx.updater.latest) .. " found. Restarting..." })
      elseif ctx.updater.pendingSince then
        Menu.message({ title = "Update", text = "An update is waiting for a send or an editor to finish." })
      else
        Menu.message({ title = "Update", text = { "Up to date: v" .. version(ctx), "",
          "Install new files, then run ./bump-version.sh in the computercraft folder." } })
      end
    end })
  E({ builtin = true, section = "system", id = "system.reboot", label = "Reboot", key = "r", order = 20,
    run = function()
      if Menu.confirm({ title = "Reboot", text = "Restart this computer now?", yes = "Reboot" }) then os.reboot() end
    end })
  E({ builtin = true, section = "system", id = "system.exit", label = "Exit to shell", key = "x", order = 30,
    run = function()
      if Menu.confirm({ title = "Exit to shell", danger = true, yes = "Exit",
        text = "Stop FactoryOS? The monitor and pocket controllers stop until you reboot." }) then
        return Menu.EXIT
      end
    end })
end

---------------------------------------------------------------------------
-- Pages built from the registry
---------------------------------------------------------------------------

local function detailOf(def, ctx)
  if type(def.detail) ~= "function" then return def.detail end
  local ok, v = pcall(def.detail, ctx)
  return ok and v or nil
end

local function visibleEntries(section, ctx)
  local out = {}
  for _, e in ipairs(registry.entries(section.id)) do
    if not e.available or e.available(ctx) then out[#out + 1] = e end
  end
  return out
end

--- Rows for a section's page (its entries, or "Coming soon").
function TermMenu.sectionRows(section, ctx)
  local list = visibleEntries(section, ctx)
  if #list == 0 then
    return { { text = "Coming soon.", colour = colors.yellow },
             { text = section.about or "", colour = colors.lightGray } }
  end
  local rows = {}
  for _, e in ipairs(list) do
    rows[#rows + 1] = { text = e.label, key = e.key, detail = detailOf(e, ctx),
      run = function() return e.run(ctx) end }
  end
  return rows
end

--- Open a section: its own page, or the list of its entries.
function TermMenu.openSection(section, ctx)
  if section.run then return section.run(ctx) end
  return Menu.page({ title = section.label, rows = function() return TermMenu.sectionRows(section, ctx) end,
    status = function() return footerStatus(ctx) end })
end

--- Rows of the top menu.
function TermMenu.rootRows(ctx)
  local rows = {}
  for _, s in ipairs(registry.sections()) do
    if not s.available or s.available(ctx) then
      rows[#rows + 1] = { text = s.label, key = s.key, detail = detailOf(s, ctx),
        run = function() return TermMenu.openSection(s, ctx) end }
    end
  end
  return rows
end

--- Top page spec (exposed for tests).
function TermMenu.rootSpec(ctx)
  local function shortcut(key, which)
    return { key = key, run = function() TermMenu.openEditor(ctx, which) end }
  end
  return {
    title = Menu.HOME, root = true,
    headerRight = function()
      local label = os.getComputerLabel and os.getComputerLabel()
      return "#" .. os.getComputerID() .. (label and (" " .. label) or "")
    end,
    rows = function() return TermMenu.rootRows(ctx) end,
    -- The old terminal hotkeys keep working from the top menu.
    shortcuts = { shortcut("a", "actions"), shortcut("d", "addresses"), shortcut("h", "health"),
      shortcut("l", "alerts") },
    status = function() return footerStatus(ctx) end,
  }
end

--- Run the menu until System > Exit to shell.
function TermMenu.run(ctx)
  TermMenu.installBuiltins()
  Menu.page(TermMenu.rootSpec(ctx))
  term.setBackgroundColor(colors.black)
  term.setTextColor(colors.white)
  term.clear()
  term.setCursorPos(1, 1)
end

return TermMenu
