-- test/guidebook_test.lua
-- The printed guidebook: generated text is up to date with docs/, fits the
-- 25x21 printer page and one printed book, page layout + contents, page
-- ranges, paper / ink / tray pauses, and the quick reference's main-menu
-- keys match the real terminal menu.
-- Run from the repo root (computer/1):  lua test/guidebook_test.lua
package.path = "./scripts/?.lua;./factoryos/?.lua;" .. package.path

-- Minimal CC globals for loading the menu modules.
colors = setmetatable({}, { __index = function() return 1 end })
colours = colors
keys = setmetatable({}, { __index = function() return 0 end })
os.getComputerID = os.getComputerID or function() return 1 end
fs = fs or { exists = function() return false end, combine = function(a, b) return a .. "/" .. b end }

local G = require("guidetext")
local Guidebook = require("services.guidebook")

local passed, failed = 0, 0
local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then passed = passed + 1 else failed = failed + 1; print("FAIL " .. name .. ": " .. tostring(err)) end
end
local function eq(a, b, msg)
  if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. ", got " .. tostring(a), 2) end
end

local function read(path)
  local f = assert(io.open(path, "rb")); local s = f:read("*a"); f:close(); return s
end

local guide = G.build("docs")

test("generated guide is up to date", function()
  if read("factoryos/guide/guide.lua") ~= G.render(guide) then
    error("guide out of date: run lua scripts/build-guide.lua")
  end
end)

test("every listed page exists and is player-facing", function()
  local banned = { Architecture = true, ["Network-Protocol"] = true, Extending = true,
    Development = true, ["Config-Files"] = true, _Sidebar = true }
  for _, p in ipairs(G.includeList(read("docs/guidebook.txt"))) do
    assert(io.open("docs/" .. p .. ".md"), "missing docs/" .. p .. ".md")
    assert(not banned[p], p .. " is developer documentation; keep it out of the book")
  end
  local ok, err = pcall(G.build, "test/no-such-docs")
  assert(not ok and err:find("guidebook.txt"), "missing include list must fail")
end)

test("lines fit the page and are ASCII", function()
  for _, s in ipairs(guide.sections) do
    for _, l in ipairs(s.lines) do
      assert(#l <= 25, "too long: " .. l)
      assert(not l:find("[\128-\255]"), "not ASCII: " .. l)
      assert(not l:find("%*%*") and not l:find("`") and not l:find("%]%("), "markdown left: " .. l)
    end
  end
end)

test("markdown conversion", function()
  local s = G.page(table.concat({
    "# Page", "<!-- print:skip -->", "wiki only", "<!-- /print:skip -->",
    "## One", "Some **bold** and [a link](Other-Page) and `code`.",
    "- item one that is long enough to wrap around", "  continued", "  - nested",
    "1. first", "", "### Sub", "| A | B |", "|---|---|", "| x | y z |",
    "```", "code line", "```" }, "\n"), "Page")
  eq(#s, 1); eq(s[1].title, "One")
  local text = table.concat(s[1].lines, "\n")
  assert(not text:find("wiki only"), "print:skip text printed")
  assert(text:gsub("\n", " "):find("Some bold and a link and code."), text)
  assert(text:find("%- item one that is long\n  enough to wrap around\n  continued"), text)
  assert(text:find("\n  %- nested"), text)
  assert(text:find("1%. first"), text)
  assert(text:find("\nSub\n"), text)
  assert(text:find("x: y z"), text)
  assert(text:find("\n  code line"), text)
  eq(#G.wrap("abcdefghijklmnopqrstuvwxyz0123", 25)[1], 25)
end)

-- Every optional mod installed: the biggest book, which must still fit.
local allMods = {}
for _, s in ipairs(guide.sections) do if s.mod then allMods[s.mod] = true end end
local info = { version = "abc1234.120000", commit = "abc1234", factory = "Test Works", date = "day 5",
  mods = allMods }
local pages, toc = Guidebook.layout(guide, info)

test("mod pages print only when that mod is installed", function()
  local names, mods = G.includeList("Quick-Reference\nAdvanced-Peripherals [advancedperipherals]\n# x\n")
  eq(#names, 2); eq(names[2], "Advanced-Peripherals"); eq(mods["Advanced-Peripherals"], "advancedperipherals")
  eq(mods["Quick-Reference"], nil)
  local modSections = 0
  for _, s in ipairs(guide.sections) do if s.mod then modSections = modSections + 1 end end
  assert(modSections > 0, "docs/guidebook.txt has no [mod] page")
  local _, without = Guidebook.layout(guide, { version = "x" })
  eq(#without, #guide.sections - modSections, "sections without mods")
  for _, t in ipairs(without) do assert(t.title ~= "Advanced Peripherals", "AP page printed without the mod") end
  local _, with = Guidebook.layout(guide, { version = "x", mods = { advancedperipherals = true } })
  eq(#with, #guide.sections)
end)

test("one printed book, 25x21 pages, numbered", function()
  assert(#pages <= Guidebook.MAX_PAGES, ("book is %d pages, max %d: shorten docs/Quick-Reference.md")
    :format(#pages, Guidebook.MAX_PAGES))
  for n, p in ipairs(pages) do
    eq(#p, 21, "page " .. n .. " lines")
    for _, l in ipairs(p) do eq(#l, 25, "line width on page " .. n) end
    assert(p[21]:find(("- %d / %d -"):format(n, #pages), 1, true), "footer " .. p[21])
  end
  print(("guidebook: %d pages, %d sections"):format(#pages, #toc))
end)

test("cover has version and contents point at the right pages", function()
  local cover = table.concat(pages[1], "\n")
  assert(cover:find("FactoryOS") and cover:find("Version abc1234.120000") and cover:find("Test Works")
    and cover:find("Commit abc1234"), cover)
  eq(#toc, #guide.sections)
  for _, t in ipairs(toc) do
    local found
    for i = 1, 19 do
      if pages[t.page][i]:match("^(.-)%s*$") == t.title and pages[t.page][i + 1]:match("^%-+") then found = true end
    end
    assert(found, t.title .. " not on page " .. t.page)
    local line = Guidebook.tocLine(t.title, t.page)
    assert(cover:find(line, 1, true) or table.concat(pages[2], "\n"):find(line, 1, true), "toc " .. line)
  end
end)

test("contents spill onto a second page when long", function()
  local big = { sections = {} }
  for i = 1, 30 do big.sections[i] = { title = "Section " .. i, lines = { "a", "b", "c" } } end
  local p, t = Guidebook.layout(big, {})
  assert(t[1].page >= 3, "content must start after two front pages")
  for _, e in ipairs(t) do
    assert(table.concat(p[e.page], "\n"):find(e.title .. "%s*\n%-+"), e.title)
  end
end)

test("page ranges", function()
  local a, b = Guidebook.parseRange("3-7", 12); eq(a, 3); eq(b, 7)
  a, b = Guidebook.parseRange("5", 12); eq(a, 5); eq(b, 5)
  a, b = Guidebook.parseRange("10-", 12); eq(a, 10); eq(b, 12)
  a, b = Guidebook.parseRange("", 12); eq(a, 1); eq(b, 12)
  assert(not Guidebook.parseRange("0-3", 12)); assert(not Guidebook.parseRange("9-4", 12))
  assert(not Guidebook.parseRange("13", 12)); assert(not Guidebook.parseRange("x", 12))
end)

local function mockPrinter(paper, ink, trayRoom)
  local p = { paper = paper, ink = ink, tray = trayRoom, out = {}, cur = nil, opens = 0 }
  function p.getPaperLevel() return p.paper end
  function p.getInkLevel() return p.ink end
  function p.newPage()
    if p.cur or p.paper <= 0 or p.ink <= 0 then return false end
    p.paper = p.paper - 1; p.ink = p.ink - 1; p.cur = {}; p.opens = p.opens + 1; return true
  end
  function p.setPageTitle(t) p.cur.title = t end
  function p.setCursorPos(_, y) p.y = y end
  function p.write(s) p.cur[p.y] = s end
  function p.endPage()
    if not p.cur then return false end
    if p.tray <= 0 then return false end
    p.tray = p.tray - 1; p.out[#p.out + 1] = p.cur; p.cur = nil; return true
  end
  return p
end

test("prints every page in order", function()
  local pr = mockPrinter(64, 64, 64)
  local job = Guidebook.newJob(pages, 1, #pages)
  while job:step(pr) == "printed" do end
  eq(job:step(pr), "done"); eq(#pr.out, #pages)
  eq(pr.out[#pages][21], pages[#pages][21])
end)

test("pauses for paper, ink and a full tray, then resumes", function()
  local pr = mockPrinter(2, 64, 64)
  local job = Guidebook.newJob(pages, 1, 4)
  eq(job:step(pr), "printed"); eq(job:step(pr), "printed")
  local s, why = job:step(pr); eq(s, nil); eq(why, Guidebook.NO_PAPER)
  pr.paper = 10; pr.ink = 0
  s, why = job:step(pr); eq(why, Guidebook.NO_INK)
  pr.ink = 10; pr.tray = 0
  s, why = job:step(pr); eq(why, Guidebook.TRAY_FULL)
  eq(pr.opens, 3, "page started once")
  pr.tray = 10
  eq(job:step(pr), "printed"); eq(pr.opens, 3, "same page finished, not reprinted")
  eq(job:step(pr), "printed"); eq(job:step(pr), "done")
  eq(#pr.out, 4); eq(pr.out[3][21], pages[3][21])
end)

test("quick reference main menu matches the terminal menu", function()
  local registry = require("ui.menu_registry")
  registry.clear()
  require("views.term_menu").installBuiltins()
  for _, m in ipairs({ "ui.github_menu", "ui.guidebook_menu", "ui.map_menu", "ui.remotes_menu", "ui.factory_menu",
      "ui.peripherals_menu" }) do
    require(m).register()
  end
  local real = {}
  for _, s in ipairs(registry.sections()) do
    if s.key then real[s.key:upper()] = s.label end
  end
  local md = read("docs/Quick-Reference.md")
  local menu = md:match("\n## Main menu\n(.-)\n## ")
  assert(menu, "Quick-Reference.md needs a '## Main menu' section")
  local doc = {}
  for key, label in menu:gmatch("\n%- %*%*(%w)%*%* ([^:\n]+):") do doc[key] = label end
  for k, label in pairs(real) do
    eq(doc[k], label, "Quick-Reference main menu row for key " .. k .. ":")
  end
  for k, label in pairs(doc) do
    assert(real[k], "Quick-Reference lists " .. k .. " " .. label .. ", which the menu doesn't have")
  end
  local e = registry.get("system.guidebook")
  assert(e and e.key == "p", "guidebook entry is Y System > P")
end)

print(("%d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
