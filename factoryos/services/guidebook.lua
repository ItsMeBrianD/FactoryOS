-- services/guidebook.lua
-- The printed guidebook: lays the guide text (guide/guide.lua, generated
-- from docs/ by scripts/build-guide.lua) out on printer pages and prints
-- them one at a time. Page layout is pure (no CC APIs) so tests can check it.
--
--   local Guidebook = require("services.guidebook")
--   local pages = Guidebook.layout(Guidebook.load(), { version = "abc1234.120000",
--     commit = "abc1234", factory = "My Factory", date = "Day 12" })
--   local job = Guidebook.newJob(pages, 1, #pages)
--   local state, reason = job:step(printer)   -- "printed", "done", or nil + reason
--
-- A page is a list of exactly Guidebook.HEIGHT strings (25 x 21, the CC
-- printer's page). The last line is the footer "- n / total -".
-- A CC printed book holds at most Guidebook.MAX_PAGES pages.

local Guidebook = {}

Guidebook.WIDTH = 25
Guidebook.HEIGHT = 21
Guidebook.BODY = Guidebook.HEIGHT - 1     -- footer on the last line
Guidebook.MAX_PAGES = 16                  -- PrintoutData.MAX_PAGES in CC: Tweaked
Guidebook.MIN_LINES_AFTER_HEADING = 3     -- else the section starts on a new page

--- The generated guide table ({ pages, sections }), or nil + error.
function Guidebook.load()
  package.loaded["guide.guide"] = nil
  local ok, guide = pcall(require, "guide.guide")
  if not ok or type(guide) ~= "table" then return nil, "guide/guide.lua missing: " .. tostring(guide) end
  return guide
end

local function center(text, width)
  text = tostring(text):sub(1, width)
  local left = math.floor((width - #text) / 2)
  return (" "):rep(left) .. text
end
Guidebook.center = center

local function pad(text) return (tostring(text) .. (" "):rep(Guidebook.WIDTH)):sub(1, Guidebook.WIDTH) end

--- "Title ........ 3" fitted to the page width.
local function tocLine(title, page)
  local num = tostring(page)
  local room = Guidebook.WIDTH - #num - 1
  title = tostring(title)
  if #title > room - 2 then title = title:sub(1, room - 2) end
  return title .. " " .. ("."):rep(room - #title - 1) .. " " .. num
end
Guidebook.tocLine = tocLine

local function coverLines(info)
  info = info or {}
  local W = Guidebook.WIDTH
  local lines = { "", center("FactoryOS", W), center("Guidebook", W), "" }
  if info.factory and info.factory ~= "" then lines[#lines + 1] = center(info.factory, W) end
  lines[#lines + 1] = center("Version " .. tostring(info.version or "dev"), W)
  if info.commit and info.commit ~= "" then lines[#lines + 1] = center("Commit " .. info.commit, W) end
  if info.date and info.date ~= "" then lines[#lines + 1] = center("Printed " .. info.date, W) end
  lines[#lines + 1] = ""
  return lines
end

--- Lay the guide out. Returns a list of pages (each HEIGHT lines) and the
--- table of contents { { title, page } }.
---
--- Sections with `mod` (a page marked `[modid]` in docs/guidebook.txt) are
--- left out unless info.mods[modid] (core/peripherals.lua installedMods()).
function Guidebook.layout(guide, info)
  local sections = {}
  local mods = info and info.mods or {}
  for _, s in ipairs(guide and guide.sections or {}) do
    if not s.mod or mods[s.mod] then sections[#sections + 1] = s end
  end
  local BODY = Guidebook.BODY

  -- Front matter: cover, then contents (title + one line per section).
  local front = coverLines(info)
  front[#front + 1] = "Contents"
  local tocAt = #front + 1                 -- first TOC line in `front`
  for _ = 1, #sections do front[#front + 1] = "" end
  local frontPages = math.max(1, math.ceil(#front / BODY))

  -- Content pages.
  local body, toc = {}, {}
  local page                                -- lines of the current page
  local function newPage() page = {}; body[#body + 1] = page end
  local function room() return BODY - #page end
  newPage()
  for _, s in ipairs(sections) do
    local need = 2 + math.min(Guidebook.MIN_LINES_AFTER_HEADING, #s.lines)
    if #page > 0 then
      if room() < need + 1 then newPage() else page[#page + 1] = "" end
    end
    toc[#toc + 1] = { title = s.title, page = frontPages + #body }
    page[#page + 1] = s.title:sub(1, Guidebook.WIDTH)
    page[#page + 1] = ("-"):rep(math.min(#s.title, Guidebook.WIDTH))
    for _, line in ipairs(s.lines) do
      if room() == 0 then newPage() end
      if not (#page == 0 and line == "") then page[#page + 1] = line end
    end
  end
  if #page == 0 then body[#body] = nil end

  for i, t in ipairs(toc) do front[tocAt + i - 1] = tocLine(t.title, t.page) end

  local pages = {}
  for p = 1, frontPages do
    local lines = {}
    for i = 1, BODY do lines[i] = front[(p - 1) * BODY + i] or "" end
    pages[#pages + 1] = lines
  end
  for _, b in ipairs(body) do
    local lines = {}
    for i = 1, BODY do lines[i] = b[i] or "" end
    pages[#pages + 1] = lines
  end
  local total = #pages
  for n, lines in ipairs(pages) do
    for i = 1, BODY do lines[i] = pad(lines[i]) end
    lines[Guidebook.HEIGHT] = pad(center(("- %d / %d -"):format(n, total), Guidebook.WIDTH))
  end
  return pages, toc
end

--- "5", "3-7", "12-" or "" (all) -> first, last; or nil + error.
function Guidebook.parseRange(text, total)
  text = tostring(text or ""):gsub("%s", "")
  local a, b
  if text == "" then a, b = 1, total
  elseif text:match("^%d+$") then a = tonumber(text); b = a
  elseif text:match("^%d+%-$") then a = tonumber(text:match("^(%d+)")); b = total
  elseif text:match("^%d+%-%d+$") then
    a, b = text:match("^(%d+)%-(%d+)$"); a, b = tonumber(a), tonumber(b)
  else return nil, "Use a page (5), a range (3-7) or from a page on (12-)." end
  if a < 1 or b > total or a > b then return nil, ("Pages go from 1 to %d."):format(total) end
  return a, b
end

---------------------------------------------------------------------------
-- Printing
---------------------------------------------------------------------------

Guidebook.NO_PAPER = "Out of paper: put paper in the printer."
Guidebook.NO_INK = "Out of ink: put a dye in the printer."
Guidebook.TRAY_FULL = "Output tray full: take the printed pages out."

local Job = {}
Job.__index = Job

--- A print job for pages[first..last]. job.page is the next page to print.
function Guidebook.newJob(pages, first, last)
  return setmetatable({ pages = pages, first = first or 1, last = last or #pages,
    page = first or 1, open = false, printed = 0 }, Job)
end

function Job:done() return self.page > self.last end
function Job:remaining() return math.max(0, self.last - self.page + 1) end

--- Print the next page. Returns "printed" (one page out), "done", or
--- nil + a reason to show (paper, ink, tray). Calling again after fixing the
--- printer carries on where it stopped; a page whose endPage failed is not
--- printed twice.
function Job:step(printer)
  if self:done() then return "done" end
  if not self.open then
    if (printer.getPaperLevel() or 0) <= 0 then return nil, Guidebook.NO_PAPER end
    if (printer.getInkLevel() or 0) <= 0 then return nil, Guidebook.NO_INK end
    if not printer.newPage() then return nil, Guidebook.TRAY_FULL end
    self.open = true
    if printer.setPageTitle then
      pcall(printer.setPageTitle, ("FactoryOS guide %d/%d"):format(self.page, #self.pages))
    end
    for i, line in ipairs(self.pages[self.page]) do
      printer.setCursorPos(1, i)
      printer.write(line)
    end
  end
  if not printer.endPage() then return nil, Guidebook.TRAY_FULL end
  self.open = false
  self.page = self.page + 1
  self.printed = self.printed + 1
  return "printed"
end

--- Short printer status for menus: text, ok.
function Guidebook.printerStatus(printer)
  if not printer then return "no printer attached", false end
  local paper = printer.getPaperLevel and printer.getPaperLevel() or 0
  local ink = printer.getInkLevel and printer.getInkLevel() or 0
  return ("paper %d, ink %d"):format(paper, ink), paper > 0 and ink > 0
end

return Guidebook
