-- Starts FactoryOS when this computer boots: the pocket controller on
-- pocket computers, the main monitor app everywhere else.
if pocket then
  shell.run("/factoryos/apps/pocket.lua")
  return
end

-- An update from GitHub that hasn't proven itself yet (services/github.lua):
-- count this boot, and roll the update back if main fails to start or keeps
-- restarting (core/ghupdate.lua; the backup's copy if the new one is broken).
local ROOT = "/factoryos"
local guard
if fs.exists(ROOT .. "/.update/pending") or fs.exists(ROOT .. "/.update/journal") then
  for _, path in ipairs({ ROOT .. "/core/ghupdate.lua", ROOT .. "/.update/backup/factoryos/core/ghupdate.lua" }) do
    local ok, mod = pcall(dofile, path)
    if ok and type(mod) == "table" and mod.boot then guard = mod break end
  end
end

local function rolledBack(commit)
  printError("FactoryOS: update " .. tostring(commit):sub(1, 7) .. " didn't start; rolled back.")
  sleep(3)
  os.reboot()
end

if guard then
  local ok, result, commit = pcall(guard.boot, ROOT)
  if ok and result == "rolledback" then return rolledBack(commit) end
end

local ok = shell.run(ROOT .. "/apps/main.lua")
if not ok and guard then
  local rok, done, commit = pcall(guard.failed, ROOT)
  if rok and done then return rolledBack(commit) end
end
