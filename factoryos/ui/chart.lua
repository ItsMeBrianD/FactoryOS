-- ui/chart.lua
-- Filled area chart drawn with CC's 2x3 "teletext" characters (chars 128-159),
-- so each text cell holds 6 pixels.
--
--   chart.draw(screen, x, y, w, h, {
--     times = {...}, values = {...},     -- oldest first
--     from = t0, to = t1, step = 60,     -- time window and sample spacing
--     colour = colors.cyan,
--     fromZero = true,                   -- value axis starts at 0 (else auto-fit)
--   })
-- Returns min, max of the plotted range (for axis labels).

local chart = {}

local HEX = "0123456789abcdef"
local function blitChar(colour)
  local i = 0
  while colour > 1 do colour = colour / 2; i = i + 1 end
  return HEX:sub(i + 1, i + 1)
end

--- Value at pixel time `t`: the latest sample at or before t, if it is recent
-- enough (otherwise it's a gap, e.g. the computer was unloaded).
local function sampler(times, values, step)
  local idx = 1
  return function(t)
    while idx < #times and times[idx + 1] <= t do idx = idx + 1 end
    local st = times[idx]
    if not st or st > t or t - st > step * 2.5 then return nil end
    return values[idx]
  end
end

function chart.range(values, fromZero)
  local lo, hi
  for _, v in ipairs(values) do
    if not lo or v < lo then lo = v end
    if not hi or v > hi then hi = v end
  end
  if not lo then return 0, 1 end
  if fromZero then
    return 0, math.max(1, hi * 1.05)
  end
  if hi == lo then
    -- Flat line: put it mid-chart.
    local pad = math.max(1, math.abs(hi) * 0.1)
    return math.max(0, lo - pad), hi + pad
  end
  local pad = (hi - lo) * 0.05
  return math.max(0, lo - pad), hi + pad
end

function chart.draw(s, x, y, w, h, opts)
  local pw, ph = w * 2, h * 3
  local lo, hi = chart.range(opts.values, opts.fromZero)
  local sample = sampler(opts.times, opts.values, opts.step)
  local span = opts.to - opts.from

  -- heights[px] = filled pixels from the bottom (nil = no data)
  local heights = {}
  for px = 1, pw do
    local t = opts.from + span * (px - 0.5) / pw
    local v = sample(t)
    if v then
      local frac = (v - lo) / (hi - lo)
      heights[px] = math.max(1, math.min(ph, math.floor(frac * ph + 0.5)))
    end
  end

  local fg = blitChar(opts.colour or colors.cyan)
  local bg = blitChar(s.theme.bg)
  for row = 0, h - 1 do
    local chars, fgs, bgs = {}, {}, {}
    for col = 0, w - 1 do
      local bits = 0
      for sub = 0, 5 do
        local px = col * 2 + (sub % 2) + 1
        local py = row * 3 + math.floor(sub / 2)       -- 0 = top pixel
        local filled = heights[px] and (ph - py) <= heights[px]
        if filled then bits = bits + 2 ^ sub end
      end
      -- Bottom-right pixel isn't representable: invert the cell instead.
      if bits >= 32 then
        chars[#chars + 1] = string.char(128 + (63 - bits))
        fgs[#fgs + 1], bgs[#bgs + 1] = bg, fg
      else
        chars[#chars + 1] = string.char(128 + bits)
        fgs[#fgs + 1], bgs[#bgs + 1] = fg, bg
      end
    end
    s:blit(x, y + row, table.concat(chars), table.concat(fgs), table.concat(bgs))
  end
  return lo, hi
end

return chart
