-- adapters/speaker.lua
-- Thin wrapper over a CC:Tweaked speaker (the block, or a pocket computer's
-- speaker upgrade). Method names live in METHODS so an API change is a
-- one-line fix. Errors never escape: a broken speaker just stays quiet.
--
--   local spk = Speaker.new(peripheral.wrap("left"), "left")
--   spk:note("bell", 12, 1)          -- instrument, pitch 0-24, volume 0-3
--   spk:sound("minecraft:entity.experience_orb.pickup", 1)

local Speaker = {}
Speaker.__index = Speaker

local METHODS = {
  note = "playNote",    -- playNote(instrument, volume, pitch) -> bool
  sound = "playSound",  -- playSound(name, volume, pitch) -> bool
}

Speaker.MAX_VOLUME = 3
Speaker.MAX_PITCH = 24

local function clamp(n, lo, hi)
  n = tonumber(n) or lo
  return math.max(lo, math.min(hi, n))
end

function Speaker.new(p, name)
  return setmetatable({ p = p, name = name }, Speaker)
end

local function call(self, method, ...)
  local fn = self.p and self.p[METHODS[method]]
  if type(fn) ~= "function" then return false end
  local ok, played = pcall(fn, ...)
  return ok and played ~= false
end

--- Play a note block note. Returns true if the speaker accepted it.
function Speaker:note(instrument, pitch, volume)
  return call(self, "note", instrument,
    clamp(volume or 1, 0, Speaker.MAX_VOLUME), clamp(pitch or 12, 0, Speaker.MAX_PITCH))
end

--- Play any Minecraft sound by id. Returns true if the speaker accepted it.
function Speaker:sound(name, volume, pitch)
  return call(self, "sound", name, clamp(volume or 1, 0, Speaker.MAX_VOLUME), pitch or 1)
end

return Speaker
