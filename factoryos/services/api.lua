-- services/api.lua
-- The main computer's network API: binds services to protocol ops so remote
-- computers (the pocket controller) can read and control the factory.
-- Ops and payloads are documented in core/protocol.lua.
--
-- New features add ops in their own module the same way:
--   server:handle("storage.history", function(args, ctx) ... end)

local api = {}

local function trim(s) return (tostring(s):gsub("^%s+", ""):gsub("%s+$", "")) end

--- Network-safe snapshot of the stock service.
-- args.sort: "count" | "name"; args.query: case-insensitive substring of the
-- display name or id; args.limit: max items.
function api.stockPayload(stock, args)
  args = args or {}
  local query = args.query and trim(args.query):lower() or ""
  local items = {}
  for _, item in ipairs(stock:sorted(args.sort or "count")) do
    if query == "" or item.displayName:lower():find(query, 1, true)
        or item.name:lower():find(query, 1, true) then
      items[#items + 1] = {
        key = item.key, name = item.name, displayName = item.displayName,
        count = item.count, delta = item.delta or 0,
      }
      if args.limit and #items >= args.limit then break end
    end
  end
  local kinds, total = stock:totals()
  return {
    items = items,
    kinds = kinds,
    total = total,
    updatedAt = stock.updatedAt,
    error = stock.error,
  }
end

--- deps.stock: services.stock; deps.actions: services.actions (optional)
function api.install(server, deps)
  local stock, actions = deps.stock, deps.actions

  if stock then
    server:topic("stock")
    server:handle("stock.list", function(args)
      return api.stockPayload(stock, args)
    end)
  end

  if actions then
    -- `actions` is services/actions.lua (Redstone Requester / stock ticker
    -- sends). Every call is guarded so a missing method just disables the op.
    local function has(m) return type(actions[m]) == "function" end

    if has("list") then
      server:handle("actions.list", function()
        local out = {}
        for _, a in ipairs(actions:list() or {}) do
          out[#out + 1] = api.actionInfo(a)
        end
        return { actions = out }
      end)
    end

    if has("run") then
      server:handle("actions.run", function(args)
        if type(args.id) ~= "string" then return nil, "missing action id" end
        local ok, message, sent = actions:run(args.id)
        if not ok then return nil, message or "failed" end
        return { message = message or "Done", sent = sent }
      end)
    end

    if has("addresses") then
      server:handle("actions.addresses", function()
        local default = has("defaultAddress") and actions:defaultAddress() or nil
        return { addresses = actions:addresses() or {}, default = default }
      end)
    end

    if has("requestNow") then
      server:handle("actions.request", function(args)
        if type(args.item) ~= "string" or type(args.address) ~= "string" then
          return nil, "need item and address"
        end
        local ok, message, sent = actions:requestNow(args.item, tonumber(args.count) or 1, args.address)
        if not ok then return nil, message or "failed" end
        return { message = message or "Sent", sent = sent }
      end)
    end

    -- One-off orders (the pocket's order form), tracked like actions.
    if has("order") then
      server:handle("orders.place", function(args)
        if type(args.item) ~= "string" then return nil, "missing item" end
        local count = math.floor(tonumber(args.count) or 0)
        if count < 1 then return nil, "count must be at least 1" end
        local address = type(args.address) == "string" and args.address or nil
        local ok, message, sent, id = actions:order(args.item, count, address)
        if not ok then return nil, message or "failed" end
        return { id = id, message = message, sent = sent, status = actions:statusOf(id) }
      end)
      server:handle("orders.status", function(args)
        local st = actions:statusOf(tostring(args.id))
        if not st then return nil, "unknown order" end
        return st
      end)
    end

    -- Live send status for controllers: every run/order that is sending or
    -- just finished, pushed on the "runs" topic whenever one changes.
    if has("runs") then
      server:topic("runs")
      server:handle("runs.list", function()
        return { runs = actions:runs() }
      end)
      if has("onChange") then
        local wasEmpty = true
        actions:onChange(function()
          local runs = actions:runs()
          if #runs == 0 and wasEmpty then return end   -- nothing new to say
          wasEmpty = #runs == 0
          server:publish("runs", { runs = runs })
        end)
      end
    end
  end

  server:topic("notice")
end

--- Status for a controller's Info tab, plus remote speaker control.
-- deps.devices(): { {label, text, ok}, ... }; deps.version(): string|nil;
-- deps.sound: services/sound.lua; deps.alerts: services/alerts.lua (optional)
function api.installSystem(server, deps)
  local sound, alerts = deps.sound, deps.alerts

  local function soundInfo()
    if not sound then return nil end
    return { speaker = sound.speaker and sound.speaker.name or nil,
             muted = sound:isMuted(), volume = sound.cfg.volume }
  end

  server:handle("system.info", function()
    local out = {
      version = deps.version and deps.version() or nil,
      id = os.getComputerID(),
      uptime = math.floor(os.clock()),
      devices = {},
      sound = soundInfo(),
      github = deps.github and deps.github:summary() or nil,   -- services/github.lua
    }
    for _, d in ipairs(deps.devices and deps.devices() or {}) do
      out.devices[#out.devices + 1] = { label = d.label, text = d.text, ok = d.ok }
    end
    if alerts then
      out.alerts = { total = #alerts:list(), low = #alerts:lowItems(), enabled = alerts:isEnabled() }
    end
    return out
  end)

  if alerts then
    -- Firing alerts first (longest-running first), then the quiet ones.
    server:handle("alerts.list", function()
      local now = os.epoch("utc")
      local items = {}
      for _, e in ipairs(alerts:list()) do
        items[#items + 1] = {
          item = e.item, label = e.label, count = e.count, threshold = e.threshold,
          low = e.low, lowSeconds = e.since and math.floor((now - e.since) / 1000) or nil,
        }
      end
      table.sort(items, function(a, b)
        if a.low ~= b.low then return a.low end
        if a.low then return a.lowSeconds > b.lowSeconds end
        return a.label < b.label
      end)
      return { items = items, enabled = alerts:isEnabled() }
    end)
  end

  if sound then
    server:handle("sound.mute", function(args)
      local muted = args.muted
      if muted == nil then muted = not sound:isMuted() end
      sound:setMuted(muted and true or false)
      return soundInfo()
    end)
    server:handle("sound.test", function()
      return { played = sound:play("test", true) }
    end)
  end
end

--- Machine health (services/health.lua): health.list op + "health" topic.
--- payload(): optional, builds the reply instead (main adds `gps` to it).
function api.installHealth(server, health, payload)
  server:topic("health")
  server:handle("health.list", function()
    return payload and payload() or health:payload()
  end)
end

--- Network-safe summary of one action from services/actions.lua.
function api.actionInfo(a)
  local util = require("core.util")
  local desc = a.description
  if not desc and a.kind == "craft" then
    desc = require("services.craft").summary(a) .. " -> " .. tostring(a.address or "?")
  elseif not desc and a.item then
    desc = ("%s x%s"):format(util.prettyName(a.item), tostring(a.count or "?"))
    if a.address then desc = desc .. " -> " .. tostring(a.address) end
  end
  local last, lastState = a.lastResult, nil
  if type(last) == "table" then
    lastState = last.state
    last = last.text or last.message
  end
  return {
    id = tostring(a.id),
    label = tostring(a.label or a.id),
    group = a.group or a.address or "Actions",
    description = desc,
    confirm = a.confirm and true or false,
    lastResult = last ~= nil and tostring(last) or nil,
    -- "sending" | "done" | "failed" | "idle" (services/actions.lua describe())
    lastState = lastState,
  }
end

--- Tell every subscribed controller something happened. `sound` names a cue
--- from services/sound.lua for controllers that have a speaker (optional).
local noticeListeners = {}

--- Call fn(level, text, cue) for every notice main sends (chat alerts,
--- services/chat.lua). Returns a function that removes the listener.
function api.onNotice(fn)
  noticeListeners[#noticeListeners + 1] = fn
  return function()
    for i, f in ipairs(noticeListeners) do
      if f == fn then table.remove(noticeListeners, i) return end
    end
  end
end

function api.notice(server, level, text, sound)
  level, text = level or "info", tostring(text)
  for _, fn in ipairs(noticeListeners) do pcall(fn, level, text, sound) end
  return server:publish("notice", { level = level, text = text, sound = sound })
end

return api
