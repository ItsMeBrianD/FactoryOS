-- scripts/build-guide.lua
-- Rebuilds factoryos/guide/guide.lua (the printed guidebook's text) from the
-- docs/ pages listed in docs/guidebook.txt. Run from the repo root
-- (computer/1) after editing those pages:
--   lua scripts/build-guide.lua          write the file
--   lua scripts/build-guide.lua --check  exit 1 if the file is out of date
local dir = (arg and arg[0] or ""):match("^(.*)[/\\]") or "."
package.path = dir .. "/?.lua;" .. package.path
local G = require("guidetext")

local root = dir .. "/.."
local out = root .. "/factoryos/guide/guide.lua"
local text = G.render(G.build(root .. "/docs"))

local f = io.open(out, "rb")
local old = f and f:read("*a")
if f then f:close() end

if arg and arg[1] == "--check" then
  if old ~= text then
    io.stderr:write("guide out of date: run lua scripts/build-guide.lua\n")
    os.exit(1)
  end
  print("guide up to date")
  return
end

if old == text then print("guide unchanged"); return end
os.execute('mkdir -p "' .. root .. '/factoryos/guide"')
f = assert(io.open(out, "wb"))
f:write(text)
f:close()
print("wrote factoryos/guide/guide.lua")
