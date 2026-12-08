-- tools/clipboard.lua
-- Diagnostic: finds Create clipboards in attached inventories and dumps
-- everything CC can see about them, to check whether their text is readable.
--   1. Put a clipboard in a chest/barrel touching this computer
--   2. Run /factoryos/tools/clipboard
-- Full output is saved to /factoryos/logs/clipboard.txt

local ROOT = "/" .. fs.getDir(fs.getDir(shell.getRunningProgram()))
package.path = ROOT .. "/?.lua;" .. ROOT .. "/?/init.lua;" .. package.path

local Clipboard = require("adapters.clipboard")
local devices = require("core.devices")

local outPath = fs.combine(ROOT, "logs/clipboard.txt")
if not fs.exists(fs.getDir(outPath)) then fs.makeDir(fs.getDir(outPath)) end
local out = fs.open(outPath, "w")
local function emit(line, quiet)
  out.writeLine(line)
  if not quiet then print(line) end
end

local inventories = devices.findAll("inventory")
emit(("Inventories attached: %d"):format(#inventories))
for _, inv in ipairs(inventories) do
  emit("  " .. inv.name .. " (" .. table.concat({ peripheral.getType(inv.name) }, ", ") .. ")")
end

local scan = Clipboard.scan()
emit(("Clipboards found: %d"):format(#scan))
for _, clip in ipairs(scan) do
  emit(("-- %s slot %d"):format(clip.inventory, clip.slot))
  if clip.err then emit("   getItemDetail error: " .. clip.err) end
  emit(textutils.serialize(clip.detail), true)
  local lines = Clipboard.lines(clip.detail)
  emit(("   readable text lines: %d"):format(#lines))
  for i = 1, math.min(#lines, 10) do emit("     " .. lines[i]) end
end

out.close()
print("Full details saved to " .. outPath)
