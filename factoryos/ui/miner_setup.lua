-- ui/miner_setup.lua
-- Setup on a miner's own terminal (apps/miner.lua): one page (ui/menu.lua)
-- with every part and every control, what each is bound to, and a test key.
--
--   +-------------------------------------------------+
--   | FactoryOS > Miner setup                 < Back  |
--   | Tracks and drill                                |
--   | Left track       ship_directional_gearshift_0   |  Enter: pick from what
--   | Drill            not set                        |  is there
--   | Controls                                        |
--   | Steer left                       channel 1  15  |  live value
--   | T:Test  R:Reverse  X:Unbind                     |
--   +-------------------------------------------------+
--
--   Setup.parts(cfg)       the page, starting at the parts
--   Setup.controls(cfg)    the same page, starting at the desk controls
--   Setup.drillSpeed(cfg)  only the drill speed
--
-- They change `cfg` (config/miner.cfg) and return true when there is
-- something to save. The caller stops the drive first (Drive:pause()).

local Controls = require("services.miner_controls")
local Motors = require("services.miner_motors")
local Menu = require("ui.menu")
local NumberField = require("ui.number_field")

local Setup = {}

Setup.TEST_RPM = 32
Setup.TEST_SECONDS = 2
local LIVE_SECONDS = 0.25   -- between redraws where control values show

Setup.CONTROLS = {
  { id = "left", text = "Steer left", needed = true },
  { id = "right", text = "Steer right", needed = true },
  { id = "forward", text = "Throttle forward", needed = true },
  { id = "back", text = "Throttle back" },
  { id = "drill", text = "Drill on", switch = true },
  { id = "hold", text = "Tunnel hold on", switch = true },
}

local TITLE = "Miner setup"

local function slotText(id)
  if id == "left" then return "Left track" elseif id == "right" then return "Right track" end
  return id == "drill" and "Drill" or "Drill " .. id:match("%d+")
end
local function isTrack(id) return id == "left" or id == "right" end

--- The drills there are, in order: { "drill", "drill2", ... }
local function drills(controllers)
  local out, id, n = {}, "drill", 1
  while controllers[id] do
    out[n] = id
    n = n + 1
    id = "drill" .. n
  end
  return out
end

local function busy(text)
  term.setBackgroundColor(colors.black)
  term.clear()
  Menu.drawHeader(TITLE, true)
  local w = term.getSize()
  for i, line in ipairs(Menu.wrap(text, w - 4)) do Menu.put(3, 2 + i, line, colors.white, colors.black) end
end

---------------------------------------------------------------------------
-- One visit to the setup page
---------------------------------------------------------------------------

local Session = {}
Session.__index = Session

local function new(cfg)
  return setmetatable({ cfg = cfg, changed = false,
    specs = {},       -- part name -> its spec, once probed
    touched = {},     -- part name -> { spec, before }: given back at the end when it isn't used
    parts = Motors.list(), buses = Controls.buses() }, Session)
end

--- The slot a part is bound to, or nil.
function Session:slotOf(name)
  for id, spec in pairs(self.cfg.controllers) do
    if Motors.block(spec) == name then return id end
  end
end

--- Everything in use at a stop, brakes on.
function Session:hold()
  for _, spec in pairs(self.cfg.controllers) do
    if Motors.block(spec) then Motors.new(spec, self.cfg.maxRpm):set(0) end
  end
end

--- Parts that were tried but aren't used go back to redstone or their own speed.
function Session:finish()
  for name, t in pairs(self.touched) do
    if not self:slotOf(name) then Motors.restore(t.spec, t.before) end
  end
end

function Session:touch(spec)
  local name = Motors.block(spec)
  if not self.touched[name] then self.touched[name] = { spec = spec, before = Motors.before(spec) } end
end

--- What a part is, or nil after showing what's wrong with it.
function Session:probe(part)
  if self.specs[part.name] then return self.specs[part.name] end
  busy("Checking " .. part.name .. "...")
  local spec = { name = part.name }
  if part.kind == Motors.GEARSHIFT then spec = { gearshift = part.name }
  elseif part.kind == Motors.CLUTCH then spec = { clutch = part.name }
  elseif part.kind == Motors.TRANSMISSION then spec = { transmission = part.name } end
  self:touch(spec)
  local found, problem = Motors.probe(part, self.cfg.controllers)
  if not found then
    if not self:slotOf(part.name) then
      Motors.restore(spec)
      self.touched[part.name] = nil
    end
    self:hold()
    Menu.message({ title = TITLE, text = problem, colour = colors.orange })
    return nil
  end
  self.specs[part.name], self.touched[part.name].spec = found, found
  self:hold()
  return found
end

--- Turn a part for a moment.
function Session:turn(spec, rpm)
  self:touch(spec)
  busy({ Motors.block(spec) .. " turns for " .. Setup.TEST_SECONDS .. " seconds.", "", "Watch what moves." })
  local motor = Motors.new(spec, self.cfg.maxRpm)
  local taken, failed = motor:set(rpm or Setup.TEST_RPM)
  -- Whatever ends the wait (Ctrl+T too), it must not keep turning.
  local ok, err = pcall(sleep, Setup.TEST_SECONDS)
  motor:forget()
  motor:set(0)
  if not ok then error(err, 0) end
  if not taken then
    Menu.message({ title = TITLE, text = failed .. " didn't answer. Is it still there?", colour = colors.orange })
  elseif not spec.name and motor.input == nil then
    Menu.message({ title = TITLE, text = "No rotation reaches it. Is the engine on?", colour = colors.orange })
  end
end

---------------------------------------------------------------------------
-- Tracks and drill
---------------------------------------------------------------------------

--- Turn it and ask which way it went. Sets spec.invert; false when cancelled.
function Session:askDirection(id, spec)
  spec.invert = false
  local answered = false
  self:turn(spec)
  local function answer(invert)
    return function()
      spec.invert, answered = invert, true
      return Menu.BACK
    end
  end
  Menu.page({ title = slotText(id), rows = {
    { heading = true, text = "Which way did it turn?" },
    { text = isTrack(id) and "The track pulled the miner forward" or "The right way", run = answer(false) },
    { text = isTrack(id) and "The track pulled the miner backward" or "The wrong way", run = answer(true) },
    { text = "I didn't see it: turn it again", run = function() self:turn(spec) end },
    { text = "Something else moved: pick another part", run = function() return Menu.BACK end },
  } })
  return answered
end

--- Drills without gaps: drill, drill2, ...
function Session:setSlots(slots)
  local out = { left = slots.left, right = slots.right }
  local ids = {}
  for id in pairs(slots) do if not isTrack(id) then ids[#ids + 1] = id end end
  table.sort(ids, function(a, b) return (tonumber(a:match("%d+")) or 1) < (tonumber(b:match("%d+")) or 1) end)
  for i, id in ipairs(ids) do out[i == 1 and "drill" or "drill" .. i] = slots[id] end
  local old = self.cfg.controllers
  if out.left ~= old.left or out.right ~= old.right then self.cfg.forward = false end   -- measured again
  self.cfg.controllers, self.changed = out, true
end

--- Bind a part to a slot. A part that's in use elsewhere changes places with
--- what was here, when that can do the job. True when it's done.
function Session:bind(id, part)
  local spec = self:probe(part)
  if not spec then return false end
  if isTrack(id) and not Motors.canDrive(spec) then
    Menu.message({ title = slotText(id), colour = colors.orange, text = "Can't set that track's speed. It needs a track "
      .. "from Bits 'n' Tracks CE 3.2.0 or newer, or a Rotation Speed Controller." })
    return false
  end
  local from = self:slotOf(part.name)
  local bound = {}
  for k, v in pairs(spec) do bound[k] = v end
  if from and from ~= id and isTrack(from) == isTrack(id) then
    bound.invert = self.cfg.controllers[from].invert   -- known already
  elseif not (spec.clutch or spec.transmission) and not self:askDirection(id, bound) then   -- (these can't reverse)
    return false
  end
  local slots = {}
  for k, v in pairs(self.cfg.controllers) do slots[k] = v end
  local here = slots[id]
  slots[id] = bound
  if from and from ~= id then
    slots[from] = here and (not isTrack(from) or Motors.canDrive(here)) and here or nil
  end
  self:setSlots(slots)
  return true
end

function Session:unbind(id)
  local spec = self.cfg.controllers[id]
  if not spec then return end
  self:touch(spec)
  local slots = {}
  for k, v in pairs(self.cfg.controllers) do if k ~= id then slots[k] = v end end
  self:setSlots(slots)
end

--- The parts there are, for one slot.
function Session:pickPart(id)
  self.parts = Motors.list()
  local current = Motors.block(self.cfg.controllers[id])
  local function rows()
    local out, first = {}, nil
    for _, part in ipairs(self.parts) do
      local usable = part.kind ~= Motors.INVERTED_CLUTCH
        and (not isTrack(id) or part.kind == Motors.GEARSHIFT or part.kind == Motors.CONTROLLER)
      if usable then
        local slot = self:slotOf(part.name)
        out[#out + 1] = { text = part.name, part = part,
          detail = slot == id and "in use here" or slot and slotText(slot) or "free",
          detailColour = slot == id and colors.lime or slot and colors.lightGray or colors.yellow,
          run = function() if self:bind(id, part) then return Menu.BACK end end }
        if part.name == current then first = #out end
      elseif not isTrack(id) then
        out[#out + 1] = { text = part.name, detail = "redstone only: use a Clutch", colour = colors.gray }
      end
    end
    if current then
      out[#out + 1] = { text = "Unbind", colour = colors.lightGray, run = function() self:unbind(id) return Menu.BACK end }
    end
    if #out == 0 then
      for _, line in ipairs(Menu.wrap({ isTrack(id) and "No Directional Gearshift or Rotation Speed Controller found."
        or "No Clutch, Analog Transmission, Directional Gearshift or Rotation Speed Controller found.",
        "Put an Avionics Controller against this computer." }, (term.getSize()) - 3)) do out[#out + 1] = { text = line } end
    end
    return out, first
  end
  local _, first = rows()
  Menu.page({ title = slotText(id), rows = function() return (rows()) end, selected = first,
    buttons = {
      { label = "Test", key = "t", run = function(_, page)
        local row = page.rowList[page.sel or 0]
        local spec = row and row.part and self:probe(row.part)
        if spec then self:turn(spec) end
      end },
      { label = "Look again", key = "l", run = function() self.parts = Motors.list() end },
    },
    status = "Up/Down, then T: turns it, keep clear", hints = { "Enter: use it", "" } })
end

---------------------------------------------------------------------------
-- Drill speed
---------------------------------------------------------------------------

function Session:drillSpeed()
  local cfg = self.cfg
  local spec = cfg.controllers.drill
  if not spec then
    return Menu.message({ title = "Drill speed", text = "There is no drill yet. Pick one first." })
  elseif spec.gearshift or spec.clutch then
    return Menu.message({ title = "Drill speed", text = "This drill only goes on and off, at the engine's speed. "
      .. "An Analog Transmission or a Rotation Speed Controller can change it." })
  elseif spec.name then
    local rpm = NumberField.ask({ title = "Drill speed", label = "Speed (rpm)", value = cfg.drillRpm, min = 1,
      max = cfg.maxRpm, bigStep = 16, help = "Faster takes more stress" })
    if rpm then cfg.drillRpm, self.changed = rpm, true end
    return
  end
  local motor = Motors.new(spec, cfg.maxRpm)
  local input = motor:top() and motor.input
  if not input then
    return Menu.message({ title = "Drill speed", text = "No rotation reaches the transmission. Is the engine on?" })
  end
  local speeds, rows, now = {}, {}, nil
  for _, v in pairs(Motors.speeds(spec, input)) do
    if v <= cfg.maxRpm + 0.01 then speeds[#speeds + 1] = v end
  end
  table.sort(speeds, function(a, b) return a > b end)
  for i, v in ipairs(speeds) do
    if not now and (v <= cfg.drillRpm + 0.01 or i == #speeds) then now = i end
    rows[i] = { text = ("%d rpm"):format(v + 0.5), detail = i == now and "now" or nil, detailColour = colors.lime,
      run = function()
        cfg.drillRpm, self.changed = math.ceil(v * 100 - 1e-6) / 100, true
        return Menu.BACK
      end }
  end
  Menu.page({ title = "Drill speed", rows = rows, selected = now,
    status = spec.cog and "Faster takes more stress" or "Faster: engine on the cogwheel" })
end

---------------------------------------------------------------------------
-- Controls
---------------------------------------------------------------------------

local function same(a, b) return a and b and a.bus == b.bus and a.channel == b.channel end

function Session:channelText(input)
  return ("Channel %d"):format(input.channel) .. (#self.buses > 1 and " of " .. input.bus or "")
end

--- The control a channel is bound to, or nil.
function Session:controlOf(input)
  for _, control in ipairs(Setup.CONTROLS) do
    if same(self.cfg.inputs[control.id], input) then return control end
  end
end

function Session:setInput(id, input)
  local inputs = {}
  for k, v in pairs(self.cfg.inputs) do inputs[k] = v end
  inputs[id] = input
  self.cfg.inputs, self.changed = inputs, true
end

--- Bind a channel to a control; one that's in use changes places.
function Session:bindChannel(control, bus, channel)
  local input = { bus = bus, channel = channel }
  local other, here = self:controlOf(input), self.cfg.inputs[control.id]
  if control.switch and Menu.confirm({ title = control.text, yes = "Yes, a button", no = "No, a switch",
    text = "Does it spring back when you let go? Then one press turns it on and the next one off." }) then
    input.toggle = true
  end
  self:setInput(control.id, input)
  if other and other ~= control then
    self:setInput(other.id, here and { bus = here.bus, channel = here.channel,
      toggle = other.switch and here.toggle or nil } or false)
  end
end

--- Channels that move are listed and selected; nobody has to know numbers.
function Session:pickChannel(control)
  self.buses = Controls.buses()
  if #self.buses == 0 then
    return Menu.message({ title = control.text, colour = colors.orange, text = "No Multi-Channel Cable Bus found. "
      .. "Put one against this computer and run a cable to it from each control." })
  end
  local rest = Controls.snapshot(self.buses)
  local list = {}      -- inputs to choose from
  local function add(input)
    for i, known in ipairs(list) do if same(known, input) then return i end end
    list[#list + 1] = { bus = input.bus, channel = input.channel }
    return #list
  end
  if self.cfg.inputs[control.id] then add(self.cfg.inputs[control.id]) end
  for _, c in ipairs(Setup.CONTROLS) do if self.cfg.inputs[c.id] then add(self.cfg.inputs[c.id]) end end
  local last

  local function rows(page)
    local now = Controls.snapshot(self.buses)
    local bus, channel = Controls.risen(rest, now)
    local moved = bus and { bus = bus, channel = channel }
    if moved and not same(moved, last) then
      page.sel = add(moved) + 1   -- (+ 1: the heading)
      if page.visible then page:reveal() end
    end
    last = moved
    for name, channels in pairs(now) do   -- a lever that was on when the page opened
      for c, v in pairs(channels) do
        if rest[name] and v < (rest[name][c] or 0) then rest[name][c] = v end
      end
    end
    local out = { { heading = true, text = "Move the control: its channel is selected" } }
    for _, input in ipairs(list) do
      local value = (now[input.bus] or {})[input.channel] or 0
      local user = self:controlOf(input)
      out[#out + 1] = { text = self:channelText(input) .. (value > 0 and "  on " .. value or ""),
        colour = value > 0 and colors.lime or nil,
        detail = user == control and "in use here" or user and user.text or "free",
        detailColour = user == control and colors.lime or user and colors.lightGray or colors.yellow,
        run = function()
          self:bindChannel(control, input.bus, input.channel)
          return Menu.BACK
        end }
    end
    for _, name in ipairs(self.buses) do
      out[#out + 1] = { text = "Type a channel number" .. (#self.buses > 1 and " of " .. name or "") .. "...",
        run = function()
          local n = NumberField.ask({ title = control.text, label = "Channel", value = 1, min = 1, max = 100 })
          if not n then return end
          self:bindChannel(control, name, n)
          return Menu.BACK
        end }
    end
    if self.cfg.inputs[control.id] then
      out[#out + 1] = { text = "Unbind", colour = colors.lightGray,
        run = function() self:setInput(control.id, false) return Menu.BACK end }
    end
    return out
  end
  Menu.page({ title = control.text, rows = rows, refresh = LIVE_SECONDS, status = "Enter: use this channel" })
end

---------------------------------------------------------------------------
-- The page
---------------------------------------------------------------------------

function Session:rows()
  local cfg, out = self.cfg, {}
  local function slot(id)
    local spec = cfg.controllers[id]
    local name = Motors.block(spec)
    local gone = name and not peripheral.isPresent(name)
    out[#out + 1] = { text = slotText(id), slot = id,
      detail = not name and "not set" or gone and name .. " is missing" or name .. (spec.invert and " (reversed)" or ""),
      detailColour = gone and colors.red or not name and colors.orange or colors.lime,
      run = function() self:pickPart(id) end }
  end
  out[1] = { heading = true, text = "Tracks and drill" }
  slot("left")
  slot("right")
  local ids = drills(cfg.controllers)
  for _, id in ipairs(ids) do slot(id) end
  if #ids == 0 then slot("drill")
  else
    out[#out + 1] = { text = "Add a drill head...", colour = colors.lightGray,
      run = function() self:pickPart("drill" .. #ids + 1) end }
    local spec = cfg.controllers.drill
    out[#out + 1] = { text = "Drill speed", run = function() self:drillSpeed() end,
      detail = (spec.clutch or spec.gearshift) and "the engine's" or ("%d rpm"):format(cfg.drillRpm + 0.5) }
  end

  self.controlsAt = #out + 2
  out[#out + 1] = { heading = true, text = "Controls on the desk" }
  local now = Controls.snapshot(self.buses)
  for _, control in ipairs(Setup.CONTROLS) do
    local input = cfg.inputs[control.id]
    local row = { text = control.text, control = control, run = function() self:pickChannel(control) end }
    if not input then
      row.detail = control.needed and "not set" or "not set (optional)"
      row.detailColour = control.needed and colors.orange or colors.lightGray
    elseif not now[input.bus] then
      row.detail, row.detailColour = "the cable bus is missing", colors.red
    else
      local value = now[input.bus][input.channel] or 0
      row.detail = (value > 0 and "ON " .. value .. "  " or "") .. self:channelText(input):lower()
        .. (input.toggle and ", button" or "")
      row.detailColour = value > 0 and colors.lime or colors.white
    end
    out[#out + 1] = row
  end
  return out
end

--- T on the page: turn the part, or say how to test a control.
function Session:test(row)
  if row.slot then
    local spec = self.cfg.controllers[row.slot]
    if not Motors.block(spec) then return self:pickPart(row.slot) end
    self:turn(spec, not isTrack(row.slot) and self.cfg.drillRpm or nil)
  elseif row.control then
    Menu.message({ title = row.control.text, text = "Move the control on the desk and watch its line in the list: "
      .. "it turns green and shows ON and a number from 1 to 15." })
  end
end

function Session:reverse(row)
  local spec = row.slot and self.cfg.controllers[row.slot]
  if not spec then return end
  if spec.clutch or spec.transmission then
    return Menu.message({ title = slotText(row.slot), text = "This part can't reverse. A borehead digs the same either way round." })
  end
  spec.invert, self.changed = not spec.invert, true
  if isTrack(row.slot) then self.cfg.forward = false end
end

function Session:run(atControls)
  self:rows()
  Menu.page({
    title = TITLE,
    rows = function() return self:rows() end,
    refresh = LIVE_SECONDS,
    selected = atControls and self.controlsAt or nil,
    buttons = function(page)
      local function on(method)
        return function() return self[method](self, page.rowList[page.sel or 0] or {}) end
      end
      return {
        { label = "Test", key = "t", run = on("test") },
        { label = "Reverse", key = "r", run = on("reverse") },
        { label = "Unbind", key = "x", run = on("clear") },
      }
    end,
    status = "Click or Enter: change it",
  })
end

function Session:clear(row)
  if row.slot then self:unbind(row.slot)
  elseif row.control and self.cfg.inputs[row.control.id] then self:setInput(row.control.id, false) end
end

--- Run fn(session); whatever ends it, no part keeps turning.
local function visit(cfg, fn)
  local session = new(cfg)
  local ok, err = pcall(fn, session)
  session:finish()
  if not ok then error(err, 0) end
  return session.changed
end

function Setup.parts(cfg) return visit(cfg, function(s) s:run(false) end) end
function Setup.controls(cfg) return visit(cfg, function(s) s:run(true) end) end
function Setup.drillSpeed(cfg) return visit(cfg, function(s) s:drillSpeed() end) end

return Setup
