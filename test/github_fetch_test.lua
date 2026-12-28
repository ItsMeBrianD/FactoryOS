-- test/github_fetch_test.lua
-- Updates from GitHub must finish while the app loop is busy with peripherals.
-- Create / Advanced Peripherals methods wait for "task_complete" inside the
-- coroutine that called them and drop every other event it gets meanwhile, so
-- a download answered during such a call used to be lost and the update stalled.
-- Runs the real app loop + services/github.lua on a small mock of CC's events.
-- Run from the repo root (computer/1):  lua test/github_fetch_test.lua
package.path = "./factoryos/?.lua;" .. package.path

local passed, failed = 0, 0
local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then passed = passed + 1 else failed = failed + 1; print("FAIL " .. name .. ": " .. tostring(err)) end
end
local function eq(a, b, msg)
  if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. ", got " .. tostring(a), 2) end
end

table.pack = table.pack or function(...) return { n = select("#", ...), ... } end
local unpack = table.unpack or unpack

-- CC can yield inside pcall; plain Lua 5.1 can't, so run the call as a coroutine.
if _VERSION == "Lua 5.1" then
  function pcall(fn, ...)
    local co = coroutine.create(function(...) return fn(...) end)
    local function pass(ok, ...)
      if ok and coroutine.status(co) == "suspended" then return pass(coroutine.resume(co, coroutine.yield(...))) end
      return ok, ...
    end
    return pass(coroutine.resume(co, ...))
  end
end

---------------------------------------------------------------------------
-- Mock computer: a clock, timed events, files in memory, a web server
---------------------------------------------------------------------------

local clock, due, serial, files, serve, requests

local function queue(delay, ...)
  serial = serial + 1
  due[#due + 1] = { at = clock + delay, n = serial, ev = table.pack(...) }
  return serial
end

os.clock = function() return clock end
os.epoch = function() return math.floor(clock * 1000) end
os.startTimer = function(s)
  local id = queue(s, "timer")
  due[#due].ev = table.pack("timer", id)
  return id
end
os.cancelTimer = function() end
os.pullEventRaw = function(filter) return coroutine.yield(filter) end
os.pullEvent = os.pullEventRaw

local function normal(p) return (p:gsub("^/+", ""):gsub("//+", "/")) end
fs = {
  combine = function(a, b) return normal(a .. "/" .. b):gsub("/$", "") .. "" end,
  getDir = function(p) return normal(p):match("^(.*)/[^/]*$") or "" end,
  isDir = function() return false end,
  makeDir = function() end,
  getFreeSpace = function() return 1e6 end,
  exists = function(p)
    p = normal(p)
    for k in pairs(files) do if k == p or k:sub(1, #p + 1) == p .. "/" then return true end end
    return false
  end,
  delete = function(p)
    p = normal(p)
    for k in pairs(files) do if k == p or k:sub(1, #p + 1) == p .. "/" then files[k] = nil end end
  end,
  move = function(a, b) files[normal(b)], files[normal(a)] = files[normal(a)], nil end,
  open = function(p, mode)
    p = normal(p)
    if mode:sub(1, 1) == "r" then
      return files[p] and { readAll = function() return files[p] end, close = function() end }
    end
    files[p] = ""
    return { write = function(d) files[p] = files[p] .. d end, close = function() end }
  end,
}

-- http.request answers a little later with what serve(url) returns:
-- body, or nil + HTTP code, or nil (no answer: connection failed).
http = { request = function(req)
  requests = requests + 1
  local body, code = serve(req.url)
  local handle = (body or code) and { readAll = function() return body or "" end, close = function() end,
    getResponseCode = function() return code or 200 end, getResponseHeaders = function() return {} end }
  if body then queue(0.12, "http_success", req.url, handle)
  else queue(0.12, "http_failure", req.url, "Could not connect", handle) end
  return true
end }

--- What a mainThread peripheral method does: wait for its own event.
local function slowPeripheralCall()
  local id = queue(0.1, "task_complete")
  due[#due].ev = table.pack("task_complete", id)
  repeat local _, got = os.pullEvent("task_complete") until got == id
end

--- parallel.waitForAny over the mock's events, for `seconds`.
local function run(seconds, ...)
  local tasks = {}
  for i, fn in ipairs({ ... }) do tasks[i] = { co = coroutine.create(fn) } end
  local function resume(t, ...)
    local ok, filter = coroutine.resume(t.co, ...)
    if not ok then error(filter, 0) end
    t.filter = filter
    return coroutine.status(t.co) == "dead"
  end
  for _, t in ipairs(tasks) do if resume(t) then return end end
  while true do
    table.sort(due, function(a, b) if a.at ~= b.at then return a.at < b.at end return a.n < b.n end)
    local e = table.remove(due, 1)
    if not e or e.at > seconds then return end
    clock = math.max(clock, e.at)
    for _, t in ipairs(tasks) do
      if t.filter == nil or t.filter == e.ev[1] then
        if resume(t, unpack(e.ev, 1, e.ev.n)) then return end
      end
    end
  end
end

---------------------------------------------------------------------------

local App = require("core.app")
local Github = require("services.github")
local SHA = ("a"):rep(40)
local COUNT = 100

local function repoFile(i) return "-- file " .. i .. "\n" end

--- The repo as GitHub serves it.
local function repo(url)
  if url:find("/commits/", 1, true) then return SHA end
  if url:find("/git/trees/", 1, true) then return "tree" end
  if url:find("apps/main.lua", 1, true) then return "main" end
  return repoFile(tonumber(url:match("f(%d+)%.lua$")))
end

--- Run main's loops for `seconds`; returns the updater and when it applied.
local function start(seconds, poll)
  clock, due, serial, files, requests = 0, {}, 0, {}, 0
  local app, appliedAt = App.new(), nil
  local fetch, loop = Github.ccFetch(app)
  local gh = Github.new({ root = "/factoryos", devCheckout = false, fetch = fetch,
    config = { load = function(_, d) return d end },
    decodeJSON = function()
      local tree = { { type = "blob", path = "factoryos/apps/main.lua", size = 4 } }
      for i = 1, COUNT do
        tree[#tree + 1] = { type = "blob", path = ("factoryos/x/f%d.lua"):format(i), size = #repoFile(i) }
      end
      return { tree = tree }
    end,
    onApplied = function() appliedAt = clock end })
  app:every(Github.TICK_SECONDS, function() gh:tick() end)
  if poll then app:every(1, slowPeripheralCall) end
  run(seconds, function() app:run() end, loop or function() while true do os.pullEvent("never") end end)
  return gh, appliedAt
end

test("installs with an idle app loop", function()
  serve = repo
  local gh, at = start(120)
  assert(at, "not installed: " .. gh:status())
  eq(gh:installed(), SHA)
  eq(files["factoryos/x/f7.lua"], repoFile(7))
end)

test("installs while the app loop waits for peripherals", function()
  serve = repo
  local gh, at = start(120, true)
  assert(at, "not installed: " .. gh:status())
  eq(gh:installed(), SHA)
  eq(requests, COUNT + 3, "every file asked for once:")
end)

test("a request that fails once is tried again", function()
  local broke = false
  serve = function(url)
    if url:find("f50.lua", 1, true) and not broke then broke = true return nil end
    return repo(url)
  end
  local gh, at = start(120)
  assert(at, "not installed: " .. gh:status())
  eq(requests, COUNT + 4)
end)

test("gives up after a few tries, and at once on HTTP 404", function()
  serve = function(url) if not url:find("f50.lua", 1, true) then return repo(url) end end
  local gh, at = start(120)
  eq(at, nil) eq(gh.busy, false)
  assert(gh:status():find("Could not connect", 1, true), gh:status())
  local dead = requests
  serve = function(url) if url:find("f50.lua", 1, true) then return nil, 404 end return repo(url) end
  gh, at = start(120)
  eq(at, nil)
  assert(gh:status():find("HTTP 404", 1, true), gh:status())
  eq(dead - requests, Github.TRIES - 1)
end)

test("an error while handling an answer ends the update, not a stuck download", function()
  serve = repo
  local open = fs.open
  fs.open = function(p, mode)
    if mode == "wb" and p:find("f50.lua", 1, true) then error("Out of space") end
    return open(p, mode)
  end
  local ok, gh, at = pcall(start, 120)
  fs.open = open
  assert(ok, gh)
  eq(at, nil) eq(gh.busy, false)
  assert(gh:status():find("Out of space", 1, true), gh:status())
end)

print(("%d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
