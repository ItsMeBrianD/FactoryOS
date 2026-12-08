-- ui/pocket_shell.lua
-- The pocket remote's frame around its pages (ui/pocket_pages.lua), on the
-- pocket's fixed 26x20 screen:
--
--   row 1        header: page name (+ its subtitle), alerts "!n", link dot,
--                "=" menu button. Tap the name or "=" for the menu.
--   rows 2..     the page (18 rows; 17 while the send bar shows)
--   row h-1      send bar (views/pocket_runs.lua), only while sending
--   row h        status line: toast, else the page's status()
--
-- The menu (ui/pocket_menu.lua) and help screen draw over everything.
-- Keys outside the menu: M / Tab menu, Left/Right previous/next page,
-- 1-9 jump to a page, r refresh, ? / h help, Backspace back, q back or
-- quit. A page that captures text (search, order form) gets keys first.
--
--   local shell = Shell.new({ ctx = ctx, pages = pages, cfg = cfg,
--     save = fn, onRefresh = fn, onQuit = fn })
--   shell:draw(screen)    shell:touch(screen:hitTest(x, y))
--   shell:key(code)       shell:char(ch)       shell:scroll(dir)

local util = require("core.util")
local Menu = require("ui.pocket_menu")

local Shell = {}
Shell.__index = Shell

local LEVEL_COLOURS = { ok = "up", error = "down", warn = "warn", info = "fg" }

Shell.HELP = {
  { "M Tab =", "page menu" },
  { "\27 \26", "prev/next page" },
  { "1-9", "jump to page" },
  { "\24 \25 PgUp/Dn", "move / scroll" },
  { "Enter Space", "run / order" },
  { "/ or f", "search stock" },
  { "s", "sort qty/name" },
  { "Bksp", "back / clear" },
  { "r", "refresh" },
  { "q", "back / quit" },
  { "Tap", "select, again" },
  { "", "to run/order" },
  { "Wheel", "scroll list" },
  { "Send bar", "tap: Runs page" },
}

--- opts.ctx (pocket context), opts.pages (ui/pocket_pages.lua with the
--- pages registered), opts.cfg (pocket.cfg table; `page` = last page),
--- opts.save(), opts.onRefresh(), opts.onQuit().
function Shell.new(opts)
  local self = setmetatable({
    ctx = opts.ctx,
    registry = opts.pages,
    cfg = opts.cfg or {},
    save = opts.save or function() end,
    onRefresh = opts.onRefresh or function() end,
    onQuit = opts.onQuit or function() end,
    instances = {},     -- id -> page instance
    order = {},         -- specs, in menu order
    current = nil,      -- current page id
    toastState = nil,   -- { text, level, untilAt }
    showHelp = false,
  }, Shell)
  local ctx = self.ctx
  ctx.page = function(id) return self.instances[id] end
  ctx.showPage = function(id) return self:showPage(id) end
  for _, spec in ipairs(self.registry.list()) do
    self.order[#self.order + 1] = spec
    self.instances[spec.id] = self.registry.create(spec, ctx)
  end
  self.menu = Menu.new({
    pages = function() return self:visiblePages() end,
    current = function() return self.current end,
    attention = function(id) return self:attention(id) end,
    onPick = function(id) self:showPage(id) end,
    onAction = function(name) self:action(name) end,
  })
  local start = self.cfg.page
  if not (start and self.instances[start]) then start = self.order[1] and self.order[1].id end
  self.current = start
  return self
end

---------------------------------------------------------------------------
-- Pages
---------------------------------------------------------------------------

function Shell:visiblePages()
  return self.registry.list(self.ctx)
end

function Shell:page(id) return self.instances[id or self.current] end

function Shell:forEach(fn)
  for _, spec in ipairs(self.order) do fn(self.instances[spec.id], spec.id) end
end

--- Switch to a page by id. Returns false for an unknown page.
function Shell:showPage(id)
  local inst = self.instances[id]
  if not inst then return false end
  self.current = id
  self.menu:close()
  self.showHelp = false
  if self.cfg.page ~= id then
    self.cfg.page = id
    self.save()
  end
  if inst.onShow then inst:onShow() end
  self.ctx.invalidate()
  return true
end

--- Previous / next page in menu order (dir = -1 / 1), wrapping.
function Shell:step(dir)
  local list = self:visiblePages()
  if #list == 0 then return end
  local at = 1
  for i, spec in ipairs(list) do if spec.id == self.current then at = i end end
  self:showPage(list[(at - 1 + dir) % #list + 1].id)
end

function Shell:attention(id)
  local inst = self.instances[id]
  return inst and inst.attention and inst:attention() or false
end

function Shell:action(name)
  if name == "refresh" then
    self.onRefresh()
    self:toast("Refreshing...", "info", 1)
  elseif name == "help" then
    self.showHelp = true
  elseif name == "quit" then
    self.onQuit()
  end
end

function Shell:toast(text, level, seconds)
  self.toastState = { text = tostring(text), level = level or "info", untilAt = os.clock() + (seconds or 4) }
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------

function Shell:runBarHeight()
  local inst = self:page()
  if inst and inst.hidesRunBar and inst:hidesRunBar() then return 0 end
  return self.ctx.runs and self.ctx.runs:height() or 0
end

--- Body rows for the current page: top, height.
function Shell:bodyRows(s)
  return 2, s.h - 2 - self:runBarHeight()
end

function Shell:drawHeader(s)
  local t = s.theme
  local inst = self:page()
  local spec = self.registry.get(self.current)
  s:fill(1, 1, s.w, 1, t.headerBg)
  -- right side, from the edge in: menu button, link dot, alert count
  local right = s.w - 3
  s:text(right + 1, 1, " = ", t.buttonFg, t.buttonBg)
  s:addHit("shell:menu", right + 1, 1, 3, 1)
  local client = self.ctx.client
  local state = client and client.state
  local dot = state == "online" and t.up or (state == "searching" and t.warn or t.down)
  s:text(right - 1, 1, "\7", dot, t.headerBg)
  s:addHit("shell:net", right - 2, 1, 3, 1)
  right = right - 3
  local alerts = self.instances.alerts
  local low = alerts and alerts.firing and alerts:firing() or 0
  if low > 0 then
    local badge = "!" .. low
    s:text(right - #badge + 1, 1, badge, t.warn, t.headerBg)
    s:addHit("shell:alerts", right - #badge + 1, 1, #badge, 1)
    right = right - #badge - 1
  end
  -- left: page name + subtitle; tap it for the menu
  local room = right - 1
  local name = util.truncate(spec and spec.label or "?", room)
  s:text(2, 1, name, t.headerFg, t.headerBg)
  s:addHit("shell:menu", 1, 1, #name + 2, 1)
  local sub, colour
  if inst and inst.subtitle then sub, colour = inst:subtitle() end
  if sub and sub ~= "" and room - #name - 1 >= 2 then
    s:text(#name + 3, 1, util.truncate(tostring(sub), room - #name - 1), colour or t.accent, t.headerBg)
  end
end

function Shell:drawStatus(s, y)
  local t = s.theme
  local text, level
  local toast = self.toastState
  if toast and os.clock() <= toast.untilAt then
    text, level = toast.text, toast.level
  else
    self.toastState = nil
    local inst = self:page()
    if inst and inst.status then text, level = inst:status() end
  end
  local client = self.ctx.client
  if not text and client and client.state ~= "online" then
    text, level = client.modem and "Looking for main computer..." or "No wireless modem", "warn"
  end
  local colour = t[LEVEL_COLOURS[level or "info"] or "fg"] or t.fg
  s:text(1, y, util.padRight(util.truncate(text or "", s.w), s.w), colour, t.statusBg)
  if text then s:addHit("shell:status", 1, y, s.w, 1) end
end

function Shell:drawHelp(s)
  local t = s.theme
  s:fill(1, 1, s.w, 1, t.headerBg)
  s:text(2, 1, "Keys", t.headerFg, t.headerBg)
  for i, row in ipairs(Shell.HELP) do
    local y = 1 + i
    if y > s.h - 1 then break end
    s:text(1, y, util.padRight(row[1], 12), t.accent)
    s:text(13, y, util.truncate(row[2], s.w - 12), t.fg)
  end
  s:textCenter(s.h, "Tap or any key: close", t.dim)
  s:addHit("shell:help", 1, 1, s.w, s.h)
end

--- If the open page was hidden (an optional page whose peripheral main
--- lost), move to the first visible page. The saved page stays, so it comes
--- back after a restart once the page is available again.
function Shell:ensureVisible()
  local list = self:visiblePages()
  for _, spec in ipairs(list) do if spec.id == self.current then return end end
  if list[1] then self.current = list[1].id end
end

function Shell:draw(s)
  self:ensureVisible()
  if self.showHelp then return self:drawHelp(s) end
  if self.menu.open then return self.menu:draw(s) end
  self:drawHeader(s)
  local top, height = self:bodyRows(s)
  local inst = self:page()
  if inst then inst:draw(s, top, height) end
  if self:runBarHeight() > 0 then self.ctx.runs:draw(s, s.h - 1) end
  self:drawStatus(s, s.h)
end

---------------------------------------------------------------------------
-- Input
---------------------------------------------------------------------------

--- Leave a sub-screen; with nothing to leave, q quits (Backspace doesn't).
function Shell:back(quit)
  local inst = self:page()
  if inst and inst.back and inst:back() then return end
  if quit then self.onQuit() end
end

function Shell:touch(id)
  if self.showHelp then self.showHelp = false return end
  if self.menu.open then
    if id then self.menu:touch(id) end
    return
  end
  if not id then return end
  if id == "shell:menu" then return self.menu:show() end
  if id == "shell:net" then return self:showPage("net") end
  if id == "shell:alerts" then return self:showPage("alerts") end
  if id == "shell:status" then self.toastState = nil return end
  if id == "runs" then
    if not self:showPage("runs") then self.ctx.runs:showNext() end
    return
  end
  local inst = self:page()
  if inst then inst:touch(id) end
end

function Shell:scroll(dir)
  if self.showHelp then return end
  if self.menu.open then return self.menu:scroll(dir) end
  local inst = self:page()
  if inst and inst.scroll then return inst:scroll(dir) end
  if inst and inst.list then inst.list:scroll(dir) end
end

function Shell:key(code)
  if self.showHelp then self.showHelp = false return end
  if self.menu.open then return self.menu:key(code) end
  local inst = self:page()
  if inst and inst:capturesText() and inst:key(code) then return end
  if code == keys.tab then return self.menu:show() end
  if code == keys.right then return self:step(1) end
  if code == keys.left then return self:step(-1) end
  if inst and inst:key(code) then return end
  if code == keys.backspace then return self:back(false) end
end

function Shell:char(ch)
  if self.showHelp then self.showHelp = false return end
  if self.menu.open then return self.menu:char(ch) end
  local inst = self:page()
  if inst and inst:capturesText() then
    inst:char(ch)
    return
  end
  if inst and inst:char(ch) then return end
  local n = tonumber(ch)
  if n and n >= 1 then
    local spec = self:visiblePages()[n]
    if spec then self:showPage(spec.id) end
    return
  end
  ch = ch:lower()
  if ch == "m" then
    self.menu:show()
  elseif ch == "r" then
    self:action("refresh")
  elseif ch == "?" or ch == "h" then
    self.showHelp = true
  elseif ch == "q" then
    self:back(true)
  end
end

return Shell
