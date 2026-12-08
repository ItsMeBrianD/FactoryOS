-- tools/probe.lua
-- Diagnostic: lists every peripheral with its types and methods, reads any
-- Create gauges, and dumps a sample of the Stock Ticker's output. Use it
-- when something isn't detected or a Create update changes the API.
--   /factoryos/tools/probe          -> prints a summary
--   full output is saved to /factoryos/logs/probe.txt

local ROOT = "/" .. fs.getDir(fs.getDir(shell.getRunningProgram()))
local outPath = fs.combine(ROOT, "logs/probe.txt")
if not fs.exists(fs.getDir(outPath)) then fs.makeDir(fs.getDir(outPath)) end
local out = fs.open(outPath, "w")

local function emit(line, quiet)
  out.writeLine(line)
  if not quiet then print(line) end
end

for _, name in ipairs(peripheral.getNames()) do
  emit(("%s: %s"):format(name, table.concat({ peripheral.getType(name) }, ", ")))
  local methods = peripheral.getMethods(name) or {}
  table.sort(methods)
  emit("  methods: " .. table.concat(methods, " "), true)

  local p = peripheral.wrap(name)
  -- Create kinetic gauges / logistics blocks (services/health.lua)
  for _, m in ipairs({ "getSpeed", "getStress", "getStressCapacity", "getAddress" }) do
    if type(p[m]) == "function" then
      local ok, result = pcall(p[m])
      emit(("  %s() -> %s%s"):format(m, ok and "" or "error: ", tostring(result)))
    end
  end
  if type(p.stock) == "function" then
    for _, detailed in ipairs({ false, true }) do
      local ok, result = pcall(p.stock, detailed)
      emit(("  stock(%s) ok=%s"):format(tostring(detailed), tostring(ok)))
      if ok and type(result) == "table" then
        local n, shown = 0, 0
        for k, v in pairs(result) do
          n = n + 1
          if shown < 3 then
            shown = shown + 1
            emit(("    [%s] = %s"):format(tostring(k), textutils.serialize(v)), true)
          end
        end
        emit(("    %d entries"):format(n))
      else
        emit("    " .. tostring(result))
      end
    end
  end
end

out.close()
print("Full details saved to " .. outPath)
