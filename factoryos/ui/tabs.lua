-- ui/tabs.lua
-- Tab bar on the header row (row 1), right-aligned before the clock. On
-- narrow monitors the labels shrink (full -> short -> one letter) and the
-- clock goes, so the bar never runs off the edge or over the page title.
--
--   local TABS = { { id = "stock", label = "Stock", short = "Stock", tiny = "S" }, ... }
--   tabs.draw(screen, TABS, current, colourFn)   -- before or after the page
--
-- Each tab is a button with hit id "tab:<id>". Tabs marked `optional = true`
-- are left out when even one-letter tabs don't fit (smallest monitors).

local tabs = {}

local FORMS = { "label", "short", "tiny" }
local CLOCK_W = 6        -- " HH:MM" before the right margin
local TITLE_ROOM = 7     -- most of "FactoryOS": shorter labels win over losing the title

local function label(tab, form)
  return tab[form] or (form == "tiny" and tab.label:sub(1, 1)) or tab.label
end

local function required(list)
  local out = {}
  for _, tab in ipairs(list) do
    if not tab.optional then out[#out + 1] = tab end
  end
  return out
end

--- Where the bar goes on a `w`-wide screen:
--- { x = first column, form = "label"|"short"|"tiny", clock = bool,
---   tabs = the tabs shown }.
local function widthOf(shown, form)
  local width = 0
  for i, tab in ipairs(shown) do
    width = width + #label(tab, form) + 2 + (i > 1 and 1 or 0)
  end
  return width
end

function tabs.layout(w, list)
  -- Full or short labels that leave the clock and room for the page title...
  for _, form in ipairs({ "label", "short" }) do
    local right = w - 1 - CLOCK_W
    local x = right - widthOf(list, form) + 1
    if x - 3 >= TITLE_ROOM then
      return { x = x, right = right, form = form, clock = true, tabs = list }
    end
  end
  -- ...else the longest labels that fit at all (title / clock may go).
  for _, shown in ipairs({ list, required(list) }) do
    for _, form in ipairs(FORMS) do
      local width = widthOf(shown, form)
      for _, clock in ipairs({ true, false }) do
        local right = clock and (w - 1 - CLOCK_W) or w   -- last column of the bar
        local x = right - width + 1
        if x >= (clock and 2 or 1) then
          return { x = x, right = right, form = form, clock = clock, tabs = shown }
        end
      end
    end
  end
  return { x = 1, right = w, form = "tiny", clock = false, tabs = required(list) }
end

--- Tell the page's header how much room it has (Screen:header reads this).
--- Call before the page draws.
function tabs.reserve(s, list)
  local lay = tabs.layout(s.w, list)
  s.headerRoom = math.max(0, lay.x - 3)   -- title from column 2, one space gap
  s.headerClock = lay.clock
  return lay
end

--- Draw the bar. colourFn(tab, active) may return a background colour to
--- override the default (e.g. Health turning red).
function tabs.draw(s, list, current, colourFn)
  local t = s.theme
  local lay = tabs.layout(s.w, list)
  local x = lay.x
  for _, tab in ipairs(lay.tabs) do
    local active = tab.id == current
    local bg = active and t.accent or t.buttonBg
    if colourFn then bg = colourFn(tab, active) or bg end
    x = x + s:button("tab:" .. tab.id, x, 1, label(tab, lay.form), { bg = bg, fg = colors.black }) + 1
  end
  return lay
end

return tabs
