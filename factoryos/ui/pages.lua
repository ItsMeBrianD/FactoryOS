-- ui/pages.lua
-- Registry of monitor pages. Every monitor attached to the main computer
-- shows one page (ui/displays.lua); the built-in pages are registered in
-- views/pages.lua. Adding a page = write a view + register it:
--
--   pages.register({
--     id = "power",            -- stored in main.cfg `monitors`, used by display.set
--     title = "Power",         -- shown in the page picker
--     order = 60,              -- picker / tab order (lower first)
--     tab = { label = "Power", short = "Pwr" },   -- optional: also a tab on the "tabs" page
--     available = function(ctx) return ctx.power ~= nil end,   -- optional
--     create = function(ctx) return PowerView.new({ power = ctx.power }) end,
--   })
--
-- Optional spec fields: minW / minH (characters the auto text scale keeps,
-- default 50 x 18), tabColour(ctx, active) (tab background override),
-- remember = false (never saved as the start-up tab).
--
-- create(ctx) returns a page instance with the usual view methods:
--   inst:draw(screen)          draw the whole page (header on row 1)
--   inst:touch(id) -> bool     a touch on one of its buttons; true = redraw,
--                              "picker" = open this monitor's page picker
--   inst:ownsHeader() -> bool  optional: row 1 is the page's own (back button)
--   inst:leave()               optional: the monitor switched to another page
-- ctx holds the shared services (see apps/main.lua) plus ctx.display:
--   { name = "monitor_2", settings = {...}, save = function() end }
-- `settings` is this monitor's own table in main.cfg (e.g. a pinned item);
-- change it and call save() to keep it.

local pages = {}

local registry, byId = {}, {}

--- Add (or replace) a page. spec.id, spec.title and spec.create are required.
function pages.register(spec)
  assert(type(spec) == "table", "pages.register needs a table")
  assert(type(spec.id) == "string" and spec.id ~= "", "page needs an id")
  assert(type(spec.create) == "function", "page " .. spec.id .. " needs create(ctx)")
  spec.title = spec.title or spec.id
  spec.order = tonumber(spec.order) or 100
  if byId[spec.id] then
    for i, p in ipairs(registry) do
      if p.id == spec.id then table.remove(registry, i) break end
    end
  end
  registry[#registry + 1] = spec
  byId[spec.id] = spec
  table.sort(registry, function(a, b)
    if a.order ~= b.order then return a.order < b.order end
    return a.id < b.id
  end)
  return spec
end

--- The page with this id, or nil.
function pages.get(id)
  return byId[id]
end

--- Every registered page in order. With `ctx`, only the ones available there.
function pages.list(ctx)
  local out = {}
  for _, p in ipairs(registry) do
    if not ctx or not p.available or p.available(ctx) then out[#out + 1] = p end
  end
  return out
end

--- Pages that are also tabs on the "tabs" page, as ui/tabs.lua entries.
function pages.tabs(ctx)
  local out = {}
  for _, p in ipairs(pages.list(ctx)) do
    if p.tab then
      out[#out + 1] = { id = p.id, label = p.tab.label or p.title, short = p.tab.short,
        tiny = p.tab.tiny, optional = p.tab.optional }
    end
  end
  return out
end

--- Forget every page (tests).
function pages.clear()
  registry, byId = {}, {}
end

return pages
