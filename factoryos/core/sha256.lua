-- core/sha256.lua
-- SHA-256 and HMAC-SHA-256 in pure Lua, for signing FactoryOS network
-- messages (core/auth.lua).
--
--   sha256.digest(s)        -> 32-byte raw digest
--   sha256.hex(s)           -> 64 hex chars
--   sha256.hmac(key, s)     -> 32-byte raw MAC
--   sha256.hmacHex(key, s)  -> 64 hex chars
--   sha256.toHex(raw)       -> hex of any raw string
--
-- Uses CC:Tweaked's bit32 library. Plain Lua 5.1 (the test runner) has no
-- bit32, so a slower table-driven stand-in is built when it's missing.

local sha256 = {}

---------------------------------------------------------------------------
-- 32-bit operations
---------------------------------------------------------------------------

local bit = bit32
if not bit then
  -- Byte-wise lookup tables: each 32-bit op is four table lookups.
  local AND, XOR = {}, {}
  for a = 0, 255 do
    local ra, rx = {}, {}
    for b = 0, 255 do
      local r1, r2, p, x, y = 0, 0, 1, a, b
      for _ = 1, 8 do
        local xa, yb = x % 2, y % 2
        if xa == 1 and yb == 1 then r1 = r1 + p end
        if xa ~= yb then r2 = r2 + p end
        x, y, p = (x - xa) / 2, (y - yb) / 2, p * 2
      end
      ra[b], rx[b] = r1, r2
    end
    AND[a], XOR[a] = ra, rx
  end
  local function op(t, a, b)
    a, b = a % 4294967296, b % 4294967296
    local r, p = 0, 1
    for _ = 1, 4 do
      local x, y = a % 256, b % 256
      r = r + t[x][y] * p
      a, b, p = (a - x) / 256, (b - y) / 256, p * 256
    end
    return r
  end
  bit = {}
  function bit.band(a, b, c)
    local r = op(AND, a, b)
    if c then r = op(AND, r, c) end
    return r
  end
  function bit.bxor(a, b, c)
    local r = op(XOR, a, b)
    if c then r = op(XOR, r, c) end
    return r
  end
  function bit.bnot(a) return 4294967295 - a % 4294967296 end
  function bit.rshift(a, n) return math.floor(a % 4294967296 / 2 ^ n) end
  function bit.lshift(a, n) return (a * 2 ^ n) % 4294967296 end
  function bit.rrotate(a, n)
    a = a % 4294967296
    local lo = a % 2 ^ n
    return (a - lo) / 2 ^ n + lo * 2 ^ (32 - n)
  end
end

local band, bxor, bnot, rshift, rrotate = bit.band, bit.bxor, bit.bnot, bit.rshift, bit.rrotate
local byte, char, format, rep = string.byte, string.char, string.format, string.rep

local K = {
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
  0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
  0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
  0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
  0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
  0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
}

local W = {}

--- Mix one 64-byte block of `s` starting at `pos` into state H.
local function block(H, s, pos)
  for i = 1, 16 do
    local a, b, c, d = byte(s, pos, pos + 3)
    W[i] = ((a * 256 + b) * 256 + c) * 256 + d
    pos = pos + 4
  end
  for i = 17, 64 do
    local w15, w2 = W[i - 15], W[i - 2]
    local s0 = bxor(rrotate(w15, 7), rrotate(w15, 18), rshift(w15, 3))
    local s1 = bxor(rrotate(w2, 17), rrotate(w2, 19), rshift(w2, 10))
    W[i] = (W[i - 16] + s0 + W[i - 7] + s1) % 4294967296
  end
  local a, b, c, d, e, f, g, h = H[1], H[2], H[3], H[4], H[5], H[6], H[7], H[8]
  for i = 1, 64 do
    local S1 = bxor(rrotate(e, 6), rrotate(e, 11), rrotate(e, 25))
    local ch = bxor(band(e, f), band(bnot(e), g))
    local t1 = h + S1 + ch + K[i] + W[i]
    local S0 = bxor(rrotate(a, 2), rrotate(a, 13), rrotate(a, 22))
    local maj = bxor(band(a, b), band(a, c), band(b, c))
    h, g, f, e = g, f, e, (d + t1) % 4294967296
    d, c, b, a = c, b, a, (t1 + S0 + maj) % 4294967296
  end
  H[1] = (H[1] + a) % 4294967296
  H[2] = (H[2] + b) % 4294967296
  H[3] = (H[3] + c) % 4294967296
  H[4] = (H[4] + d) % 4294967296
  H[5] = (H[5] + e) % 4294967296
  H[6] = (H[6] + f) % 4294967296
  H[7] = (H[7] + g) % 4294967296
  H[8] = (H[8] + h) % 4294967296
end

local function be32(n)
  return char(rshift(n, 24) % 256, rshift(n, 16) % 256, rshift(n, 8) % 256, n % 256)
end

function sha256.digest(s)
  local H = { 0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
              0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19 }
  local len = #s
  local full = len - len % 64
  for pos = 1, full, 64 do block(H, s, pos) end
  -- Tail + padding: 0x80, zeros, 64-bit big-endian bit length.
  local bits = len * 8
  local tail = s:sub(full + 1) .. "\128"
    .. rep("\0", (55 - len % 64) % 64)
    .. be32(math.floor(bits / 4294967296)) .. be32(bits % 4294967296)
  for pos = 1, #tail, 64 do block(H, tail, pos) end
  local out = {}
  for i = 1, 8 do out[i] = be32(H[i]) end
  return table.concat(out)
end

function sha256.toHex(raw)
  return (raw:gsub(".", function(c) return format("%02x", byte(c)) end))
end

function sha256.hex(s) return sha256.toHex(sha256.digest(s)) end

local function xorPad(key, n)
  local out = {}
  for i = 1, 64 do out[i] = char(bxor(byte(key, i) or 0, n)) end
  return table.concat(out)
end

function sha256.hmac(key, s)
  if #key > 64 then key = sha256.digest(key) end
  return sha256.digest(xorPad(key, 0x5c) .. sha256.digest(xorPad(key, 0x36) .. s))
end

function sha256.hmacHex(key, s) return sha256.toHex(sha256.hmac(key, s)) end

return sha256
