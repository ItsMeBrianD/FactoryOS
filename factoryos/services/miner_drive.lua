-- services/miner_drive.lua
-- Drives a tracked miner (apps/miner.lua): turns the driver's controls
-- (services/miner_controls.lua) into speeds for the two track Rotation Speed
-- Controllers (skid steering) and the drill's, with tunnel hold
-- (services/tunnel_hold.lua). It needs nothing from main or the network.
--
-- A speed controller keeps its last speed when the computer stops, so every
-- way out of driving sets them to 0: setup(), stop() and any error.
--
--   local drive = Drive.new({ cfg = cfg, save = fn })
--   drive:loop()     -- its own coroutine: drives, and recovers from errors
--   drive:pause() / drive:resume()   -- stand still during setup screens
--   drive:stop()     -- everything to 0 (call it after the loop ended, too)
--   drive:status()   -- for the screens and main

local log = require("core.log")
local util = require("core.util")
local Controls = require("services.miner_controls")
local Hold = require("services.tunnel_hold")

local Drive = {}
Drive.__index = Drive

Drive.SPEED_TYPE = "Create_RotationSpeedController"
Drive.RETRY_SECONDS = 2
Drive.PARTS = { "left", "right", "drill" }

Drive.DEFAULTS = {
  inputs = {},          -- control -> cable bus channel (services/miner_controls.lua)
  controllers = {},     -- left / right / drill -> { name =, invert = }
  drive = 64,           -- track rpm at full throttle
  turn = 48,            -- track rpm added / taken away at full steering
  maxRpm = 256,
  drillRpm = 256,
  drillRamp = 64,       -- rpm per second while the drill spins up
  forward = false,      -- which way the tracks push (0/90/180/270), measured by driving
  hold = {},            -- tunnel hold settings, see Hold.DEFAULTS
}

local STEP_SECONDS = 0.1

--- opts.cfg: config/miner.cfg with Drive.DEFAULTS; opts.save() writes it
function Drive.new(opts)
  return setmetatable({
    cfg = opts.cfg, save = opts.save or function() end,
    parts = {}, ready = false, paused = false, error = nil,
    drillRpm = 0, votes = {}, info = nil, note = nil, waiting = false,
    hold = nil, idleSince = os.clock(),
  }, Drive)
end

--- Names of every speed controller the computer can reach.
function Drive.speedControllers()
  local out = {}
  for _, name in ipairs(peripheral.getNames()) do
    if peripheral.hasType(name, Drive.SPEED_TYPE) then out[#out + 1] = name end
  end
  table.sort(out)
  return out
end

--- Where the ship is and how it moves (Propulsion: Simulated), or nil.
function Drive.shipState()
  if type(ship) ~= "table" or type(ship.getState) ~= "function" then return nil end
  local ok, st = pcall(ship.getState)
  if ok and type(st) == "table" and type(st.computerPosition) == "table"
    and type(st.velocity) == "table" and st.heading then return st end
end

--- What still has to be set up, or nil when it can drive.
function Drive:missingSetup()
  local c = self.cfg.controllers
  if not (c.left and c.right) then return "tracks" end
  local i = self.cfg.inputs
  if not (i.left and i.right and i.forward) then return "controls" end
  return nil
end

---------------------------------------------------------------------------
-- Speeds
---------------------------------------------------------------------------

--- Set { left =, right =, drill = } in rpm; only changes are sent. Returns
--- the name of a controller that didn't take it, or nil.
function Drive:apply(targets)
  local jobs, failed = {}, nil
  for id, rpm in pairs(targets) do
    local part = self.parts[id]
    if part then
      local max = self.cfg.maxRpm
      local want = math.floor(math.max(-max, math.min(max, part.invert and -rpm or rpm)) + 0.5)
      if want ~= part.last then
        jobs[#jobs + 1] = function()
          -- (calling a peripheral that's gone returns nil, not an error)
          local ok, err = peripheral.isPresent(part.name), "not found"
          if ok then ok, err = pcall(peripheral.call, part.name, "setTargetSpeed", want) end
          part.last = ok and want or nil
          if not ok then
            failed = part.name
            log.warn("speed controller %s: %s", part.name, tostring(err))
          end
        end
      end
    end
  end
  if #jobs > 0 then parallel.waitForAll(util.unpack(jobs)) end
  return failed
end

--- Everything to 0, whatever was sent before.
function Drive:stop()
  for id, c in pairs(self.cfg.controllers) do
    if type(c) == "table" and c.name and not self.parts[id] then
      self.parts[id] = { name = c.name, invert = c.invert }
    end
  end
  for _, part in pairs(self.parts) do part.last = nil end
  self.drillRpm, self.info, self.note, self.waiting = 0, nil, nil, false
  if self.hold then self.hold:release() end
  return self:apply({ left = 0, right = 0, drill = 0 })
end

--- Read the configuration, find the parts and stop them. Errors say what is
--- missing.
function Drive:setup()
  self.ready, self.parts = false, {}
  local failed = self:stop()
  local missing = self:missingSetup()
  if missing then return end
  if failed then error("Speed controller " .. failed .. " is missing (T sets them up again)", 0) end
  self.controls = Controls.new(self.cfg.inputs)
  self.hold = Hold.new(self.cfg.hold)
  self.hold:release()
  self.votes = {}
  self.lastStep = nil
  self.ready = true
end

---------------------------------------------------------------------------
-- One step
---------------------------------------------------------------------------

--- Driving straight by hand shows which way the tracks push. Ten samples in
--- a row have to agree; the answer is kept in miner.cfg.
function Drive:learnForward(st, throttle)
  local f = Hold.measureForward(st, throttle)
  local votes = self.votes
  if not f or f ~= votes.f then
    self.votes = { f = f, n = f and 1 or 0 }
    return
  end
  votes.n = votes.n + 1
  if votes.n >= 10 then
    self.cfg.forward = f
    log.info("tracks push %d degrees from the ship's own north", f)
    self.save()
  end
end

--- Tunnel hold's part of a step. Returns rpm of steering, the share of the
--- throttle to use, and whether the drill may start.
function Drive:holdStep(throttle, steer, dt)
  local cfg, spinning = self.cfg, self.drillRpm > 0
  local st = Drive.shipState()
  if not st then
    self.note = "no position: is the miner assembled?"
    return 0, 1, spinning
  end
  if not cfg.forward then
    if steer == 0 then self:learnForward(st, throttle) end
    self.note = "drive straight a few blocks first"
    return 0, 1, spinning
  end
  if steer ~= 0 then
    self.hold:release()   -- takes the nearest line again once you let go
    self.note = "steering by hand"
    return 0, 1, spinning
  end
  local rpm, pace, info = self.hold:step(st, throttle, cfg.forward, dt, spinning)
  self.info = info
  if info.lost then self.note = "LOST THE LINE: steer, or switch it off and on" end
  return rpm, pace, spinning or info.lined
end

function Drive:step()
  local now = os.clock()
  local dt = math.min(1, now - (self.lastStep or now))
  self.lastStep = now
  local cfg = self.cfg
  local v, missing = self.controls:read()
  if missing then error("Can't read the cable bus " .. missing, 0) end
  local throttle = (v.forward or 0) - (v.back or 0)
  local steer = (v.right or 0) - (v.left or 0)
  local holding, drillOn = (v.hold or 0) > 0, (v.drill or 0) > 0

  self.info, self.note = nil, nil
  local rpm, pace, mayDrill = 0, 1, true
  if holding then
    rpm, pace, mayDrill = self:holdStep(throttle, steer, dt)
  else
    self.hold:release()
    if cfg.inputs.hold and not cfg.forward and throttle ~= 0 and steer == 0 then
      local st = Drive.shipState()
      if st then self:learnForward(st, throttle) end
    end
  end
  self.holding = holding
  self.waiting = drillOn and self.parts.drill ~= nil and not mayDrill

  if drillOn and mayDrill and self.parts.drill then
    self.drillRpm = math.min(cfg.drillRpm, self.drillRpm + cfg.drillRamp * dt)
  else
    self.drillRpm = 0
  end
  if throttle ~= 0 or steer ~= 0 or drillOn then self.idleSince = nil
  else self.idleSince = self.idleSince or now end
  -- A pause that began while this step was reading sets the speeds itself.
  if self.paused then return end
  local failed = self:apply({
    left = throttle * cfg.drive * pace + steer * cfg.turn + rpm,
    right = throttle * cfg.drive * pace - steer * cfg.turn - rpm,
    drill = self.drillRpm,
  })
  if failed then error("Lost speed controller " .. failed, 0) end
end

---------------------------------------------------------------------------
-- The loop
---------------------------------------------------------------------------

--- Returns once the miner has been told to stand still.
function Drive:pause()
  self.paused = true
  while not self.standing do sleep(0.05) end
end
function Drive:resume() self.paused, self.ready = false, false end   -- setup() runs again

--- Runs until the program ends. An error stops the miner; it tries again
--- after a moment, so a part that comes back works again by itself.
function Drive:loop()
  while true do
    local wait = STEP_SECONDS
    if self.paused then
      if not self.standing then
        self:stop()
        self.standing = true
      end
      self.idleSince = self.idleSince or os.clock()
    else
      self.standing = false
      local ok, err = pcall(function()
        if not self.ready then self:setup() end
        if self.ready then self:step() end
      end)
      if ok then
        self.error = nil
        if not self.ready then wait = Drive.RETRY_SECONDS end
      else
        err = tostring(err)
        if err:find("Terminated", 1, true) then error(err, 0) end
        if err ~= self.error then log.error("drive: %s", err) end
        self.ready, self.error, self.holding = false, err, false
        self.idleSince = self.idleSince or os.clock()
        self:stop()
        wait = Drive.RETRY_SECONDS
      end
    end
    sleep(wait)
  end
end

--- Hands off the controls and standing still for `seconds` (default 3)?
--- Updates only restart the computer then.
function Drive:idle(seconds)
  return self.idleSince ~= nil and os.clock() - self.idleSince >= (seconds or 3)
end

--- { state = "setup"|"error"|"stopped"|"driving"|"drilling", error, missing,
---   holding, hold = { dir, off, angle, lined, lost }|nil, note, waiting,
---   left, right, drill }   (left / right / drill in rpm)
function Drive:status()
  local missing = self:missingSetup()
  local function rpm(id)
    local p = self.parts[id]
    return p and p.last and (p.invert and -p.last or p.last) or 0
  end
  local left, right, drill = rpm("left"), rpm("right"), rpm("drill")
  local state = missing and "setup" or self.error and "error" or drill ~= 0 and "drilling"
    or (left ~= 0 or right ~= 0) and "driving" or "stopped"
  return { state = state, error = self.error, missing = missing, holding = self.holding or false,
    hold = self.info, note = self.note, waiting = self.waiting, left = left, right = right, drill = drill }
end

return Drive
