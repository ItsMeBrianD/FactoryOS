-- services/vein_miner.lua
-- A mining turtle that digs out one whole ore vein and unloads into a Create
-- contraption (a minecart contraption, a train, ...) through a Portable
-- Storage Interface (PSI).
--
-- A turtle can't use the PSI on the contraption: assembled, that is part of an
-- entity. But a second PSI facing it is a normal inventory for as long as the
-- two are connected. So the turtle starts in the free block in front of the
-- contraption's PSI, facing away from it, and puts its own PSI in front of
-- itself (a placed PSI faces whoever placed it, so it faces the contraption
-- too). Back in the start block it can drop into it. When it is done it takes
-- its PSI along again.
--
-- The vein: it digs ore of one kind and keeps looking around it. Large iron
-- and copper veins are mostly tuff or granite with ore sprinkled in, so it
-- also tunnels through that, up to `gap` blocks away from known ore. With a
-- Geo Scanner (Advanced Peripherals) it sees 8 blocks through stone instead.
--
--   local miner = Miner.new({ cfg = cfg, dir = "/factoryos/data", onChange = fn, between = fn })
--   miner:loop()        -- run in its own coroutine; carries on after a restart
--   miner:start()  miner:comeBack()  miner:forget()
--   miner:status() -> { state, note, kind, mined, left, outside, used, size, fuel, depot, pos, scanner }

local log = require("core.log")
local Body = require("services.vein_body")
local VeinMap = require("services.vein_map")
local DIRS = VeinMap.DIRS

local Miner = {}
Miner.__index = Miner

Miner.PSI = "create:portable_storage_interface"
Miner.SCANNER = "advancedperipherals:geo_scanner"
Miner.SCAN_RADIUS = 8          -- free of charge up to here
Miner.EVENT = "vein_miner"     -- queued to wake the loop
Miner.SLOTS = 16

Miner.DEFAULTS = {
  ore = "first",        -- "first" (the first one it finds), "any", or a kind: "iron", "copper", ...
  look = "around",      -- where the ore is: "around" the start, or "up", "down", "left", "right", "ahead"
  range = 32,           -- never further than this from the start
  gap = 3,              -- blocks without ore it searches through
  keepStone = false,    -- false = throw stone, tuff, granite, ... away
}
Miner.SEEK_BLOCKS = 24         -- how far it tunnels to find the first ore

function Miner.new(opts)
  local self = setmetatable({
    cfg = opts.cfg, dir = opts.dir, onChange = opts.onChange or function() end,
    between = opts.between or function() end, onMined = opts.onMined,
    body = Body.new({ path = fs.combine(opts.dir, "vein.pos") }),
    state = "idle", note = nil, job = nil, map = nil, depot = nil, buffer = {},
  }, Miner)
  if not fs.exists(opts.dir) then fs.makeDir(opts.dir) end
  self:loadJob()
  return self
end

function Miner:path(name) return fs.combine(self.dir, name) end

function Miner:show(state, note)
  if state ~= self.state or note ~= self.note then
    if note ~= self.note or state == "error" then log.info("vein: %s%s", state, note and (": " .. note) or "") end
    self.state, self.note = state, note
    self.onChange()
  end
end

--- Stop with a message; the job stays, so Start carries on from here.
local function fail(text) error({ stop = text }, 0) end

---------------------------------------------------------------------------
-- The job on disk
---------------------------------------------------------------------------
-- vein.job  { phase = "place"|"seek"|"mine"|"back"|"done", face, kind, mined, range, gap, origin, ... }
-- vein.map  one line per block it learned about: "x y z letter"
-- vein.pos  where it is (services/vein_body.lua)

function Miner:saveJob()
  local f = fs.open(self:path("vein.job"), "w")
  if not f then fail("Can't save: the disk is full") end
  f.write(textutils.serialize(self.job))
  f.close()
end

function Miner:loadJob()
  local path = self:path("vein.job")
  if not fs.exists(path) then return end
  local f = fs.open(path, "r")
  local job = textutils.unserialize(f.readAll() or "")
  f.close()
  if type(job) ~= "table" or not job.phase then return end
  self.job = job
  self:newMap()
  if fs.exists(self:path("vein.map")) then
    f = fs.open(self:path("vein.map"), "r")
    for line in (f.readAll() or ""):gmatch("[^\n]+") do
      local x, y, z, c = line:match("^(%-?%d+) (%-?%d+) (%-?%d+) (%a)$")
      if x then
        x, y, z = tonumber(x), tonumber(y), tonumber(z)
        self.map:set(x, y, z, c == "o" and "u" or c)
        if c == "o" then self.map:link(VeinMap.key(x, y, z)) end
      end
    end
    f.close()
  end
  if job.phase == "done" then self.state = "done" end
end

function Miner:newMap()
  local job = self.job
  self.map = VeinMap.new({ range = job.range, gap = job.gap, back = job.face and (job.face + 2) % 4 })
  self.map.seeThrough = job.scanner == true
end

function Miner:learn(x, y, z, c)
  if self.map:set(x, y, z, c) then
    c = self.map:get(x, y, z)     -- "u" becomes "o" when it belongs to the vein
    self.buffer[#self.buffer + 1] = ("%d %d %d %s\n"):format(x, y, z, c)
  end
end

--- Write what it learned since the last time.
function Miner:flush()
  if #self.buffer == 0 then return end
  local f = fs.open(self:path("vein.map"), "a")
  if not f then fail("Can't save: the disk is full") end
  f.write(table.concat(self.buffer))
  f.close()
  self.buffer = {}
end

--- Forget the job (the turtle was picked up, or is lost).
function Miner:forget()
  for _, name in ipairs({ "vein.job", "vein.map", "vein.pos" }) do fs.delete(self:path(name)) end
  self.job, self.map, self.depot, self.buffer, self.running = nil, nil, nil, {}, false
  self.tracking = false
  self:show("idle")
end

---------------------------------------------------------------------------
-- Inventory
---------------------------------------------------------------------------

local function itemName(slot)
  local item = turtle.getItemDetail(slot)
  return item and item.name
end

local function find(test)
  for slot = 1, Miner.SLOTS do
    local name = itemName(slot)
    if name and test(name) then return slot end
  end
end

local function isModem(name) return name:find("^computercraft:wireless_modem") ~= nil end
local function isPickaxe(name) return name:find("pickaxe$") ~= nil end
local function isTool(name)
  return name == Miner.PSI or name == Miner.SCANNER or isModem(name) or isPickaxe(name)
    or name == "advancedperipherals:chunk_controller"
end

local function emptySlots()
  local n = 0
  for slot = 1, Miner.SLOTS do if turtle.getItemCount(slot) == 0 then n = n + 1 end end
  return n
end

local FUEL = { ["minecraft:coal"] = true, ["minecraft:charcoal"] = true, ["minecraft:coal_block"] = true,
  ["minecraft:lava_bucket"] = true, ["minecraft:blaze_rod"] = true, ["minecraft:dried_kelp_block"] = true }

local function fuel() return tonumber(turtle.getFuelLevel()) or math.huge end

--- Burn fuel it carries until there is enough. Returns whether there is.
function Miner:refuel(want)
  if fuel() >= want then return true end
  self.body:save("r")
  for slot = 1, Miner.SLOTS do
    if FUEL[itemName(slot) or ""] then
      turtle.select(slot)
      while fuel() < want and turtle.refuel(1) do end
    end
    if fuel() >= want then break end
  end
  self.body:save()
  return fuel() >= want
end

--- What the turtle has on each side. Puts a carried pickaxe on when there's none.
function Miner:equipment()
  local side = {}
  for _, s in ipairs({ "Left", "Right" }) do
    local item = turtle["getEquipped" .. s]()
    side[s] = item and item.name or false
  end
  local pick = side.Left and isPickaxe(side.Left) and "Left" or side.Right and isPickaxe(side.Right) and "Right"
  if not pick then
    local slot = find(isPickaxe)
    if not slot then return nil, "It has no pickaxe. Give it a diamond pickaxe" end
    pick = side.Left and not side.Right and "Right" or "Left"
    turtle.select(slot)
    if not turtle["equip" .. pick]() then return nil, "It can't use that pickaxe. Give it a diamond one" end
    side[pick] = "pickaxe"
  end
  self.hand = pick == "Left" and "Right" or "Left"       -- the side for modem / scanner
  local other = turtle["getEquipped" .. self.hand]()
  other = other and other.name
  -- Restarted halfway through a scan: put the modem back.
  if other == Miner.SCANNER then
    local slot = find(isModem)
    if slot then
      turtle.select(slot)
      turtle["equip" .. self.hand]()
      other = "modem"
    end
  end
  self.scanner = other == Miner.SCANNER or find(function(n) return n == Miner.SCANNER end) ~= nil
  return true
end

--- Throw stone and the like away (unless it's wanted).
function Miner:dropJunk()
  local b = self.body
  if self.cfg.keepStone or math.abs(b.x) + math.abs(b.y) + math.abs(b.z) < 4 then return end
  -- Never into something that might be a container.
  local d
  for _, try in ipairs({ 5, 4, b.h }) do
    local c = self.map:get(b.x + DIRS[try][1], b.y + DIRS[try][2], b.z + DIRS[try][3])
    if c and c ~= "w" then d = try break end
  end
  if not d then return end
  for slot = 1, Miner.SLOTS do
    if VeinMap.isJunk(itemName(slot) or "") then
      turtle.select(slot)
      b:call("drop", d)
    end
  end
end

---------------------------------------------------------------------------
-- Looking
---------------------------------------------------------------------------

--- Which ore to go for, once one is seen that fits the settings.
function Miner:choose(name)
  if self.job.kind then return end
  local kind, want = VeinMap.oreKind(name), self.cfg.ore
  if not kind or want ~= "first" and want ~= "any" and want ~= kind then return end
  self.job.kind = want == "any" and "any" or kind
  self:saveJob()
end

--- The ore to tell apart: the vein's, else the one asked for.
function Miner:wanted()
  return self.job.kind or self.cfg.ore ~= "first" and self.cfg.ore or nil
end

--- Look at the block in direction d. Returns its letter, name and data.
function Miner:inspect(d)
  local b = self.body
  local there, block = b:call("inspect", d)
  local x, y, z = b.x + DIRS[d][1], b.y + DIRS[d][2], b.z + DIRS[d][3]
  local name = there and block.name or nil
  if name and self.map:allowed(x, y, z) then self:choose(name) end
  local c = VeinMap.classify(name, there and block.tags, self:wanted())
  self:learn(x, y, z, c)
  self:flush()
  return c, name, block
end

--- Every heading where a scan's turtle-relative and world coordinates agree.
local function headingOf(blocks)
  local fits
  for h = 0, 3 do
    local f, r, ok, seen = DIRS[h], DIRS[(h + 1) % 4], true, false
    for _, b in ipairs(blocks) do
      if b.f and b.r and (b.x ~= 0 or b.z ~= 0) then
        seen = true
        if math.abs(b.x * f[1] + b.z * f[3] - b.f) > 0.1 or math.abs(b.x * r[1] + b.z * r[3] - b.r) > 0.1 then
          ok = false
          break
        end
      end
    end
    if ok and seen then
      if fits then return nil end
      fits = h
    end
  end
  return fits
end

--- Geo Scanner: the blocks within SCAN_RADIUS, or nil. Swaps the scanner
--- in for the modem and back.
function Miner:scan()
  if not self.scanner then return nil end
  local side = self.hand
  local on = turtle["getEquipped" .. side]()
  local slot
  if not (on and on.name == Miner.SCANNER) then
    slot = find(function(n) return n == Miner.SCANNER end)
    if not slot then self.scanner = false return nil end
    turtle.select(slot)
    if not turtle["equip" .. side]() then self.scanner = false return nil end
  end
  local name, blocks, why = side:lower(), nil, nil
  for _ = 1, 8 do
    -- Advanced Peripherals 0.8 calls it scanBlocks, 0.7 scan.
    local ok, a, b = pcall(peripheral.call, name, "scanBlocks", Miner.SCAN_RADIUS)
    if not ok or a == nil and b == nil then ok, a, b = pcall(peripheral.call, name, "scan", Miner.SCAN_RADIUS) end
    if ok and type(a) == "table" then blocks = a break end
    why = ok and b or a
    sleep(0.5)       -- 2 s between scans
  end
  if slot and on then
    turtle.select(slot)
    turtle["equip" .. side]()
  end
  if not blocks then
    log.warn("vein: the Geo Scanner doesn't work (%s), going on without", tostring(why))
    self.scanner, self.map.seeThrough = false, false
  end
  return blocks
end

--- Take a scan into the map: everything it doesn't list is air.
function Miner:learnScan(blocks)
  local b, r = self.body, Miner.SCAN_RADIUS
  local at, nearest, best = {}, nil, nil
  for _, block in ipairs(blocks) do
    if not block.notOnShip then
      local x, y, z = math.floor(block.x + 0.5), math.floor(block.y + 0.5), math.floor(block.z + 0.5)
      at[VeinMap.key(x, y, z)] = block
      if not self.job.kind and VeinMap.oreKind(block.name) and self.map:allowed(b.x + x, b.y + y, b.z + z) then
        local want, kind = self.cfg.ore, VeinMap.oreKind(block.name)
        local far = math.abs(x) + math.abs(y) + math.abs(z)
        if (want == "first" or want == "any" or want == kind) and (not best or far < best) then nearest, best = block, far end
      end
    end
  end
  if nearest then self:choose(nearest.name) end
  for x = -r, r do
    for y = -r, r do
      for z = -r, r do
        if x ~= 0 or y ~= 0 or z ~= 0 then
          local block = at[VeinMap.key(x, y, z)]
          self:learn(b.x + x, b.y + y, b.z + z,
            VeinMap.classify(block and block.name, block and block.tags, self:wanted()))
        end
      end
    end
  end
end

--- The first ore it sees is the vein: the closest one.
function Miner:adopt()
  local map, b = self.map, self.body
  if map.left > 0 or map.outside > 0 or self.job.mined > 0 or not self.job.kind then return end
  local best, far
  for k in pairs(map.loose) do
    local x, y, z = VeinMap.cell(k)
    local d = math.abs(x - b.x) + math.abs(y - b.y) + math.abs(z - b.z)
    if map:allowed(x, y, z) and (not best or d < far or d == far and k < best) then best, far = k, d end
  end
  if not best then return end
  map:link(best)
  local x, y, z = VeinMap.cell(best)
  self.buffer[#self.buffer + 1] = ("%d %d %d o\n"):format(x, y, z)
end

--- Look at the unknown blocks around it that matter. `all` = every one of them.
function Miner:look(all)
  local b, map = self.body, self.map
  local function matters(d)
    local x, y, z = b.x + DIRS[d][1], b.y + DIRS[d][2], b.z + DIRS[d][3]
    if map:get(x, y, z) then return false end
    return map:allowed(x, y, z) and (all or map:near(x, y, z)) or map:pastRange(x, y, z) and map:near(x, y, z)
  end
  local order = { 4, 5, b.h, (b.h + 1) % 4, (b.h + 2) % 4, (b.h + 3) % 4 }
  for _, d in ipairs(order) do
    if matters(d) then
      if self.scanner then
        local blocks = self:scan()
        if blocks then self:learnScan(blocks) break end
      end
      self:inspect(d)
    end
  end
  if all then self:adopt() end
  self:flush()
end

---------------------------------------------------------------------------
-- Digging and moving
---------------------------------------------------------------------------

--- Dig the block in direction d if it is a natural one. Returns false when
--- it must stay, or can't be dug.
function Miner:dig(d)
  local b = self.body
  local x, y, z = b.x + DIRS[d][1], b.y + DIRS[d][2], b.z + DIRS[d][3]
  if not self.map:allowed(x, y, z) then return false end
  for _ = 1, 40 do                      -- gravel and sand fall down again
    local c, name = self:inspect(d)
    if c == "a" then return true end
    if c == "w" then return false end
    local target = self.map:get(x, y, z) == "o"
    local ok, why = b:call("dig", d)
    if ok then
      if target or self.job.kind and VeinMap.oreKind(name) == self.job.kind then
        self.job.mined = (self.job.mined or 0) + 1
        self:saveJob()
        if self.onMined then self.onMined(name) end
        self.onChange()
      end
      self:learn(x, y, z, "a")
      self:flush()
    elseif tostring(why):find("No tool", 1, true) then
      fail("It can't dig: " .. tostring(why))
    elseif not b:call("detect", d) then
      self:learn(x, y, z, "a")          -- gone meanwhile
      return true
    else
      self:learn(x, y, z, "w")          -- protected, or too hard
      return false
    end
    sleep(0.05)
  end
  return false
end

--- One block in direction d, digging if needed. Returns false when that way is closed.
function Miner:step(d)
  local b = self.body
  local x, y, z = b.x + DIRS[d][1], b.y + DIRS[d][2], b.z + DIRS[d][3]
  for try = 1, 40 do
    if not self:dig(d) then return false end
    local ok, why = b:move(d)
    if ok then return true end
    why = tostring(why)
    if why:find("fuel", 1, true) then
      self:needFuel(50)
    elseif why:find("loaded", 1, true) then
      self:show("waiting", "The next chunk isn't loaded")
      sleep(5)
    elseif why:find("protected", 1, true) or why:find("border", 1, true) or why:find("world", 1, true)
        or why:find("to move", 1, true) then
      break
    else
      if try > 6 then self:show("waiting", "Something is in the way") end
      sleep(0.5)                        -- a mob or a player
    end
  end
  self:learn(x, y, z, "w")
  return false
end

function Miner:needFuel(want)
  while not self:refuel(want) do
    self:show("waiting", "Out of fuel: put coal into it")
    sleep(2)
  end
end

--- Walk to a cell. `stopBefore` = only up to the block next to it (then
--- returns the direction it is in). Returns false when there is no way.
--- `watch()` is asked after every step; true ends the walk early ("early").
function Miner:walk(goal, stopBefore, watch)
  local b = self.body
  for _ = 1, 200 do
    local way = self.map:path(b.x, b.y, b.z, goal)
    if not way then return false end
    local last = stopBefore and #way - 1 or #way
    local blocked = false
    for i = 1, last do
      if not self:step(way[i]) then blocked = true break end
      if watch and watch() then return "early" end
    end
    if not blocked then return stopBefore and way[#way] or true end
  end
  return false
end

local HOME = VeinMap.key(0, 0, 0)

function Miner:goHome()
  local b = self.body
  if b.x == 0 and b.y == 0 and b.z == 0 then return end
  if not self:walk(HOME) then fail("It can't find a way back to the depot") end
end

---------------------------------------------------------------------------
-- The depot
---------------------------------------------------------------------------

--- Slots of the contraption's storage: { used, size }; size 0 = not connected.
function Miner:readDepot()
  local ok, size = pcall(peripheral.call, "front", "size")
  local okList, list = pcall(peripheral.call, "front", "list")
  if not ok or type(size) ~= "number" then self.depot = nil return nil end
  local used = 0
  for _ in pairs(okList and list or {}) do used = used + 1 end
  self.depot = { used = used, size = size }
  return self.depot
end

--- Put the PSI down in front of the start, and learn from it which way is north.
function Miner:placeDepot()
  self:show("placing")
  local b = self.body
  local there, block = turtle.inspect()
  if not (there and block.name == Miner.PSI) then
    local slot = find(function(n) return n == Miner.PSI end)
    if not slot then fail("It has no Portable Storage Interface. Put one into it") end
    for _ = 1, 40 do
      there, block = turtle.inspect()
      local c = VeinMap.classify(there and block.name, there and block.tags, nil)
      if c == "a" then break end
      if c == "w" then fail("There is a block in front of it that it won't dig: " .. tostring(block.name)) end
      local ok, why = turtle.dig()
      if not ok then fail("It can't dig the block in front: " .. tostring(why)) end
      sleep(0.3)
    end
    turtle.select(find(function(n) return n == Miner.PSI end))
    local ok, why = turtle.place()
    if not ok then fail("It can't place the interface in front: " .. tostring(why)) end
    there, block = turtle.inspect()
  end
  -- It faces the turtle, so the turtle faces the other way.
  local facing = there and type(block.state) == "table" and VeinMap.HEADINGS[block.state.facing]
  if not facing then fail("The interface must stand upright in front of the turtle") end
  b:reset((facing + 2) % 4)
  self.job.face = b.h
  self:newMap()
  self.map:set(0, 0, 0, "a")
  self:learn(DIRS[b.h][1], 0, DIRS[b.h][3], "w")
  self:flush()
  self:saveJob()
end

--- Wait until a contraption is connected.
function Miner:waitForDepot(text)
  local waited = 0
  while true do
    local depot = self:readDepot()
    if depot and depot.size > 0 then return end
    local there, block = turtle.inspect()
    if not (there and block.name == Miner.PSI) then fail("Its interface in front of the start is gone") end
    if self.job.halt then
      self.job.halt = nil
      fail("Stopped while waiting for a contraption")
    end
    if waited >= 2 then self:show("waiting", text or "No contraption at the interface") end
    sleep(1)
    waited = waited + 1
    self.between()
  end
end

--- Go to the start and drop everything but tools and a stack of fuel into the PSI.
function Miner:unload(state)
  self:show(state or "unloading")
  self:goHome()
  self.body:turnTo(self.job.face)
  local keptFuel = false
  for slot = 1, Miner.SLOTS do
    local name = itemName(slot)
    local keep = name and isTool(name)
    if name and FUEL[name] and not keptFuel and self.job.kind ~= "coal" then keep, keptFuel = true, true end
    if name and not keep then
      while turtle.getItemCount(slot) > 0 do
        self:waitForDepot()
        turtle.select(slot)
        if not turtle.drop() then
          local depot = self:readDepot()
          if depot and depot.size > 0 then self:show("waiting", "The contraption is full") end
          sleep(2)
          self.between()
        else
          self:show(state or "unloading")
        end
      end
    end
  end
  self:readDepot()
  self.onChange()
end

---------------------------------------------------------------------------
-- After a restart
---------------------------------------------------------------------------

local LOST = "It lost track of where it is. Put it back in front of the contraption, then press F and Enter"

--- After a restart: is it where it thinks it is, and facing that way? The
--- blocks around it must fit the map. That settles a turn that was cut off,
--- and notices a turtle that was picked up and put down elsewhere.
function Miner:findItself()
  local b = self.body
  if self.tracking then return end
  local cands = b.candidates or { { b.x, b.y, b.z, b.h } }
  if #cands == 0 then fail(LOST) end
  self:show("waiting", "Finding out where it is")

  if self.scanner then
    local blocks = self:scan()
    local h = blocks and headingOf(blocks)
    if h then
      local fits = {}
      for _, c in ipairs(cands) do if c[4] == h then fits[#fits + 1] = c end end
      cands = fits
    end
  end

  local function letter(there, block)
    local c = VeinMap.classify(there and block.name, there and block.tags, self:wanted())
    return c == "u" and "o" or c
  end
  local best, up
  for _ = 1, 16 do
    local seen = { [4] = letter(turtle.inspectUp()), [5] = letter(turtle.inspectDown()) }
    for i = 0, 3 do
      seen[i] = letter(turtle.inspect())
      cands = b:goUnsure(cands)         -- four of them: the same headings again
    end
    local wrong, fits
    for _, c in ipairs(cands) do
      local n = 0
      for d = 0, 5 do
        local dir = DIRS[d < 4 and (c[4] + d) % 4 or d]
        local known = self.map:get(c[1] + dir[1], c[2] + dir[2], c[3] + dir[3])
        if known == "u" then known = "o" end
        if known and known ~= seen[d] then n = n + ((known == "a") ~= (seen[d] == "a") and 10 or 1) end
      end
      if not wrong or n < wrong then wrong, fits = n, { c } elseif n == wrong then fits[#fits + 1] = c end
    end
    -- One difference is fine: gravel falls, players place torches.
    if not wrong or wrong >= 20 then break end
    if #fits == 1 then best = fits[1] break end
    -- It looks the same every way: go up or down, where it has been, to a
    -- place that doesn't.
    cands = fits
    local function open(d)
      for _, c in ipairs(cands) do
        if self.map:get(c[1], c[2] + DIRS[d][2], c[3]) ~= "a" then return false end
      end
      return seen[d] == "a"
    end
    if up == nil then up = open(4) end
    if not open(up and 4 or 5) then break end
    cands = b:goUnsure(cands, up and 4 or 5)
    if not cands then break end
  end
  if not best then fail(LOST) end
  b.x, b.y, b.z, b.h, b.candidates = best[1], best[2], best[3], best[4], nil
  b:save()
  self.tracking = true
end

---------------------------------------------------------------------------
-- The job
---------------------------------------------------------------------------

local LOOK_DIRS = { up = function() return 4 end, down = function() return 5 end,
  left = function(h) return (h + 3) % 4 end, right = function(h) return (h + 1) % 4 end, ahead = function(h) return h end }

--- Find the first ore: around the start, then in the direction it was told.
function Miner:seek()
  self:show("searching")
  local map, b = self.map, self.body
  self:look(true)
  if map.left > 0 then return end
  local turn = LOOK_DIRS[self.cfg.look]
  if turn then
    local d = DIRS[turn(self.job.face)]
    for i = self.cfg.look == "ahead" and 2 or 1, math.min(Miner.SEEK_BLOCKS, self.job.range) do
      self.between()
      if self.job.comeBack then return end
      self:needFuel(i + 40)
      if emptySlots() < 2 then self:dropJunk() end
      if self:walk(VeinMap.key(d[1] * i, d[2] * i, d[3] * i), false, function()
        self:look(true)
        return map.left > 0
      end) == false then break end
      if map.left > 0 then return end
    end
  end
  local kind = self.cfg.ore
  local what = (kind == "first" or kind == "any") and "ore" or kind .. " ore"
  self.job.empty = turn and ("No %s that way"):format(what) or ("No %s next to it. Set where to look"):format(what)
end

--- Room for the next blocks and fuel for the way back, else a trip home.
function Miner:supplies()
  local b = self.body
  local home = math.abs(b.x) + math.abs(b.y) + math.abs(b.z)
  if emptySlots() < 2 then
    self:dropJunk()
    if emptySlots() < 3 then self:unload() end
  end
  if fuel() < home * 2 + 80 and not self:refuel(home * 2 + 400) and fuel() < home * 2 + 80 then
    self:show("returning", "Low on fuel")
    self:goHome()
    self:needFuel(home * 2 + 200)
  end
end

function Miner:mine()
  local map, b = self.map, self.body
  while not self.job.comeBack do
    self.between()
    self:supplies()
    self:show("mining")
    self:look()
    local goal, what = map:next(b.x, b.y, b.z)
    if not goal then break end
    local before = map.left
    if what == "dig" then
      local d = self:walk(goal, true, function() self:look() return map.left > before end)
      if d ~= "early" and (not d or not self:dig(d)) then map:skip(goal) end
    else
      local ok = self:walk(goal, false, function() self:look() return map.left > before end)
      if not ok or ok == true and map.look[goal] then map:skip(goal) end
    end
    self:flush()
  end
end

--- Carry on from wherever the job stands.
function Miner:work()
  local ok, why = self:equipment()
  if not ok then fail(why) end
  if self.job.phase == "place" then
    self.job.scanner = self.scanner
    self:needFuel(100)
    self:placeDepot()
    self:waitForDepot("Not connected: is the contraption's interface right behind it?")
    self:locate()
    self.job.phase, self.tracking = "seek", true
    self:saveJob()
  else
    self:findItself()
    self.map.seeThrough = self.scanner
  end
  if self.job.phase == "seek" then
    self:seek()
    self.job.phase = self.map.left > 0 and "mine" or "back"
    self:saveJob()
  end
  if self.job.phase == "mine" then
    self:mine()
    self.job.outside, self.job.phase = self.map.outside, "back"
    self:saveJob()
  end
  -- Unload the rest and take the interface along.
  self:unload("returning")
  local there, block = turtle.inspect()
  if there and block.name == Miner.PSI then
    if emptySlots() == 0 then fail("Its inventory is full: it can't pick up the interface") end
    turtle.dig()
  end
  self.job.phase = "done"
  self:saveJob()
  self:show("done", self.job.empty)
end

--- The start in world coordinates, when a wireless modem is on and GPS answers.
function Miner:locate()
  if not gps then return end
  local ok, x, y, z = pcall(gps.locate, 2)
  if ok and tonumber(x) then self.job.origin = { x = math.floor(x), y = math.floor(y), z = math.floor(z) } end
end

function Miner:loop()
  self.running = self.job ~= nil and self.job.phase ~= "done" and not self.job.stopped
  if self.running then self.body:load() end
  while true do
    while not self.running do
      if self.job and self.job.stopped and self.state == "idle" then self:show("error", self.job.stopped) end
      os.pullEvent(Miner.EVENT)
    end
    local ok, err = pcall(self.work, self)
    self.running = false
    if not ok then
      if tostring(err):find("Terminated", 1, true) then error(err, 0) end
      local text = type(err) == "table" and err.stop or tostring(err)
      if type(err) ~= "table" then log.error("vein: %s", text) end
      if self.job then
        self.job.stopped = text
        pcall(self.saveJob, self)
        pcall(self.flush, self)
      end
      self:show("error", text)
    end
  end
end

--- A new job, or carry on with one that stopped. Returns false while it runs.
function Miner:start()
  if self.running then return false end
  if self.job and self.job.phase ~= "done" then
    self.job.stopped = nil
    if self.job.phase == "place" then self.job.range, self.job.gap = self.cfg.range, self.cfg.gap end
    if not self.tracking then self.body:load() end
  else
    self:forget()
    self.job = { phase = "place", mined = 0, range = self.cfg.range, gap = self.cfg.gap }
    self:newMap()
  end
  self:saveJob()
  self.running = true
  os.queueEvent(Miner.EVENT)
  return true
end

--- Stop mining, unload and pack up.
function Miner:comeBack()
  if not self.job or not self.running then return false end
  if self.job.phase == "place" then
    self.job.halt = true
    return true
  end
  self.job.comeBack = true
  self:saveJob()
  return true
end

function Miner:status()
  local job, map, b = self.job or {}, self.map, self.body
  local used = Miner.SLOTS - emptySlots()
  local pos = job.origin and { x = job.origin.x + b.x, y = job.origin.y + b.y, z = job.origin.z + b.z } or nil
  local level = turtle.getFuelLevel()
  return { state = self.state, note = self.note, kind = job.kind, mined = job.mined or 0,
    left = map and map.left or 0, outside = job.outside or map and map.outside or 0,
    used = used, size = Miner.SLOTS, fuel = tonumber(level), depot = self.depot, pos = pos,
    running = self.running, comingBack = job.comeBack == true, phase = job.phase,
    scanner = self.scanner, heading = pos and b.h * 90 or nil }
end

--- What is ready and what is missing, for the setup page:
--- { { label, text, ok = true|false|nil }, ... } (nil = optional).
function Miner.checklist()
  local function has(test)
    for _, s in ipairs({ "Left", "Right" }) do
      local item = turtle["getEquipped" .. s]()
      if item and test(item.name) then return true end
    end
    return find(test) ~= nil
  end
  local level = fuel()
  local carried = find(function(n) return FUEL[n] end) ~= nil
  local function row(label, ok, good, bad, optional)
    return { label = label, text = ok and good or bad, ok = ok or (not optional and false or nil) }
  end
  return {
    row("Diamond pickaxe", has(isPickaxe), "ready", "missing"),
    row("Portable Storage Interface", find(function(n) return n == Miner.PSI end) ~= nil, "ready", "missing"),
    row("Fuel", level >= 500 or carried, level == math.huge and "not needed" or tostring(level), level .. ", add coal"),
    row("Geo Scanner", has(function(n) return n == Miner.SCANNER end), "ready", "optional", true),
    row("Wireless / ender modem", has(isModem), "ready", "optional", true),
  }
end

return Miner
