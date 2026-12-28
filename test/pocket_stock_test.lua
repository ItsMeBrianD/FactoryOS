-- test/pocket_stock_test.lua
-- The pocket remote's Stock page is the one place to order from: no separate
-- Order page, a remote last left on that page opens on Stock, the first tap
-- (or Enter / o) selects and the second opens the order form, and the
-- selection survives a stock refresh.
-- Run from the repo root (computer/1):  lua test/pocket_stock_test.lua
package.path = "./factoryos/?.lua;./factoryos/?/init.lua;" .. package.path

colors = setmetatable({}, { __index = function(_, k) return k end })
colours = colors
keys = setmetatable({}, { __index = function(_, k) return k end })
os.getComputerID = function() return 0 end
os.epoch = function() return 1000 end
fs = { exists = function() return false end, getDir = function() return "" end, open = function() return nil end,
  combine = function(a, b) return a .. "/" .. b end, makeDir = function() end }

local pages = require("views.pocket_pages")
local Shell = require("ui.pocket_shell")

local passed, failed = 0, 0
local function test(name, fn)
  local ok, err = xpcall(fn, debug.traceback)
  if ok then passed = passed + 1 else failed = failed + 1; print("FAIL " .. name .. ": " .. tostring(err)) end
end
local function eq(a, b, msg)
  if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. ", got " .. tostring(a), 2) end
end

local function stock()
  return { kinds = 2, total = 110, items = {
    { key = "minecraft:stone", name = "minecraft:stone", displayName = "Stone", count = 100, delta = 5 },
    { key = "minecraft:bread", name = "minecraft:bread", displayName = "Bread", count = 10, delta = 0 },
  } }
end

local function remote(cfg)
  cfg = cfg or {}
  local ctx = {
    cfg = cfg, data = { stock = stock() },
    client = { state = "online", supports = function() return true end, request = function() end },
    saveConfig = function() end, toast = function() end, invalidate = function() end,
  }
  local shell = Shell.new({ ctx = ctx, pages = pages, cfg = cfg })
  shell:page("stock"):onData()
  return shell, ctx
end

test("there is no Order page", function()
  eq(pages.get("order"), nil)
  for _, spec in ipairs(pages.list()) do assert(spec.label ~= "Order", "Order is still in the menu") end
end)

test("a remote left on the old Order page opens on Stock", function()
  eq(remote({ page = "order" }).current, "stock")
end)

test("first tap selects, second tap opens the order form", function()
  local shell = remote()
  shell:touch("stock:row:2")
  local page = shell:page()
  eq(page.items:selectedRow().displayName, "Bread")
  eq(page.form, nil, "form after one tap")
  shell:touch("stock:row:2")
  assert(page.form, "no order form after the second tap")
  eq(page.form.item.displayName, "Bread")
end)

test("Enter and o order the selected item", function()
  for _, press in ipairs({ function(s) s:key(keys.enter) end, function(s) s:char("o") end }) do
    local shell = remote()
    shell:touch("stock:row:1")
    press(shell)
    assert(shell:page().form, "no order form")
    eq(shell:page().form.item.displayName, "Stone")
  end
end)

test("a stock refresh between the two taps keeps the selection", function()
  local shell, ctx = remote()
  shell:touch("stock:row:2")
  ctx.data.stock = stock()
  shell:page():onData()
  shell:touch("stock:row:2")
  assert(shell:page().form, "no order form")
end)

print(("%d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
