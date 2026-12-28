-- services/tunnel_hold.lua
-- Tunnel hold: keeps a miner (apps/miner.lua) on one line of the world's block
-- grid, facing exactly north, east, south or west. Pure maths (no
-- peripherals), so test/miner_test.lua can drive a simulated miner with it.
--
-- Position comes from Propulsion: Simulated's ship.getState():
--   computerPosition  centre of this computer's block. It's bolted to the
--                     hull, so when it sits at n.5 sideways and the miner faces
--                     a grid direction, every block of the hull is on the
--                     grid. (The centre of mass isn't used: cargo moves it.)
--   heading           degrees, 0 = north (-Z), 90 = east (+X), clockwise
--   velocity          blocks/s, world axes

local Hold = {}
Hold.__index = Hold

Hold.DEFAULTS = {
  creep = 0.35,       -- share of the throttle used until it's lined up
  pickAngle = 5,      -- while turning in from further off, keep picking the nearest line
  settle = 2.5,       -- seconds it aims to take to get back onto the line
  maxAngle = 12,      -- most degrees it points off the tunnel to get there
  drillAngle = 4,     -- the same while the minerhead spins (less room to turn)
  gain = 4,           -- track rpm per degree of heading error
  trim = 0.4,         -- how fast it learns a steady pull to one side
  maxTrim = 20,       -- most rpm that correction may reach
  maxRpm = 48,        -- most rpm the hold may add to one track
  minSpeed = 0.05,    -- blocks/s: slower than this counts as standing still
  lineOk = 0.06,      -- blocks off the line that count as lined up
  angleOk = 1,        -- degrees off that count as lined up
  okFor = 1,          -- seconds it must stay lined up before the drill may start
  lostLine = 1.5,     -- blocks off: give up and hand back control
  lostAngle = 60,     -- degrees off: give up and hand back control
}

local atan2 = math.atan2 or math.atan   -- newer Lua: atan takes both
local NAMES = { [0] = "north", [90] = "east", [180] = "south", [270] = "west" }

local function wrap(d) return (d + 180) % 360 - 180 end
local function clamp(v, m) return math.max(-m, math.min(m, v)) end

-- Sideways position of p for travel direction dir (positive = to the right).
local function sideways(p, dir)
  if dir == 0 then return p.x elseif dir == 90 then return p.z
  elseif dir == 180 then return -p.x else return -p.z end
end

function Hold.new(cfg)
  local self = setmetatable({ cfg = {} }, Hold)
  for k, v in pairs(Hold.DEFAULTS) do self.cfg[k] = v end
  for k, v in pairs(type(cfg) == "table" and cfg or {}) do self.cfg[k] = v end
  return self
end

function Hold:release()
  self.dir, self.line, self.trimRpm, self.okTime, self.lined, self.lost = nil, nil, 0, 0, false, nil
end

-- Which way the tracks push, in degrees clockwise from the ship's own -Z:
-- 0, 90, 180 or 270. Depends on how the miner was built, so it's measured
-- while driving straight. nil if this sample can't tell.
function Hold.measureForward(state, fwd)
  local v = state.velocity
  if fwd == 0 or math.sqrt(v.x * v.x + v.z * v.z) < 0.3 then return nil end
  local course = math.deg(atan2(v.x, -v.z))
  if fwd < 0 then course = course + 180 end
  local off = (course - state.heading) % 360
  local quarter = math.floor(off / 90 + 0.5) * 90
  if math.abs(off - quarter) > 20 then return nil end   -- sliding or turning
  return quarter % 360
end

-- One step. fwd is the driver's throttle (-1..1), forward the measured
-- direction above. Returns rpm to add to the left track and take from the
-- right (positive = turn right), the share of the driver's throttle to use
-- (it creeps until it's lined up, which takes far fewer blocks), and an info
-- table:
--   dir, off (blocks right of the line), angle (degrees right of dir),
--   lined (lined up at some point since it locked on), lost
function Hold:step(state, fwd, forward, dt, drilling)
  local c, p = self.cfg, state.computerPosition
  local heading = (state.heading + forward) % 360
  if not self.dir then
    self:release()
    self.dir = math.floor(heading / 90 + 0.5) * 90 % 360
    self.line = math.floor(sideways(p, self.dir)) + 0.5
  end
  local angle = wrap(heading - self.dir)
  if not self.lined and math.abs(angle) > c.pickAngle then
    -- Still turning in: take whichever line is nearest by the time it's straight.
    self.line = math.floor(sideways(p, self.dir)) + 0.5
  end
  local off = sideways(p, self.dir) - self.line
  local info = { dir = NAMES[self.dir], off = off, angle = angle }

  if not self.lost and (math.abs(off) > c.lostLine or math.abs(angle) > c.lostAngle) then self.lost = true end
  if self.lost then
    info.lost, info.lined = true, false
    return 0, 1, info
  end

  if math.abs(off) <= c.lineOk and math.abs(angle) <= c.angleOk then
    self.okTime = self.okTime + dt
    if self.okTime >= c.okFor then self.lined = true end
  else
    self.okTime = 0
  end
  info.lined = self.lined

  local pace = (self.lined or drilling) and 1 or c.creep
  local v = state.velocity
  local speed = math.sqrt(v.x * v.x + v.z * v.z)
  -- Only steer while the driver is moving it.
  if fwd == 0 or speed < c.minSpeed then return 0, pace, info end

  -- Point far enough off the tunnel to be back on the line in about
  -- `settle` seconds. Reversing, the same angle moves it the other way.
  local want = math.deg(math.asin(clamp(off / (speed * c.settle), 1)))
  want = -clamp(want, drilling and c.drillAngle or c.maxAngle)
  if fwd < 0 then want = -want end
  local err = want - angle
  if math.abs(err) < 5 then
    self.trimRpm = clamp(self.trimRpm + err * c.trim * dt, c.maxTrim)
  end
  return clamp(err * c.gain + self.trimRpm, c.maxRpm), pace, info
end

return Hold
