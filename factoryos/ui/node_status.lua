-- ui/node_status.lua
-- A building node's monitor: building name, link to main, items in / out per
-- minute and an update notice, centred. Each line is a list of wordings
-- (longest first) so it fits from a 1x1 monitor up; the text scale is picked
-- with ui/scale.lua so that at least MIN_W x MIN_H characters show.
--
--   NodeStatus.draw(monitor, {
--     name = "Iron Works",
--     link = { "online, main #1 20ms", "online #1" }, linkColour = colors.lime,
--     flow = { inPerMin = 3, outPerMin = 1.5 },   -- nil when there's no Packager
--     generators = { running = 2, total = 4, problem = nil },   -- nil when there are none
--     fuel = Fuel.worst(...),                     -- the tank to worry about, or nil
--     restarting = "Updating FactoryOS (abc)",     -- or nil
--   })

local util = require("core.util")
local Fuel = require("services.fuel")

local NodeStatus = {}

-- Auto text scale: the largest scale still showing this many characters.
NodeStatus.MIN_W, NodeStatus.MIN_H = 18, 5

--- Items per minute: "0", "0.4", "12", "1.2k".
function NodeStatus.rate(n)
  n = tonumber(n) or 0
  if n > 0 and n < 10 then
    local s = ("%.1f"):format(n)
    return (s:gsub("%.0$", ""))
  end
  return util.formatCount(n)
end

--- The lines to show: { { wordings, colour } | false (spacer) }.
function NodeStatus.lines(state)
  local lines = {
    { { state.name or "?" }, colors.yellow },
    { state.link or { "?" }, state.linkColour or colors.white },
  }
  if state.flow then
    local i, o = NodeStatus.rate(state.flow.inPerMin), NodeStatus.rate(state.flow.outPerMin)
    lines[#lines + 1] = false
    lines[#lines + 1] = { {
      ("in %s/min  out %s/min"):format(i, o),
      ("in %s  out %s /min"):format(i, o),
      ("in %s out %s"):format(i, o),
    }, colors.white }
  end
  local gens = state.generators
  if gens then
    lines[#lines + 1] = { { ("%d of %d generators on"):format(gens.running, gens.total),
      ("generators %d/%d"):format(gens.running, gens.total) }, gens.problem and colors.red or colors.white }
  end
  if state.fuel then
    local st, words = state.fuel.state, {}
    for i, text in ipairs(Fuel.wordings(state.fuel)) do words[i] = "fuel " .. text end
    lines[#lines + 1] = { words, (st == "ok" or st == "reading") and colors.white
      or st == "low" and colors.orange or colors.red }
  end
  if state.restarting then
    lines[#lines + 1] = { { state.restarting, "Updating..." }, colors.orange }
  end
  return lines
end

function NodeStatus.draw(m, state)
  local w, h = m.getSize()
  m.setBackgroundColor(colors.black)
  m.clear()
  local lines = NodeStatus.lines(state)
  -- Short monitors lose the spacer first, then the last lines.
  if #lines > h then
    for i = #lines, 1, -1 do
      if lines[i] == false then table.remove(lines, i) end
    end
  end
  local top = math.max(1, math.floor((h - #lines) / 2) + 1)
  for i, line in ipairs(lines) do
    local y = top + i - 1
    if y > h then break end
    if line then
      local text = util.fit(line[1], w)
      m.setCursorPos(math.max(1, math.floor((w - #text) / 2) + 1), y)
      m.setTextColor(line[2])
      m.write(text)
    end
  end
end

return NodeStatus
