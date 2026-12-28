-- services/chat.lua
-- Advanced Peripherals Chat Box: FactoryOS notices (low stock, machine
-- problems, buildings going offline, ...) go to game chat, and players can
-- ask main things from chat.
--
-- Started by addons/advancedperipherals.lua when a Chat Box is attached to
-- main (feature "ap.chat"). Settings: config/chat.cfg (see DEFAULTS).
--
-- Chat commands (prefix `chat.cfg` command, default "fos"). Start the message
-- with "$" ("$fos stock iron") and Advanced Peripherals hides it from chat;
-- "!fos ..." works too but everyone sees it. Answers go only to the asker.
--   fos help            the commands
--   fos stock <text>    counts of matching items (top 5)
--   fos low             items under their low-stock alert
--   fos status          machine health, buildings online, stock ticker
--
-- AP 1.21.1 API (docs.advanced-peripherals.de/0.7/peripherals/chat_box):
--   sendMessage(message[, prefix, brackets, bracketColor, range, utf8])
--   sendMessageToPlayer(message, username[, prefix, ...])
--   sendToastToPlayer(message, title, username[, prefix, ...])
--   event "chat": username, message, uuid, isHidden, messageUtf8
-- 0.8 (from its source) takes an options table instead and has no *ToPlayer:
--   sendMessage(message, { player, prefix, range })
--   sendToast({ player, title, message, prefix, range })
--   event "chat": uuid, username, message, isHidden, messageUtf8
-- Each send returns true, or nil + error (e.g. its cooldown), so messages go
-- out from a queue, one per second, and a failed one is retried once.

local Chat = {}
Chat.__index = Chat

Chat.DEFAULTS = {
  enabled = true,
  prefix = "FactoryOS",     -- shown in brackets before every message
  levels = { info = false, warn = true, error = true },   -- which notices go to chat
  player = false,           -- false = everyone; "Name" = only that player gets them
  toast = false,            -- with `player`: a toast pop-up instead of a chat line
  range = false,            -- false = no limit; blocks from the Chat Box
  commands = true,          -- answer "$fos ..." chat commands
  command = "fos",
  allow = {},               -- players allowed to use commands; empty = anyone
}

Chat.MAX_QUEUE = 20

--- env: { config, stock, health, nodes, alerts, onNotice(fn) -> remove }
--- (env.caps gives the Chat Box).
function Chat.new(env)
  local self = setmetatable({ env = env, queue = {}, sent = 0, lastError = nil }, Chat)
  self.cfg = env.config and env.config.load("chat", Chat.DEFAULTS) or Chat.DEFAULTS
  if env.onNotice then
    self.removeListener = env.onNotice(function(level, text) self:notice(level, text) end)
  end
  return self
end

function Chat:stop()
  if self.removeListener then self.removeListener() end
  self.removeListener = nil
end

function Chat:box()
  return self.env.caps:first("chat_box")
end

function Chat:save()
  if self.env.config then self.env.config.save("chat", self.cfg) end
end

--- Queue a message. to = player name or nil (everyone / cfg.player).
function Chat:send(text, to, title)
  if #self.queue >= Chat.MAX_QUEUE then table.remove(self.queue, 1) end
  self.queue[#self.queue + 1] = { text = tostring(text), to = to, title = title, tries = 0 }
end

--- A FactoryOS notice (api.notice). Sent when its level is switched on.
function Chat:notice(level, text)
  if not self.cfg.enabled then return end
  local levels = type(self.cfg.levels) == "table" and self.cfg.levels or Chat.DEFAULTS.levels
  if not levels[level] then return end
  local to = type(self.cfg.player) == "string" and self.cfg.player ~= "" and self.cfg.player or nil
  self:send(text, to, to and self.cfg.toast and self.cfg.prefix or nil)
end

--- Advanced Peripherals 0.8's Chat Box (options tables)?
local function newApi(box) return box.sendMessageToPlayer == nil end

--- Send one queued message (called every second).
function Chat:tick()
  local msg = self.queue[1]
  if not msg then return end
  local box = self:box()
  if not box then return end
  local prefix = self.cfg.prefix or "FactoryOS"
  local range = tonumber(self.cfg.range) or nil
  local ok, res, err
  if newApi(box) then
    local opts = { player = msg.to, prefix = prefix, range = range }
    if msg.to and msg.title and box.sendToast then
      opts.title, opts.message = msg.title, msg.text
      ok, res, err = pcall(box.sendToast, opts)
    else
      ok, res, err = pcall(box.sendMessage, msg.text, opts)
    end
  elseif msg.to and msg.title and box.sendToastToPlayer then
    ok, res, err = pcall(box.sendToastToPlayer, msg.text, msg.title, msg.to, prefix, nil, nil, range)
  elseif msg.to then
    ok, res, err = pcall(box.sendMessageToPlayer, msg.text, msg.to, prefix, nil, nil, range)
  else
    ok, res, err = pcall(box.sendMessage, msg.text, prefix, nil, nil, range)
  end
  if ok and res then
    table.remove(self.queue, 1)
    self.sent = self.sent + 1
    self.lastError = nil
  else
    self.lastError = tostring(ok and err or res)
    msg.tries = msg.tries + 1
    if msg.tries >= 2 then table.remove(self.queue, 1) end
  end
end

---------------------------------------------------------------------------
-- Commands
---------------------------------------------------------------------------

local function allowed(self, user)
  local allow = type(self.cfg.allow) == "table" and self.cfg.allow or {}
  if #allow == 0 then return true end
  for _, name in ipairs(allow) do
    if tostring(name):lower() == tostring(user):lower() then return true end
  end
  return false
end

local function fmt(n)
  n = tonumber(n) or 0
  if n >= 1e6 then return ("%.1fM"):format(n / 1e6) end
  if n >= 1e4 then return ("%.1fk"):format(n / 1e3) end
  return tostring(math.floor(n))
end

--- Answer lines for a command (exposed for tests). `args` = text after the command word.
function Chat:answer(args)
  local verb, rest = tostring(args or ""):match("^%s*(%S*)%s*(.-)%s*$")
  verb = (verb or ""):lower()
  local env = self.env
  if verb == "" or verb == "help" then
    local c = self.cfg.command
    return { ("$%s stock <name>, $%s low, $%s status"):format(c, c, c) }
  elseif verb == "stock" then
    if rest == "" then return { "Which item? $" .. self.cfg.command .. " stock iron" } end
    if not env.stock then return { "No stock here." } end
    local q, hits = rest:lower(), {}
    for _, item in ipairs(env.stock.items or {}) do
      if (item.displayName or ""):lower():find(q, 1, true) or (item.name or ""):lower():find(q, 1, true) then
        hits[#hits + 1] = item
      end
    end
    table.sort(hits, function(a, b) return a.count > b.count end)
    if #hits == 0 then return { ('No items match "%s".'):format(rest) } end
    local out = {}
    for i = 1, math.min(5, #hits) do out[i] = ("%s: %s"):format(hits[i].displayName, fmt(hits[i].count)) end
    if #hits > 5 then out[#out + 1] = ("... and %d more"):format(#hits - 5) end
    return out
  elseif verb == "low" then
    if not (env.alerts and env.alerts.list) then return { "No low-stock alerts set up." } end
    local ok, list = pcall(env.alerts.list, env.alerts, env.stock)
    local out = {}
    for _, a in ipairs(ok and type(list) == "table" and list or {}) do
      if a.low then out[#out + 1] = ("%s: %s / %s"):format(a.label or a.item, fmt(a.count), fmt(a.threshold)) end
    end
    if #out == 0 then return { "Nothing is low." } end
    return out
  elseif verb == "status" then
    local out = {}
    if env.health and env.health.summary then
      local ok, s = pcall(env.health.summary, env.health)
      if ok and s then
        out[#out + 1] = ("Machines: %d ok, %d warn, %d problem"):format(s.ok or 0, s.warn or 0, s.bad or 0)
      end
    end
    if env.nodes and env.nodes.counts then
      local ok, total, online = pcall(env.nodes.counts, env.nodes)
      if ok then out[#out + 1] = ("Buildings: %d/%d online"):format(online or 0, total or 0) end
    end
    if env.stock then
      out[#out + 1] = env.stock.error and ("Stock: " .. tostring(env.stock.error))
        or ("Stock: %d kinds"):format(#(env.stock.items or {}))
    end
    return out
  end
  return { ('Unknown command "%s". Try $%s help'):format(verb, self.cfg.command) }
end

--- CC "chat" event: username, message, uuid, isHidden.
function Chat:event(_, user, message, third)
  local box = self:box()
  if box and newApi(box) then user, message = message, third end   -- uuid comes first
  if not (self.cfg.enabled and self.cfg.commands) then return end
  local cmd = tostring(self.cfg.command or "fos"):lower()
  local text = tostring(message or "")
  local word, rest = text:match("^[%$!](%S+)%s*(.-)$")
  if not word or word:lower() ~= cmd then return end
  if not allowed(self, user) then
    self:send("You are not allowed to use FactoryOS commands.", user)
    return
  end
  for _, line in ipairs(self:answer(rest)) do self:send(line, user) end
end

--- For the menu: "12 sent, 0 queued" or the last error.
function Chat:statusText()
  if self.lastError then return "error: " .. self.lastError end
  return ("%d sent, %d queued"):format(self.sent, #self.queue)
end

return Chat
