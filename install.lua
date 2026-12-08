-- FactoryOS installer for the MAIN computer (an Advanced Computer).
--
--   wget run https://raw.githubusercontent.com/ItsMeBrianD/FactoryOS/main/install.lua
--
-- Downloads the latest commit of the repo below, checks every file arrived
-- whole, then writes /factoryos + /startup.lua, records the commit in
-- /factoryos/COMMIT and points config/github.cfg at the same repo so main
-- keeps itself up to date (services/github.lua). Nothing is written until
-- every file has been downloaded. config/, data/ and logs/ are never touched.
--
-- Building nodes, GPS hosts and pocket remotes are NOT installed from here:
-- they get their code and the factory key from main (installer floppy /
-- main's disk drive).

local OWNER = "ItsMeBrianD"
local REPO = "FactoryOS"
local BRANCH = "main"

local API = "https://api.github.com"
local RAW = "https://raw.githubusercontent.com"
local ROOT = "/factoryos"
local HEADERS = { ["User-Agent"] = "FactoryOS-installer" }

local function say(colour, text)
  if term.isColour() then term.setTextColour(colour) end
  print(text)
  term.setTextColour(colours.white)
end

local function stop(text)
  say(colours.red, text)
  error("install stopped", 0)
end

local function get(url, accept)
  local headers = {}
  for k, v in pairs(HEADERS) do headers[k] = v end
  if accept then headers.Accept = accept end
  local h, err, failed = http.get({ url = url, headers = headers, binary = true })
  if not h then
    local code = failed and failed.getResponseCode and failed.getResponseCode()
    if failed then failed.close() end
    if code == 403 or code == 429 then
      stop("GitHub rate limit reached (60 requests an hour). Try again later.")
    end
    return nil, code and ("HTTP " .. code) or tostring(err)
  end
  local body = h.readAll() or ""
  h.close()
  return body
end

say(colours.yellow, ("FactoryOS installer: %s/%s (%s)"):format(OWNER, REPO, BRANCH))
if not http then stop("The HTTP API is disabled on this server.") end
if pocket then stop("This installs the MAIN computer. Pocket remotes get their code from main's disk drive.") end
if not term.isColour() then stop("Main needs an Advanced Computer (gold).") end
if fs.exists("/.git") then stop("This is a git checkout: not installing over it.") end
if fs.exists(ROOT .. "/apps/main.lua") then
  say(colours.orange, "FactoryOS is already installed here.")
  print("Replace its code with the latest from GitHub? Settings and data are kept. [y/N]")
  local answer = read()
  if not answer or not answer:lower():match("^y") then stop("Cancelled, nothing changed.") end
end

print("Finding the latest commit...")
local sha, err = get(("%s/repos/%s/%s/commits/%s"):format(API, OWNER, REPO, BRANCH), "application/vnd.github.sha")
sha = sha and sha:match("^%s*(%x+)%s*$")
if not sha or #sha ~= 40 then stop("Could not read the latest commit: " .. tostring(err or "odd answer")) end
print("Commit " .. sha:sub(1, 7))

-- The rules for which repo files belong on a computer live in the repo itself.
local rules = get(("%s/%s/%s/%s/factoryos/core/ghupdate.lua"):format(RAW, OWNER, REPO, sha))
local fn = rules and load(rules, "=ghupdate")
local okRules, ghupdate = pcall(fn or error)
if not okRules or type(ghupdate) ~= "table" then stop("Could not load core/ghupdate.lua from the repo.") end

local treeJson, terr = get(("%s/repos/%s/%s/git/trees/%s?recursive=1"):format(API, OWNER, REPO, sha),
  "application/vnd.github+json")
local tree = treeJson and textutils.unserialiseJSON(treeJson)
if type(tree) ~= "table" or type(tree.tree) ~= "table" then stop("Could not read the file list: " .. tostring(terr)) end
if tree.truncated then stop("GitHub truncated the file list.") end

local files = {}
for _, e in ipairs(tree.tree) do
  local target = e.type == "blob" and ghupdate.target(ROOT, e.path)
  if target then files[#files + 1] = { path = e.path, target = target, size = e.size } end
end
local hasMain = false
for _, f in ipairs(files) do hasMain = hasMain or f.path == "factoryos/apps/main.lua" end
if not hasMain then stop("The repo has no factoryos/apps/main.lua.") end

-- Download everything into memory first.
local got, total, x, y = {}, 0, term.getCursorPos()
for i, f in ipairs(files) do
  term.setCursorPos(1, y)
  term.clearLine()
  term.write(("Downloading %d/%d"):format(i, #files))
  local body, ferr = get(("%s/%s/%s/%s/%s"):format(RAW, OWNER, REPO, sha, f.path))
  if not body then print() stop(f.path .. ": " .. tostring(ferr)) end
  if #body ~= f.size then print() stop(("%s: got %d bytes, expected %d"):format(f.path, #body, f.size)) end
  got[i] = body
  total = total + #body
end
print()

local replaced = 0
for _, f in ipairs(files) do
  if fs.exists(f.target) then replaced = replaced + fs.getSize(f.target) end
end
local free = fs.getFreeSpace("/")
if free + replaced < total + 16 * 1024 then
  stop(("Not enough disk space: need %d KB, have %d KB."):format(math.ceil(total / 1024),
    math.floor((free + replaced) / 1024)))
end

print(("Writing %d files (%d KB)..."):format(#files, math.ceil(total / 1024)))
for i, f in ipairs(files) do
  if not ghupdate.write(f.target, got[i]) then stop("Could not write " .. f.target) end
end
ghupdate.setInstalled(ROOT, sha)

-- Point the updater at this repo (other settings in the file are kept).
local cfgPath = ROOT .. "/config/github.cfg"
local cfg = {}
if fs.exists(cfgPath) then
  local h = fs.open(cfgPath, "r")
  cfg = textutils.unserialise(h.readAll()) or {}
  h.close()
end
cfg.owner, cfg.repo, cfg.branch = OWNER, REPO, BRANCH
if cfg.enabled == nil then cfg.enabled = true end
if cfg.autoApply == nil then cfg.autoApply = true end
if cfg.checkMinutes == nil then cfg.checkMinutes = 15 end
if not fs.exists(ROOT .. "/config") then fs.makeDir(ROOT .. "/config") end
local h = fs.open(cfgPath, "w")
h.write(textutils.serialise(cfg))
h.close()
ghupdate.bumpVersion(ROOT, sha)

say(colours.lime, "FactoryOS " .. sha:sub(1, 7) .. " installed.")
print("This is the MAIN computer. Nodes, GPS hosts and pocket remotes get")
print("their code and the factory key from main: put a blank floppy or a")
print("pocket computer in main's disk drive.")
print("Updates: Y System > G GitHub updates (config/github.cfg).")
print("Rebooting in 5 seconds...")
sleep(5)
os.reboot()
