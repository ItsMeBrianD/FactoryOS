-- ui/displays.lua
-- Every monitor attached to the main computer (directly or over wired
-- modems), each showing one page from ui/pages.lua with its own text scale,
-- touches and page picker.
--
--   local displays = Displays.new({ pages = pages, theme = theme, cfg = cfg,
--     save = fn(), ctx = sharedCtx, after = fn(seconds, fn), invalidate = fn() })
--   displays:scan()                      -- start + peripheral / peripheral_detach
--   displays:render()                    -- draw every monitor
--   displays:touch(name, x, y)           -- monitor_touch  -> true = redraw
--   displays:resized(name)               -- monitor_resize -> true = redraw
--   displays:set(name, pageId)           -- show + remember (state file); refused when locked
--   displays:setScale(name, "auto"|n)    -- text size (state file); stepScale(name, 1|-1)
--   displays:identify(name|nil)          -- show monitor names big for a while
--   Displays.install(server, displays)   -- display.list / display.set / display.identify
--
-- Pages set in main.cfg are LOCKED (can't be changed on the monitor or with
-- display.set):
--   monitors = { monitor_0 = "tabs", monitor_5 = "stock",
--                monitor_7 = { page = "chart", item = "minecraft:iron_ingot" } }
-- A table entry is that monitor's settings (ctx.display.settings); it may set
-- textScale for that monitor. A locked chart still lets you pick its item
-- unless the entry sets `item`.
--
-- Other monitors are picked on the monitor itself: touch the title on the
-- header row (or the open tab on the tabs page) for the page picker, which
-- also has "Identify". Picks (and display.set) are kept in a state file
-- (opts.loadState / opts.saveState; main uses data/displays.dat), never in
-- main.cfg. Monitors with no pick get a default: the first one (cfg.monitor
-- if set, else the biggest) shows "tabs", the others the next page no other
-- monitor shows yet. An unknown page id falls back to "tabs".
--
-- Text size per monitor is set from the main computer's terminal menu
-- (Monitors, views/term_menu.lua) or display.set { name, scale }, kept in
-- the state file. Order: the monitor's own textScale in main.cfg (locks it)
-- > the saved size > main.cfg's global textScale. Sizes stop where a page
-- would get smaller than SMALLEST_W x SMALLEST_H.

local devices = require("core.devices")
local log = require("core.log")
local util = require("core.util")
local Screen = require("ui.screen")
local scale = require("ui.scale")

local Displays = {}
Displays.__index = Displays

-- Characters a page needs at least (auto text scale); pages may set
-- minW / minH in their spec.
Displays.MIN_W, Displays.MIN_H = 50, 18
Displays.IDENTIFY_SECONDS = 6
-- The picker uses its own auto scale (at least this many characters), so it
-- stays usable whatever text size the monitor is set to.
Displays.PICKER_MIN_W, Displays.PICKER_MIN_H = 26, 12
-- Chosen text sizes stop where a page would get smaller than this (the
-- smallest size the pages are laid out for: a 1x1 monitor at 0.5).
Displays.SMALLEST_W, Displays.SMALLEST_H = 15, 10
Displays.DEFAULT_PAGE = "tabs"

local function findMonitors()
  local out = {}
  for _, f in ipairs(devices.findAll("monitor")) do
    out[#out + 1] = { name = f.name, device = f.device }
  end
  return out
end

function Displays.new(opts)
  local self = setmetatable({
    pages = opts.pages,
    theme = opts.theme,
    cfg = opts.cfg,
    saveCfg = opts.save or function() end,
    ctx = opts.ctx or {},
    find = opts.find or findMonitors,
    after = opts.after or function() end,
    invalidate = opts.invalidate or function() end,
    overlay = opts.overlay,       -- fn(screen) drawn over every page (update notice)
    clock = opts.clock or os.clock,
    byName = {},
    order = {},
  }, Displays)
  if type(self.cfg.monitors) ~= "table" then self.cfg.monitors = {} end
  self.saveState = opts.saveState or function() end
  local state = opts.loadState and opts.loadState()
  if type(state) ~= "table" then state = {} end
  if type(state.monitors) ~= "table" then state.monitors = {} end
  self.state = state
  return self
end

---------------------------------------------------------------------------
-- Pages and assignment
---------------------------------------------------------------------------

function Displays:usable(id)
  local spec = type(id) == "string" and self.pages.get(id)
  if not spec then return nil end
  if spec.available and not spec.available(self.ctx) then return nil end
  return spec
end

--- Where monitor `name`'s page comes from:
---   "config" (main.cfg `monitors`: locked), "picked" (touched / display.set,
---   kept in the state file) or nil, plus the page id and that entry's table.
function Displays:stored(name)
  local entry = self.cfg.monitors[name]
  if type(entry) == "table" and entry.page then return "config", entry.page, entry end
  if type(entry) == "string" then return "config", entry, {} end
  local picked = self.state.monitors[name]
  if type(picked) == "table" and type(picked.page) == "string" then return "picked", picked.page, picked end
  return nil
end

--- Is monitor `name`'s page set in main.cfg (and so can't be changed here)?
function Displays:isLocked(name)
  return (self:stored(name)) == "config"
end

--- Default page for a monitor nobody assigned.
function Displays:defaultPage(d)
  if self.order[1] == d.name then return Displays.DEFAULT_PAGE end
  local shown = {}
  for _, other in pairs(self.byName) do
    if other ~= d and other.pageId then shown[other.pageId] = true end
  end
  for _, spec in ipairs(self.pages.list(self.ctx)) do
    if spec.id ~= Displays.DEFAULT_PAGE and not shown[spec.id] then return spec.id end
  end
  return Displays.DEFAULT_PAGE
end

--- Pick the page for `d` (main.cfg, then a saved pick, then the defaults)
--- and show it.
function Displays:assign(d)
  local from, id, entry = self:stored(d.name)
  d.auto = from == nil
  d.locked = from == "config"
  if id == nil then
    id = self:defaultPage(d)
  elseif not self:usable(id) then
    log.warn("monitor %s: unknown page %q, showing %s", d.name, tostring(id), Displays.DEFAULT_PAGE)
    id = Displays.DEFAULT_PAGE
  end
  if d.locked then
    -- A copy: pages change their settings and main.cfg stays as written. A
    -- chart's item can still be picked (kept in the state file) unless
    -- main.cfg sets it.
    d.settings = util.copy(entry)
    d.itemLocked = entry.item ~= nil
    d.scaleLocked = entry.textScale ~= nil
    local picked = self.state.monitors[d.name]
    if type(picked) == "table" then
      if not d.itemLocked and picked.page == id then d.settings.item = picked.item end
      if not d.scaleLocked then d.settings.textScale = picked.textScale end
    end
  else
    d.settings = util.copy(entry or {})
    d.itemLocked, d.scaleLocked = false, false
  end
  self:show(d, id)
end

--- Keep a monitor's page and settings in the state file (never main.cfg).
function Displays:saveSettings(d)
  local copy = util.copy(d.settings)
  copy.page = d.pageId
  self.state.monitors[d.name] = copy
  if not d.locked then d.auto = false end
  self.saveState(self.state)
end

local function pageMin(spec)
  return spec.minW or Displays.MIN_W, spec.minH or Displays.MIN_H
end

--- Show page `id` on monitor `d` (a fresh instance of the page).
function Displays:show(d, id)
  local spec = self:usable(id) or self.pages.get(Displays.DEFAULT_PAGE)
  if d.inst and d.inst.leave then pcall(d.inst.leave, d.inst) end
  local pageCtx = setmetatable({
    display = {
      name = d.name,
      settings = d.settings,
      save = function() self:saveSettings(d) end,
      locked = d.locked,          -- page set in main.cfg
      itemLocked = d.itemLocked,  -- main.cfg also sets the chart item
    },
  }, { __index = self.ctx })
  local ok, inst = pcall(spec.create, pageCtx)
  if not ok or type(inst) ~= "table" then
    log.error("monitor %s: page %s failed: %s", d.name, spec.id, tostring(inst))
    spec = self.pages.get(Displays.DEFAULT_PAGE)
    inst = spec.create(pageCtx)
  end
  d.pageId, d.spec, d.inst = spec.id, spec, inst
  d.picker = nil
  self:applyScale(d)
  self.invalidate()
end

--- Put the monitor back on its page's text scale (after the picker or a
--- text size change). Identify keeps its own scale until it ends.
function Displays:applyScale(d)
  d.baseScale = d.settings.textScale or self.cfg.textScale
  local s = d.screen
  if not s or d.identifyUntil then return end
  local minW, minH, want = Displays.PICKER_MIN_W, Displays.PICKER_MIN_H, "auto"
  if not d.picker then
    minW, minH = pageMin(d.spec)
    want = d.baseScale
  end
  if s.minW ~= minW or s.minH ~= minH or s.scale ~= want then
    s.minW, s.minH, s.scale = minW, minH, want
    s:resize()
  end
end

--- Set monitor `name`'s text size: "auto" (or nil) or 0.5 - 5, kept in the
--- state file. Refused when main.cfg sets its textScale. Returns true or nil, err.
function Displays:setScale(name, value)
  local d = self.byName[name]
  if not d then return nil, "no monitor named " .. tostring(name) end
  if d.scaleLocked then
    return nil, ("%s's text size is set in main.cfg (monitors); change it there"):format(name)
  end
  -- Auto: no setting of its own (the global textScale), or an explicit
  -- "auto" when main.cfg's global textScale is a fixed number.
  local v = scale.fixed(self.cfg.textScale) and "auto" or nil
  if value ~= nil and value ~= false and value ~= "auto" then
    v = scale.fixed(value)
    if not v then return nil, "text size must be auto or 0.5 - 5" end
    v = math.min(v, self:maxScale(d))   -- keep the page readable
  end
  d.settings.textScale = v
  self:saveSettings(d)
  self:applyScale(d)
  self.invalidate()
  log.info("monitor %s text size %s", name, tostring(v or "auto"))
  return true
end

--- Biggest text size that still leaves the page SMALLEST_W x SMALLEST_H.
function Displays:maxScale(d)
  local s = d.screen
  local bw, bh = scale.blocksOf(s.w, s.h, s.textScale or 1)
  return (scale.choose(bw, bh, Displays.SMALLEST_W, Displays.SMALLEST_H))
end

--- The scale "auto" picks for `d`'s page right now.
function Displays:autoScale(d)
  local s = d.screen
  local bw, bh = scale.blocksOf(s.w, s.h, s.textScale or 1)
  local minW, minH = pageMin(d.spec)
  return (scale.choose(bw, bh, minW, minH))
end

--- Show page `id` on monitor `name` and remember it (state file). Monitors
--- whose page is set in main.cfg are locked. Returns true or nil, err.
function Displays:set(name, id)
  local d = self.byName[name]
  if not d then return nil, "no monitor named " .. tostring(name) end
  if d.locked then
    return nil, ("%s's page is set in main.cfg (monitors); change it there"):format(name)
  end
  if not self:usable(id) then return nil, "unknown page " .. tostring(id) end
  -- Page settings (a pinned item) belong to the old page; textScale stays.
  if id ~= d.pageId then d.settings = { textScale = d.settings.textScale } end
  self:show(d, id)
  self:saveSettings(d)
  log.info("monitor %s now shows %s", name, id)
  return true
end

---------------------------------------------------------------------------
-- Attaching / detaching
---------------------------------------------------------------------------

--- Look for monitors: new ones get a screen and a page, gone ones are
--- dropped, the rest re-read their size.
function Displays:scan()
  local found = self.find()
  local pinned = self.cfg.monitor
  -- The pinned monitor (main.cfg `monitor`) first, then devices' order
  -- (advanced first, biggest first).
  local ordered = {}
  for _, f in ipairs(found) do if f.name == pinned then ordered[#ordered + 1] = f end end
  for _, f in ipairs(found) do if f.name ~= pinned then ordered[#ordered + 1] = f end end

  local seen, added = {}, {}
  self.order = {}
  for _, f in ipairs(ordered) do
    seen[f.name] = true
    self.order[#self.order + 1] = f.name
    local d = self.byName[f.name]
    if d and d.device ~= f.device then
      self:drop(d)
      d = nil
    end
    if d then
      d.screen:resize()   -- the monitor may have been rebuilt bigger or smaller
    else
      d = { name = f.name, device = f.device }
      self.byName[f.name] = d
      added[#added + 1] = d
    end
  end
  for name, d in pairs(self.byName) do
    if not seen[name] then
      log.info("monitor %s detached", name)
      self:drop(d)
    end
  end
  for _, d in ipairs(added) do
    local _, _, entry = self:stored(d.name)
    d.baseScale = (entry and entry.textScale) or self.cfg.textScale
    d.screen = Screen.new(d.device, { name = d.name, theme = self.theme, scale = d.baseScale,
      minW = Displays.MIN_W, minH = Displays.MIN_H })
    self:assign(d)
    log.info("monitor %s: %dx%d at scale %s, page %s%s", d.name, d.screen.w, d.screen.h,
      tostring(d.screen.textScale), d.pageId, d.locked and " (main.cfg)" or (d.auto and " (default)" or ""))
  end
  self.invalidate()
  return #self.order
end

--- Optional pages come and go with their peripherals (core/peripherals.lua):
--- a monitor whose page is no longer available shows the default page, and
--- goes back to its own page (main.cfg or picked) once it is available
--- again. Returns true when a monitor changed page.
function Displays:refreshAvailability()
  local changed = false
  for _, name in ipairs(self.order) do
    local d = self.byName[name]
    if d and d.spec then
      local _, wanted = self:stored(d.name)
      if not self:usable(d.pageId) then
        self:show(d, (wanted and self:usable(wanted)) and wanted or Displays.DEFAULT_PAGE)
        changed = true
      elseif wanted and wanted ~= d.pageId and self:usable(wanted) then
        self:show(d, wanted)
        changed = true
      end
    end
  end
  if changed then self.invalidate() end
  return changed
end

function Displays:drop(d)
  if d.inst and d.inst.leave then pcall(d.inst.leave, d.inst) end
  self.byName[d.name] = nil
end

function Displays:count() return #self.order end

--- The displays in order (primary first).
function Displays:each()
  local out = {}
  for _, name in ipairs(self.order) do
    if self.byName[name] then out[#out + 1] = self.byName[name] end
  end
  return out
end

--- Blank every monitor (on exit).
function Displays:clear()
  for _, d in ipairs(self:each()) do pcall(d.screen.clearTarget, d.screen) end
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------

--- Page picker list rows: { id, title } for every page, then actions.
function Displays:pickerLayout(d, s)
  local list = self.pages.list(self.ctx)
  local listRows = math.max(1, s.h - 2)          -- rows 2 .. h-1
  local perPage = #list
  if perPage > listRows then perPage = listRows end
  local pagesN = math.max(1, math.ceil(#list / perPage))
  local p = math.min(math.max(1, d.picker.page or 1), pagesN)
  d.picker.page = p
  local first = (p - 1) * perPage
  local shown = {}
  for i = first + 1, math.min(#list, first + perPage) do shown[#shown + 1] = list[i] end
  local rowH = math.max(1, math.min(3, math.floor(listRows / math.max(1, #shown))))
  return shown, rowH, p, pagesN
end

--- Text size the monitor will use and the characters that gives:
--- setting ("auto" | number), scale, w, h.
function Displays:sizeInfo(d)
  local s = d.screen
  local bw, bh = scale.blocksOf(s.w, s.h, s.textScale or 1)
  local v = d.settings.textScale
  local fixed = scale.fixed(v or self.cfg.textScale)
  local used = fixed or self:autoScale(d)
  local w, h = scale.charsFor(bw, bh, used)
  return v or (scale.fixed(self.cfg.textScale) and self.cfg.textScale) or "auto", used, w, h
end

--- "Auto (1) 50x19" style text, longest first.
function Displays:sizeText(d)
  local setting, used, w, h = self:sizeInfo(d)
  local val = setting == "auto" and ("Auto " .. used) or tostring(used)
  local lock = d.scaleLocked and " (main.cfg)" or ""
  return {
    "Text size " .. val .. " = " .. w .. "x" .. h .. lock,
    "Size " .. val .. " " .. w .. "x" .. h .. lock,
    val .. " " .. w .. "x" .. h .. (d.scaleLocked and " fixed" or ""),
    val .. (d.scaleLocked and " fixed" or ""),
    val, tostring(used),
  }
end

function Displays:drawPicker(d, s)
  local t = s.theme
  s:fill(1, 1, s.w, 1, t.headerBg)
  s:text(2, 1, util.fit({ "Show on " .. d.name .. ":", "Page for " .. d.name, d.name, "Page" }, s.w - 2),
    t.headerFg, t.headerBg)
  local shown, rowH, p, pagesN = self:pickerLayout(d, s)
  local y = 2
  for i, spec in ipairs(shown) do
    local active = spec.id == d.pageId
    local bg = active and t.accent or (i % 2 == 1 and t.buttonBg or t.buttonDisabledBg)
    local fg = active and colors.black or t.buttonFg
    s:fill(1, y, s.w, rowH, bg)
    local label = util.truncate((active and "> " or "  ") .. spec.title, s.w - 2)
    s:text(2, y + math.floor((rowH - 1) / 2), label, fg, bg)
    s:addHit("pick:" .. spec.id, 1, y, s.w, rowH)
    y = y + rowH
  end
  -- Bottom row: [<] [>] when paged, Identify, Cancel.
  local x = 2
  if pagesN > 1 then
    x = x + s:button("pick:prev", x, s.h, "<", { disabled = p <= 1 }) + 1
    x = x + s:button("pick:next", x, s.h, ">", { disabled = p >= pagesN }) + 1
  end
  local cancel = s.w - x >= 18 and "Cancel" or "X"
  local room = s.w - x - (#cancel + 2) - 1
  local ident = util.fit({ "Identify", "Id" }, room - 2)
  if #ident > 0 and #ident + 2 <= room then s:button("pick:identify", x, s.h, ident) end
  s:button("pick:cancel", s.w - #cancel - 2, s.h, cancel)
end

function Displays:drawIdentify(d, s)
  local t = s.theme
  s.hits = {}
  s:addHit("identify:done", 1, 1, s.w, s.h)
  s:fill(1, 1, s.w, s.h, t.accent)
  local lines = { d.name, d.spec.title, ("%dx%d"):format(d.screen.w, d.screen.h) }
  local y = math.max(1, math.floor((s.h - #lines) / 2) + 1)
  for i, l in ipairs(lines) do
    if y + i - 1 <= s.h then s:textCenter(y + i - 1, util.truncate(l, s.w), colors.black, t.accent) end
  end
end

--- Header-row touch target for the picker: the page title (lowest priority,
--- so buttons on row 1 win). With tabs it only covers the title area.
local function addPickerHit(s)
  local w = s.headerRoom and (s.headerRoom + 1) or s.w
  if w >= 1 then table.insert(s.hits, 1, { id = "display:picker", x = 1, y = 1, w = w, h = 1 }) end
end

function Displays:drawOne(d)
  d.screen:frame(function(s)
    if d.identifyUntil then return self:drawIdentify(d, s) end
    if d.picker then return self:drawPicker(d, s) end
    d.inst:draw(s)
    if not d.locked then addPickerHit(s) end
    if self.overlay then self.overlay(s) end
  end)
end

function Displays:render()
  for _, d in ipairs(self:each()) do
    if d.identifyUntil and self.clock() >= d.identifyUntil then self:endIdentify(d) end
    local ok, err = pcall(self.drawOne, self, d)
    if not ok then
      if d.lastError ~= tostring(err) then log.error("monitor %s: %s", d.name, tostring(err)) end
      d.lastError = tostring(err)
    end
  end
end

---------------------------------------------------------------------------
-- Input
---------------------------------------------------------------------------

--- The page picker (not on locked monitors: their page is set in main.cfg).
--- Text size is set from the main computer's Monitors menu, not here.
function Displays:openPicker(d)
  if d.locked then return end
  d.picker = { page = 1 }
  self:applyScale(d)
end

function Displays:closePicker(d)
  if not d.picker then return end
  d.picker = nil
  self:applyScale(d)
end

--- One text size step bigger (dir 1) or smaller (-1) than what `name` uses
--- now, from CC's sizes (0.5 steps, no bigger than maxScale). Returns
--- true or nil, err.
function Displays:stepScale(name, dir)
  local d = self.byName[name]
  if not d then return nil, "no monitor named " .. tostring(name) end
  local _, used = self:sizeInfo(d)
  local n = math.max(scale.MIN, math.min(scale.MAX, used + (dir > 0 and 0.5 or -0.5)))
  return self:setScale(name, n)
end

--- A monitor_touch. Returns true when something changed (redraw).
function Displays:touch(name, x, y)
  local d = self.byName[name]
  if not d then return false end
  if d.identifyUntil then
    self:endIdentify(d)
    return true
  end
  local id = d.screen:hitTest(x, y)
  if d.picker then
    if not id then return false end
    local page = id:match("^pick:(.+)$")
    if page == "cancel" then
      self:closePicker(d)
    elseif page == "prev" then
      d.picker.page = d.picker.page - 1
    elseif page == "next" then
      d.picker.page = d.picker.page + 1
    elseif page == "identify" then
      self:closePicker(d)
      self:identify()
    elseif page and not d.locked then
      self:closePicker(d)
      if page ~= d.pageId then self:set(d.name, page) end
    end
    return true
  end
  if not id then return false end
  if id == "display:picker" and not d.locked then
    self:openPicker(d)
    return true
  end
  local result = d.inst:touch(id)
  if result == "picker" then
    if d.locked then return false end   -- page set in main.cfg
    self:openPicker(d)
    return true
  end
  return result and true or false
end

--- A monitor_resize: re-pick the text scale and size.
function Displays:resized(name)
  local d = self.byName[name]
  if not d then return false end
  d.screen:resize()
  return true
end

---------------------------------------------------------------------------
-- Identify: each monitor's name, page and size, as big as it fits
---------------------------------------------------------------------------

--- Identify one monitor (`name`) or all of them for `seconds`.
function Displays:identify(name, seconds)
  seconds = seconds or Displays.IDENTIFY_SECONDS
  local count = 0
  for _, d in ipairs(self:each()) do
    if name == nil or d.name == name then
      count = count + 1
      self:closePicker(d)
      d.identifyUntil = self.clock() + seconds
      local s = d.screen
      local cur = s.textScale or 1
      local bw, bh = scale.blocksOf(s.w, s.h, cur)
      local need = math.max(#d.name, #d.spec.title) + 2
      s.scale = scale.choose(bw, bh, need, 3)
      s:resize()
      self.after(seconds + 0.1, function()
        if d.identifyUntil and self.clock() >= d.identifyUntil - 0.05 then
          self:endIdentify(d)
          self.invalidate()
        end
      end)
    end
  end
  self.invalidate()
  if name and count == 0 then return nil, "no monitor named " .. tostring(name) end
  return count
end

function Displays:endIdentify(d)
  if not d.identifyUntil then return end
  d.identifyUntil = nil
  d.screen.scale = d.baseScale
  d.screen:resize()
end

---------------------------------------------------------------------------
-- Status and network ops
---------------------------------------------------------------------------

--- { monitors = { {name, w, h (page characters), scale (in use), blocksW, blocksH,
---   page, title, auto, locked, scaleSetting ("auto" | number), scaleSource
---   ("config" | "saved" | "auto"), scaleLocked, maxScale, sizeText = {...}}, ... },
---   pages = { {id,title}, ... } }
function Displays:info()
  local out = { monitors = {}, pages = {} }
  for i, d in ipairs(self:each()) do
    local setting, used, w, h = self:sizeInfo(d)
    local s = d.screen
    local bw, bh = scale.blocksOf(s.w, s.h, s.textScale or 1)
    out.monitors[i] = { name = d.name, w = w, h = h, scale = used, blocksW = bw, blocksH = bh,
      page = d.pageId, title = d.spec.title, auto = d.auto, locked = d.locked,
      scaleSetting = setting, scaleLocked = d.scaleLocked, maxScale = self:maxScale(d),
      scaleSource = d.scaleLocked and "config" or (d.settings.textScale and "saved") or "auto",
      sizeText = self:sizeText(d) }
  end
  for i, spec in ipairs(self.pages.list(self.ctx)) do
    out.pages[i] = { id = spec.id, title = spec.title }
  end
  return out
end

--- Ops for controllers (documented in core/protocol.lua).
function Displays.install(server, displays)
  server:handle("display.list", function()
    return displays:info()
  end)
  server:handle("display.set", function(args)
    if type(args.name) ~= "string" or (type(args.page) ~= "string" and args.scale == nil) then
      return nil, "need name and page and/or scale"
    end
    if args.page ~= nil then
      local ok, err = displays:set(args.name, args.page)
      if not ok then return nil, err end
    end
    if args.scale ~= nil then
      local ok, err = displays:setScale(args.name, args.scale)
      if not ok then return nil, err end
    end
    return displays:info()
  end)
  server:handle("display.identify", function(args)
    local n, err = displays:identify(type(args.name) == "string" and args.name or nil,
      tonumber(args.seconds))
    if not n then return nil, err end
    return { count = n }
  end)
end

return Displays
