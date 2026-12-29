-- test/glasses_test.lua
-- Smart glasses (apps/glasses.lua): what the corner display says, where the
-- markers go, that only changes are sent to the Overlay Module, and the whole
-- app running against a mock pair of glasses and a mock main computer.
-- The mock module knows the fields of Advanced Peripherals 0.8.2a and fails
-- on any other. Run from the repo root (computer/1):  lua test/glasses_test.lua
package.path = "./factoryos/?.lua;" .. package.path

local clock = 0
os.clock = function() return clock end
os.epoch = function() return math.floor(clock * 1000) end
colors = setmetatable({}, { __index = function(_, k) return k end })
keys = setmetatable({}, { __index = function(_, k) return k end })

local passed, failed = 0, 0
local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then passed = passed + 1 else failed = failed + 1; print("FAIL " .. name .. ": " .. tostring(err)) end
end
local function eq(a, b, msg)
  if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. ", got " .. tostring(a), 2) end
end
local function near(a, b, msg)
  if math.abs(a - b) > 1e-4 then error((msg or "") .. " expected " .. b .. ", got " .. a, 2) end
end

---------------------------------------------------------------------------
-- Mock Overlay Module (fields and ranges from the 0.8.2a source)
---------------------------------------------------------------------------

local BASE = { enabled = "boolean", gui = "boolean", relativePosition = "boolean", relativeRotation = "boolean",
  opacity = { 0, 1 }, color = { -1, 0xffffff }, x = "number", y = "number", z = "number",
  rotX = { 0, 360 }, rotY = { 0, 360 }, rotZ = { 0, 360 } }
local SOLID = { culling = "boolean", depthTest = "boolean", depthMask = "boolean" }
local FIELDS = {
  Text = { SOLID, { content = "string", fontSize = { 0, 128 }, shadow = "boolean", center = "boolean" } },
  Box = { SOLID, { sizeX = "number", sizeY = "number", sizeZ = "number" } },
  Rectangle = { { sizeX = { 0, 1e9 }, sizeY = { 0, 1e9 } } },
}

local function newModule(old)
  local m = { objects = {}, sent = 0, nextId = 0, eye = { 0, 65, 0 }, size = { 1920, 1080, 4 } }
  local function make(kind, props)
    local fields = {}
    for k, v in pairs(BASE) do fields[k] = v end
    for _, set in ipairs(FIELDS[kind]) do for k, v in pairs(set) do fields[k] = v end end
    if old then fields.gui = nil end
    local obj = { kind = kind, props = {} }
    local function set(k, v)
      local rule = fields[k]
      assert(rule or old, kind .. " has no field " .. k)
      if type(rule) == "table" then
        assert(type(v) == "number" and v >= rule[1] and v <= rule[2], k .. " out of range: " .. tostring(v))
      elseif rule then assert(type(v) == rule, k .. " must be a " .. rule) end
      assert(v == v, k .. " is NaN")
      obj.props[k] = v
    end
    for k in pairs(fields) do
      obj["set" .. k:sub(1, 1):upper() .. k:sub(2)] = function(v) m.sent = m.sent + 1 set(k, v) end
    end
    for _, r in ipairs({ "X", "Y", "Z" }) do obj["setRot" .. r .. "LerpSteps"] = function(n) obj["glide" .. r] = n end end
    m.nextId = m.nextId + 1
    local id = m.nextId
    obj.getId = function() return id end
    for k, v in pairs(props) do set(k, v) end
    m.objects[id] = obj
    m.sent = m.sent + 1
    return obj
  end
  for kind in pairs(FIELDS) do m["create" .. kind] = function(p) return make(kind, p) end end
  m.removeObject = function(id) local had = m.objects[id] ~= nil m.objects[id] = nil return had end
  m.clear = function() m.objects = {} end
  m.getObjectsCount = function() local n = 0 for _ in pairs(m.objects) do n = n + 1 end return n end
  m.getEyePosition = function() return unpack(m.eye) end
  m.getGuiSize = function() return unpack(m.size) end
  m.texts = function(gui)
    local out = {}
    for _, o in pairs(m.objects) do
      if o.kind == "Text" and (o.props.gui or false) == gui then out[o.props.content] = o end
    end
    return out
  end
  return m
end

---------------------------------------------------------------------------
-- hud
---------------------------------------------------------------------------

local hud = require("ui.hud")
local util = require("core.util")
local Overlay = require("ui.overlay")

local function sample()
  return {
    online = true,
    map = { entities = {
      { kind = "main", id = 1, name = "Main", x = 0, y = 64, z = 0, status = "ok" },
      { kind = "building", id = 5, name = "Smelter", x = 100, y = 64, z = 0, status = "offline" },
      { kind = "building", id = 6, name = "Crushers", x = 0, y = 64, z = -50, status = "crit" },
      { kind = "building", id = 7, name = "Farm", x = 9, y = 64, z = 9, status = "warn" },
      { kind = "building", id = 8, name = "Store", x = 1, y = 64, z = 1, status = "ok" },
      { kind = "building", id = 9, name = "Lost", status = "offline" },
      { kind = "gps", id = 3, name = "GPS", x = 5, y = 200, z = 5, status = "offline" },
    } },
    health = { gauges = {
      { name = "node5:s_0", status = "stopped", severity = 2, text = "Stopped: Smelter" },
      { name = "node6:s_0", status = "over", severity = 2, text = "Overstressed: Crushers 9/8 SU" },
      { name = "node7:s_0", status = "high", severity = 1, text = "High stress: Farm 95%" },
      { name = "s_1", status = "ok", severity = 0, text = "Mixers" },
    } },
    alerts = { items = { { label = "Iron Ingot", count = 12, threshold = 64, low = true },
      { label = "Coal", count = 900, threshold = 64, low = false } } },
    runs = { { id = "order:1", state = "sending", text = "sending Bread: 3/64 out" } },
  }
end
local function settings(over)
  local cfg = util.copy(hud.DEFAULTS)
  for k, v in pairs(over or {}) do cfg[k] = v end
  return cfg
end
local function texts(lines)
  local out = {}
  for _, l in ipairs(lines) do out[#out + 1] = l.text end
  return table.concat(out, "|")
end

test("corner display: problems, low stock and orders", function()
  eq(texts(hud.lines(sample(), settings())),
    "4 problems, 1 low|Smelter: offline|Lost: offline|Overstressed: Crushers 9/8 SU|High stress: Farm 95%"
    .. "|Low: Iron Ingot 12/64|Sending Bread: 3/64 out")
end)

test("corner display: each section can be switched off, long ones are cut", function()
  eq(texts(hud.lines(sample(), settings({ problems = false, orders = false }))),
    "4 problems, 1 low|Low: Iron Ingot 12/64")
  eq(texts(hud.lines(sample(), settings({ status = false, lowStock = false, orders = false, maxLines = 2 }))),
    "Smelter: offline|+3 more")
  eq(texts(hud.lines({ online = true }, settings())), "All good")
  eq(texts(hud.lines({ online = false, map = sample().map }, settings())), "No link to main")
end)

test("corner display stays on screen in every corner", function()
  local lines = hud.lines(sample(), settings())
  for _, corner in ipairs({ "top-left", "top-right", "bottom-left", "bottom-right" }) do
    local items = hud.panel(lines, settings({ corner = corner, textSize = 0.75 }), 480, 270)
    local p = items[1].props
    assert(p.x - p.sizeX / 2 >= 0 and p.x + p.sizeX / 2 <= 480, corner .. " x")
    assert(p.y - p.sizeY / 2 >= 0 and p.y + p.sizeY / 2 <= 270, corner .. " y")
    eq(p.x > 240, corner:find("right") ~= nil, corner)
    eq(p.y > 135, corner:find("bottom") ~= nil, corner)
  end
  eq(#hud.panel(lines, settings({ corner = "off" }), 480, 270), 0)
  eq(#hud.panel(lines, settings({ corner = "top-right" }), nil, nil), 0, "screen size unknown")
end)

test("only buildings in trouble for a while are marked, offline ones at once", function()
  local since = {}
  local t = hud.troubled(sample())
  eq(#t, 4)
  local first = hud.settled(t, since, 100, 6)
  eq(#first, 2)
  eq(first[1].name, "Smelter")
  eq(#hud.settled(t, since, 107, 6), 4)
  hud.settled({}, since, 108, 6)
  eq(next(since), nil, "forgotten once fine")
end)

test("markers face the wearer and keep their size on screen", function()
  local cfg = settings()
  local b = { { id = 6, name = "Crushers", x = 0, y = 64, z = -50, level = "bad", why = "overstressed" } }
  local function name(eye)
    for _, i in ipairs(hud.markers(b, cfg, eye)) do if i.key == "name6" then return i.props end end
  end
  near(name({ x = 0.5, y = 66.5, z = 0 }).rotY, 0, "from the south")
  near(name({ x = 50, y = 66.5, z = -49.5 }).rotY, 90, "from the east")
  near(name({ x = 0.5, y = 66.5, z = -90 }).rotY, 180, "from the north")
  -- Looking down on it: the sign tips up towards the wearer.
  near(name({ x = 0.5, y = 106.5, z = -9.5 }).rotX, 315)
  near(name({ x = 0.5, y = 66.5, z = 50.5 }).fontSize, 2 * name({ x = 0.5, y = 66.5, z = 0.5 }).fontSize)
  -- Right underneath / inside it: no NaN.
  for _, i in ipairs(hud.markers(b, cfg, { x = 0.5, y = 66.5, z = -49.5 })) do
    for k, v in pairs(i.props) do assert(v == v, k) end
  end
end)

test("markers: warnings, unknown positions, other dimensions, hidden overlay", function()
  local data = sample()
  local all = hud.troubled(data)
  local view = { eye = { x = 0, y = 65, z = 0 }, dimension = "minecraft:overworld" }
  local function marked(cfg, v)
    local out = {}
    for _, i in ipairs(hud.items(data, cfg, v or view, all)) do
      if i.key:match("^name") then out[#out + 1] = i.props.content end
    end
    return table.concat(out, ",")
  end
  eq(marked(settings()), "Smelter,Crushers")
  eq(marked(settings({ markWarnings = true })), "Smelter,Crushers,Farm")
  eq(marked(settings({ markers = false })), "")
  eq(marked(settings(), { eye = view.eye, dimension = "minecraft:the_nether" }), "")
  eq(#hud.items(data, settings({ show = false }), view, all), 0)
end)

---------------------------------------------------------------------------
-- Block finder
---------------------------------------------------------------------------

local BlockFinder = require("services.block_finder")
local FinderPage = require("ui.glasses_finder")

local DEBRIS = "minecraft:ancient_debris"

-- A world with `blocks` ("x,y,z" -> block id), scanned like the mod does: a
-- cube around the eyes' block, offsets from the eyes to block centres, tags
-- with the registry in front.
local TAGS = { ["minecraft:deepslate_diamond_ore"] = "c:ores/diamond", ["minecraft:diamond_ore"] = "c:ores/diamond",
  ["mekanism:tin_ore"] = "c:ores/tin", ["minecraft:coal_ore"] = "c:ores/coal" }
local function newScanner(blocks, where)
  local s = { scans = 0, limit = 16 }
  s.scanBlocks = function(r)
    s.scans = s.scans + 1
    if r > s.limit then return nil, "Radius is exceed max value" end
    local e = where()
    local out = { { name = "minecraft:netherrack", x = 0.1, y = -1, z = 0.2, tags = {} } }
    for key, id in pairs(blocks) do
      local x, y, z = key:match("(%-?%d+),(%-?%d+),(%-?%d+)")
      x, y, z = tonumber(x), tonumber(y), tonumber(z)
      if math.max(math.abs(x - math.floor(e.x)), math.abs(y - math.floor(e.y)), math.abs(z - math.floor(e.z))) <= r then
        local tags = {}
        if TAGS[id] then tags = { ["minecraft:block/c:ores"] = true, ["minecraft:block/" .. TAGS[id]] = true } end
        out[#out + 1] = { name = id, tags = tags, x = x + 0.5 - e.x, y = y + 0.5 - e.y, z = z + 0.5 - e.z }
      end
    end
    if s.after then s.after() end
    return out
  end
  return s
end

local function keysOf(finder)
  local out = {}
  for k in pairs(finder.found) do out[#out + 1] = k end
  table.sort(out)
  return table.concat(out, " ")
end

local function finderFor(cfg, dimension)
  local f = BlockFinder.new()
  f:look(BlockFinder.active(cfg or BlockFinder.defaults(), dimension or "minecraft:the_nether"))
  return f
end
local function preset(key)
  for _, t in ipairs(BlockFinder.PRESETS) do if t.key == key then return t end end
end
local function labels(targets)
  local out = {}
  for _, t in ipairs(targets) do out[#out + 1] = t.label end
  return table.concat(out, "|")
end
local HERE = { x = 0.5, y = 16, z = 0.5 }
local function here() return HERE end

test("finder: exact blocks, also at negative positions and while walking", function()
  local eye = { x = -10.3, y = 16.62, z = -7.99 }
  local blocks = { ["-15,14,-8"] = DEBRIS, ["-1,20,3"] = DEBRIS, ["40,14,0"] = DEBRIS }
  local s = newScanner(blocks, function() return eye end)
  local f = finderFor()
  f:scan(s, function() return eye end, 0)
  eq(keysOf(f), "-1,20,3 -15,14,-8")
  s.after = function() eye = { x = eye.x + 0.5, y = eye.y, z = eye.z - 0.5 } end   -- sprinting
  f:scan(s, function() return eye end, 5)
  eq(keysOf(f), "-1,20,3 -15,14,-8")
  local n = f:nearest(eye, 1)
  eq(#n, 1)
  eq(n[1].x, -15)
  eq(#f:nearest(eye), 2)
end)

test("finder: dug out disappears, out of range is remembered", function()
  local eye = { x = 0.5, y = 16, z = 0.5 }
  local function where() return eye end
  local blocks = { ["3,15,0"] = DEBRIS, ["-14,15,0"] = DEBRIS }
  local s, f = newScanner(blocks, where), finderFor()
  f:scan(s, where, 0)
  blocks["3,15,0"] = nil
  eye = { x = 8.5, y = 16, z = 0.5 }
  f:scan(s, where, 5)
  eq(keysOf(f), "-14,15,0")
end)

test("finder: scans only when that can tell something new", function()
  local blocks = {}
  local s, f = newScanner(blocks, here), finderFor()
  eq(f:due(HERE, 0), true, "first")
  f:scan(s, here, 0)
  eq(f:due(HERE, 100), false, "standing still")
  eq(f:due({ x = 9, y = 16, z = 0 }, 1), false, "too soon")
  eq(f:due({ x = 9, y = 16, z = 0 }, 4), true, "moved")
  blocks["2,16,0"] = DEBRIS
  f:scan(s, here, 10)
  eq(f:due(HERE, 14), false, "next to debris, just looked")
  eq(f:due(HERE, 16), true, "next to debris")
end)

test("finder: falls back to the free range, a cooldown is no error", function()
  local s, f = newScanner({ ["5,16,0"] = DEBRIS }, here), finderFor()
  s.limit = 8
  eq(f:scan(s, here, 0), false)
  assert(f.error)
  eq(f:due(HERE, 4), true)
  eq(f:scan(s, here, 4), true)
  eq(keysOf(f), "5,16,0")
  eq(f.error, nil)
  f:scan({ scanBlocks = function() return nil, "scanBlocks is on cooldown" end }, here, 8)
  eq(f.error, nil)
  eq(f.radius, 8)
end)

test("finder: ores in any stone, shriekers, and debris only in the Nether", function()
  local cfg = BlockFinder.defaults()
  eq(#BlockFinder.active(cfg, "minecraft:overworld"), 0)
  eq(#BlockFinder.active(cfg, nil), 0)
  BlockFinder.toggle(cfg, preset("diamond"))
  BlockFinder.toggle(cfg, preset("shrieker"))
  local s = newScanner({ ["1,16,0"] = "minecraft:deepslate_diamond_ore", ["2,16,0"] = "minecraft:diamond_ore",
    ["3,16,0"] = "minecraft:sculk_shrieker", ["4,16,0"] = "mekanism:tin_ore" }, here)
  local f = finderFor(cfg, "minecraft:overworld")
  f:scan(s, here, 0)
  eq(keysOf(f), "1,16,0 2,16,0 3,16,0")
  eq(f.found["2,16,0"].target.key, "diamond")
  -- Switching one off drops its finds and looks again.
  BlockFinder.toggle(cfg, preset("diamond"))
  f:look(BlockFinder.active(cfg, "minecraft:overworld"))
  eq(keysOf(f), "3,16,0")
  eq(f:due(HERE, 4), true)
  cfg.on = false
  eq(#BlockFinder.active(cfg, "minecraft:overworld"), 0)
end)

test("finder: search offers presets, blocks seen nearby and any name", function()
  local cfg = BlockFinder.defaults()
  local f = finderFor(cfg)
  eq(labels(f:search(cfg, "SCULK")), 'Sculk shrieker|Sculk sensor|Any "sculk"')
  eq(labels(f:search(cfg, "ti")), "")
  f:scan(newScanner({ ["1,16,0"] = "mekanism:tin_ore", ["1,17,0"] = "create:brass_casing" }, here), here, 0)
  local tin = f:search(cfg, "tin")[1]
  eq(tin.label, "Tin ore")
  eq(tin.tag, "c:ores/tin")
  eq(f:search(cfg, "brass c")[1].id, "create:brass_casing")
  -- On: joins the list and is found. Off: leaves it again.
  BlockFinder.toggle(cfg, tin)
  eq(#f:search(cfg, ""), #BlockFinder.PRESETS + 1)
  f:look(BlockFinder.active(cfg, "minecraft:overworld"))
  f:scan(newScanner({ ["1,16,0"] = "mekanism:tin_ore" }, here), here, 5)
  eq(keysOf(f), "1,16,0")
  BlockFinder.toggle(cfg, tin)
  eq(#cfg.added, 0)
  eq(cfg.targets[tin.key], nil)
  -- Text that Lua patterns would trip over.
  f:search(cfg, "%[a")
  local any = f:search(cfg, "brass_c")
  BlockFinder.toggle(cfg, any[#any])
  f:look(BlockFinder.active(cfg, "minecraft:overworld"))
  f:scan(newScanner({ ["1,17,0"] = "create:brass_casing" }, here), here, 9)
  eq(keysOf(f), "1,17,0")
end)

test("finder: common blocks are capped and don't hide rare ones", function()
  local cfg = BlockFinder.defaults()
  BlockFinder.toggle(cfg, preset("coal"))
  BlockFinder.toggle(cfg, preset("diamond"))
  local blocks = { ["14,16,0"] = "minecraft:diamond_ore" }
  for x = -5, 5 do for y = 11, 21 do for z = -5, 5 do blocks[x .. "," .. y .. "," .. z] = "minecraft:coal_ore" end end end
  local f = finderFor(cfg, "minecraft:overworld")
  f:scan(newScanner(blocks, here), here, 0)
  local c = settings({ finder = cfg })
  local view = { finds = f:nearest(HERE), several = true }
  eq(#view.finds, BlockFinder.MAX_EACH + 1)
  local boxes, diamond = 0, false
  for _, i in ipairs(hud.finds(view, c, HERE)) do
    if i.type == "Box" then boxes = boxes + 1 end
    if i.key == "find14,16,0" then diamond = true end
  end
  eq(boxes, 24)
  local function labelled(n)
    c.finder.labels = n
    local count = 0
    for _, i in ipairs(hud.finds(view, c, HERE)) do if i.type == "Text" then count = count + 1 end end
    return count
  end
  eq(BlockFinder.defaults().labels, 3)
  eq(labelled(0), 0) eq(labelled(3), 3) eq(labelled(99), 24)
  assert(diamond, "the diamond glows too")
  eq(texts(hud.finderLines(view, c)), "Coal ore: 200+, nearest 1m|Diamond ore: 1, nearest 14m")
end)

test("finder: drawn on the block in its colour and strength, without main too", function()
  local cfg = settings()
  cfg.finder.opacity = 0.1
  cfg.finder.colours.debris = "cyan"
  local view = { eye = HERE, dimension = "minecraft:the_nether",
    finder = { finds = { { x = 3, y = 15, z = -4, distance = 5.4, target = preset("debris") } } } }
  local items = {}
  for _, i in ipairs(hud.items({ online = false }, cfg, view, {})) do items[i.key] = i.props end
  local box = items["find3,15,-4"]
  eq(box.x, 3.5) eq(box.y, 15.5) eq(box.z, -3.5) eq(box.depthTest, false)
  eq(box.opacity, 0.1) eq(box.color, 0x33cccc)
  eq(items["far3,15,-4"].content, "5m")
  eq(items.line1.content, "Ancient debris: 1, nearest 5m")
  eq(items.line2.content, "No link to main")
  view.finder = { finds = {} }
  eq(hud.items({ online = false }, cfg, view, {})[2].props.content, "Finder: nothing nearby")
end)

test("finder: a distance limit hides finds, then forgets them", function()
  local eye = { x = 0.5, y = 16, z = 0.5 }
  local function where() return eye end
  local cfg = BlockFinder.defaults()
  local f = finderFor(cfg)
  local s = newScanner({ ["-10,16,0"] = DEBRIS, ["2,16,0"] = DEBRIS }, where)
  f:look(f.active, 8)
  f:scan(s, where, 0)
  f:forget(eye)
  eq(#f:nearest(eye), 1, "the far one is hidden")
  eq(#f:nearest({ x = -3.5, y = 16, z = 0.5 }), 2, "a few steps closer it shows without a scan")
  eye = { x = 19.5, y = 16, z = 0.5 }
  f:forget(eye)
  eq(keysOf(f), "", "both well past the limit")
  -- A higher limit looks again at once; no limit keeps everything.
  eye = { x = 0.5, y = 16, z = 0.5 }
  f:scan(s, where, 5)
  eq(f:due({ x = 3, y = 16, z = 0.5 }, 9), false)
  f:look(f.active, 9999)
  eq(f:due({ x = 3, y = 16, z = 0.5 }, 9), true)
  eye = { x = 900, y = 16, z = 0.5 }
  f:forget(eye)
  eq(#f:nearest(eye), 2)
end)

test("finder page: colours, glow, search and going back", function()
  local cfg, saves, back = BlockFinder.defaults(), 0, 0
  local p = FinderPage.new({ cfg = cfg, finder = BlockFinder.new(),
    save = function() saves = saves + 1 end, back = function() back = back + 1 end })
  p:open()
  p:key("enter")
  eq(cfg.on, false)
  p:key("down") p:key("right")
  eq(cfg.opacity, 0.3)
  p:key("left") p:key("left") p:key("left") p:key("left") p:key("left")
  eq(cfg.opacity, 0.6, "wraps around")
  p:key("down") p:key("right")
  eq(cfg.labels, 5)
  p:key("left") p:key("left") p:key("left")
  eq(cfg.labels, 0)
  p:key("left")
  eq(cfg.labels, 99, "wraps around")
  p:key("down") p:key("right")
  eq(cfg.distance, 48)
  p:key("down") p:key("right")
  eq(cfg.colours.debris, "red")
  p:key("left") p:key("left")
  eq(cfg.colours.debris, "lightGray")
  p:touch({ index = 6 })
  eq(cfg.targets.diamond, true)
  p:touch({ index = 6, part = "colour" })
  eq(cfg.colours.diamond, "cyan")
  for ch in ("shr"):gmatch(".") do p:char(ch) end
  p:key("enter")
  eq(cfg.targets.shrieker, true)
  local before = saves
  p:key("up") p:key("down")
  eq(saves, before, "moving saves nothing")
  p:key("backspace") p:key("backspace", true) p:key("backspace", true) p:key("backspace", true)
  eq(p.query, "")
  eq(back, 0, "holding it down doesn't leave")
  p:key("backspace")
  p:touch("back")
  eq(back, 2)
end)

---------------------------------------------------------------------------
-- Prospecting
---------------------------------------------------------------------------

local Prospector = require("services.prospector")
local ProspectPage = require("ui.glasses_prospect")
local OVER = "minecraft:overworld"

-- chunkAnalyze like the mod: names and counts for the chunk at the wearer.
local function newCounter(world, where)
  local s = { counts = 0 }
  s.chunkAnalyze = function()
    s.counts = s.counts + 1
    local e = where()
    local out = world[math.floor(e.x / 16) .. "," .. math.floor(e.z / 16)] or { ["minecraft:iron_ore"] = 100 }
    if s.after then s.after() end
    return out
  end
  return s
end

-- Walks along x through chunks from .. to.
local function survey(p, world, from, to)
  local eye
  local s = newCounter(world, function() return eye end)
  for x = from, to do
    eye = { x = x * 16 + 3, y = 70, z = 5 }
    assert(p:due(eye, x * 100))
    assert(p:scan(s, function() return eye end, function() return OVER end, x * 100))
  end
  return eye, s
end

test("prospecting: the same ore whatever stone or mod it is in", function()
  for name, ore in pairs({ ["minecraft:deepslate_iron_ore"] = "iron", ["minecraft:nether_quartz_ore"] = "quartz",
    ["create:zinc_ore"] = "zinc", ["minecraft:ancient_debris"] = "debris", ["x:end_stone_ore"] = "stone",
    ["ae2:certus_quartz_ore"] = "certus_quartz", ["x:end_stone_tin_ore"] = "tin" }) do
    eq(Prospector.oreOf(name), ore, name)
  end
  eq(Prospector.target("iron").label, "Iron ore")
  eq(Prospector.target("certus_quartz").label, "Certus Quartz ore")
end)

test("prospecting: rich means well above usual, once enough chunks are counted", function()
  local cfg, saved = Prospector.defaults(), {}
  local p = Prospector.new(saved)
  p:enter(OVER)
  local world = { ["-3,0"] = { ["minecraft:iron_ore"] = 400, ["minecraft:deepslate_iron_ore"] = 200,
    ["minecraft:coal_ore"] = 900, ["minecraft:diamond_ore"] = 2 } }
  local eye = survey(p, world, -3, 5)
  eq(p:learning(), 1)
  eq(#p:view(eye, cfg).near, 0, "too early to tell")
  eye = survey(p, world, 6, 6)
  local v = p:view(eye, cfg)
  eq(v.learning, 0) eq(#v.here, 0) eq(#v.near, 1)
  eq(v.near[1].x, -40) eq(v.near[1].z, 8)
  eq(#v.near[1].rich, 1, "coal is off, 2 diamonds are too few")
  eq(v.near[1].rich[1].n, 600)
  near(v.near[1].rich[1].times, 4)
  v = p:view({ x = -40, y = 70, z = 8 }, cfg)
  eq(v.here[1].target.key, "iron") eq(#v.near, 0)
  cfg.times = 5
  eq(#p:view(eye, cfg).near, 0)
  eq(p:best("iron").n, 600) eq(p:best("iron").x, -40)

  -- Mined out: no longer the best, and the average doesn't move.
  world["-3,0"] = { ["minecraft:iron_ore"] = 10 }
  local back = { x = -45, y = 70, z = 5 }
  local s = newCounter(world, function() return back end)
  p:scan(s, function() return back end, function() return OVER end, 5000)
  near(p:usual("iron"), 150)
  eq(p:best("iron").n, 100)
  -- Glasses off and on, a portal and back, a restart in the same chunk.
  p:enter(nil) p:enter("minecraft:the_nether") p:enter(OVER)
  p:scan(s, function() return back end, function() return OVER end, 6000)
  eq(saved[OVER].chunks, 10)
  p = Prospector.new(saved) p:enter(OVER)
  p:scan(s, function() return back end, function() return OVER end, 10)
  eq(saved[OVER].chunks, 10)
end)

test("prospecting: counts again only when that can tell something new", function()
  local p = Prospector.new({})
  local eye = { x = 15, y = 70, z = -1 }
  local function where() return eye end
  local function dim() return OVER end
  eq(p:due(eye, 0), false, "dimension unknown")
  p:enter(OVER)
  local s = newCounter({}, where)
  eq(p:scan(s, where, dim, 0), true)
  eq(p:due(eye, 10), false) eq(p:due({ x = 16, y = 70, z = -1 }, 10), true) eq(p:due(eye, 31), true)
  s.after = function() eye = { x = 17, y = 70, z = -1 } end
  eye = { x = 15, y = 70, z = 40 }
  eq(p:scan(s, where, dim, 40), false, "crossed a border")
  s.after = nil
  eq(p:scan(s, where, function() return "minecraft:the_nether" end, 50), false, "went through a portal")
  eq(p:stats().chunks, 1)
  eq(p:scan({ chunkAnalyze = function() return nil, "scanBlocks is on cooldown" end }, where, dim, 60), false)
  eq(p.error, nil)
  p:scan({ chunkAnalyze = function() error("disabled") end }, where, dim, 60)
  assert(p.error:find("disabled"))
end)

test("prospecting: quiet unless there is something to say", function()
  local cfg = settings()
  local p = Prospector.new({}) p:enter(OVER)
  local world = { ["2,0"] = { ["minecraft:iron_ore"] = 600 }, ["12,0"] = { ["create:zinc_ore"] = 50 } }
  local eye = survey(p, world, 0, 4)
  eq(texts(hud.prospectLines(p:view(eye, cfg.prospect), cfg)), "Prospecting: 5/10 chunks")
  eye = survey(p, world, 5, 12)
  local function drawn(e)
    local out = {}
    for _, i in ipairs(hud.items({ online = false }, cfg,
        { eye = e, dimension = OVER, prospect = p:view(e, cfg.prospect) }, {})) do
      if i.type == "Text" then out[#out + 1] = i.props.content end
    end
    return table.concat(out, "|")
  end
  eq(drawn(eye), "Rich chunk! Zinc ore: 50, 13.0x usual|No link to main")
  eq(drawn({ x = 72, y = 40, z = 8 }), "No link to main|Iron ore: 600|rich chunk - 32m")
  cfg.prospect.marks = false
  eq(drawn({ x = 72, y = 40, z = 8 }), "No link to main")
end)

test("prospecting page: ores, how rich, and where the best chunk is", function()
  local cfg, saves, back = Prospector.defaults(), 0, 0
  local p = Prospector.new({}) p:enter(OVER)
  local page = ProspectPage.new({ cfg = cfg, finder = BlockFinder.defaults(), prospector = p,
    eye = function() end, save = function() saves = saves + 1 end, back = function() back = back + 1 end })
  page:open()
  eq(page:hint(), "Walk through 10 more chunks")
  survey(p, { ["3,0"] = { ["mekanism:tin_ore"] = 70 } }, 0, 3)
  page:key("down") page:key("right")
  eq(cfg.times, 3)
  page:key("left") page:key("left") page:key("left")
  eq(cfg.times, 4, "wraps around")
  local rows = page:rows()
  eq(rows[#rows].target.label, "Tin ore", "an ore seen here joins the list")
  page:touch({ index = #rows })
  eq(cfg.ores.tin, true)
  eq(page:hint(), "Best chunk: 70 at x 56, z 8")
  eq(saves, 5)
  page:key("backspace", true) eq(back, 0) page:key("backspace") eq(back, 1)
end)

---------------------------------------------------------------------------
-- Overlay
---------------------------------------------------------------------------

test("overlay sends only what changed, and starts over after a wipe", function()
  local m = newModule()
  local canvas = Overlay.new(m)
  local function item(content) return { { key = "a", type = "Text", props = { gui = true, x = 1, content = content } } } end
  canvas:draw(item("one"))
  eq(m.sent, 1)
  clock = clock + 1
  canvas:draw(item("one"))
  eq(m.sent, 1, "nothing changed")
  canvas:draw(item("two"))
  eq(m.sent, 2)
  assert(m.texts(true).two)
  eq(select(2, next(m.objects)).glideY, 0, "rotation doesn't glide")
  m.clear()                       -- glasses taken off
  clock = clock + 1
  canvas:draw(item("two"))
  assert(m.texts(true).two, "drawn again")
  canvas:draw({})
  eq(m.getObjectsCount(), 0)
end)

test("overlay names the problem on mod versions before 0.8.2", function()
  local ok, err = pcall(Overlay.draw, Overlay.new(newModule(true)),
    { { key = "a", type = "Text", props = { gui = true, content = "x" } } })
  eq(ok, false)
  assert(tostring(err):find("0.8.2a"), err)
end)

---------------------------------------------------------------------------
-- The file set
---------------------------------------------------------------------------

local function ioFs()
  return {
    combine = function(a, b) return (a .. "/" .. b):gsub("//+", "/") end,
    getDir = function(p) return p:match("^(.*)/[^/]*$") or "" end,
    exists = function(p) local f = io.open(p) if f then f:close() end return f ~= nil end,
    isDir = function() return false end,
    makeDir = function() end,
    getSize = function() return 0 end,
    open = function(p, mode)
      local f = io.open(p, mode:sub(1, 1))
      return f and { readAll = function() return f:read("*a") end, close = function() f:close() end }
    end,
  }
end

test("remotes get the glasses app and everything it needs", function()
  fs = ioFs()
  package.loaded["core.pocketfiles"], package.loaded["core.nodefiles"] = nil, nil
  local pocketfiles = require("core.pocketfiles")
  local have = {}
  for _, p in ipairs(pocketfiles.list("./factoryos")) do
    assert(fs.exists("./factoryos/" .. p), "missing " .. p)
    have[p] = true
  end
  for _, p in ipairs({ "apps/glasses.lua", "apps/pocket.lua", "adapters/glasses.lua", "ui/hud.lua",
      "ui/overlay.lua", "ui/glasses_settings.lua", "services/block_finder.lua",
      "ui/glasses_finder.lua", "services/prospector.lua", "ui/glasses_prospect.lua" }) do assert(have[p], p) end
end)

test("startup picks the app for the computer it runs on", function()
  local startup = require("core.pocketfiles").STARTUP
  local function runs(env)
    local ran
    env.shell = { run = function(p) ran = p return true end }
    env.print = function() end
    local f = assert(loadstring(startup))
    setfenv(f, env)()
    return ran
  end
  eq(runs({ pocket = {} }), "/factoryos/apps/pocket.lua")
  eq(runs({ smartglasses = {} }), "/factoryos/apps/glasses.lua")
  eq(runs({}), nil)
end)

---------------------------------------------------------------------------
-- The whole app
---------------------------------------------------------------------------

test("app: connects, draws, hides on the hotkey, survives taking the glasses off", function()
  local m = newModule()
  local worn, saved, printed = true, {}, {}
  local dimension = "minecraft:overworld"
  local scanner = newScanner({ ["4,60,0"] = DEBRIS, ["6,60,0"] = "minecraft:sculk_shrieker" }, function()
    return { x = m.eye[1], y = m.eye[2], z = m.eye[3] } end)
  local fsMock = ioFs()
  fsMock.combine = function(a, b) return ((a .. "/" .. b):gsub("//+", "/")) end
  fs = fsMock
  shell = { getRunningProgram = function() return "factoryos/apps/glasses.lua" end }
  local lastScan, tooSoon = -10, 0
  local function cooldown(fn) return function(...)
    if clock - lastScan < 2 then tooSoon = tooSoon + 1 return nil, "scanBlocks is on cooldown" end
    lastScan = clock
    return fn(...)
  end end
  local counter = newCounter({ ["20,0"] = { ["minecraft:iron_ore"] = 500 } }, function() return { x = m.eye[1], z = m.eye[3] } end)
  scanner.scanBlocks = cooldown(scanner.scanBlocks)
  scanner.chunkAnalyze = cooldown(counter.chunkAnalyze)
  smartglasses = { isEquipped = function() return worn end,
    getOwner = function() return { dimension = dimension } end }
  local modules = { ["advancedperipherals:overlay"] = m }
  peripheral = {
    getNames = function() return { "back", "left" } end,
    hasType = function(n, t) return n == "left" and t == "geo_scanner" end,
    wrap = function(n) return n == "left" and scanner or nil end,
    call = function(side, fn, id)
      assert(side == "back")
      if fn == "getModule" then return modules[id] end
      return fn == "hasModule"
    end,
  }
  local rows = {}
  local x, y = 1, 1
  term = { getSize = function() return 39, 13 end, clear = function() for i in pairs(rows) do rows[i] = nil end end, isColour = function() return true end,
    setCursorPos = function(a, b) x, y = a, b end, setBackgroundColor = function() end,
    setTextColor = function() end, setVisible = function() end,
    write = function(s)
      local r = rows[y] or (" "):rep(39)
      rows[y] = r:sub(1, x - 1) .. s .. r:sub(x + #s)
      x = x + #s
    end }
  term.current = function() return term end
  window = { create = function() return term end }
  os.date = function() return "12:00" end
  os.getComputerID = function() return 20 end
  local queue, timers, nextTimer = {}, {}, 0
  os.startTimer = function(s) nextTimer = nextTimer + 1 timers[nextTimer] = clock + s return nextTimer end
  os.cancelTimer = function(id) timers[id] = nil end
  os.queueEvent = function(...) queue[#queue + 1] = { ... } end
  os.pullEventRaw = coroutine.yield
  table.pack = table.pack or function(...) return { n = select("#", ...), ... } end
  sleep = function(s) local id = os.startTimer(s) repeat local e, i = coroutine.yield() until e == "timer" and i == id end

  -- Main, answering like services/api.lua and services/map.lua.
  local data, client, NetMock = sample(), nil, {}
  local asked = {}
  local replies = { ["map.list"] = function() return data.map end, ["alerts.list"] = function() return data.alerts end,
    ["health.list"] = function() return data.health end, ["runs.list"] = function() return { runs = data.runs } end }
  NetMock.new = function(opts)
    client = { state = "offline", opts = opts }
    function client:open(name) self.modem = name return true end
    function client:isOpen() return self.modem ~= nil end
    function client:connect() self.state = "online" self.onState("online") end
    function client:supports(op) return replies[op] ~= nil end
    function client:request(op, _, cb) asked[op] = (asked[op] or 0) + 1 cb(true, replies[op]()) end
    function client:tick() end
    function client:onMessage() end
    return client
  end
  local cfgStore, savedProspects
  local mocks = {
    ["core.net"] = { Client = NetMock },
    ["core.devices"] = { find = function() return {}, "top" end },
    ["core.auth"] = { init = function() return {} end },
    ["core.log"] = { init = function() end, info = function() end, warn = function() end,
      error = function(f, ...) printed[#printed + 1] = f:format(...) end },
    ["core.config"] = { init = function() end, load = function(name, d) if name == "prospects" then return d end cfgStore = d d.debris = true return d end,
      save = function(name, d) if name == "prospects" then savedProspects = d else saved = d end end },
    ["core.updater"] = { CHECK_SECONDS = 10, NOTICE_SECONDS = 3, new = function() return { check = function() end } end },
    ["core.pocketlink"] = { new = function() return { tick = function() end } end },
  }
  for k, v in pairs(mocks) do package.loaded[k] = v end
  package.loaded["core.app"] = nil

  -- parallel.waitForAny + the event loop, driven by step().
  local tasks
  parallel = { waitForAny = function(...)
    tasks = {}
    for i, fn in ipairs({ ... }) do tasks[i] = coroutine.create(fn) end
    coroutine.yield("started")
  end }
  local function send(...)
    for _, t in ipairs(tasks) do
      if coroutine.status(t) ~= "dead" then
        local ok, err = coroutine.resume(t, ...)
        assert(ok, err)
      end
    end
  end
  local app = coroutine.create(assert(loadfile("factoryos/apps/glasses.lua")))
  assert(coroutine.resume(app))
  assert(tasks, "app didn't start: " .. coroutine.status(app))
  send()
  local function run(seconds)
    local stop = clock + seconds
    while true do
      while #queue > 0 do send(unpack(table.remove(queue, 1))) end
      local id, at
      for i, t in pairs(timers) do if not at or t < at or (t == at and i < id) then id, at = i, t end end
      if not at or at > stop then break end
      timers[id] = nil
      clock = math.max(clock, at)
      send("timer", id)
    end
    clock = stop
  end

  run(8)
  eq(table.concat(printed, ";"), "", "errors")
  assert(m.texts(true)["4 problems, 1 low"], "corner display")
  assert(m.texts(false).Smelter and m.texts(false).Crushers and not m.texts(false).Farm, "markers")
  assert(rows[13]:find("Connected"), rows[13])
  assert(asked["map.list"] <= 4, "polls gently")

  -- Main's health push clears the crushers.
  data.map.entities[3].status = "ok"
  data.health.gauges[2].severity = 0
  client.opts.onEvent("health", data.health)
  client.opts.onEvent("notice", { text = "Running again" })
  run(1)
  assert(not m.texts(false).Crushers and m.texts(false).Smelter, "marker gone")

  send("glasses_key_pressed", "key.keyboard.g", 100)
  eq(m.getObjectsCount(), 0, "hidden")
  eq(saved.show, false)
  send("glasses_key_pressed", "key.keyboard.g", 100)
  assert(m.texts(true)["3 problems, 1 low"], "shown again")

  eq(saved.debris, nil, "old setting moved")
  -- Row 5 is "Corner display": tapping it moves the panel.
  send("mouse_click", 1, 5, 5)
  eq(cfgStore.corner, "top-right")
  run(1)
  assert(m.texts(true)["3 problems, 1 low"].props.x > 240, "moved right")

  worn = false
  m.clear()
  run(2)
  worn = true
  run(2)
  assert(m.texts(false).Smelter, "back after putting them on again")

  -- Off to the Nether: debris instead of building markers.
  eq(scanner.scans, 0, "no scans in the overworld")
  dimension = "minecraft:the_nether"
  run(5)
  assert(m.texts(true)["Ancient debris: 1, nearest 6m"], "debris line")
  assert(m.texts(false)["6m"] and not m.texts(false).Smelter, "debris marked, buildings not")
  assert(scanner.scans <= 3, "scans gently: " .. scanner.scans)
  dimension = "minecraft:overworld"
  run(5)
  assert(m.texts(false).Smelter and not m.texts(false)["6m"], "back home")

  -- The finder page: search for shriekers and switch them on.
  send("mouse_click", 1, 5, 2)
  run(1)
  assert(rows[2]:find("Type to search"), rows[2])
  assert(rows[5]:find("Labels.*closest 3"), rows[5])
  assert(rows[6]:find("Distance.*32 blocks"), rows[6])
  assert(rows[7]:find("Ancient debris"), rows[7])
  for ch in ("shriek"):gmatch(".") do send("char", ch) end
  run(1)
  assert(rows[2]:find("Search: shriek_", 1, true), rows[2])
  assert(rows[3]:find("Sculk shrieker") and rows[3]:find("off"), rows[3])
  send("key", "enter", false)
  run(5)
  assert(rows[3]:find("on"), rows[3])
  eq(saved.finder.targets.shrieker, true)
  assert(m.texts(true)["Sculk shrieker: 1, nearest 8m"], "shrieker line")
  assert(m.texts(false)["8m"], "shrieker marked")
  for _ = 1, 6 do send("key", "backspace", false) end
  run(1)
  if os.getenv("SHOW") then for i = 1, 13 do print(rows[i]) end end
  send("mouse_click", 1, 2, 2)
  run(1)
  assert(rows[2]:find("Block finder") and rows[3]:find("Prospecting") and rows[4]:find("Show overlay"), rows[2])

  -- Riding along: every chunk gets counted while the finder keeps looking.
  local scans = scanner.scans
  for cx = 11, 20 do
    m.eye = { cx * 16 + 8, 65, 8 }
    run(8)
  end
  assert(scanner.scans > scans, "the finder still gets its turn")
  assert(m.texts(true)["Rich chunk! Iron ore: 500, 3.7x usual"], "rich chunk line")
  assert(savedProspects[OVER].chunks >= 11, "kept for next time")
  send("mouse_click", 1, 5, 3)
  run(1)
  for _ = 1, 7 do send("key", "down", false) end
  run(1)
  if os.getenv("SHOW") then for i = 1, 13 do print(rows[i]) end end
  assert(rows[10]:find("Iron ore%s+500/136%s+on"), rows[10])
  assert(rows[13]:find("Best chunk: 500 at x 328, z 8"), rows[13])
  send("mouse_click", 1, 2, 2)
  m.eye = { 0, 65, 0 }
  run(6)
  eq(tooSoon, 0, "scans never collide")

  client.state = "searching"
  run(35)
  assert(m.texts(true)["No link to main"], "says when main is gone")
  assert(not m.texts(false).Smelter, "no stale markers")
  assert(m.texts(false)["8m"], "the finder needs no main")

  modules["advancedperipherals:overlay"] = nil
  send("glasses_module_detach", "advancedperipherals:overlay")
  assert(rows[13]:find("Overlay Module"), rows[13])
  eq(table.concat(printed, ";"), "", "errors")
end)

print(("%d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
