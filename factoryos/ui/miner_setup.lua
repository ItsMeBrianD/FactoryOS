-- ui/miner_setup.lua
-- Setup screens on a miner's own terminal (apps/miner.lua). They change `cfg`
-- (config/miner.cfg) and return true when there is something to save.
--
--   Setup.tracks(cfg)     finds what can turn the tracks (services/miner_motors.lua),
--                         spins each for a moment and asks what moved: left
--                         track, right track or drill (there can be more drills)
--   Setup.drill(cfg)      asks for the drill speed
--   Setup.controls(cfg)   asks for each control in turn and finds the cable bus
--                         channel that moved, so nobody has to type channels
--
-- The caller stops the drive first (Drive:pause()).

local Controls = require("services.miner_controls")
local Motors = require("services.miner_motors")

local Setup = {}

Setup.TEST_RPM = 32
Setup.TEST_SECONDS = 2

local function heading(text)
  term.setBackgroundColor(colors.black)
  term.clear()
  term.setCursorPos(1, 1)
  term.setTextColor(colors.cyan)
  print(text)
  term.setTextColor(colors.white)
end

local function say(colour, text)
  term.setTextColor(colour)
  print(text)
  term.setTextColor(colors.white)
end

local function finish(ok, text)
  print()
  say(ok and colors.lime or colors.orange, text)
  write("Press Enter. ")
  read()
  return ok
end

--- Ask until the answer starts with one of `letters`.
local function ask(question, letters)
  while true do
    write(question)
    local a = (read() or ""):lower():match("^%s*(%a)")
    if a and letters:find(a, 1, true) then return a end
  end
end

---------------------------------------------------------------------------
-- Tracks and drill
---------------------------------------------------------------------------

function Setup.tracks(cfg)
  heading("Tracks and drill")
  if #Motors.find(Motors.CONTROLLER) + #Motors.find(Motors.GEARSHIFT) + #Motors.find(Motors.CLUTCH)
    + #Motors.find(Motors.INVERTED_CLUTCH) + #Motors.find(Motors.TRANSMISSION) == 0 then
    return finish(false, "No Rotation Speed Controller, Directional Gearshift, Clutch or Analog Transmission found. "
      .. "Put an Avionics Controller against this computer.")
  end
  print("Start the engine and keep clear: the miner")
  print("moves and the drill turns. Each part turns for")
  print(("%d s: watch what moves, then answer."):format(Setup.TEST_SECONDS))
  write("Press Enter to start. ")
  read()
  print("Looking for parts...")
  local specs, problems = Motors.discover()
  for _, text in ipairs(problems) do say(colors.orange, text) end
  local found = {}
  local PART = { l = "left", r = "right", d = "drill" }
  local function turn(motor)
    motor:forget()
    motor:set(Setup.TEST_RPM)
    -- Whatever ends the wait (Ctrl+T too), it must not keep turning.
    local ok, err = pcall(sleep, Setup.TEST_SECONDS)
    motor:forget()
    motor:set(0)
    if not ok then error(err, 0) end
  end
  for i, spec in ipairs(specs) do
    local motor, before, answer = Motors.new(spec, cfg.maxRpm), Motors.before(spec), nil
    repeat
      print()
      print(("%d/%d %s turning..."):format(i, #specs, Motors.block(spec)))
      turn(motor)
      answer = ask("[l]eft [r]ight [d]rill [o]ther [a]gain? ", "lrdoa")
    until answer ~= "a"
    local part = PART[answer]
    if part == "drill" and found.drill then   -- one more: drill2, drill3, ...
      local n = 2
      while found["drill" .. n] do n = n + 1 end
      part = "drill" .. n
    end
    local track = part == "left" or part == "right"
    if track and not Motors.canDrive(spec) then
      say(colors.orange, "Can't set that track's speed. It needs a track from Bits 'n' Tracks CE 3.2.0 or newer, or a Rotation Speed Controller.")
    elseif part then
      local question = track and "Did that track pull forward? [y/n] "
        or "Did it turn the right way? [y/n] "
      if found[part] then say(colors.orange, "Replaces " .. Motors.block(found[part])) end
      -- These can't reverse, so there is nothing to ask.
      if not (spec.clutch or spec.transmission) then spec.invert = ask(question, "yn") == "n" end
      found[part] = spec
    else
      Motors.restore(spec, before)
    end
  end
  if not (found.left and found.right) then
    return finish(false, "A left and a right track are needed. Nothing was changed.")
  end
  cfg.controllers = found
  cfg.forward = false      -- may push the other way now: measured again
  return finish(true, found.drill and "Saved." or "Saved, without a drill.")
end

---------------------------------------------------------------------------
-- Drill speed
---------------------------------------------------------------------------

function Setup.drill(cfg)
  heading("Drill speed")
  local spec = cfg.controllers.drill
  if not spec then return finish(false, "There is no drill yet. T finds it.") end
  if spec.gearshift or spec.clutch then
    return finish(false, "This drill only goes on and off, at the engine's speed. An Analog Transmission or a Rotation Speed Controller can change it.")
  end
  if spec.transmission then
    local input = Motors.new(spec, cfg.maxRpm):top() or 0
    local list = {}
    for _, v in pairs(Motors.speeds(spec, input)) do
      if v <= cfg.maxRpm + 0.01 then list[#list + 1] = math.floor(v + 0.5) end
    end
    table.sort(list)
    print("The transmission can do these speeds (rpm):")
    say(colors.lightGray, table.concat(list, " "))
    if not spec.cog then print("For more than that, let the engine turn its cogwheel and put the drill on its shaft.") end
  end
  print("Faster digs faster, but takes more stress.")
  write(("Drill speed, 1 to %d [%d]: "):format(cfg.maxRpm, cfg.drillRpm))
  local rpm = tonumber(read())
  if not rpm then return finish(false, "Nothing was changed.") end
  cfg.drillRpm = math.max(1, math.min(cfg.maxRpm, math.floor(rpm + 0.5)))
  return finish(true, ("Saved: %d rpm."):format(cfg.drillRpm))
end

---------------------------------------------------------------------------
-- Controls
---------------------------------------------------------------------------

Setup.CONTROLS = {
  { id = "left", text = "Steer LEFT" },
  { id = "right", text = "Steer RIGHT" },
  { id = "forward", text = "Throttle FORWARD" },
  { id = "back", text = "Throttle BACK" },
  { id = "drill", text = "DRILL on", switch = true },
  { id = "hold", text = "TUNNEL HOLD on", switch = true },
}

--- Watch the buses until test(snapshot) is true. False after `seconds`, or
--- (without a time limit) when S is pressed.
local function watch(buses, seconds, test)
  local start = os.clock()
  while not seconds or os.clock() - start < seconds do
    if test(Controls.snapshot(buses)) then return true end
    local timer = os.startTimer(0.1)
    while true do
      local event, a = os.pullEvent()
      if event == "timer" and a == timer then break end
      if event == "char" and a:lower() == "s" and not seconds then
        os.cancelTimer(timer)
        return false
      end
    end
  end
  return false
end

function Setup.controls(cfg)
  heading("Controls")
  local buses = Controls.buses()
  if #buses == 0 then
    return finish(false, "No Multi-Channel Cable Bus found. Put one against this computer and run a cable to it from each control.")
  end
  print("Put every control in neutral, then press Enter.")
  read()
  local rest, found, used = Controls.snapshot(buses), {}, {}
  local function neutral(now) return Controls.risen(rest, now) == nil end
  local function moved(now) return not neutral(now) end

  for _, control in ipairs(Setup.CONTROLS) do
    local input
    repeat
      print()
      print(control.text .. " and keep it there (S = skip)")
      if not watch(buses, nil, moved) then
        say(colors.lightGray, "  skipped")
        break
      end
      sleep(0.5)   -- let an analog control get to its end
      local bus, channel = Controls.risen(rest, Controls.snapshot(buses))
      local id = bus and (bus .. "#" .. channel)
      if not id then
        say(colors.orange, "  It went back too soon. Again:")
      elseif used[id] then
        say(colors.orange, ("  Same channel as %s. Check the cable. Again:"):format(used[id]))
      else
        used[id] = control.id
        input = { bus = bus, channel = channel }
        say(colors.lime, ("  Channel %d. Now let go."):format(channel))
      end
      -- A switch stays on by itself; a button drops back and becomes a toggle.
      if input and control.switch then
        if watch(buses, 2, neutral) then
          input.toggle = true
          print("  A button: once for on, again for off.")
        else
          print("  A switch. Turn it off again.")
        end
      end
      if not watch(buses, 0.3, neutral) then
        print("  Waiting for neutral...")
        while not watch(buses, 5, neutral) do end
      end
    until input
    found[control.id] = input or false
  end
  if not (found.left and found.right and found.forward) then
    return finish(false, "Left, right and forward are needed. Nothing was changed.")
  end
  cfg.inputs = found
  return finish(true, "Saved.")
end

return Setup
