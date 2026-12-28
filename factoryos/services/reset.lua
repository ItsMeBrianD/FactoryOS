-- services/reset.lua
-- "Reset all data": wipes everything FactoryOS has recorded or been told
-- about the factory and restarts, so it starts like a fresh install.
--
-- Wiped on the main computer (Reset.MAIN_PATHS, relative to /factoryos):
--   data/                 stock history for charts (data/history) and
--                         data/displays.dat: monitor page picks, text sizes
--                         and pinned chart items set on the monitors / menu
--   config/actions.cfg    actions + address book
--   config/alerts.cfg     low-stock thresholds
--   config/health.cfg     machine health gauge names / settings
--   config/nodes.cfg      known buildings
--   config/miners.cfg     known miners
-- Wiped on building nodes (Reset.NODE_PATHS): data/ (in/out counts, flow.dat).
-- Kept: code, VERSION / ROLE / SYNCED, logs, and settings: main.cfg (incl.
-- its locked `monitors` pages), sound.cfg, gps.cfg (GPS hosts), remotes.cfg,
-- auth.cfg (factory key), reset.cfg; node.cfg / pocket.cfg on other computers.
--
-- Main computer:
--   local reset = Reset.new({ root = ROOT, config = config, after = fn(seconds, fn) })
--   reset:run("terminal")            -- wipe now, restart after RESTART_SECONDS
-- Only main's own terminal menu calls run(): there is deliberately no network
-- op, so the pocket and other computers can't wipe main.
--
-- Building nodes: main keeps a reset token in config/reset.cfg (kept across
-- resets) and puts it in every nodes.report reply. A node stores the token
-- it last saw in node.cfg (resetToken); when main hands out a different one
-- the node wipes its data and restarts (Reset.applyToken). The first token a
-- node ever sees is only stored, so new and updated nodes keep their data.

local log = require("core.log")

local Reset = {}
Reset.__index = Reset

Reset.MAIN_PATHS = {
  "data",
  "config/actions.cfg",
  "config/alerts.cfg",
  "config/health.cfg",
  "config/nodes.cfg",
  "config/miners.cfg",
}
Reset.NODE_PATHS = { "data" }
Reset.RESTART_SECONDS = 3        -- time for replies / notices to go out
Reset.TOKEN_CONFIG = "reset"     -- config/reset.cfg { token = "..." }

--- Delete `paths` (relative to `root`). Returns the ones that existed and
--- were deleted.
function Reset.wipe(root, paths)
  local deleted = {}
  for _, rel in ipairs(paths) do
    local path = fs.combine(root, rel)
    if fs.exists(path) then
      local ok, err = pcall(fs.delete, path)
      if ok then
        deleted[#deleted + 1] = rel
      else
        log.warn("reset: could not delete %s: %s", path, tostring(err))
      end
    end
  end
  return deleted
end

local function newToken(old)
  local token = tostring(os.epoch("utc"))
  if token == old then token = token .. "b" end
  return token
end

--- opts.root: FactoryOS root; opts.config: core/config (for reset.cfg)
--- opts.after(seconds, fn): timer (default: restart straight away)
--- opts.reboot: default os.reboot; opts.paths: default Reset.MAIN_PATHS
--- opts.onReset(deleted, source): called after the wipe, before the restart
function Reset.new(opts)
  local self = setmetatable({
    root = opts.root,
    config = opts.config,
    after = opts.after,
    reboot = opts.reboot or os.reboot,
    paths = opts.paths or Reset.MAIN_PATHS,
    onReset = opts.onReset,
    pending = false,
  }, Reset)
  local saved = self.config.load(Reset.TOKEN_CONFIG, { token = false })
  if type(saved.token) ~= "string" then
    saved.token = newToken()
    self.config.save(Reset.TOKEN_CONFIG, saved)
  end
  self.current = saved.token
  return self
end

--- Token handed to building nodes; changes on every reset.
function Reset:token() return self.current end

--- True once a reset has run and the restart is pending.
function Reset:isPending() return self.pending end

--- Wipe all data now and restart shortly. `source` is for the log
--- ("terminal"). Returns { deleted, restartSeconds }.
function Reset:run(source)
  if self.pending then
    return { deleted = {}, restartSeconds = Reset.RESTART_SECONDS, already = true }
  end
  self.pending = true
  self.current = newToken(self.current)
  self.config.save(Reset.TOKEN_CONFIG, { token = self.current })
  local deleted = Reset.wipe(self.root, self.paths)
  log.warn("reset all data (from %s): deleted %s", tostring(source or "?"),
    #deleted > 0 and table.concat(deleted, ", ") or "nothing")
  if self.onReset then
    local ok, err = pcall(self.onReset, deleted, source)
    if not ok then log.warn("reset: onReset: %s", tostring(err)) end
  end
  local function restart()
    -- Services keep running until the restart and may have saved again.
    Reset.wipe(self.root, self.paths)
    self.reboot()
  end
  if self.after then self.after(Reset.RESTART_SECONDS, restart) else restart() end
  return { deleted = deleted, restartSeconds = Reset.RESTART_SECONDS }
end

--- Building node: act on the reset token from a nodes.report reply.
--- opts.cfg: node.cfg table (resetToken is stored there); opts.save(): saves it
--- opts.root: FactoryOS root; opts.paths: default Reset.NODE_PATHS
--- opts.reboot: default os.reboot
--- Returns "stored" (first token seen), "reset" (wiped, rebooting) or nil.
function Reset.applyToken(token, opts)
  if type(token) ~= "string" or token == "" then return nil end
  local cfg = opts.cfg
  if cfg.resetToken == token then return nil end
  local first = type(cfg.resetToken) ~= "string"
  cfg.resetToken = token
  opts.save()
  if first then return "stored" end
  local deleted = Reset.wipe(opts.root, opts.paths or Reset.NODE_PATHS)
  log.warn("reset all data (from main): deleted %s",
    #deleted > 0 and table.concat(deleted, ", ") or "nothing")
  ;(opts.reboot or os.reboot)()
  return "reset"
end

return Reset
