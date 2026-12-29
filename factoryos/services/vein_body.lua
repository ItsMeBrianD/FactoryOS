-- services/vein_body.lua
-- Moves a turtle and always knows where it is, also after a restart in the
-- middle of a move.
--
-- Before every move the plan and the fuel level are written to a file. After
-- a restart the fuel level tells whether the move happened (a move costs one
-- fuel). A turn costs nothing, so one that was cut off leaves two headings:
-- `candidates` then holds both and the vein miner looks around to find out.
--
--   local body = Body.new({ path = "/factoryos/data/vein.pos" })
--   body:load()                  -- false when there is nothing saved
--   body.x, body.y, body.z, body.h     -- relative to the start; h 0-3 = N E S W
--   body:turnTo(h)
--   body:move(d) -> ok, reason   -- d = 0-3 the way it faces, 4 up, 5 down

local VeinMap = require("services.vein_map")
local DIRS = VeinMap.DIRS

local Body = {}
Body.__index = Body

function Body.new(opts)
  return setmetatable({ path = opts.path, x = 0, y = 0, z = 0, h = 0, candidates = nil }, Body)
end

local function fuel() return tonumber(turtle.getFuelLevel()) or -1 end   -- -1 = unlimited

--- Write where it is and what comes next: "-", "m<d>" (move), "t<heading>",
--- "r" (refuel), or "?x,y,z,h;..." (one of these: goUnsure).
function Body:save(plan)
  local f = fs.open(self.path, "w")
  if not f then error("can't write " .. self.path .. " (disk full?)", 0) end
  f.write(("%d %d %d %d %d %s"):format(self.x, self.y, self.z, self.h, fuel(), plan or "-"))
  f.close()
end

function Body:reset(h)
  self.x, self.y, self.z, self.h, self.candidates = 0, 0, 0, h or 0, nil
  self:save()
end

--- Read the file. Returns false when there is none. Sets `candidates` when
--- it can't be sure: { { x, y, z, h }, ... }; an empty list = no idea at all.
function Body:load()
  self.candidates = nil
  if not fs.exists(self.path) then return false end
  local f = fs.open(self.path, "r")
  local text = f.readAll() or ""
  f.close()
  local x, y, z, h, level, plan = text:match("^(%-?%d+) (%-?%d+) (%-?%d+) (%d) (%-?%d+) (%S+)")
  if not x then return false end
  self.x, self.y, self.z, self.h, level = tonumber(x), tonumber(y), tonumber(z), tonumber(h), tonumber(level)
  local now = fuel()
  if plan:sub(1, 1) == "m" then
    local d = DIRS[tonumber(plan:sub(2))]
    local moved = { self.x + d[1], self.y + d[2], self.z + d[3], self.h }
    if level < 0 or now < 0 then
      self.candidates = { { self.x, self.y, self.z, self.h }, moved }
    elseif now == level - 1 then
      self.x, self.y, self.z = moved[1], moved[2], moved[3]
    elseif now ~= level then
      self.candidates = {}
    end
  elseif plan:sub(1, 1) == "?" then
    self.candidates = {}
    for a, b, c, i in plan:gmatch("(%-?%d+),(%-?%d+),(%-?%d+),(%d)") do
      self.candidates[#self.candidates + 1] = { tonumber(a), tonumber(b), tonumber(c), tonumber(i) }
    end
  elseif plan == "r" then
    -- the level may have gone up; it didn't move
  elseif now ~= level then
    self.candidates = {}      -- moved or refuelled by someone else, or an older world
  elseif plan:sub(1, 1) == "t" then
    self.candidates = { { self.x, self.y, self.z, self.h }, { self.x, self.y, self.z, tonumber(plan:sub(2)) } }
  end
  return true
end

local function saveUnsure(self, ...)
  local text, had = {}, {}
  for _, list in ipairs({ ... }) do
    for _, c in ipairs(list) do
      local t = table.concat(c, ",")
      if not had[t] then had[t] = true text[#text + 1] = t end
    end
  end
  self:save("?" .. table.concat(text, ";"))
end

--- Turn right (d = nil) or move up / down (4, 5) while only a list of
--- candidates is known. Returns the new list, or nil when it couldn't move.
function Body:goUnsure(cands, d)
  local after = {}
  for i, c in ipairs(cands) do
    after[i] = d and { c[1], c[2] + DIRS[d][2], c[3], c[4] } or { c[1], c[2], c[3], (c[4] + 1) % 4 }
  end
  saveUnsure(self, cands, after)
  if d and not (d == 4 and turtle.up or turtle.down)() then after = nil end
  if not d then turtle.turnRight() end
  saveUnsure(self, after or cands)
  return after
end

function Body:turnTo(h)
  h = h % 4
  while self.h ~= h do
    local right = (h - self.h) % 4 ~= 3
    local to = (self.h + (right and 1 or 3)) % 4
    self:save("t" .. to)
    if right then turtle.turnRight() else turtle.turnLeft() end
    self.h = to
    self:save()
  end
end

function Body:move(d)
  if d < 4 then self:turnTo(d) end
  self:save("m" .. d)
  local go = d == 4 and turtle.up or d == 5 and turtle.down or turtle.forward
  local ok, why = go()
  if ok then self.x, self.y, self.z = self.x + DIRS[d][1], self.y + DIRS[d][2], self.z + DIRS[d][3] end
  -- With fuel the plan above is as good as this.
  if not ok or fuel() < 0 then self:save() end
  return ok, why
end

--- The turtle call for a direction: call("inspect", 4) = turtle.inspectUp().
--- Turns first when it has to.
function Body:call(name, d, ...)
  if d < 4 then
    self:turnTo(d)
    return turtle[name](...)
  end
  return turtle[name .. (d == 4 and "Up" or "Down")](...)
end

return Body
