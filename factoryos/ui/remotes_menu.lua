-- ui/remotes_menu.lua
-- Main computer terminal section "P Remotes": the pocket remotes main knows
-- (services/remotes.lua): label, computer id, last seen, version. Pick one to
-- rename (the pocket relabels itself on its next heartbeat) or forget it.
-- New remotes: put a pocket computer in the disk drive next to main
-- (services/provision.lua).
-- Needs ctx.remotes (apps/main.lua menuCtx).
--
--   require("ui.remotes_menu").register()

local registry = require("ui.menu_registry")
local Menu = require("ui.menu")

local RemotesMenu = {}

local function duration(seconds)
  seconds = math.floor(tonumber(seconds) or 0)
  if seconds < 60 then return seconds .. "s" end
  if seconds < 3600 then return math.floor(seconds / 60) .. "m" end
  if seconds < 86400 then return math.floor(seconds / 3600) .. "h" end
  return math.floor(seconds / 86400) .. "d"
end

local function mainVersion(ctx)
  local ok, v = pcall(function() return ctx.updater and ctx.updater:current() end)
  return ok and v or nil
end

--- "online", "5m ago", "never" (installed, not seen yet).
function RemotesMenu.seenText(r)
  if r.online then return "online" end
  if not r.ageSeconds then return "never seen" end
  return duration(r.ageSeconds) .. " ago"
end

--- Rows for the list page (exposed for tests). run(key) is called on pick.
function RemotesMenu.rows(ctx, run)
  local list = ctx.remotes and ctx.remotes:list() or {}
  local current = mainVersion(ctx)
  local rows = {}
  if #list == 0 then
    rows[#rows + 1] = { text = "No remotes yet.", colour = colors.lightGray }
  end
  for _, r in ipairs(list) do
    local stale = r.version and current and r.version ~= current
    rows[#rows + 1] = {
      text = ("%-14s %s"):format(r.label, r.id and ("#" .. r.id) or "#?"),
      detail = RemotesMenu.seenText(r) .. "  v" .. tostring(r.version or "?"),
      colour = r.online and colors.white or colors.lightGray,
      detailColour = stale and colors.orange or (r.online and colors.lime or colors.lightGray),
      run = run and function() return run(r.key) end or nil,
    }
  end
  rows[#rows + 1] = { text = "" }
  rows[#rows + 1] = { text = "New remote: put a pocket computer in the disk", colour = colors.lightGray }
  rows[#rows + 1] = { text = "drive next to main, wait for the message, take", colour = colors.lightGray }
  rows[#rows + 1] = { text = "it out. #? = not switched on since install.", colour = colors.lightGray }
  return rows
end

local function detailPage(ctx, key)
  local function find()
    for _, r in ipairs(ctx.remotes:list()) do if r.key == key then return r end end
  end
  return Menu.page({
    title = function()
      local r = find()
      return "Remotes > " .. (r and r.label or key)
    end,
    rows = function()
      local r = find()
      if not r then return { { text = "This remote is no longer known." } } end
      local out = {}
      local function add(label, text, colour)
        out[#out + 1] = { text = ("%-12s%s"):format(label, text), colour = colour }
      end
      add("Status", RemotesMenu.seenText(r), r.online and colors.lime or colors.lightGray)
      add("Computer", r.id and ("#" .. r.id) or "not seen yet")
      add("Version", tostring(r.version or "?"),
        r.version and r.version ~= mainVersion(ctx) and colors.orange or nil)
      if r.installedAt then add("Installed", duration((os.epoch("utc") - r.installedAt) / 1000) .. " ago") end
      out[#out + 1] = { heading = true, text = "N rename, F forget." }
      return out
    end,
    buttons = {
      { label = "Rename", key = "n", run = function()
        local r = find()
        if not r then return Menu.BACK end
        local label = Menu.prompt({ title = "Rename remote", label = "Name", default = r.label,
          text = "The pocket shows the new name after its next check-in (30 s)." })
        if label then ctx.remotes:rename(key, label) end
      end },
      { label = "Forget", key = "f", danger = true, run = function()
        local r = find()
        if not r then return Menu.BACK end
        if Menu.confirm({ title = "Forget remote", danger = true, yes = "Forget",
          text = ('Forget "%s"? It joins again if it checks in.'):format(r.label) }) then
          ctx.remotes:forget(key)
          return Menu.BACK
        end
      end },
    },
  })
end

function RemotesMenu.register()
  registry.section({
    builtin = true, id = "remotes", label = "Remotes", key = "p", order = 35,
    about = "Pocket remotes: put a pocket computer in the disk drive to add one.",
    run = function(ctx)
      if not ctx.remotes then
        return Menu.message({ title = "Remotes", text = "services/remotes.lua is not running." })
      end
      return Menu.page({
        title = "Remotes",
        rows = function() return RemotesMenu.rows(ctx, function(key) return detailPage(ctx, key) end) end,
        status = function()
          local total, online = ctx.remotes:counts()
          return ("%d/%d online"):format(online, total)
        end,
      })
    end,
    detail = function(ctx)
      if not ctx.remotes then return "coming soon" end
      local total, online = ctx.remotes:counts()
      return total == 0 and "none (pocket in drive)" or ("%d/%d online"):format(online, total)
    end,
  })
end

return RemotesMenu
