-- services/github.lua
-- Main computer: keeps FactoryOS up to date from a public GitHub repo
-- (config/github.cfg). The repo root is a main computer's root:
-- factoryos/... plus startup.lua (core/ghupdate.lua decides what's ours).
--
-- Every checkMinutes (default 15; GitHub allows 60 unauthenticated API calls
-- an hour per IP):
--   1. GET api.github.com/repos/<o>/<r>/commits/<branch> (Accept: ...sha)
--      -> the latest commit sha. Same as <root>/COMMIT: up to date.
--   2. GET .../git/trees/<sha>?recursive=1 -> every file + its size.
--   3. Download each of our files from raw.githubusercontent.com/<o>/<r>/<sha>/
--      (pinned to the sha, so no stale CDN copies). A file that matches the
--      installed one is skipped; the rest go to <root>/.update/stage/.
--      Any missing or wrong-sized file aborts with nothing touched.
--   4. Once no action is sending and no editor is open (at most 5 minutes):
--      swap the staged files in with a backup (core/ghupdate.lua), then write
--      a new VERSION. core/updater.lua restarts main, and nodes and remotes
--      pull the changed files from main as usual (core/nodesync.lua).
--   5. /startup.lua rolls the update back if main then fails to start; main
--      confirms the update after running for a minute.
-- 403 / 429 back off until X-RateLimit-Reset (or Retry-After, or doubling).
-- A dev checkout (/.git exists) only checks and reports, never installs.
-- autoApply = false: only report "update available"; install from the menu.
--
--   local fetch, httpLoop = Github.ccFetch(app)
--   local gh = Github.new({ root = ROOT, config = config,
--     fetch = fetch, isBusy = fn, onApplied = fn(version) })
--   app:every(Github.TICK_SECONDS, function() gh:tick() end)
--   parallel.waitForAny(function() app:run() end, httpLoop)
--
-- fetch(url, headers, cb) must call cb(ok, code, body, headers, err) later
-- (Github.ccFetch: CC's async http.request with a loop of its own).

local ghupdate = require("core.ghupdate")
local log = require("core.log")

local Github = {}
Github.__index = Github

Github.TICK_SECONDS = 5
Github.CONFIRM_SECONDS = 60      -- main must run this long to confirm an update
Github.MAX_WAIT_SECONDS = 300    -- longest wait for a send / an editor
Github.MAX_BACKOFF_SECONDS = 6 * 3600
Github.TIMEOUT_SECONDS = 60
Github.TRIES = 3                 -- per request, when there's no answer or a 5xx
Github.API = "https://api.github.com"
Github.RAW = "https://raw.githubusercontent.com"
Github.USER_AGENT = "FactoryOS-updater"
Github.SPACE_MARGIN = 8 * 1024   -- leave this much disk free while staging

function Github.defaults()
  return {
    enabled = true,          -- check GitHub at all
    owner = "ItsMeBrianD",
    repo = "FactoryOS",
    branch = "main",
    autoApply = true,        -- false = notify only (install from Y System > GitHub)
    checkMinutes = 15,
  }
end

function Github.new(opts)
  local self = setmetatable({
    root = opts.root or "/factoryos",
    config = opts.config,
    fetch = opts.fetch,
    decode = opts.decodeJSON or (textutils and (textutils.unserialiseJSON or textutils.unserializeJSON)),
    isBusy = opts.isBusy,
    onApplied = opts.onApplied,
    now = opts.now or function() return os.epoch("utc") / 1000 end,
    devCheckout = opts.devCheckout,
    busy = false,            -- a check / download is running
    text = "not checked yet",
    ok = true,
    latest = nil,
    lastCheckAt = nil,
    lastError = nil,
    nextCheckAt = 0,
    failures = 0,
    rate = nil,              -- { remaining, limit, resetAt }
    ready = nil,             -- { sha, changes } staged, waiting to be applied
  }, Github)
  self.cfg = self.config.load("github", Github.defaults())
  if self.devCheckout == nil then self.devCheckout = fs.exists("/.git") end
  self.startedAt = self.now()
  self.nextCheckAt = self.startedAt + 20   -- first check shortly after boot
  return self
end

function Github:installed() return ghupdate.installed(self.root) end

local function short(sha) return sha and tostring(sha):sub(1, 7) or "?" end
Github.short = short

function Github:setStatus(text, ok)
  self.text, self.ok = text, ok ~= false
end

--- Short status line + ok flag.
function Github:status() return self.text, self.ok end

function Github:configured()
  local c = self.cfg
  return c.enabled and type(c.owner) == "string" and c.owner ~= ""
    and type(c.repo) == "string" and c.repo ~= ""
end

function Github:repoName()
  return ("%s/%s@%s"):format(tostring(self.cfg.owner), tostring(self.cfg.repo), tostring(self.cfg.branch or "main"))
end

--- A table for the pocket's Net page / system.info.
function Github:summary()
  local p = ghupdate.pending(self.root)
  return {
    repo = self:configured() and self:repoName() or nil,
    installed = self:installed(), latest = self.latest,
    text = self.text, ok = self.ok, dev = self.devCheckout or nil,
    lastCheckAt = self.lastCheckAt, pending = p and p.commit or nil,
  }
end

---------------------------------------------------------------------------
-- HTTP helpers
---------------------------------------------------------------------------

local function header(headers, name)
  if type(headers) ~= "table" then return nil end
  name = name:lower()
  for k, v in pairs(headers) do
    if tostring(k):lower() == name then return v end
  end
  return nil
end

function Github:noteRate(headers)
  local remaining = tonumber(header(headers, "X-RateLimit-Remaining"))
  if remaining then
    self.rate = { remaining = remaining, limit = tonumber(header(headers, "X-RateLimit-Limit")),
      resetAt = tonumber(header(headers, "X-RateLimit-Reset")) }
  end
end

function Github:interval()
  return math.max(1, tonumber(self.cfg.checkMinutes) or 15) * 60
end

--- Schedule the next check after a failure: doubling, capped.
function Github:backoff()
  self.failures = self.failures + 1
  local wait = math.min(self:interval() * 2 ^ (self.failures - 1), Github.MAX_BACKOFF_SECONDS)
  self.nextCheckAt = self.now() + wait
  return wait
end

function Github:fail(text)
  self.busy = false
  self.lastError = text
  local stage = ghupdate.dir(self.root, "stage")
  if fs.exists(stage) then fs.delete(stage) end
  local wait = self:backoff()
  log.warn("github: %s (next try in %ds)", text, math.floor(wait))
  self:setStatus(text, false)
end

--- 403 / 429: wait until the rate limit resets.
function Github:rateLimited(code, headers)
  self.busy = false
  local now = self.now()
  local resetAt = tonumber(header(headers, "X-RateLimit-Reset"))
  local retry = tonumber(header(headers, "Retry-After"))
  local remaining = tonumber(header(headers, "X-RateLimit-Remaining"))
  if retry then
    self.nextCheckAt = now + retry
  elseif resetAt and (remaining == 0 or remaining == nil) and resetAt > now then
    self.nextCheckAt = resetAt + 5
  else
    self:backoff()
  end
  self.failures = math.max(self.failures, 1)
  self.lastError = ("rate limited (HTTP %d)"):format(code)
  local mins = math.ceil((self.nextCheckAt - now) / 60)
  log.warn("github: rate limited, next check in %d min", mins)
  self:setStatus(("rate limited, retry in %d min"):format(mins), false)
end

function Github:get(url, headers, cb)
  headers = headers or {}
  headers["User-Agent"] = headers["User-Agent"] or Github.USER_AGENT
  local tries = 0
  local attempt
  -- An error in cb must end the check: otherwise `busy` stays set for good.
  local function answer(...)
    local ok, err = pcall(cb, ...)
    if not ok then self:fail("update stopped: " .. tostring(err)) end
  end
  local function onAnswer(ok, code, ...)
    if not ok and (code == nil or code >= 500) and tries < Github.TRIES then
      log.warn("github: %s: %s, trying again", url, code and ("HTTP " .. code) or tostring((select(3, ...))))
      return attempt()
    end
    return answer(ok, code, ...)
  end
  function attempt()
    tries = tries + 1
    local ok, err = pcall(self.fetch, url, headers, onAnswer)
    if not ok then answer(false, nil, nil, nil, tostring(err)) end
  end
  attempt()
end

---------------------------------------------------------------------------
-- Check, download, apply
---------------------------------------------------------------------------

--- Called every few seconds: confirm a fresh update, run due checks, apply
--- a staged update once nothing is busy.
function Github:tick()
  if ghupdate.pending(self.root) and self.now() - self.startedAt >= Github.CONFIRM_SECONDS then
    local commit = ghupdate.confirm(self.root)
    if commit then log.info("github: update %s started fine", short(commit)) end
  end
  if self.ready then return self:tryApply() end
  if self.busy or not self:configured() then
    if not self:configured() then self:setStatus("off (config/github.cfg)", true) end
    return
  end
  if self.now() >= self.nextCheckAt then self:check() end
end

--- Check now. apply = true installs even in notify-only mode (the menu's
--- Install button). Returns false + reason when it can't start.
function Github:check(apply)
  if self.busy then return false, "already checking" end
  if not self:configured() then return false, "GitHub updates are off (config/github.cfg)" end
  if self.failures > 0 and self.lastError and self.lastError:find("rate limited", 1, true)
      and self.now() < self.nextCheckAt then
    return false, ("rate limited for %d more min"):format(math.ceil((self.nextCheckAt - self.now()) / 60))
  end
  self.busy = true
  self.applyRequested = apply or nil
  self:setStatus("checking " .. self:repoName(), true)
  local c = self.cfg
  local url = ("%s/repos/%s/%s/commits/%s"):format(Github.API, c.owner, c.repo, c.branch or "main")
  self:get(url, { Accept = "application/vnd.github.sha" }, function(ok, code, body, headers, err)
    self:noteRate(headers)
    if code == 403 or code == 429 then return self:rateLimited(code, headers) end
    if not ok or code ~= 200 then
      return self:fail(("check failed: %s"):format(code and ("HTTP " .. code) or tostring(err or "no answer")))
    end
    local sha = tostring(body or ""):match("^%s*(%x+)%s*$")
    if not sha or #sha ~= 40 then return self:fail("check failed: odd answer from GitHub") end
    self:onLatest(sha:lower())
  end)
  return true
end

function Github:onLatest(sha)
  self.latest = sha
  self.lastCheckAt = self.now()
  self.failures, self.lastError = 0, nil
  self.nextCheckAt = self.now() + self:interval()
  local apply = self.applyRequested
  self.applyRequested = nil
  if sha == self:installed() then
    self.busy = false
    return self:setStatus("up to date (" .. short(sha) .. ")", true)
  end
  if self.devCheckout then
    self.busy = false
    return self:setStatus(("dev checkout, updates off (latest %s)"):format(short(sha)), true)
  end
  if sha == ghupdate.failedCommit(self.root) and not apply then
    self.busy = false
    return self:setStatus(("%s failed to start, rolled back"):format(short(sha)), false)
  end
  if not self.cfg.autoApply and not apply then
    self.busy = false
    return self:setStatus(("update available: %s"):format(short(sha)), true)
  end
  self:download(sha)
end

--- The tree of `sha` -> { { path, size }, ... } of the files we install.
function Github:fileList(tree)
  if type(tree) ~= "table" or type(tree.tree) ~= "table" then return nil, "bad file list" end
  if tree.truncated then return nil, "file list truncated by GitHub" end
  local out, seen = {}, {}
  for _, e in ipairs(tree.tree) do
    if e.type == "blob" and ghupdate.target(self.root, e.path) then
      out[#out + 1] = { path = e.path, size = tonumber(e.size) or -1 }
      seen[e.path] = true
    end
  end
  local main = ghupdate.REPO_DIR .. "/apps/main.lua"
  if not seen[main] then return nil, "repo has no " .. main end
  table.sort(out, function(a, b) return a.path < b.path end)
  return out
end

function Github:download(sha)
  local c = self.cfg
  self:setStatus("reading file list " .. short(sha), true)
  local url = ("%s/repos/%s/%s/git/trees/%s?recursive=1"):format(Github.API, c.owner, c.repo, sha)
  self:get(url, { Accept = "application/vnd.github+json" }, function(ok, code, body, headers, err)
    self:noteRate(headers)
    if code == 403 or code == 429 then return self:rateLimited(code, headers) end
    if not ok or code ~= 200 then
      return self:fail("file list failed: " .. (code and ("HTTP " .. code) or tostring(err or "no answer")))
    end
    local dok, tree = pcall(self.decode, body or "")
    local files, ferr = self:fileList(dok and tree or nil)
    if not files then return self:fail(ferr) end
    self:fetchFiles(sha, files)
  end)
end

function Github:fetchFiles(sha, files)
  local c = self.cfg
  local stage = ghupdate.dir(self.root, "stage")
  if fs.exists(stage) then fs.delete(stage) end
  local changes, bytes = {}, 0
  local function step(i)
    if i > #files then
      self.busy = false
      if #changes == 0 then
        ghupdate.setInstalled(self.root, sha)
        log.info("github: %s has no file changes here", short(sha))
        return self:setStatus("up to date (" .. short(sha) .. ")", true)
      end
      log.info("github: %s downloaded, %d file(s) changed", short(sha), #changes)
      self.ready = { sha = sha, changes = changes, since = self.now(), bytes = bytes }
      return self:tryApply()
    end
    local f = files[i]
    self:setStatus(("downloading %s %d/%d"):format(short(sha), i, #files), true)
    local url = ("%s/%s/%s/%s/%s"):format(Github.RAW, c.owner, c.repo, sha, f.path)
    self:get(url, {}, function(ok, code, body, _, err)
      if not ok or code ~= 200 or type(body) ~= "string" then
        return self:fail(("%s: %s"):format(f.path, code and ("HTTP " .. code) or tostring(err or "no answer")))
      end
      if #body ~= f.size then
        return self:fail(("%s: got %d bytes, expected %d"):format(f.path, #body, f.size))
      end
      if ghupdate.read(ghupdate.target(self.root, f.path)) ~= body then
        local free = fs.getFreeSpace and fs.getFreeSpace(self.root)
        if free and free < #body + Github.SPACE_MARGIN then
          return self:fail(("not enough disk space (%d bytes free)"):format(free))
        end
        local staged = fs.combine(stage, f.path)
        if not ghupdate.write(staged, body) then return self:fail("could not stage " .. f.path) end
        changes[#changes + 1] = { path = f.path, staged = staged }
        bytes = bytes + #body
      end
      step(i + 1)
    end)
  end
  step(1)
end

--- Swap a staged update in, once no send is running and no editor is open.
function Github:tryApply()
  local r = self.ready
  if not r then return false end
  local okb, busy = pcall(function() return self.isBusy and self.isBusy() end)
  if okb and busy and self.now() - r.since < Github.MAX_WAIT_SECONDS then
    self:setStatus(("%s ready, waiting for a send / editor"):format(short(r.sha)), true)
    return false
  end
  self.ready = nil
  local previous = self:installed()
  local ok, err = ghupdate.swap(self.root, r.changes, r.sha, previous)
  if not ok then
    self.lastError = err
    log.error("github: update %s not applied: %s", short(r.sha), tostring(err))
    self:setStatus("update failed: " .. tostring(err), false)
    return false
  end
  local version = ghupdate.bumpVersion(self.root, r.sha)
  log.info("github: updated %s -> %s (%d files), version %s", short(previous), short(r.sha), #r.changes, version)
  self:setStatus(("updated to %s, restarting"):format(short(r.sha)), true)
  if self.onApplied then pcall(self.onApplied, version, r.sha) end
  return true
end

--- Roll the last update back by hand (menu). Returns ok, text.
function Github:rollback()
  if not ghupdate.canRollback(self.root) then return false, "No update to roll back." end
  local ok, commit = ghupdate.rollback(self.root)
  if not ok then return false, tostring(commit) end
  log.warn("github: rolled back %s by hand", short(commit))
  self:setStatus(("rolled back %s"):format(short(commit)), true)
  if self.onApplied then pcall(self.onApplied, nil, nil) end
  return true, ("Rolled back %s. It won't be installed again automatically."):format(short(commit))
end

---------------------------------------------------------------------------
-- CC transport: non-blocking http.request, answered in a loop of its own
---------------------------------------------------------------------------

--- Returns fetch(url, headers, cb) for Github.new (one request per URL at a
--- time) and loop(), which must run next to the app loop with parallel.
--- The answers can't be app:on handlers: many peripheral methods wait for
--- "task_complete" inside the coroutine that calls them and drop any other
--- event it gets meanwhile, so the app loop loses some http_success events.
function Github.ccFetch(app)
  local waiting = {}   -- url -> { cb, n }
  local serial = 0
  local function finish(url, ...)
    local w = waiting[url]
    if not w then return end
    waiting[url] = nil
    w.cb(...)
  end
  local function read(handle)
    if not handle then return nil, nil, nil end
    local code = handle.getResponseCode and handle.getResponseCode()
    local headers = handle.getResponseHeaders and handle.getResponseHeaders()
    local body = handle.readAll()
    handle.close()
    return code, body, headers
  end
  local function loop()
    while true do
      local ev, url, a, b = os.pullEventRaw()
      if ev == "terminate" then return end
      if (ev == "http_success" or ev == "http_failure") and waiting[url] then
        local good = ev == "http_success"
        local err, handle = a, b
        if good then err, handle = nil, a end
        local ok, problem = pcall(function()
          local code, body, headers = read(handle)
          if good then code = code or 200 end
          finish(url, good, code, body, headers, err)
        end)
        if not ok then
          log.error("github: %s: %s", url, tostring(problem))
          finish(url, false, nil, nil, nil, tostring(problem))
        end
      end
    end
  end
  local function fetch(url, headers, cb)
    if not http then return cb(false, nil, nil, nil, "HTTP API is disabled") end
    serial = serial + 1
    local n = serial
    waiting[url] = { cb = cb, n = n }
    local ok, err = http.request({ url = url, headers = headers, binary = true, method = "GET",
      timeout = Github.TIMEOUT_SECONDS })
    if ok == false then return finish(url, false, nil, nil, nil, err or "request refused") end
    app:after(Github.TIMEOUT_SECONDS + 5, function()
      if waiting[url] and waiting[url].n == n then finish(url, false, nil, nil, nil, "timed out") end
    end)
  end
  return fetch, loop
end

return Github
