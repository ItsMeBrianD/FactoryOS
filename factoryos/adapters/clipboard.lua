-- adapters/clipboard.lua
-- Looks for Create clipboards in attached inventories and tries to read their
-- text. Whether CC can see the text at all depends on what the item detail
-- exposes on this Create / CC:Tweaked version, so everything here is best
-- effort: scan() reports what it found, lines() pulls any text it can see.
-- Run /factoryos/tools/clipboard to dump the raw detail for debugging.

local devices = require("core.devices")

local Clipboard = {}

-- Detail fields that are never clipboard text.
local SKIP = {
  name = true, displayName = true, tags = true, itemGroups = true,
  nbt = true, maxCount = true, count = true,
}

local function isClipboard(name)
  return type(name) == "string" and name:lower():find("clipboard", 1, true) ~= nil
end

--- Every clipboard in every attached inventory:
-- { { inventory = name, slot = n, detail = table|nil, err = string|nil }, ... }
function Clipboard.scan()
  local found = {}
  for _, entry in ipairs(devices.findAll("inventory")) do
    local inv = entry.device
    local ok, items = pcall(inv.list)
    if ok and type(items) == "table" then
      for slot, item in pairs(items) do
        if isClipboard(item.name) then
          local okDetail, detail = pcall(inv.getItemDetail, slot)
          found[#found + 1] = {
            inventory = entry.name,
            slot = slot,
            detail = okDetail and detail or nil,
            err = (not okDetail) and tostring(detail) or nil,
          }
        end
      end
    end
  end
  return found
end

local function collect(value, out, depth)
  if depth > 8 then return end
  if type(value) == "string" then
    for line in (value .. "\n"):gmatch("(.-)\r?\n") do
      -- Strip JSON text-component wrapping like {"text":"crusher"}.
      line = line:match('^%s*{%s*"text"%s*:%s*"(.-)"%s*}%s*$') or line
      line = line:gsub("^%s+", ""):gsub("%s+$", "")
      if line ~= "" then out[#out + 1] = line end
    end
  elseif type(value) == "table" then
    local keys = {}
    for k in pairs(value) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    for _, k in ipairs(keys) do
      if not (depth == 0 and SKIP[k]) then collect(value[k], out, depth + 1) end
    end
  end
end

--- Text lines visible in a clipboard's item detail, de-duplicated, in order.
function Clipboard.lines(detail)
  local raw, out, seen = {}, {}, {}
  if type(detail) == "table" then collect(detail, raw, 0) end
  for _, line in ipairs(raw) do
    if not seen[line] then
      seen[line] = true
      out[#out + 1] = line
    end
  end
  return out
end

--- All text lines from all attached clipboards, plus the scan for diagnostics.
function Clipboard.readAll()
  local scan, lines, seen = Clipboard.scan(), {}, {}
  for _, clip in ipairs(scan) do
    for _, line in ipairs(Clipboard.lines(clip.detail)) do
      if not seen[line] then
        seen[line] = true
        lines[#lines + 1] = line
      end
    end
  end
  return lines, scan
end

return Clipboard
