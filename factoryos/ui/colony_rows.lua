-- ui/colony_rows.lua
-- Turns a colony.info payload (services/colony.lua) into rows for the
-- monitor's and the pocket's Colony page, so both say the same thing.
--
-- Row: { key, header = true|nil, left = "text", short = "shorter text"|nil,
--        right = "text", rightShort = "shorter"|nil, level = "ok"|"warn"|"bad"|"muted"|nil, detail = "status line" }

local util = require("core.util")

local rows = {}

local STATE_LEVEL = { ready = "ok", partly = "warn", missing = "bad", unknown = "muted" }

local function stockText(r)
  if r.state == "ready" then return "in stock" end
  if r.state == "partly" then return ("%s/%s"):format(util.formatCount(r.have), util.formatCount(r.count)) end
  if r.state == "missing" then return "missing" end
  return "?"
end

--- For narrow monitors (15 columns).
local SHORT = { ready = "ok", missing = "none" }

local function plural(n, word) return n .. " " .. word .. (n == 1 and "" or "s") end

--- "3 in stock, 1 partly, 2 missing" (zeroes left out).
function rows.requestSummary(c)
  local n = { ready = 0, partly = 0, missing = 0, unknown = 0 }
  for _, r in ipairs(c.requests or {}) do n[r.state] = (n[r.state] or 0) + 1 end
  local parts = {}
  for _, s in ipairs({ { "ready", "in stock" }, { "partly", "partly" }, { "missing", "missing" }, { "unknown", "?" } }) do
    if n[s[1]] > 0 then parts[#parts + 1] = n[s[1]] .. " " .. s[2] end
  end
  return table.concat(parts, ", "), n
end

local function orderText(o)
  local text = o.label
  if o.level and o.level > 0 then text = text .. " " .. o.level end
  if o.kind == "repair" or o.kind == "remove" then text = util.prettyName(o.kind) .. " " .. text end
  return text
end

local function addColony(out, c, n)
  local function add(row)
    row.key = n .. ":" .. (row.key or #out)
    out[#out + 1] = row
  end
  local function more(total, shown)
    if (total or 0) > shown then add({ left = ("... %d more"):format(total - shown), right = "", level = "muted" }) end
  end

  add({ key = "head", header = true, left = c.name or "Colony",
    right = c.stale and ("old: " .. util.formatAge(c.age or 0)) or "", level = c.stale and "warn" or nil })
  if c.raid or c.attack then
    add({ key = "danger", left = c.raid and "UNDER RAID" or "UNDER ATTACK", right = "", level = "bad" })
  end
  if c.error then add({ key = "error", left = c.error, right = "", level = "warn", detail = c.error }) end
  if not c.name then return end
  add({ key = "citizens", left = "Citizens", right = ("%s/%s"):format(c.citizens or "?", c.maxCitizens or "?") })
  if c.happiness then
    add({ key = "happy", left = "Happiness", right = ("%.1f/10"):format(c.happiness),
      level = c.happiness < 5 and "warn" or nil })
  end
  if (c.graves or 0) > 0 then add({ key = "graves", left = "Graves", right = tostring(c.graves), level = "warn" }) end

  add({ key = "rh", header = true, left = ("Requests (%d)"):format(c.requestTotal or #c.requests),
    right = (rows.requestSummary(c)) })
  if #c.requests == 0 then add({ key = "r0", left = "Nothing needed", right = "", level = "muted" }) end
  for i, r in ipairs(c.requests) do
    local detail = r.label .. (r.target and (" for " .. r.target) or "")
    if (r.choices or 0) > 1 then detail = detail .. (", any of %d items"):format(r.choices) end
    add({ key = "r" .. i, left = r.label .. (r.target and ("  " .. r.target) or ""), short = r.label,
      right = stockText(r), rightShort = SHORT[r.state], level = STATE_LEVEL[r.state], detail = detail })
  end
  more(c.requestTotal, #c.requests)

  add({ key = "oh", header = true, left = ("Building (%d)"):format(c.orderTotal or #c.orders), right = "" })
  if #c.orders == 0 then add({ key = "o0", left = "No work orders", right = "", level = "muted" }) end
  for i, o in ipairs(c.orders) do
    local text = orderText(o)
    local right, level = "waiting", "warn"
    if o.claimed then
      right, level = o.stage or "in progress", "ok"
      if (o.needTotal or 0) > 0 then right, level = "needs " .. plural(o.needTotal, "item"), "warn" end
    end
    add({ key = "o" .. i, left = text, right = right, level = level,
      detail = o.claimed and (text .. (o.stage and (": " .. o.stage) or "")) or (text .. ": no builder yet") })
    for j, need in ipairs(o.needs or {}) do
      add({ key = "o" .. i .. "n" .. j, left = "  " .. util.formatCount(need.count) .. "x " .. need.label,
        right = stockText(need), rightShort = SHORT[need.state], level = STATE_LEVEL[need.state],
        detail = ("%s for %s"):format(need.label, text) })
    end
    more(o.needTotal, #(o.needs or {}))
  end
  more(c.orderTotal, #c.orders)

  add({ key = "ph", header = true, left = ("Citizens in trouble (%d)"):format(c.problemTotal or #(c.problems or {})),
    right = "" })
  if #(c.problems or {}) == 0 then add({ key = "p0", left = "Everyone is fine", right = "", level = "ok" }) end
  for i, p in ipairs(c.problems or {}) do
    add({ key = "p" .. i, left = p.name .. (p.job and ("  " .. p.job) or ""), short = p.name, right = p.what,
      level = p.rank <= 3 and "bad" or "warn",
      detail = p.name .. (p.job and (" (" .. p.job .. ")") or "") .. ": " .. p.what })
  end
  more(c.problemTotal, #(c.problems or {}))
end

--- Rows for every colony in the payload.
function rows.build(info)
  local out = {}
  for i, c in ipairs(info and info.colonies or {}) do addColony(out, c, i) end
  return out
end

--- Colour for a row's level.
function rows.colour(theme, level)
  if level == "ok" then return theme.up end
  if level == "warn" then return colors.orange end
  if level == "bad" then return theme.down end
  if level == "muted" then return theme.muted end
  return theme.fg
end

return rows
