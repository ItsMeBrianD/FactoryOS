-- views/miners_view.lua
-- Monitor page "Miners": what each miner (services/miners.lua) is doing. One
-- miner per screen; the pager steps through them. Read-only.
--
--   MinersView.new({ miners = services/miners.lua })

local util = require("core.util")
local Miners = require("services.miners")

local MinersView = {}
MinersView.__index = MinersView

function MinersView.new(opts)
  return setmetatable({ miners = opts.miners, page = 1 }, MinersView)
end

local function percent(v) return ("%d%%"):format(math.floor(v * 100 + 0.5)) end

--- Rows for one miner: { { left, right, colour }, ... } (exposed for tests).
function MinersView.rows(m, t)
  local rows = {}
  local function add(left, right, colour) rows[#rows + 1] = { left, right, colour } end
  local busy = m.state == "driving" or m.state == "drilling" or m.state == "mining" or m.state == "unloading"
  add("State", Miners.stateText(m), not m.online and t.down or m.state == "error" and t.down
    or m.state == "setup" and colors.orange or busy and t.up or t.fg)
  if not m.online and m.ageSeconds then add("Last seen", util.formatAge(m.ageSeconds) .. " ago") end
  if m.online then
    for _, w in ipairs(m.warnings or {}) do
      add("!", tostring(w.text), w.level == "bad" and t.down or colors.orange)
    end
    local on = Miners.lineText(m)
    if on then
      add({ "Tunnel hold", "Hold" }, { on, ("%.2f off"):format(math.abs(m.hold.off)) },
        m.hold.lined and t.up or colors.orange)
    elseif m.holding then
      add({ "Tunnel hold", "Hold" }, m.note or "on", colors.orange)
    end
    if m.waiting then add("Drill", { "waits until it is lined up", "waits" }, colors.orange)
    elseif m.drill > 0 then add("Drill", ("%d rpm"):format(m.drill)) end
    if m.speed then add("Speed", { ("%.1f blocks/s"):format(m.speed), ("%.1f b/s"):format(m.speed) }) end
    if m.vein then
      add("Ore mined", util.formatCount(m.vein.mined))
      add({ "Ore in sight", "In sight" }, util.formatCount(m.vein.left))
      if m.vein.depot and m.vein.depot.size > 0 then
        add("Depot", ("%d/%d"):format(m.vein.depot.used, m.vein.depot.size))
      end
      if m.vein.fuel then add("Fuel", util.formatCount(m.vein.fuel), m.vein.fuel < 100 and colors.orange or nil) end
    end
    if m.cargo and (m.cargo.size or 0) > 0 then
      add("Cargo", { ("%s (%d/%d)"):format(percent(m.cargo.used / m.cargo.size), m.cargo.used, m.cargo.size),
        percent(m.cargo.used / m.cargo.size) })
    end
    for _, f in ipairs(m.fluids or {}) do add(tostring(f.name), util.formatCount(f.amount) .. " mB") end
    if m.energy then add("Energy", percent(m.energy)) end
    if m.stress then add("Stress", percent(m.stress)) end
    if m.tracks then
      add({ "Wheels on the ground", "Wheels" }, ("%d/%d"):format(m.tracks.down, m.tracks.total))
    end
  end
  if m.pos then add("Position", ("%d %d %d"):format(m.pos.x, m.pos.y, m.pos.z)) end
  return rows
end

function MinersView:draw(s)
  local t = s.theme
  s:header("FactoryOS", "Miners")
  local list = self.miners:list()
  self.page = math.max(1, math.min(self.page, #list))
  local top, bottom = s:body()
  local m = list[self.page]
  if not m then
    s:centerLines(top + 1, { { "No miners yet.", "Boot a miner's computer with an", "installer disk and pick Miner." },
      { "No miners" } }, t.muted)
    return
  end
  s:text(2, top, util.truncate(m.name, s.w - 2), t.accent)
  for i, r in ipairs(MinersView.rows(m, t)) do
    local y = top + i
    if y > bottom then break end
    s:pair(y, r[1], t.muted, r[2], r[3] or t.fg, nil, { keep = "right" })
  end
  s:pager({ prev = "miner:prev", next = "miner:next", page = self.page, pages = #list, hideSingle = true })
end

function MinersView:touch(id)
  if id == "miner:prev" then self.page = self.page - 1
  elseif id == "miner:next" then self.page = self.page + 1
  else return false end
  return true
end

return MinersView
