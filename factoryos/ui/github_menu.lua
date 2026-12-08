-- ui/github_menu.lua
-- Main computer terminal entry "Y System > G GitHub updates"
-- (services/github.lua): repo, installed and latest commit, last check,
-- rate limit and errors.
--   * C check now
--   * I install the latest commit (notify-only mode, or after a rollback)
--   * B roll the last update back (asks first)
-- Needs ctx.github (apps/main.lua menuCtx).
--
--   require("ui.github_menu").register()

local registry = require("ui.menu_registry")
local Menu = require("ui.menu")
local ghupdate = require("core.ghupdate")

local GithubMenu = {}

local short = function(sha) return sha and tostring(sha):sub(1, 7) or "none" end

local function inText(gh, at)
  if not at then return "-" end
  local s = math.floor(at - gh.now())
  if s <= 0 then return "now" end
  if s < 120 then return "in " .. s .. "s" end
  return "in " .. math.ceil(s / 60) .. "m"
end

local function agoText(gh, at)
  if not at then return "never" end
  local s = math.max(0, math.floor(gh.now() - at))
  if s < 120 then return s .. "s ago" end
  if s < 7200 then return math.floor(s / 60) .. "m ago" end
  return math.floor(s / 3600) .. "h ago"
end

--- Rows of the page (exposed for tests).
function GithubMenu.rows(gh)
  local out = {}
  local function add(label, text, colour)
    out[#out + 1] = { text = ("%-12s%s"):format(label, tostring(text)), colour = colour }
  end
  local c = gh.cfg
  local text, ok = gh:status()
  add("Status", text, ok and colors.lime or colors.orange)
  add("Repo", gh:configured() and gh:repoName() or "off (config/github.cfg)")
  add("Installed", short(gh:installed()))
  add("Latest", gh.latest and short(gh.latest) or "?")
  add("Mode", c.autoApply and "install automatically" or "notify only")
  add("Last check", agoText(gh, gh.lastCheckAt))
  if gh:configured() and not gh.busy then add("Next check", inText(gh, gh.nextCheckAt)) end
  if gh.rate then
    add("API calls", ("%s/%s left this hour"):format(tostring(gh.rate.remaining), tostring(gh.rate.limit or "?")),
      colors.lightGray)
  end
  if gh.lastError then add("Last error", gh.lastError, colors.orange) end
  local p = ghupdate.pending(gh.root)
  if p then add("Pending", short(p.commit) .. " (confirmed after 1 min)", colors.yellow) end
  if gh.devCheckout then
    out[#out + 1] = { heading = true, text = "Dev checkout (/.git): updates are never installed here." }
  end
  out[#out + 1] = { heading = true, text = "C check, I install latest, B roll back." }
  out[#out + 1] = { text = "Settings: config/github.cfg", colour = colors.lightGray }
  return out
end

local function page(ctx)
  local gh = ctx.github
  local message
  return Menu.page({
    title = "GitHub updates",
    rows = function()
      local rows = GithubMenu.rows(gh)
      if message then table.insert(rows, 1, { text = message, colour = colors.yellow }) end
      return rows
    end,
    status = function() return (gh:status()) end,
    buttons = {
      { label = "Check", key = "c", run = function()
        local ok, err = gh:check()
        message = ok and "Checking..." or err
      end },
      { label = "Install", key = "i", run = function()
        if gh.devCheckout then message = "Dev checkout: not installing over your files."; return end
        if Menu.confirm({ title = "GitHub updates", yes = "Install",
            text = "Download the latest commit and install it? Main restarts afterwards." }) then
          local ok, err = gh:check(true)
          message = ok and "Checking..." or err
        end
      end },
      { label = "Roll back", key = "b", danger = true, run = function()
        if Menu.confirm({ title = "GitHub updates", danger = true, yes = "Roll back",
            text = "Put back the files the last update replaced and restart?" }) then
          local _, text = gh:rollback()
          message = text
        end
      end },
    },
  })
end

function GithubMenu.register()
  -- Same as the built-in System section (views/term_menu.lua), so registering
  -- first doesn't leave it with a default label and order.
  if not registry.getSection("system") then
    registry.section({ id = "system", label = "System", key = "y", order = 90 })
  end
  registry.register({
    section = "system", id = "system.github", label = "GitHub updates", key = "g", order = 15,
    available = function(ctx) return ctx.github ~= nil end,
    detail = function(ctx)
      local text = ctx.github:status()
      return text
    end,
    run = page,
  })
end

return GithubMenu
