-- ui/scale.lua
-- Picks a monitor's text scale from its physical size: the largest scale at
-- which the monitor still shows at least `minW` x `minH` characters, else the
-- smallest scale (0.5). Big monitors get bigger, easier to read text; small
-- ones get as many characters as CC allows.
--
--   scale.apply(monitor, cfg.textScale, 50, 18)   -- "auto" or a fixed number
--
-- Setting a scale makes CC queue a monitor_resize event, and callers re-run
-- apply() on monitor_resize, so apply() only calls setTextScale when the
-- scale actually changes (the second pass picks the same scale and stops).

local scale = {}

scale.MIN, scale.MAX = 0.5, 5

-- Largest first; CC monitors take 0.5 .. 5 in steps of 0.5.
scale.STEPS = {}
for s = scale.MAX, scale.MIN, -0.5 do scale.STEPS[#scale.STEPS + 1] = s end

local function round(x) return math.floor(x + 0.5) end

-- CC:Tweaked's monitor maths: a monitor `blocks` long has blocks*64 - 20
-- usable pixels; a character is 6x9 pixels at scale 1.
local function chars(blocks, s, cell) return math.max(1, round((blocks * 64 - 20) / (cell * s))) end
local function blocks(n, s, cell) return math.max(1, round((n * cell * s + 20) / 64)) end

--- Characters (w, h) shown by a monitor `bw` x `bh` blocks at scale `s`.
function scale.charsFor(bw, bh, s)
  return chars(bw, s, 6), chars(bh, s, 9)
end

--- Monitor size in blocks from its character size at scale `s`.
function scale.blocksOf(w, h, s)
  return blocks(w, s, 6), blocks(h, s, 9)
end

--- Largest scale (<= maxScale) giving at least minW x minH characters on a
--- `bw` x `bh` monitor, or 0.5 when even that is too small.
--- Returns scale, w, h.
function scale.choose(bw, bh, minW, minH, maxScale)
  for _, s in ipairs(scale.STEPS) do
    if s <= (maxScale or scale.MAX) then
      local w, h = scale.charsFor(bw, bh, s)
      if w >= minW and h >= minH then return s, w, h end
    end
  end
  local w, h = scale.charsFor(bw, bh, scale.MIN)
  return scale.MIN, w, h
end

--- A fixed scale from a config value (number or numeric string, rounded to
--- 0.5), or nil for "auto" / false / anything else.
function scale.fixed(setting)
  local n = tonumber(setting)
  if not n then return nil end
  return math.max(scale.MIN, math.min(scale.MAX, round(n * 2) / 2))
end

-- Scale last set per monitor, for monitors without getTextScale().
local lastSet = setmetatable({}, { __mode = "k" })

local function currentScale(mon)
  if mon.getTextScale then
    local ok, s = pcall(mon.getTextScale)
    if ok and type(s) == "number" then return s end
  end
  return lastSet[mon] or 1   -- 1 = a new monitor's default
end

--- Set `mon`'s text scale from `setting` ("auto"/false = pick from the size,
--- a number = use it). opts.max caps the auto scale. Returns the scale used,
--- or nil when `mon` has no text scale (e.g. a terminal).
function scale.apply(mon, setting, minW, minH, opts)
  if not mon or not mon.setTextScale then return nil end
  local current = currentScale(mon)
  local want = scale.fixed(setting)
  if not want then
    local w, h = mon.getSize()
    local bw, bh = scale.blocksOf(w, h, current)
    want = scale.choose(bw, bh, minW or 1, minH or 1, opts and opts.max)
  end
  if want ~= current then
    mon.setTextScale(want)
    lastSet[mon] = want
  end
  return want
end

return scale
