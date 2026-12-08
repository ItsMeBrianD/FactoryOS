-- views/actions_view.lua
-- Monitor page listing saved actions, each with a Send button and the result
-- of its last run. Actions are added/edited from the computer's terminal
-- (press A) or by editing /factoryos/config/actions.cfg.
--
--   view:draw(screen)
--   view:touch(id) -> true if handled (caller should redraw)

local util = require("core.util")
local Craft = require("services.craft")

local ActionsView = {}
ActionsView.__index = ActionsView

-- Every action is a fixed 3-line block (title, what, status) so nothing
-- moves when a status appears or clears.
local ROW_H = 3
local ARROW = "\26"  -- CC font: right arrow

--- opts.actions: services.actions instance
function ActionsView.new(opts)
  return setmetatable({
    actions = opts.actions,
    title = opts.title or "FactoryOS",
    page = 1,
    pages = 1,
  }, ActionsView)
end

local function layout(s)
  local top, bottom = s:body()
  local perPage = math.max(1, math.floor((bottom - top + 1) / ROW_H))
  return { top = top, perPage = perPage }
end

function ActionsView:drawHeader(s, list)
  local t = s.theme
  s:header(self.title, "Actions")

  local auto = 0
  for _, act in ipairs(list) do
    if (act.every or 0) > 0 then auto = auto + 1 end
  end
  s:pair(2, {
    ("%d actions   %d automatic"):format(#list, auto),
    ("%d actions, %d auto"):format(#list, auto),
    ("%d, %d auto"):format(#list, auto),
  }, t.muted, { "edit: press A on the computer", "edit: A on computer" }, t.dim, nil, { keep = "left" })
end

local STATE_COLOUR = {
  sending = function(t) return colors.yellow end,
  done = function(t) return t.up end,
  failed = function(t) return t.down end,
  idle = function(t) return t.dim end,
}

function ActionsView:drawRow(s, act, y, alt)
  local t = s.theme
  local bg = alt and t.rowAltBg or t.bg
  local fg = alt and t.rowAltFg or t.fg
  s:fill(1, y, s.w, ROW_H, bg)

  local result = act.lastResult
  local state = result and result.state or "idle"
  local x = 2
  if state == "sending" then
    x = x + s:button("run:" .. act.id, x, y, "....", { bg = colors.yellow, fg = colors.black }) + 1
  else
    local verb = act.kind == "craft" and "Make" or "Send"
    x = x + s:button("run:" .. act.id, x, y, verb, { bg = t.accent, fg = colors.black }) + 1
  end
  -- Right side: "auto 60s  keep 64", shortened (or dropped) so the label
  -- keeps at least a few characters on narrow monitors.
  local parts = {}
  if (act.every or 0) > 0 then parts[#parts + 1] = ("auto %ds"):format(act.every) end
  if (act.keep or 0) > 0 then parts[#parts + 1] = "keep " .. util.formatCount(act.keep) end
  local right = table.concat(parts, "  ")
  local minLabel = math.min(#act.label, 8)
  if s.w - x - #right - 2 < minLabel then right = parts[1] or "" end
  if s.w - x - #right - 2 < minLabel then right = "" end
  local labelWidth = s.w - x - (right ~= "" and #right + 2 or 1)
  s:text(x, y, util.padRight(act.label, labelWidth), fg, bg)
  if right ~= "" then s:textRight(s.w - 1, y, right, t.muted, bg) end

  local what
  if act.kind == "craft" then
    what = ("%s %s %s"):format(Craft.summary(act), ARROW, act.address)
    if act.via and act.via ~= "requester" then what = what .. " [" .. act.via .. "]" end
  else
    what = ("%d %s %s %s"):format(act.count, util.prettyName(act.item), ARROW, act.address)
    if act.via and act.via ~= "ticker" then what = what .. " [" .. act.via .. "]" end
  end
  local avail = s.w - x   -- columns x .. w-1
  s:text(x, y + 1, util.truncate(what, avail), t.muted, bg)

  local status = result and result.text or "not run yet"
  s:text(x, y + 2, util.truncate(status, avail), STATE_COLOUR[state](t), bg)
end

function ActionsView:draw(s)
  local list = self.actions:list()
  self:drawHeader(s, list)

  if #list == 0 then
    local mid = math.floor(s.h / 2)
    s:centerLines(mid - 1, {
      { "No actions yet", "", "Press A on the main computer to add one,",
        "or edit /factoryos/config/actions.cfg" },
      { "No actions yet", "", "Press A on the main", "computer to add one" },
      { "No actions", "", "Press A on", "main to add" },
    }, { s.theme.fg })
    return
  end

  local lay = layout(s)
  self.pages = math.max(1, math.ceil(#list / lay.perPage))
  self.page = math.min(math.max(1, self.page), self.pages)
  local first = (self.page - 1) * lay.perPage
  for i = 1, lay.perPage do
    local act = list[first + i]
    if not act then break end
    self:drawRow(s, act, lay.top + (i - 1) * ROW_H, i % 2 == 0)
  end

  s:pager({ prev = "aprev", next = "anext", page = self.page, pages = self.pages })
end

function ActionsView:touch(id)
  if id == "aprev" then
    self.page = math.max(1, self.page - 1)
  elseif id == "anext" then
    self.page = math.min(self.pages, self.page + 1)
  else
    local actionId = id:match("^run:(.+)$")
    if not actionId then return false end
    self.actions:run(actionId)
  end
  return true
end

return ActionsView
