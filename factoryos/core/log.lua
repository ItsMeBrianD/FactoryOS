-- core/log.lua
-- Leveled file logger. Call log.init{ dir = ... } once at startup.
--   log.info("found %s at %s", kind, name)

local log = {}

local LEVELS = { debug = 1, info = 2, warn = 3, error = 4 }
local MAX_BYTES = 64 * 1024

local state = {
  path = nil,       -- nil means "don't write to disk"
  minLevel = LEVELS.info,
  echo = nil,       -- optional function(line) for mirroring to a terminal
}

function log.init(opts)
  opts = opts or {}
  if opts.dir then
    if not fs.exists(opts.dir) then fs.makeDir(opts.dir) end
    state.path = fs.combine(opts.dir, opts.file or "latest.log")
  end
  if opts.level then log.setLevel(opts.level) end
  state.echo = opts.echo
end

function log.setLevel(level)
  state.minLevel = LEVELS[level] or state.minLevel
end

local function rotate()
  if fs.exists(state.path) and fs.getSize(state.path) > MAX_BYTES then
    local old = state.path .. ".old"
    if fs.exists(old) then fs.delete(old) end
    fs.move(state.path, old)
  end
end

local function write(level, fmt, ...)
  if LEVELS[level] < state.minLevel then return end

  local ok, msg = pcall(string.format, tostring(fmt), ...)
  if not ok then msg = tostring(fmt) end
  local line = ("[%s] %-5s %s"):format(os.date("%H:%M:%S"), level:upper(), msg)

  if state.echo then pcall(state.echo, line, level) end
  if not state.path then return end

  rotate()
  local handle = fs.open(state.path, "a")
  if handle then
    handle.writeLine(line)
    handle.close()
  end
end

function log.debug(fmt, ...) write("debug", fmt, ...) end
function log.info(fmt, ...)  write("info",  fmt, ...) end
function log.warn(fmt, ...)  write("warn",  fmt, ...) end
function log.error(fmt, ...) write("error", fmt, ...) end

return log
