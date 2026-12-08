-- ui/screen.lua
-- A drawing surface over a monitor (or any term-like object) with:
--   * double buffering (draw off-screen, then show at once: no flicker)
--   * small drawing helpers (text, fill, buttons)
--   * touch hit-testing for anything drawn with :button()
--
--   * auto text scale for monitors (ui/scale.lua)
--   * layout helpers that fit narrow monitors: every write is clipped to the
--     screen, and the header / two-sided lines / pager pick shorter text
--     (alternatives, longest first) when the full text doesn't fit
--
--   screen:frame(function(s) s:text(1, 1, "hi") end)
--   local id = screen:hitTest(x, y)

local util = require("core.util")
local scale = require("ui.scale")

local Screen = {}
Screen.__index = Screen

--- target: a wrapped monitor or term. opts.theme required.
--- opts.scale: text scale, a number or "auto" (default) to pick it from the
--- monitor's size so it shows at least opts.minW x opts.minH characters.
function Screen.new(target, opts)
  local self = setmetatable({
    target = target,
    name = opts.name,
    theme = opts.theme,
    scale = opts.scale,
    minW = opts.minW or 1,
    minH = opts.minH or 1,
    hits = {},
    clipped = 0,
  }, Screen)
  self:resize()
  return self
end

--- Re-pick the text scale, re-read the target size and rebuild the back
--- buffer. Call on monitor_resize (and when the monitor may have changed).
function Screen:resize()
  self.textScale = scale.apply(self.target, self.scale, self.minW, self.minH)
  self.w, self.h = self.target.getSize()
  self.buf = window.create(self.target, 1, 1, self.w, self.h, false)
end

--- First alternative that fits in `width` (see util.fit).
Screen.fit = util.fit

local function list(v)
  if v == nil then return {} end
  if type(v) == "table" then return v end
  return { v }
end

--- Draw a whole frame off-screen with `drawFn(screen)` then present it.
function Screen:frame(drawFn)
  local buf = self.buf
  buf.setVisible(false)
  buf.setBackgroundColor(self.theme.bg)
  buf.setTextColor(self.theme.fg)
  buf.clear()
  self.hits = {}
  self.clipped = 0
  -- Per-frame header settings (see Screen:header); the caller may set them
  -- inside drawFn before views draw.
  self.headerRoom, self.headerClock = nil, nil
  drawFn(self)
  buf.setVisible(true)
end

function Screen:clearTarget()
  self.target.setBackgroundColor(colors.black)
  self.target.clear()
end

function Screen:fill(x, y, w, h, bg)
  if w <= 0 or h <= 0 then return end
  local line = (" "):rep(w)
  self.buf.setBackgroundColor(bg)
  for row = y, y + h - 1 do
    self.buf.setCursorPos(x, row)
    self.buf.write(line)
  end
end

--- Cut `str` (written at column x) to the screen. Returns the visible part
--- and its column; counts writes that lost visible text in self.clipped.
function Screen:clip(x, y, str)
  str = tostring(str)
  local cut = ""
  if y < 1 or y > self.h then
    cut, str = str, ""
  else
    if x < 1 then
      cut, str = str:sub(1, 1 - x), str:sub(2 - x)
      x = 1
    end
    local room = self.w - x + 1
    if #str > room then
      cut = cut .. str:sub(math.max(1, room + 1))
      str = room > 0 and str:sub(1, room) or ""
    end
  end
  if cut:find("%S") then self.clipped = self.clipped + 1 end
  return str, x
end

function Screen:text(x, y, str, fg, bg)
  str, x = self:clip(x, y, str)
  if str == "" then return end
  local buf = self.buf
  buf.setCursorPos(x, y)
  buf.setTextColor(fg or self.theme.fg)
  buf.setBackgroundColor(bg or self.theme.bg)
  buf.write(str)
end

--- Raw blit: text plus per-character colour strings (see term.blit).
function Screen:blit(x, y, text, fg, bg)
  local x0 = x
  text, x = self:clip(x, y, text)
  if text == "" then return end
  local from = x - x0 + 1
  self.buf.setCursorPos(x, y)
  self.buf.blit(text, fg:sub(from, from + #text - 1), bg:sub(from, from + #text - 1))
end

--- Write right-aligned so the last character lands on column `right`.
function Screen:textRight(right, y, str, fg, bg)
  str = tostring(str)
  self:text(right - #str + 1, y, str, fg, bg)
end

--- Centred text; `str` may be a list of alternatives (longest first).
function Screen:textCenter(y, str, fg, bg)
  str = Screen.fit(str, self.w)
  self:text(math.floor((self.w - #str) / 2) + 1, y, str, fg, bg)
end

--- Centred block of lines starting at row y, using the first wording (a
--- list of lines; wordings longest first) whose lines all fit in w-2.
--- colours: one colour, or a list per line (missing = theme.muted).
function Screen:centerLines(y, wordings, colours)
  local lines = wordings[#wordings]
  for _, wording in ipairs(wordings) do
    local fits = true
    for _, l in ipairs(wording) do
      if #l > self.w - 2 then fits = false end
    end
    if fits then lines = wording; break end
  end
  for i, l in ipairs(lines) do
    local colour = type(colours) == "table" and (colours[i] or self.theme.muted) or colours
    self:textCenter(y + i - 1, util.truncate(l, self.w - 2), colour)
  end
end

--- Content rows between the header (rows 1-2) and the footer (last row):
--- top, bottom. Short monitors drop the spacer lines around the content.
function Screen:body()
  if self.h >= 14 then return 4, self.h - 2 end
  return 3, self.h - 1
end

--- Row-1 header bar: "title  subtitle" from column `x` (default 2) and the
--- clock on the right. Whoever draws over the header (main's tabs) sets
--- self.headerRoom (columns the title may use) and self.headerClock (false
--- = they drew the clock or there is no room) for the frame.
--- Returns the column after the title.
function Screen:header(title, subtitle, x)
  local t = self.theme
  x = x or 2
  self:fill(1, 1, self.w, 1, t.headerBg)
  local room = self.headerRoom
  if not room then
    room = self.w - x                       -- up to column w-1
    if self.headerClock ~= false and room - 6 >= 8 then
      self:textRight(self.w - 1, 1, os.date("%H:%M"), t.headerFg, t.headerBg)
      room = room - 6
    end
  elseif self.headerClock then
    self:textRight(self.w - 1, 1, os.date("%H:%M"), t.headerFg, t.headerBg)
  end
  title = tostring(title or "")
  -- Screen.brand (set by apps/main.lua): the factory's name replaces "FactoryOS".
  if title == "FactoryOS" and Screen.brand then title = tostring(Screen.brand() or title) end
  if subtitle and #title + 2 + #subtitle <= room then
    self:text(x, 1, title, t.headerFg, t.headerBg)
    self:text(x + #title, 1, "  " .. subtitle, t.accent, t.headerBg)
    return x + #title + 2 + #subtitle
  end
  title = util.truncate(title, room)
  self:text(x, 1, title, t.headerFg, t.headerBg)
  return x + #title
end

--- One line with text on the left (from column 2) and on the right (ending
--- at column w-1), each a string or alternatives (longest first). Tries the
--- pairs in step; if none fit, opts.keep = "right" keeps only the right text,
--- otherwise only the left. opts.keep = "left" instead keeps the longest left
--- text that fits and adds the longest right text that still fits beside it.
function Screen:pair(y, left, lfg, right, rfg, bg, opts)
  local L, R = list(left), list(right)
  local avail = self.w - 2
  if opts and opts.keep == "left" then
    local l = util.fit(L, avail)
    self:text(2, y, l, lfg, bg)
    for _, r in ipairs(R) do
      if r ~= "" and #l + 2 + #r <= avail then
        self:textRight(self.w - 1, y, r, rfg, bg)
        break
      end
    end
    return
  end
  for i = 1, math.max(#L, #R) do
    local l = L[math.min(i, #L)] or ""
    local r = R[math.min(i, #R)]
    if r and r ~= "" and #l + (l ~= "" and 2 or 0) + #r <= avail then
      if l ~= "" then self:text(2, y, l, lfg, bg) end
      self:textRight(self.w - 1, y, r, rfg, bg)
      return
    end
  end
  if opts and opts.keep == "right" and #R > 0 then
    local r = Screen.fit(R, avail)
    self:textRight(self.w - 1, y, r, rfg, bg)
  elseif #L > 0 then
    self:text(2, y, Screen.fit(L, avail), lfg, bg)
  end
end

--- Register a touchable rectangle.
function Screen:addHit(id, x, y, w, h)
  self.hits[#self.hits + 1] = { id = id, x = x, y = y, w = w, h = h }
end

--- Draw a one-line button " label " and make it touchable.
-- Returns the width drawn. Disabled buttons are drawn but not touchable.
function Screen:button(id, x, y, label, opts)
  opts = opts or {}
  local t = self.theme
  local str = " " .. label .. " "
  if opts.disabled then
    self:text(x, y, str, t.buttonDisabledFg, t.buttonDisabledBg)
  else
    self:text(x, y, str, opts.fg or t.buttonFg, opts.bg or t.buttonBg)
    self:addHit(id, x, y, #str, 1)
  end
  return #str
end

--- Id of the touchable area at (x, y), or nil. Later draws win.
function Screen:hitTest(x, y)
  for i = #self.hits, 1, -1 do
    local h = self.hits[i]
    if x >= h.x and x < h.x + h.w and y >= h.y and y < h.y + h.h then
      return h.id
    end
  end
  return nil
end

--- Pager on the last row: "< Page 1/3 >", shrinking to "< 1/3 >" and "< >"
--- when narrow, plus an optional right-hand button or note.
---   opts.prev, opts.next: hit ids     opts.page, opts.pages
---   opts.hideSingle: no pager when there's only one page
---   opts.right = { labels = "..." or {...}, id = hitId (button) or nil (note), fg = colour }
function Screen:pager(opts)
  local t = self.theme
  local y = opts.y or self.h
  local page, pages = opts.page or 1, opts.pages or 1
  local showPager = not (opts.hideSingle and pages <= 1)
  local forms = showPager and { "Page %d/%d", "%d/%d", "" } or { false }
  local right = opts.right
  local rights = right and list(right.labels) or {}
  if #rights == 0 then rights = { false } end

  local function pagerW(form)
    if form == false then return 0 end
    return 7 + (form ~= "" and #form:format(page, pages) + 1 or 0)
  end
  local function rightW(label)
    if not label then return 0 end
    return right.id and #label + 2 or #label
  end

  -- Shrink the pager and right label together, longest combination first.
  local avail = self.w - 2
  local form, label = forms[#forms], false
  local found = false
  for sum = 2, #forms + #rights do
    for i = 1, #forms do
      local j = sum - i
      if j >= 1 and j <= #rights then
        local pw, rw = pagerW(forms[i]), rightW(rights[j])
        if pw + rw + ((pw > 0 and rw > 0) and 1 or 0) <= avail then
          form, label, found = forms[i], rights[j], true
          break
        end
      end
    end
    if found then break end
  end

  if form ~= false then
    local x = 2
    x = x + self:button(opts.prev, x, y, "<", { disabled = page <= 1 }) + 1
    if form ~= "" then
      local text = form:format(page, pages)
      self:text(x, y, text, t.muted)
      x = x + #text + 1
    end
    self:button(opts.next, x, y, ">", { disabled = page >= pages })
  end
  if label then
    if right.id then
      self:button(right.id, self.w - #label - 2, y, label, right.opts)
    else
      self:textRight(self.w - 1, y, label, right.fg or t.dim)
    end
  end
end

Screen.truncate = util.truncate

return Screen
