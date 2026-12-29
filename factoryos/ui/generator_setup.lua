-- ui/generator_setup.lua
-- Generator setup on a building computer's terminal (apps/node.lua, key G):
-- one page (ui/menu.lua) with every generator, its state now, and the rules
-- services/generators.lua switches them by.
--
--   +-------------------------------------------------+
--   | FactoryOS > Generators                  < Back  |
--   | Generators, started from the top                |
--   | Generator 1                            running  |  Enter: name, relay, mode
--   | Generator 2                            stopped  |
--   | Add a generator...                              |
--   | Switching                                       |
--   | Stressometer                      load 62% now  |
--   | Start another at                      80% load  |
--   | T:Test                                          |
--   +-------------------------------------------------+
--
--   Setup.run(gens, save)   gens: services/generators.lua; save() after each change

local Generators = require("services.generators")
local Menu = require("ui.menu")
local NumberField = require("ui.number_field")

local Setup = {}

Setup.TEST_SECONDS = 4
Setup.MODES = { "auto", "on", "off" }
Setup.MODE_TEXT = { auto = "automatic", on = "always on", off = "always off" }
local NEXT_MODE = { auto = "on", on = "off", off = "auto" }
local STATE_COLOUR = { running = "lime", stopped = "lightGray", ["no power"] = "orange", ["relay missing"] = "red" }

local function stateRow(gens, g)
  local state = gens:state(g)
  return state .. (g.mode ~= "auto" and " (" .. Setup.MODE_TEXT[g.mode] .. ")" or ""), colors[STATE_COLOUR[state]]
end

local function userOf(gens, relay)
  for _, g in ipairs(gens.cfg.list) do if g.relay == relay then return g end end
end

--- Switch a relay the other way for a moment, to see which generator it is.
local function test(gens, relay, name)
  local taken = gens:test(relay, function(run)
    term.setBackgroundColor(colors.black)
    term.clear()
    Menu.drawHeader("Test", true)
    local w = term.getSize()
    local text = { name .. (run and " runs" or " stops") .. " for " .. Setup.TEST_SECONDS .. " seconds.", "",
      "Watch which generator it is." }
    for i, line in ipairs(Menu.wrap(text, w - 4)) do Menu.put(3, 2 + i, line, colors.white, colors.black) end
    sleep(Setup.TEST_SECONDS)
  end)
  if not taken then
    Menu.message({ title = "Test", colour = colors.orange, text = relay .. " didn't answer. Is its modem on (red)?" })
  end
end

--- Pick a relay from what is there. `g`: the generator it's for, nil = a new one.
--- Calls use(relay) and goes back.
local function pickRelay(gens, g, use)
  local function rows()
    local out = {}
    for _, relay in ipairs(Generators.relays()) do
      local user = userOf(gens, relay)
      local mine = user and user == g
      out[#out + 1] = { text = relay, relay = relay,
        detail = mine and "in use here" or user and user.name or "free",
        detailColour = mine and colors.lime or user and colors.lightGray or colors.yellow,
        run = function()
          if user and not g then
            return Menu.message({ title = "Relay", text = relay .. " is " .. user.name .. " already." })
          end
          use(relay, user)
          return Menu.BACK
        end }
    end
    if #out == 0 then
      for _, line in ipairs(Menu.wrap({ "No Redstone Relay found.", "Put one next to each generator, its front against "
        .. "it and a wired modem on another side, and run networking cable to a wired modem on this computer. Right-click each modem on a relay: "
        .. "it turns red." }, (term.getSize()) - 3)) do out[#out + 1] = { text = line } end
    end
    return out
  end
  Menu.page({ title = g and g.name or "Add a generator", rows = rows, status = "T: see which generator it is",
    hints = { "Enter: use it", "" },
    buttons = { { label = "Test", key = "t", run = function(_, page)
      local row = page.rowList[page.sel or 0]
      if row and row.relay then
        local user = userOf(gens, row.relay)
        test(gens, row.relay, user and user.name or row.relay)
      end
    end } } })
end

local function freeName(list)
  local used = {}
  for _, g in ipairs(list) do used[g.name] = true end
  local n = 1
  while used["Generator " .. n] do n = n + 1 end
  return "Generator " .. n
end

--- One generator: name, relay, mode, place in the order.
local function edit(gens, g, save)
  local list = gens.cfg.list
  local function place() for i, other in ipairs(list) do if other == g then return i end end end
  Menu.page({ title = function() return g.name end, status = "Click or Enter: change it",
    rows = function()
      local state, colour = stateRow(gens, g)
      local rows = {
        { text = "Now", detail = state, detailColour = colour },
        { text = "Name", detail = g.name, run = function()
          local name = Menu.prompt({ title = g.name, label = "Name", default = g.name })
          if name then g.name = name save() end
        end },
        { text = "Relay", detail = g.relay, run = function()
          pickRelay(gens, g, function(relay, user)
            if relay == g.relay then return end
            if user then user.relay = g.relay else Generators.switch(g.relay, true) end   -- it changes places
            g.relay = relay
            save()
          end)
        end },
        { text = "Switching", detail = Setup.MODE_TEXT[g.mode], run = function()
          g.mode = NEXT_MODE[g.mode]
          save()
        end },
      }
      if place() > 1 then
        rows[#rows + 1] = { text = "Start it earlier (now number " .. place() .. ")", run = function()
          local i = place()
          list[i], list[i - 1] = list[i - 1], list[i]
          save()
        end }
      end
      rows[#rows + 1] = { text = "Remove", colour = colors.lightGray, run = function()
        Generators.switch(g.relay, true)
        table.remove(list, place())
        save()
        return Menu.BACK
      end }
      return rows
    end,
    buttons = { { label = "Test", key = "t", run = function() test(gens, g.relay, g.name) end } } })
end

local function pickGauge(gens, save)
  Menu.page({ title = "Stressometer", status = "Pick the generators' network", rows = function()
    local out = {}
    for _, gauge in ipairs(gens.gauges()) do
      if gauge.kind == "stress" then
        local r = gauge:read()
        out[#out + 1] = { text = gauge.name,
          detail = r and ("%d of %d SU"):format(r.stress, r.capacity) or "no reading",
          detailColour = gauge.name == gens.cfg.gauge and colors.lime or nil,
          run = function()
            gens.cfg.gauge = gauge.name
            save()
            return Menu.BACK
          end }
      end
    end
    if #out == 0 then
      for _, line in ipairs(Menu.wrap({ "No Stressometer found.", "Put one on the generators' shafts, with a wired "
        .. "modem on it, on the same cable as this computer." }, (term.getSize()) - 3)) do out[#out + 1] = { text = line } end
    end
    return out
  end })
end

function Setup.run(gens, save)
  local cfg = gens.cfg
  local function number(text, key, shown, opts)
    return { text = text, detail = shown:format(cfg[key]), run = function()
      opts.title, opts.label, opts.value = "Generators", text, cfg[key]
      local n = NumberField.ask(opts)
      if n then cfg[key] = n save() end
    end }
  end
  Menu.page({ title = "Generators", status = function() return gens.problem or "Click or Enter: change it" end,
    rows = function()
      local rows = { { heading = true, text = "Generators, started from the top" } }
      for _, g in ipairs(cfg.list) do
        local state, colour = stateRow(gens, g)
        rows[#rows + 1] = { text = g.name, detail = state, detailColour = colour, generator = g,
          run = function() edit(gens, g, save) end }
      end
      rows[#rows + 1] = { text = "Add a generator...", colour = colors.lightGray, run = function()
        pickRelay(gens, nil, function(relay)
          cfg.list[#cfg.list + 1] = { relay = relay, name = freeName(cfg.list), mode = "auto" }
          save()
        end)
      end }
      rows[#rows + 1] = { heading = true, text = "Switching" }
      local gauge, problem = gens:gauge()
      local r = gauge and gauge:read()
      rows[#rows + 1] = { text = "Stressometer",
        detail = problem or not r and "no reading" or r.capacity > 0
          and ("load %d%% now"):format(r.stress / r.capacity * 100 + 0.5) or "no rotation",
        detailColour = (problem or not r) and colors.red or colors.lime,
        run = function() pickGauge(gens, save) end }
      rows[#rows + 1] = number("Start another at", "startPercent", "%d%% load",
        { min = 20, max = 100, bigStep = 10, help = "of the capacity now" })
      rows[#rows + 1] = number("Stop one if the rest stay under", "stopPercent", "%d%% load",
        { min = 10, max = 95, bigStep = 10, help = "Keep it well under the start load" })
      rows[#rows + 1] = number("Wait before stopping", "stopSeconds", "%d s", { min = 5, max = 600, bigStep = 10 })
      rows[#rows + 1] = number("Always keep running", "keep", "%d",
        { min = 0, max = math.max(1, #cfg.list), help = "0: only if other power turns it" })
      return rows
    end,
    buttons = { { label = "Test", key = "t", run = function(_, page)
      local g = (page.rowList[page.sel or 0] or {}).generator
      if g then test(gens, g.relay, g.name) end
    end } } })
end

return Setup
