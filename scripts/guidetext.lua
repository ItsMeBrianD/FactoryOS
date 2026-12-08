-- scripts/guidetext.lua
-- Turns docs/ wiki pages into the printed guidebook's text
-- (factoryos/guide/guide.lua). Plain Lua 5.1+, no CC APIs: used by
-- scripts/build-guide.lua and test/guidebook_test.lua.
--
-- Which pages: docs/guidebook.txt, one wiki page name per line, in order
-- (`#` comments and blank lines ignored). Pages not listed never print.
-- `Page-Name [modid]` marks a page that only prints when that mod is
-- installed (core/peripherals.lua provider id, e.g. advancedperipherals):
-- its sections get `mod = "modid"` and services/guidebook.lua skips them
-- unless info.mods[modid].
--
-- Markdown handled: `## ` starts a section (the page's `# ` title is only
-- used when a page has no `## `), `### ` subheadings, paragraphs, `-` and
-- `1.` lists (nested by indent), tables (cells joined), code fences,
-- **bold** / *italic* / `code` / [links](Page) stripped to text. Anything
-- between `<!-- print:skip -->` and `<!-- /print:skip -->` stays on the wiki
-- only. Text is folded to ASCII and wrapped to the printer's 25 columns.

local G = {}

G.WIDTH = 25

local ASCII = {
  ["\226\128\148"] = "-", ["\226\128\147"] = "-",          -- em / en dash
  ["\226\128\152"] = "'", ["\226\128\153"] = "'",          -- single quotes
  ["\226\128\156"] = '"', ["\226\128\157"] = '"',          -- double quotes
  ["\226\128\166"] = "...", ["\226\134\146"] = "->", ["\194\160"] = " ",
  ["\195\151"] = "x",
}

--- Inline markdown to plain ASCII text.
function G.inline(s)
  for k, v in pairs(ASCII) do s = s:gsub(k, v) end
  s = s:gsub("!%[[^%]]*%]%([^%)]*%)", "")              -- images
  s = s:gsub("%[([^%]]+)%]%([^%)]*%)", "%1")           -- links
  s = s:gsub("`([^`]*)`", "%1")
  s = s:gsub("%*%*(.-)%*%*", "%1")
  s = s:gsub("__(.-)__", "%1")
  s = s:gsub("%*([^%*%s][^%*]-)%*", "%1")
  s = s:gsub("<[^>]+>", "")
  s = s:gsub("[\128-\255]+", "?")
  s = s:gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
  return s
end

--- Word-wrap `text` to `width`: `first` prefixes the first line, `rest`
--- the others. Words longer than a line are cut.
function G.wrap(text, width, first, rest)
  width, first, rest = width or G.WIDTH, first or "", rest or ""
  local out, line, prefix = {}, "", first
  local function push() out[#out + 1] = prefix .. line; line = ""; prefix = rest end
  for word in text:gmatch("%S+") do
    local room = width - #prefix
    if line ~= "" and #line + 1 + #word > room then push(); room = width - #prefix end
    while #word > room do
      if line ~= "" then push(); room = width - #prefix end
      line = word:sub(1, room); word = word:sub(room + 1); push(); room = width - #prefix
    end
    if word ~= "" then line = (line == "") and word or (line .. " " .. word) end
  end
  if line ~= "" or #out == 0 then push() end
  return out
end

local function trim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end

--- Parse one page's markdown into sections: { { title, lines = {...} } }.
function G.page(md, name, width)
  width = width or G.WIDTH
  local sections, cur, pageTitle = {}, nil, nil
  local lastKind                                       -- block kind of the last output
  local para, item = nil, nil                          -- pending paragraph / list item
  local skipping, fence = false, false

  local function section(title)
    cur = { title = title, lines = {} }
    sections[#sections + 1] = cur
    lastKind = nil
  end
  local function ensure() if not cur then section(pageTitle or name) end end
  local function emit(lines, kind)
    ensure()
    if #cur.lines > 0 and (kind ~= lastKind or kind == "para" or kind == "sub") then
      cur.lines[#cur.lines + 1] = ""
    end
    for _, l in ipairs(lines) do cur.lines[#cur.lines + 1] = l end
    lastKind = kind
  end
  local function flush()
    if para then emit(G.wrap(G.inline(para), width), "para"); para = nil end
    if item then
      local pad = (" "):rep(item.indent)
      emit(G.wrap(G.inline(item.text), width, pad .. item.marker, pad .. (" "):rep(#item.marker)), "list")
      item = nil
    end
  end

  for raw in (md .. "\n"):gmatch("([^\n]*)\n") do
    local line = raw:gsub("\r$", "")
    if line:find("<!%-%-%s*print:skip%s*%-%->") then flush(); skipping = true
    elseif line:find("<!%-%-%s*/print:skip%s*%-%->") then skipping = false
    elseif skipping then -- wiki only
    elseif line:match("^%s*```") then
      flush(); fence = not fence
    elseif fence then
      local lines = {}
      for _, l in ipairs(G.wrap(line, width, "  ", "  ")) do lines[#lines + 1] = l end
      emit(lines, "code")
    elseif line:match("^%s*<!%-%-.*%-%->%s*$") then -- comment line
    elseif line:match("^# ") then
      flush(); pageTitle = G.inline(line:sub(3))
    elseif line:match("^## ") then
      flush(); section(G.inline(line:sub(4)))
    elseif line:match("^###+ ") then
      flush(); emit(G.wrap(G.inline(line:gsub("^#+ ", "")), width), "sub")
    elseif trim(line) == "" then
      flush()
    elseif line:match("^%s*|") then
      flush()
      if not line:match("^%s*|[%s|:%-]+|%s*$") then   -- not the |---| row
        local cells = {}
        for cell in line:gmatch("|([^|]*)") do
          local c = G.inline(cell)
          if c ~= "" then cells[#cells + 1] = c end
        end
        if #cells > 0 then emit(G.wrap(table.concat(cells, ": ", 1, 1) ..
          (#cells > 1 and (": " .. table.concat(cells, " ", 2)) or ""), width, "", "  "), "list") end
      end
    else
      local indent, marker, rest = line:match("^(%s*)([%-%*%+] )(.*)$")
      if not marker then indent, marker, rest = line:match("^(%s*)(%d+%. )(.*)$") end
      if marker then
        flush()
        item = { indent = math.min(#indent, 4), marker = marker:gsub("^[%*%+]", "-"), text = rest }
      elseif item and line:match("^%s+") then
        item.text = item.text .. " " .. trim(line)
      else
        if item then flush() end
        para = para and (para .. " " .. trim(line)) or trim(line)
      end
    end
  end
  flush()
  -- Drop sections that only had skipped text.
  local out = {}
  for _, s in ipairs(sections) do
    while s.lines[#s.lines] == "" do s.lines[#s.lines] = nil end
    if #s.lines > 0 then out[#out + 1] = s end
  end
  return out
end

--- Page names from docs/guidebook.txt's text, and { [name] = modid } for
--- pages marked `[modid]`.
function G.includeList(text)
  local names, mods = {}, {}
  for line in (text .. "\n"):gmatch("([^\n]*)\n") do
    line = trim(line:gsub("#.*$", ""))
    local name, mod = line:match("^(%S+)%s*%[([%w_%-]+)%]$")
    if name then line = name end
    if line ~= "" then
      names[#names + 1] = line
      mods[line] = mod
    end
  end
  return names, mods
end

local function readFile(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local s = f:read("*a")
  f:close()
  return s
end

--- Build the guide table from a docs/ directory. Errors on a missing page.
function G.build(docsDir)
  local list = readFile(docsDir .. "/guidebook.txt")
  assert(list, "missing " .. docsDir .. "/guidebook.txt")
  local names, mods = G.includeList(list)
  local guide = { pages = names, sections = {} }
  for _, name in ipairs(guide.pages) do
    local md = readFile(docsDir .. "/" .. name .. ".md")
    assert(md, "docs/guidebook.txt lists " .. name .. ", but docs/" .. name .. ".md does not exist")
    for _, s in ipairs(G.page(md, name)) do
      s.mod = mods[name]
      guide.sections[#guide.sections + 1] = s
    end
  end
  return guide
end

local function quote(s) return ("%q"):format(s):gsub("\\\n", "\\n") end

--- The generated factoryos/guide/guide.lua source for `guide`.
function G.render(guide)
  local out = {
    "-- factoryos/guide/guide.lua",
    "-- GENERATED from docs/ by scripts/build-guide.lua. Do not edit:",
    "-- change the docs pages listed in docs/guidebook.txt, then run",
    "--   lua scripts/build-guide.lua",
    "return {",
    "  pages = { " .. (function()
      local q = {}
      for _, p in ipairs(guide.pages) do q[#q + 1] = quote(p) end
      return table.concat(q, ", ")
    end)() .. " },",
    "  sections = {",
  }
  for _, s in ipairs(guide.sections) do
    out[#out + 1] = "    { title = " .. quote(s.title) .. (s.mod and (", mod = " .. quote(s.mod)) or "") .. ", lines = {"
    for _, l in ipairs(s.lines) do out[#out + 1] = "      " .. quote(l) .. "," end
    out[#out + 1] = "    } },"
  end
  out[#out + 1] = "  },"
  out[#out + 1] = "}"
  return table.concat(out, "\n") .. "\n"
end

return G
