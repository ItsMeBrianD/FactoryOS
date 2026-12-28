-- views/pages.lua
-- The main computer's monitor pages (registry: ui/pages.lua). Each monitor
-- shows one of these (ui/displays.lua); "tabs" is the classic tabbed UI
-- built from every page that has a `tab`.
--
-- Shared ctx (apps/main.lua): stock, history (or nil), actions, health,
-- nodes, cfg (main.cfg), saveCfg(). Per monitor: ctx.display (see ui/pages.lua).
--
-- New page: write views/<name>_view.lua, then add one pages.register{} below.

local pages = require("ui.pages")
local Miners = require("services.miners")
local tabs = require("ui.tabs")
local StockView = require("views.stock_view")
local ChartView = require("views.chart_view")
local ActionsView = require("views.actions_view")
local HealthView = require("views.health_view")
local BuildingsView = require("views.buildings_view")
local MapView = require("views.map_view")
local MinersView = require("views.miners_view")

--- A page that is one view.
local function single(view)
  return view
end

--- A chart view wired to main.cfg's chartFromZero.
local function chartView(ctx, onClose)
  return ChartView.new({
    stock = ctx.stock,
    history = ctx.history,
    fromZero = ctx.cfg.chartFromZero,
    onScaleChange = function(fromZero)
      ctx.cfg.chartFromZero = fromZero
      ctx.saveCfg()
    end,
    onClose = onClose,
  })
end

--- A stock grid sharing main.cfg's sort.
local function stockView(ctx, opts)
  return StockView.new({
    stock = ctx.stock,
    title = opts.title,
    sort = ctx.cfg.sort,
    onSortChange = function(mode)
      ctx.cfg.sort = mode
      ctx.saveCfg()
    end,
    onOpenItem = opts.onOpenItem,
  })
end

--- A page that switches between views (a list and its drill-down).
local Stack = {}
Stack.__index = Stack
function Stack:draw(s) self.view:draw(s) end
function Stack:touch(id) return self.view:touch(id) end
function Stack:ownsHeader() return self.view.ownsHeader ~= nil and self.view:ownsHeader() end

---------------------------------------------------------------------------
-- Stock: the item grid; touch an item for its chart (when history is on).
---------------------------------------------------------------------------

pages.register({
  id = "stock", title = "Stock", order = 10,
  tab = { label = "Stock", short = "Stock" },
  create = function(ctx)
    local page = setmetatable({}, Stack)
    local grid, chart
    if ctx.history then
      chart = chartView(ctx, function() page.view = grid end)
    end
    grid = stockView(ctx, {
      onOpenItem = chart and function(key)
        chart:open(key)
        page.view = chart
      end,
    })
    page.view = grid
    return page
  end,
})

pages.register({
  id = "actions", title = "Actions", order = 20,
  tab = { label = "Actions", short = "Acts" },
  create = function(ctx) return single(ActionsView.new({ actions = ctx.actions })) end,
})

pages.register({
  id = "health", title = "Machine health", order = 30,
  tab = { label = "Health", short = "Hlth" },
  -- The tab turns red / orange while a line (or GPS) has a problem / high stress.
  tabColour = function(ctx, active)
    if active then return nil end
    local sum = ctx.health:summary()
    local gpsState = ctx.gps and ctx.gps:status()
    if sum.bad > 0 or gpsState == "bad" then return colors.red end
    if sum.warn > 0 or gpsState == "warn" then return colors.orange end
  end,
  create = function(ctx)
    return single(HealthView.new({ health = ctx.health,
      gps = ctx.gps and function() return ctx.gps:payload() end }))
  end,
})

pages.register({
  id = "buildings", title = "Buildings", order = 40,
  tab = { label = "Buildings", short = "Bldg" },
  -- Its "Map" button (when main has services/map.lua) opens the factory map.
  create = function(ctx)
    if not ctx.map then return single(BuildingsView.new({ nodes = ctx.nodes })) end
    local page = setmetatable({}, Stack)
    local list, map
    map = MapView.new({ map = ctx.map, nodes = ctx.nodes, onClose = function() page.view = list end })
    list = BuildingsView.new({ nodes = ctx.nodes, onOpenMap = function() page.view = map end })
    page.view = list
    function page:leave() page.view = list end
    return page
  end,
})

-- Map: buildings, GPS hosts and main at their positions (services/map.lua).
pages.register({ id = "map", title = "Factory map", order = 45, available = function(ctx) return ctx.map ~= nil end,
  create = function(ctx) return single(MapView.new({ map = ctx.map, nodes = ctx.nodes })) end })

-- Miners: what each tracked miner is doing (services/miners.lua); shown once
-- one has reported in. Its tab turns red / orange when one needs attention.
pages.register({
  id = "miners", title = "Miners", order = 47,
  tab = { label = "Miners", short = "Mine", optional = true },
  tabColour = function(ctx, active)
    if active then return nil end
    local worst
    for _, m in ipairs(ctx.miners:list()) do
      local status = Miners.status(m)
      if status == "crit" then return colors.red end
      if status == "warn" then worst = colors.orange end
    end
    return worst
  end,
  available = function(ctx) return ctx.miners ~= nil and ctx.miners:count() > 0 end,
  create = function(ctx) return single(MinersView.new({ miners = ctx.miners })) end,
})

-- System: version, uptime, buildings (read-only; "Reset all data" is only in
-- main's terminal menu). Its tab is dropped on the smallest
-- monitors, and it is never the start-up tab.
pages.register({
  id = "system", title = "System", order = 90,
  tab = { label = "System", short = "Sys", tiny = "\15", optional = true },
  remember = false,
  create = function(ctx)
    return require("views.system_view").new({
      reset = ctx.reset, nodes = ctx.nodes, version = ctx.version, github = ctx.github,
    })
  end,
})

---------------------------------------------------------------------------
-- Optional pages (core/peripherals.lua): shown only while their feature
-- runs, i.e. while its peripheral is attached to main.
---------------------------------------------------------------------------

local function feature(ctx, id) return ctx.caps and ctx.caps:active(id) or nil end

-- World: players online / near the factory (Player Detector) and weather,
-- daylight, moon (Environment Detector). Either one is enough.
pages.register({
  id = "world", title = "Players + world", order = 60,
  tab = { label = "World", short = "Wrld", optional = true },
  available = function(ctx) return feature(ctx, "ap.players") ~= nil or feature(ctx, "ap.environment") ~= nil end,
  create = function(ctx)
    return require("views.world_view").new({
      players = function() return feature(ctx, "ap.players") end,
      environment = function() return feature(ctx, "ap.environment") end,
    })
  end,
})

-- Colony: a MineColonies colony's requests, construction and citizens
-- (services/colony.lua). Its tab turns red during a raid or attack.
pages.register({
  id = "colony", title = "Colony", order = 62,
  tab = { label = "Colony", short = "Col", optional = true },
  tabColour = function(ctx, active)
    local colony = feature(ctx, "mc.colony")
    if not active and colony and colony:inDanger() then return colors.red end
  end,
  available = function(ctx) return feature(ctx, "mc.colony") ~= nil end,
  create = function(ctx)
    return require("views.colony_view").new({ colony = function() return feature(ctx, "mc.colony") end })
  end,
})

-- Storage: an ME / RS Bridge's items as a stock grid (services/bridge.lua).
pages.register({
  id = "storage", title = "ME / RS storage", order = 65,
  tab = { label = "Storage", short = "Stor", optional = true },
  available = function(ctx) return feature(ctx, "ap.storage") ~= nil end,
  create = function(ctx)
    local bridge = feature(ctx, "ap.storage")
    return StockView.new({ stock = bridge.stock, title = bridge:title(), sort = ctx.cfg.sort })
  end,
})

---------------------------------------------------------------------------
-- Chart: one item's history, pinned to this monitor (settings.item). With
-- no item yet it shows the stock grid: touch an item to pin it. The chart's
-- "<" button unpins it and goes back to the grid (not when main.cfg sets it).
---------------------------------------------------------------------------

pages.register({
  id = "chart", title = "Item chart", order = 50,
  available = function(ctx) return ctx.history ~= nil end,
  create = function(ctx)
    local page = setmetatable({}, Stack)
    local settings, save = ctx.display.settings, ctx.display.save
    local grid
    local chart = chartView(ctx, function()
      if ctx.display.itemLocked then return end   -- main.cfg sets the item
      settings.item = nil
      save()
      page.view = grid
    end)
    grid = stockView(ctx, {
      title = "Chart: tap an item",
      onOpenItem = function(key)
        settings.item = key
        save()
        chart:open(key)
        page.view = chart
      end,
    })
    if type(settings.item) == "string" then
      chart:open(settings.item)
      page.view = chart
    else
      page.view = grid
    end
    return page
  end,
})

---------------------------------------------------------------------------
-- Tabs: every page with a `tab` behind a tab bar on the header row (the
-- original single-monitor UI). The open tab is remembered in main.cfg `page`.
---------------------------------------------------------------------------

local Tabs = {}
Tabs.__index = Tabs

function Tabs:list()
  return pages.tabs(self.ctx)
end

--- The open tab's page instance (created on first use). If that tab's page
--- went away (its peripheral was removed), fall back to the saved tab or
--- the first one.
function Tabs:current()
  local list = self:list()
  local found = false
  for _, t in ipairs(list) do if t.id == self.currentId then found = true end end
  if not found and list[1] then
    self.currentId = list[1].id
    for _, t in ipairs(list) do if t.id == self.ctx.cfg.page then self.currentId = t.id end end
  end
  local id = self.currentId
  if not self.instances[id] then
    local spec = pages.get(id)
    self.instances[id] = spec.create(self.ctx)
  end
  return self.instances[id]
end

function Tabs:draw(s)
  local inst = self:current()
  -- Sub-pages (a chart, a building's details) have their own header with a
  -- back button; no tabs there.
  local withTabs = not (inst.ownsHeader and inst:ownsHeader())
  local list = self:list()
  if withTabs then tabs.reserve(s, list) end
  inst:draw(s)
  if withTabs then
    tabs.draw(s, list, self.currentId, function(tab, active)
      local spec = pages.get(tab.id)
      if spec and spec.tabColour then return spec.tabColour(self.ctx, active) end
    end)
  end
end

function Tabs:ownsHeader()
  local inst = self:current()
  return inst.ownsHeader ~= nil and inst:ownsHeader()
end

function Tabs:select(id)
  if id == self.currentId then return end
  local old = self.instances[self.currentId]
  if old and old.leave then old:leave() end
  self.currentId = id
  local spec = pages.get(id)
  if not (spec and spec.remember == false) then
    self.ctx.cfg.page = id
    self.ctx.saveCfg()
  end
end

function Tabs:touch(id)
  local tab = type(id) == "string" and id:match("^tab:(.+)$")
  if tab then
    -- Touching the open tab again opens this monitor's page picker.
    if tab == self.currentId then return "picker" end
    for _, t in ipairs(self:list()) do
      if t.id == tab then
        self:select(tab)
        return true
      end
    end
    return false
  end
  return self:current():touch(id)
end

function Tabs:leave()
  local inst = self.instances[self.currentId]
  if inst and inst.leave then inst:leave() end
end

pages.register({
  id = "tabs", title = "All pages (tabs)", order = 0,
  create = function(ctx)
    local self = setmetatable({ ctx = ctx, instances = {} }, Tabs)
    local list = self:list()
    self.currentId = list[1] and list[1].id
    for _, t in ipairs(list) do
      if t.id == ctx.cfg.page then self.currentId = t.id end
    end
    assert(self.currentId, "no pages with tabs registered")
    return self
  end,
})

return pages
