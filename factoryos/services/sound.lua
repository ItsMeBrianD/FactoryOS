-- services/sound.lua
-- Named sound cues played on whatever speaker is attached. Callers say what
-- happened (`sound:play("lowStock")`); this module decides whether and how
-- it sounds. With no speaker attached every call is a quiet no-op.
--
-- Settings: /factoryos/config/sound.cfg (same shape on every computer)
--   enabled         false = mute everything
--   speaker         peripheral name to force, or false = auto-detect
--   volume          0-3
--   cooldownSeconds the same cue won't replay faster than this
--   autoActions     also play action cues for automatic (`every`) runs
--                   (machine health cues: machineAlarm = a line stalled or is
--                   overstressed, machineWarn = high stress, machineOk = running again)
--   cues            per cue: true = default tune, false = off,
--                   a list of notes { {instrument, pitch, delaySeconds}, ... },
--                   or a Minecraft sound id string ("minecraft:block.bell.use")

local Sound = {}
Sound.__index = Sound

-- Default tunes: { instrument, pitch (0-24), delay from start in seconds }
Sound.TUNES = {
  lowStock   = { { "bell", 18, 0 }, { "bell", 13, 0.2 }, { "bell", 18, 0.45 }, { "bell", 13, 0.65 } },
  restocked  = { { "chime", 12, 0 }, { "chime", 16, 0.12 }, { "chime", 19, 0.24 } },
  actionStart    = { { "hat", 14, 0 }, { "hat", 19, 0.07 } },
  actionProgress = { { "bit", 17, 0 } },
  actionOk   = { { "pling", 12, 0 }, { "pling", 19, 0.1 } },
  actionFail = { { "bass", 10, 0 }, { "bass", 4, 0.15 } },
  notice     = { { "harp", 15, 0 } },
  machineAlarm = { { "didgeridoo", 6, 0 }, { "bell", 20, 0.25 }, { "didgeridoo", 6, 0.5 }, { "bell", 20, 0.75 } },
  machineWarn  = { { "xylophone", 14, 0 }, { "xylophone", 14, 0.15 } },
  machineOk    = { { "chime", 14, 0 }, { "chime", 21, 0.15 } },
  test       = { { "harp", 12, 0 }, { "harp", 16, 0.15 }, { "harp", 19, 0.3 }, { "harp", 24, 0.45 } },
}

function Sound.defaults()
  return {
    enabled = true,
    speaker = false,
    volume = 1,
    cooldownSeconds = 2,
    autoActions = false,
    cues = {
      lowStock = true,
      restocked = true,
      actionStart = true,
      actionProgress = true,
      actionOk = true,
      actionFail = true,
      notice = true,
      machineAlarm = true,
      machineWarn = true,
      machineOk = true,
    },
  }
end

--- opts.cfg: settings table (see top); opts.after(seconds, fn): scheduler
--- (App:after); opts.save(): persists cfg (used by setMuted)
function Sound.new(opts)
  return setmetatable({
    cfg = opts.cfg or Sound.defaults(),
    after = opts.after or function() end,
    save = opts.save or function() end,
    speaker = nil,     -- adapters/speaker.lua instance
    lastPlayed = {},   -- cue -> os.clock()
  }, Sound)
end

function Sound:setSpeaker(adapter) self.speaker = adapter end
function Sound:available() return self.speaker ~= nil end
function Sound:isMuted() return self.cfg.enabled == false end

function Sound:setMuted(muted)
  self.cfg.enabled = not muted
  self.save()
end

--- What cue `name` should play: a list of notes, a sound id, or nil (off).
function Sound:tuneFor(name)
  local setting = self.cfg.cues and self.cfg.cues[name]
  if setting == false then return nil end
  if type(setting) == "table" or type(setting) == "string" then return setting end
  return Sound.TUNES[name]
end

--- Play a cue. `force` skips the mute and cooldown checks (speaker tests).
--- Returns true if something was sent to the speaker.
function Sound:play(name, force)
  local speaker = self.speaker
  if not speaker then return false end
  if not force and self:isMuted() then return false end
  local tune = self:tuneFor(name)
  if not tune then return false end

  local now = os.clock()
  local last = self.lastPlayed[name]
  if not force and last and now - last < (tonumber(self.cfg.cooldownSeconds) or 0) then
    return false
  end
  self.lastPlayed[name] = now

  local volume = tonumber(self.cfg.volume) or 1
  if type(tune) == "string" then return speaker:sound(tune, volume) end

  for _, n in ipairs(tune) do
    local instrument, pitch, delay = n[1], n[2], tonumber(n[3]) or 0
    if delay <= 0 then
      speaker:note(instrument, pitch, volume)
    else
      self.after(delay, function() speaker:note(instrument, pitch, volume) end)
    end
  end
  return true
end

return Sound
