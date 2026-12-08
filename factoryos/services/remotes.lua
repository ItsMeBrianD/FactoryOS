-- services/remotes.lua
-- Main computer side of pocket remotes (apps/pocket.lua): which remotes
-- exist, what they're called, when they were last seen and what version
-- they run. Saved in config/remotes.cfg.
--
-- A remote is added when main installs it from its disk drive
-- (services/provision.lua calls installed(uid)); it then has no computer id
-- yet, because the drive can't tell main which pocket it was. The pocket's
-- first heartbeat carries the same uid (its /factoryos/REMOTE file), which
-- fills in the id. Pockets set up some other way join on their first
-- heartbeat. Main owns the label: renaming here relabels the pocket.
--
-- Ops:
--   remotes.heartbeat { uid?, label?, version?, uptime? }
--                -> { heartbeatSeconds, label }   every 30 s from each pocket
--   remotes.list -> { remotes = { summary, ... } }
-- A summary is { key, uid, id, label, online, version, installedAt,
-- lastSeen (epoch ms), ageSeconds }.
--
-- onEvent(kind, remote) for kind = "installed" | "joined" | "renamed".

local log = require("core.log")

local Remotes = {}
Remotes.__index = Remotes

Remotes.HEARTBEAT_SECONDS = 30
Remotes.OFFLINE_AFTER = 75   -- seconds without a heartbeat

local function nowMs() return os.epoch("utc") end

--- opts.config: core/config (optional, for persistence);
--- opts.now(): epoch ms (default os.epoch("utc")); opts.onEvent(kind, remote)
function Remotes.new(opts)
  opts = opts or {}
  local self = setmetatable({
    config = opts.config,
    now = opts.now or nowMs,
    onEvent = opts.onEvent,
    list_ = {},    -- remotes, in install order
  }, Remotes)
  if self.config then
    local saved = self.config.load("remotes", { remotes = {}, next = 1 })
    self.nextNumber = tonumber(saved.next) or 1
    for _, r in ipairs(saved.remotes or {}) do
      if type(r) == "table" and (r.uid or r.id) then
        self.list_[#self.list_ + 1] = {
          uid = r.uid, id = tonumber(r.id), label = tostring(r.label or "Remote"),
          installedAt = r.installedAt, lastSeen = r.lastSeen, version = r.version,
        }
      end
    end
  else
    self.nextNumber = 1
  end
  return self
end

function Remotes:save()
  if not self.config then return end
  local out = {}
  for i, r in ipairs(self.list_) do
    out[i] = { uid = r.uid, id = r.id, label = r.label, installedAt = r.installedAt,
               lastSeen = r.lastSeen, version = r.version }
  end
  self.config.save("remotes", { remotes = out, next = self.nextNumber })
end

function Remotes:emit(kind, r)
  log.info("remote %s (#%s): %s", r.label, tostring(r.id or "?"), kind)
  if self.onEvent then
    local ok, err = pcall(self.onEvent, kind, r)
    if not ok then log.warn("remotes: onEvent: %s", tostring(err)) end
  end
end

--- A fresh install token.
function Remotes.newUid()
  return ("%x%04x"):format(os.epoch("utc"), math.random(0, 0xffff))
end

--- The next free default label ("Remote 1", "Remote 2", ...).
function Remotes:nextLabel()
  while true do
    local label = "Remote " .. self.nextNumber
    local taken = false
    for _, r in ipairs(self.list_) do if r.label == label then taken = true end end
    if not taken then return label end
    self.nextNumber = self.nextNumber + 1
  end
end

function Remotes:findUid(uid)
  if not uid then return nil end
  for _, r in ipairs(self.list_) do if r.uid == uid then return r end end
end

function Remotes:findId(id)
  id = tonumber(id)
  if not id then return nil end
  for _, r in ipairs(self.list_) do if r.id == id then return r end end
end

--- Key used by the menu: "#<id>" once known, else "uid:<uid>".
function Remotes.keyOf(r) return r.id and ("#" .. r.id) or ("uid:" .. tostring(r.uid)) end

function Remotes:find(key)
  for _, r in ipairs(self.list_) do if Remotes.keyOf(r) == key then return r end end
end

--- Main just installed (or refreshed) the remote with token `uid`.
function Remotes:installed(uid, label, version)
  local r = self:findUid(uid)
  if r then
    r.version = version or r.version
    r.label = label or r.label
  else
    r = { uid = uid, label = label or self:nextLabel(), installedAt = self.now(), version = version }
    self.list_[#self.list_ + 1] = r
    if not label then self.nextNumber = self.nextNumber + 1 end
  end
  self:save()
  self:emit("installed", r)
  return r
end

--- A heartbeat from computer `id`. Returns the remote.
function Remotes:heartbeat(id, args)
  args = type(args) == "table" and args or {}
  local uid = type(args.uid) == "string" and args.uid ~= "" and args.uid or nil
  local r = self:findUid(uid)
  local byId = self:findId(id)
  if r and byId and byId ~= r then
    -- This pocket was reinstalled: keep the newer install, drop the old entry.
    self:remove(byId)
  end
  r = r or byId
  local joined = false
  if not r then
    local label = type(args.label) == "string" and args.label ~= "" and args.label or self:nextLabel()
    r = { uid = uid, label = label, installedAt = self.now() }
    if label == "Remote " .. self.nextNumber then self.nextNumber = self.nextNumber + 1 end
    self.list_[#self.list_ + 1] = r
    joined = true
  end
  local changed = joined or r.id ~= id or r.version ~= args.version or (uid and r.uid ~= uid)
  r.id = id
  r.uid = uid or r.uid
  r.version = args.version
  r.uptime = tonumber(args.uptime)
  local before = r.lastSeen
  r.lastSeen = self.now()
  -- lastSeen is saved at most once a minute (it's only for "last seen" after a restart).
  if changed or not before or r.lastSeen - before > 60000 or (self.savedAt or 0) + 60000 < r.lastSeen then
    self.savedAt = r.lastSeen
    self:save()
  end
  if joined then self:emit("joined", r) end
  return r
end

function Remotes:remove(r)
  for i, x in ipairs(self.list_) do
    if x == r then table.remove(self.list_, i); return true end
  end
  return false
end

--- Forget a remote (by key). It joins again if it sends a heartbeat.
function Remotes:forget(key)
  local r = self:find(key)
  if not r then return false end
  self:remove(r)
  self:save()
  log.info("remote %s forgotten", r.label)
  return true
end

--- Rename a remote (by key); the pocket picks the label up on its next heartbeat.
function Remotes:rename(key, label)
  local r = self:find(key)
  label = type(label) == "string" and label:match("^%s*(.-)%s*$") or ""
  if not r or label == "" then return false end
  r.label = label
  self:save()
  self:emit("renamed", r)
  return true
end

function Remotes:summary(r)
  local age = r.lastSeen and math.max(0, (self.now() - r.lastSeen) / 1000) or nil
  return {
    key = Remotes.keyOf(r), uid = r.uid, id = r.id, label = r.label, version = r.version,
    installedAt = r.installedAt, lastSeen = r.lastSeen, ageSeconds = age,
    online = age ~= nil and age <= Remotes.OFFLINE_AFTER,
  }
end

--- Summaries sorted by label.
function Remotes:list()
  local out = {}
  for _, r in ipairs(self.list_) do out[#out + 1] = self:summary(r) end
  table.sort(out, function(a, b) return a.label:lower() < b.label:lower() end)
  return out
end

--- total, online
function Remotes:counts()
  local total, online = 0, 0
  for _, s in ipairs(self:list()) do
    total = total + 1
    if s.online then online = online + 1 end
  end
  return total, online
end

function Remotes.install(server, remotes)
  server:handle("remotes.heartbeat", function(args, ctx)
    local r = remotes:heartbeat(ctx.sender, args)
    return { heartbeatSeconds = Remotes.HEARTBEAT_SECONDS, label = r.label }
  end)
  server:handle("remotes.list", function()
    return { remotes = remotes:list() }
  end)
end

return Remotes
