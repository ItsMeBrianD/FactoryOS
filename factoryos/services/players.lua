-- services/players.lua
-- Advanced Peripherals Player Detector: who is online, and who is near the
-- factory (within `range` blocks of the detector). Shown on the monitor's
-- "World" page and the pocket's World page (world.info op); players joining
-- or leaving the server can pop up as notices.
--
-- Started by addons/advancedperipherals.lua when a Player Detector is
-- attached to main (feature "ap.players"). Settings: config/players.cfg.
--
-- AP 1.21.1 API (docs.advanced-peripherals.de/0.7/peripherals/player_detector):
--   getOnlinePlayers() -> { "name", ... }
--   getPlayersInRange(range) -> { "name", ... }
-- Joins and leaves are found by comparing the online list between polls,
-- so this does not depend on the playerJoin / playerLeave event names.

local Players = {}
Players.__index = Players

Players.DEFAULTS = {
  range = 32,           -- "near the factory" = this many blocks from the detector
  pollSeconds = 2,
  announce = true,      -- notice when someone joins or leaves the server
}

--- env: { config, notice(level, text, cue) } (+ env.caps)
function Players.new(env)
  local self = setmetatable({ env = env, online = {}, nearby = {}, at = nil, error = nil, wait = 0 }, Players)
  self.cfg = env.config and env.config.load("players", Players.DEFAULTS) or Players.DEFAULTS
  self:poll(true)
  return self
end

local function sorted(list)
  local out = {}
  for _, v in ipairs(type(list) == "table" and list or {}) do out[#out + 1] = tostring(v) end
  table.sort(out, function(a, b) return a:lower() < b:lower() end)
  return out
end

local function set(list)
  local s = {}
  for _, v in ipairs(list) do s[v] = true end
  return s
end

--- Read the detector. `quiet` = no join / leave notices (first read).
function Players:poll(quiet)
  local det = self.env.caps:first("player_detector")
  if not det then self.error = "no Player Detector"; return false end
  local ok, online = pcall(det.getOnlinePlayers)
  if not ok or type(online) ~= "table" then self.error = tostring(online); return false end
  local okNear, near = pcall(det.getPlayersInRange, tonumber(self.cfg.range) or 32)
  online = sorted(online)
  local before = set(self.online)
  local now = set(online)
  if not quiet and self.at and self.cfg.announce and self.env.notice then
    for _, name in ipairs(online) do
      if not before[name] then self.env.notice("info", name .. " joined the game") end
    end
    for _, name in ipairs(self.online) do
      if not now[name] then self.env.notice("info", name .. " left the game") end
    end
  end
  self.online = online
  self.nearby = okNear and sorted(near) or {}
  self.at, self.error = os.clock(), nil
  return true
end

function Players:tick()
  self.wait = self.wait - 1
  if self.wait > 0 then return end
  self.wait = tonumber(self.cfg.pollSeconds) or 2
  self:poll()
end

--- { online = {...}, nearby = {...}, range, error }
function Players:snapshot()
  return { online = self.online, nearby = self.nearby, range = tonumber(self.cfg.range) or 32, error = self.error }
end

return Players
