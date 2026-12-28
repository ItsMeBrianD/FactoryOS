-- ui/guidebook_menu.lua
-- Main computer terminal entry "Y System > P Print guidebook": prints the
-- player quick reference (services/guidebook.lua) on an attached printer.
--   * A print every page, R print some pages (5, 3-7, 12-), C continue a
--     print that was stopped
--   * While printing: pauses with the reason when paper or ink runs out or
--     the output tray is full, and carries on by itself once fixed (or on
--     any key / Resume). Backspace stops.
-- Uses ctx.updater (version), ctx.root (COMMIT) and ctx.edit (the
-- auto-updater waits while printing).
--
--   require("ui.guidebook_menu").register()

local registry = require("ui.menu_registry")
local Menu = require("ui.menu")
local Guidebook = require("services.guidebook")

local GuidebookMenu = {}

local lastJob             -- a stopped job, for C continue

--- The attached printer, or nil (tests replace this).
function GuidebookMenu.findPrinter()
  return peripheral and peripheral.find and peripheral.find("printer") or nil
end

local function readToken(path)
  if not (fs and fs.exists and fs.exists(path)) then return nil end
  local f = fs.open(path, "r")
  if not f then return nil end
  local s = f.readAll() or ""
  f.close()
  return (s:gsub("%s+", ""))
end

--- Cover info: version, commit, factory name, print date.
function GuidebookMenu.info(ctx)
  local version = ctx.updater and ctx.updater.current and ctx.updater:current() or nil
  local commit = ctx.root and readToken(fs.combine(ctx.root, "COMMIT"))
  local okAuth, auth = pcall(require, "core.auth")
  return {
    version = version and tostring(version) or "dev",
    commit = commit and commit:sub(1, 7) or nil,
    factory = okAuth and auth.name and auth.name() or nil,
    date = os.day and ("day " .. os.day()) or nil,
    -- Optional mods' pages print only when the mod is installed.
    mods = ctx.caps and ctx.caps:installedMods() or {},
  }
end

--- The laid-out pages, or nil + error.
function GuidebookMenu.pages(ctx)
  local guide, err = Guidebook.load()
  if not guide then return nil, err end
  return (Guidebook.layout(guide, GuidebookMenu.info(ctx)))
end

--- Rows of the page (exposed for tests).
function GuidebookMenu.rows(ctx, printer, pages)
  local out = {}
  local function add(label, text, colour)
    out[#out + 1] = { text = ("%-10s%s"):format(label, tostring(text)), colour = colour }
  end
  local status, ok = Guidebook.printerStatus(printer)
  add("Printer", printer and "attached" or "none: attach a printer to main", printer and colors.lime or colors.orange)
  if printer then add("Supplies", status, ok and colors.white or colors.orange) end
  add("Pages", pages and (#pages .. " (1 paper + 1 ink each)") or "guide missing", pages and colors.white or colors.red)
  add("Version", GuidebookMenu.info(ctx).version)
  if lastJob and not lastJob:done() then
    add("Stopped", ("at page %d of %d"):format(lastJob.page, lastJob.last), colors.yellow)
  end
  out[#out + 1] = { heading = true, text = "A print all, R print pages, C continue." }
  out[#out + 1] = { text = "Bind: pages + string make", colour = colors.lightGray }
  out[#out + 1] = { text = "printed pages; add leather for a book (max 16 pages).", colour = colors.lightGray }
  return out
end

--- Print `job` with a live screen. Returns when done or stopped.
function GuidebookMenu.runJob(job, printer)
  local c = Menu.colours()
  local reason
  local function draw()
    local w, h = term.getSize()
    term.setBackgroundColor(c.bg)
    term.clear()
    Menu.drawHeader("Print guidebook", true)
    Menu.put(3, 3, ("Printing page %d of %d"):format(math.min(job.page, job.last), job.last), c.fg, c.bg)
    Menu.put(3, 4, ("%d printed, %d to go"):format(job.printed, job:remaining()), c.muted, c.bg)
    if reason then
      local y = 6
      for _, line in ipairs(Menu.wrap(reason, w - 4)) do Menu.put(3, y, line, c.key, c.bg); y = y + 1 end
      Menu.put(3, y + 1, " Resume ", c.buttonFg, c.buttonBg)
      Menu.put(3, y + 3, "Carries on by itself once fixed.", c.muted, c.bg)
    end
    Menu.drawFooter(h, reason and "Paused" or "Printing...", { "Bksp stops", "" })
  end
  while true do
    local state, why = job:step(printer)
    if state == "done" then lastJob = nil; return true end
    reason = why
    draw()
    if state ~= "printed" then
      local timer = os.startTimer(1)
      while true do
        local ev, a = os.pullEvent()
        if ev == "key" and a == keys.backspace then lastJob = job; return false end
        if (ev == "timer" and a == timer) or ev == "key" or ev == "mouse_click" or ev == "peripheral" then break end
        if ev == "peripheral_detach" then
          if not GuidebookMenu.findPrinter() then lastJob = job; return false, "Printer removed." end
        end
      end
    else
      -- Let other events through between pages (Backspace stops).
      os.queueEvent("guidebook_tick")
      while true do
        local ev, a = os.pullEvent()
        if ev == "guidebook_tick" then break end
        if ev == "key" and a == keys.backspace then lastJob = job; return false end
      end
    end
  end
end

local function start(ctx, pages, first, last)
  local printer = GuidebookMenu.findPrinter()
  if not printer then Menu.message({ title = "Print guidebook", text = "No printer attached to main." }); return end
  local job = Guidebook.newJob(pages, first, last)
  local done, err
  local run = function() done, err = GuidebookMenu.runJob(job, printer) end
  if ctx.edit then ctx.edit(run) else run() end
  Menu.message({ title = "Print guidebook", text = done
    and { ("Printed pages %d-%d."):format(first, last), "",
          "Craft the pages with string, then add leather for a book." }
    or { err or ("Stopped at page %d. C continues from there."):format(job.page) } })
end

local function page(ctx)
  local pages, err = GuidebookMenu.pages(ctx)
  local message = err
  return Menu.page({
    title = "Print guidebook",
    rows = function()
      local rows = GuidebookMenu.rows(ctx, GuidebookMenu.findPrinter(), pages)
      if message then table.insert(rows, 1, { text = message, colour = colors.yellow }) end
      return rows
    end,
    status = function() return (Guidebook.printerStatus(GuidebookMenu.findPrinter())) end,
    buttons = {
      { label = "Print all", key = "a", run = function()
        if pages then message = nil; start(ctx, pages, 1, #pages) end
      end },
      { label = "Pages", key = "r", run = function()
        if not pages then return end
        local text = Menu.prompt({ title = "Print guidebook", label = "Pages",
          text = ("1 to %d. A page (5), a range (3-7) or from a page on (12-)."):format(#pages) })
        if not text then return end
        local first, last = Guidebook.parseRange(text, #pages)
        if not first then message = last; return end
        message = nil
        start(ctx, pages, first, last)
      end },
      { label = "Continue", key = "c", run = function()
        if not (lastJob and not lastJob:done()) then message = "Nothing to continue."; return end
        local printer = GuidebookMenu.findPrinter()
        if not printer then message = "No printer attached."; return end
        local job = lastJob
        local run = function() GuidebookMenu.runJob(job, printer) end
        if ctx.edit then ctx.edit(run) else run() end
        message = job:done() and "Done." or ("Stopped at page " .. job.page .. ".")
      end },
    },
  })
end

function GuidebookMenu.register()
  -- Same as the built-in System section (views/term_menu.lua).
  if not registry.getSection("system") then
    registry.section({ id = "system", label = "System", key = "y", order = 90 })
  end
  registry.register({
    section = "system", id = "system.guidebook", label = "Print guidebook", key = "p", order = 25,
    detail = function()
      return GuidebookMenu.findPrinter() and "printer ready" or "no printer"
    end,
    run = page,
  })
end

-- Tests
function GuidebookMenu._reset() lastJob = nil end

return GuidebookMenu
