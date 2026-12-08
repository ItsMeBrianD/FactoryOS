-- ui/menu_registry.lua
-- What the main computer's terminal menu (views/term_menu.lua) shows. The
-- top menu lists sections; picking one opens its own page (section.run) or
-- a list of its entries.
--
-- ADDING AN ENTRY (from a service, or in apps/main.lua after creating it):
--
--   local menu = require("ui.menu_registry")
--   menu.register({
--     section = "GPS",            -- section id or label, case ignored; created if new
--     id = "gps.hosts",           -- unique; registering the same id again replaces it
--     label = "GPS hosts",        -- text in the list
--     key = "h",                  -- optional hotkey on the section's page
--     order = 10,                 -- optional, lower first (default 100)
--     detail = function(ctx) return "4 online" end,   -- optional right-hand text
--     run = function(ctx)         -- called when picked; draw with ui/menu.lua
--       local Menu = require("ui.menu")
--       if Menu.confirm({ title = "GPS", text = "Forget offline hosts?", danger = true }) then
--         ctx.gps:forgetOffline()
--       end
--       -- return Menu.EXIT to leave the whole menu (exit to shell)
--     end,
--   })
--
--   menu.section({ id = "power", label = "Power", key = "p", order = 55,
--     about = "Shown while the section has no entries",
--     run = function(ctx) ... end,   -- optional: a whole page of its own instead of a list
--     detail = function(ctx) return "OK" end })
--
-- ctx is the table apps/main.lua passes to TermMenu.run: the services
-- (stock, actions, alerts, sound, health, nodes, provision, updater, server,
-- app, config, cfg, reset ...) and helpers: ctx.edit(fn) runs fn as an
-- "editor" (the auto-updater waits until it returns), ctx.redraw() asks the
-- monitor to redraw. Add new services to that ctx table in apps/main.lua.
--
-- Placeholder sections ("Monitors", "GPS") show "Coming soon" until something
-- registers an entry into them. Built-in entries (builtin = true) never replace
-- an entry another module registered first, so registering early is fine.

local registry = {}

local sections, entries = {}, {}   -- id -> def

local function norm(id) return tostring(id or ""):lower() end

local function byOrder(a, b)
  if a.order ~= b.order then return a.order < b.order end
  return a.label:lower() < b.label:lower()
end

--- Add or replace a section. def.id required; label defaults to the id.
function registry.section(def)
  assert(type(def) == "table" and def.id, "menu section needs an id")
  local id = norm(def.id)
  local old = sections[id]
  if old and def.builtin and not old.builtin then
    -- A module set this section up first: only fill in what it left out.
    for k, v in pairs(def) do if old[k] == nil then old[k] = v end end
    old.id = id
    return old
  end
  def.id = id
  def.label = def.label or tostring(def.id)
  def.order = tonumber(def.order) or 100
  if old then
    for k, v in pairs(old) do if def[k] == nil and k ~= "builtin" then def[k] = v end end
  end
  sections[id] = def
  return def
end

--- Add or replace an entry. def.section, def.id, def.label, def.run required.
function registry.register(def)
  assert(type(def) == "table", "menu.register needs a table")
  assert(def.id, "menu entry needs an id")
  assert(def.section, "menu entry " .. tostring(def.id) .. " needs a section")
  assert(type(def.run) == "function", "menu entry " .. tostring(def.id) .. " needs run(ctx)")
  local old = entries[def.id]
  if old and def.builtin and not old.builtin then return old end
  def.label = def.label or def.id
  def.order = tonumber(def.order) or 100
  local sid = norm(def.section)
  if not sections[sid] then registry.section({ id = sid, label = tostring(def.section) }) end
  def.section = sid
  entries[def.id] = def
  return def
end

--- Remove an entry (or a section and its entries).
function registry.unregister(id)
  entries[id] = nil
end

function registry.removeSection(id)
  id = norm(id)
  sections[id] = nil
  for eid, e in pairs(entries) do if e.section == id then entries[eid] = nil end end
end

--- Sections, sorted by order then label.
function registry.sections()
  local out = {}
  for _, s in pairs(sections) do out[#out + 1] = s end
  table.sort(out, byOrder)
  return out
end

function registry.getSection(id) return sections[norm(id)] end

--- Entries of a section, sorted by order then label.
function registry.entries(sectionId)
  local sid, out = norm(sectionId), {}
  for _, e in pairs(entries) do
    if e.section == sid then out[#out + 1] = e end
  end
  table.sort(out, byOrder)
  return out
end

function registry.get(id) return entries[id] end

--- Forget everything (tests).
function registry.clear()
  sections, entries = {}, {}
end

return registry
