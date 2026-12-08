-- ui/pocket_pages.lua
-- Registry of pages on the pocket remote (apps/pocket.lua). The header shows
-- the current page; the menu (header "=" button, M or Tab) lists every page
-- in `order`. The built-in pages are registered in views/pocket_pages.lua.
-- Adding a page = write a view + register it:
--
--   pages.register({ id = "power", label = "Power", order = 75, view = require("views.pocket_power") })
--
-- Spec fields:
--   id        required; saved in pocket.cfg as the last page
--   label     menu + header name (keep it short: the header is 26 wide)
--   order     menu order, lower first (default 100)
--   view      the view module (require it, so main's pocket installer sees
--             it), or its require path as a string
--   available optional function(ctx) -> bool; false hides it from the menu
--
-- The view module has new(ctx) returning an instance with:
--   inst:draw(s, top, height)  draw rows top .. top+height-1, full width
--   inst:status() -> text, level   bottom line when nothing is toasting
--   inst:touch(id) -> bool     a touch on a hit id it drew
--   inst:key(code) / inst:char(ch) -> bool   keys it used
--   inst:capturesText() -> bool  while true every key/char goes to it first
-- and optionally:
--   inst.list                  a ui/list.lua list: the mouse wheel scrolls it
--   inst:subtitle() -> text, colour   short note after the name in the header
--   inst:attention() -> bool   marks it "!" in the menu
--   inst:onData()              every stock push
--   inst:refresh(force)        "Refresh all" in the menu / on connect
--   inst:onShow()              the page was just opened
--   inst:tick()                every second
--   inst:back() -> bool        Backspace / q with nothing else to do: leave a
--                              sub-screen (true = handled; q quits otherwise)
--   inst:hidesRunBar() -> bool no send bar on this page
-- ctx is the pocket's shared context (apps/pocket.lua): ctx.client,
-- ctx.data, ctx.runs, ctx.toast(...), ctx.showPage(id), ctx.page(id).

local pages = {}

local registry, byId = {}, {}

--- Add (or replace) a page. Returns the stored spec.
function pages.register(spec)
  assert(type(spec) == "table", "pages.register needs a table")
  assert(type(spec.id) == "string" and spec.id ~= "", "page needs an id")
  assert(type(spec.view) == "string" or type(spec.view) == "table",
    "page " .. spec.id .. " needs a view (module or require path)")
  spec.label = spec.label or spec.id
  spec.order = tonumber(spec.order) or 100
  if byId[spec.id] then pages.unregister(spec.id) end
  registry[#registry + 1] = spec
  byId[spec.id] = spec
  table.sort(registry, function(a, b)
    if a.order ~= b.order then return a.order < b.order end
    return a.id < b.id
  end)
  return spec
end

--- Register a page whose view module may not be installed (a feature still
--- being written, an optional add-on). Returns true when it was registered.
function pages.registerOptional(spec)
  if type(spec.view) == "string" then
    local ok, mod = pcall(require, spec.view)
    if not ok or type(mod) ~= "table" then return false end
    spec.view = mod
  end
  pages.register(spec)
  return true
end

function pages.unregister(id)
  for i, p in ipairs(registry) do
    if p.id == id then table.remove(registry, i) break end
  end
  byId[id] = nil
end

--- The spec with this id, or nil.
function pages.get(id) return byId[id] end

--- Every registered spec in order. With `ctx`, only the available ones.
function pages.list(ctx)
  local out = {}
  for _, p in ipairs(registry) do
    if not ctx or not p.available or p.available(ctx) then out[#out + 1] = p end
  end
  return out
end

--- Create the page instance for a spec.
function pages.create(spec, ctx)
  local mod = spec.view
  if type(mod) == "string" then mod = require(mod) end
  local inst = mod.new(ctx)
  inst.pageId = spec.id
  return inst
end

return pages
