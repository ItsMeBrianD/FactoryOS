-- core/protocol.lua
-- The FactoryOS network protocol, shared by every computer on the network.
--
-- All traffic goes over rednet on this factory's protocol "factoryos/<id>"
-- (main hosts "factoryos-main/<id>"); core/net.lua signs every message with
-- the factory key and drops what doesn't verify (core/auth.lua adds
-- msg.auth = { f, s, ts, n, mac }). Every message is a table with `fos`
-- (protocol version) and `kind`:
--
--   request   { fos=1, kind="req", id=7, op="stock.list", args={...} }
--   response  { fos=1, kind="res", id=7, ok=true,  data=... }
--             { fos=1, kind="res", id=7, ok=false, err="..." }
--   event     { fos=1, kind="evt", topic="stock", data=... }
--
-- Ops are namespaced "<area>.<verb>" (stock.list, actions.run, ...). A
-- client discovers the main computer by broadcasting a "hello" request; the
-- reply lists every op and topic the server supports, so new features can
-- be added on the main computer without breaking older pocket computers.
--
-- Built-in ops (see core/net.lua):
--   hello                      -> { name, version, factory, ops = {...}, topics = {...} }
--                                 (factory = the factory's name, core/auth.lua)
--   sub    { topics = {...} }   -> { ttl = seconds }  (renew before ttl runs out)
--
-- Ops registered by services/api.lua:
--   stock.list  { sort?, query?, limit? } -> { items, kinds, total, updatedAt, error }
--   actions.list                         -> { actions = { {id,label,group,description,confirm,lastResult}, ... } }
--   actions.run { id }                   -> { message, sent }
--   actions.addresses                    -> { addresses = { "name", ... }, default = "name"|nil }
--   actions.request { item, count, address } -> { message, sent }   (ad-hoc, untracked)
--   orders.place { item, count, address? } -> { id, message, sent, status }
--                one-off send tracked like an action (sounds, status, address
--                reset); address defaults to the default address
--   orders.status { id }                -> { id, state, phase, text, item, sent, left, address }
--                state: "sending" | "done" | "failed" | "idle"
--   runs.list                           -> { runs = { status, ... } }
--                every action run / order still sending or showing a fresh
--                result, newest first; status = orders.status plus
--                { kind = "order"|"action", label, at, auto }
--   (actions.* ops exist only when services/actions.lua is installed;
--    check hello.ops before using them)
--
-- Ops registered by api.installSystem (main computer status, Info tab):
--   system.info -> { version, id, uptime, devices = { {label,text,ok}, ... },
--                    sound = { speaker, muted, volume }, alerts = { total, low, enabled } }
--   sound.mute  { muted? } -> sound   (no `muted` = toggle)
--   sound.test             -> { played }
--   alerts.list            -> { enabled, items = { {item,label,count,threshold,low,lowSeconds}, ... } }
--                             firing (low) alerts first, longest-running first
--
-- Ops registered by api.installHealth (services/health.lua):
--   health.list -> { enabled, summary = { total, ok, warn, bad },
--                    gauges = { {name,label,kind,status,severity,speed,stress,
--                                capacity,percent,minRpm,since,text,error}, ... },
--                    logistics = { {name,type,address}, ... }, updatedAt,
--                    gps = gps.status payload (main computers with GPS support) }
--
-- Ops for optional peripherals (apps/main.lua, core/peripherals.lua):
--   caps.list  -> { capabilities = { [capId] = count }, features = { [featureId] = true },
--                   mods = { [providerId] = { label, installed, source, setting } } }
--                 also pushed on the "caps" topic whenever it changes
--   world.info -> { players = { online, nearby, range, error }?,
--                   environment = { weather, daylight, moon, biome, dimension }? }
--   colony.info -> { colonies = { ... } }   MineColonies, read-only (services/colony.lua)
--
-- Ops for GPS hosts (apps/gps_host.lua; services/gps.lua):
--   gps.heartbeat { label, x, y, z, served, uptime, version } -> { heartbeatSeconds }
--                every 10 s; the first one registers the host
--   gps.status  -> { status = "ok"|"warn"|"bad"|"none"|"pending", text, severity,
--                    total, online, answered, fix = {x,y,z}|nil, checkedAgo,
--                    hosts = { {id,label,x,y,z,online,ageSeconds,served,uptime,
--                               version,answered,coordsOff}, ... } }
--   gps.forget { id } -> true    drop a host that's gone for good
--
-- Ops for building nodes (apps/node.lua; services/nodes.lua, services/codeserver.lua):
--   nodes.report { name, version, uptime, peripherals = { {name,type}, ... },
--                  gauges?, stock?, flow?, packagers?,
--                  generators? = { percent, problem, running, total,
--                    list = { {name,state,mode}, ... } }   (services/generators.lua)
--                  fuel? = { {name,state,percent,amount,minutes,fluid}, ... }   (services/fuel.lua)
--                  pos? = {x,y,z}, posSource? = "gps"|"manual"|"none" }
--                -> { reportSeconds, resetToken? }   (first report registers the node;
--                   a node that sees a new resetToken wipes its data, services/reset.lua)
--   nodes.gauges { gauges = { {name,kind,type,speed,stress,capacity,error}, ... } }
--                gauge readings between reports, sent when they change
--   nodes.colony { colony = payload|false }   MineColonies data read by a node's
--                Colony Integrator (services/colony_reader.lua)
--   nodes.list   -> { nodes = { {id,name,online,version,ageSeconds,uptime,kinds,total,
--                                inPerMin,outPerMin,packagers,gauges,health,pos,posSource}, ... } }
--   nodes.detail { id } -> one nodes.list entry + { stock, flow = { m10, m60, series },
--                          packagers, generators, fuel, gauges, peripherals }   (services/flow.lua)
--   code.manifest -> { version, files = { {path,size,sum}, ... }, bytes }
--   code.file { path } -> { path, content }   node code, see core/nodefiles.lua
--
-- Factory map (services/map.lua; monitor page "map", pocket Buildings > Map):
--   map.list -> { entities = { {kind = "building"|"miner"|"gps"|"main", id, name, x, y, z,
--                               status = "ok"|"warn"|"crit"|"offline",
--                               source = "gps"|"manual"|"host"|nil}, ... }, main = entity }
--               x/y/z are nil when the position is unknown
--
-- Ops for miners (apps/miner.lua, apps/vein.lua; services/miners.lua has the fields):
--   miners.report { name, version, state, hold?, pos?, cargo?, warnings, ... } -> true
--   miners.list   -> { miners = { report + { id, online, ageSeconds }, ... } }
--
-- Ops for the main computer's monitors (ui/displays.lua, pages in views/pages.lua):
--   display.list -> { monitors = { {name,w,h,scale,page,title,auto,locked,
--                                   scaleSetting,scaleSource,scaleLocked}, ... },
--                     pages = { {id,title}, ... } }
--                auto = true: a default page; locked = true: page set in main.cfg `monitors`;
--                scale = text scale in use; scaleSetting = "auto" | number;
--                scaleSource = "config" | "saved" | "auto"; scaleLocked: set in main.cfg
--   display.set { name, page?, scale? } -> same as display.list   (kept in data/displays.dat)
--                page: refused for locked monitors; scale: number (0.5 - 5) or "auto",
--                refused when main.cfg sets that monitor's textScale
--   display.identify { name?, seconds? } -> { count }
--                shows each monitor's name, page and size big on it (all when no name)
--
-- Topics (server -> subscribers):
--   stock    same payload as stock.list (unfiltered), sent after each refresh
--   notice   { level = "info"|"warn"|"error", text = "...", sound = cue? }
--            `sound` is a services/sound.lua cue name ("lowStock", "restocked")
--            that a controller with a speaker may play; low-stock alerts
--            (services/alerts.lua) are sent this way, and so are machine
--            health alerts (cues machineAlarm / machineWarn / machineOk).
--   health   same payload as health.list, sent whenever a gauge changes
--   runs     same payload as runs.list, sent whenever a run starts, moves,
--            finishes or fades out (and once more when the last one clears)
--   miners   same payload as miners.list, sent after every miners.report

local protocol = {}

-- Base names; the ones in use carry the factory id (auth.protocol(), auth.hostname()).
protocol.NAME = "factoryos"
protocol.VERSION = 1
protocol.HOSTNAME = "factoryos-main"

local function base(kind)
  return { fos = protocol.VERSION, kind = kind }
end

function protocol.request(id, op, args)
  local m = base("req")
  m.id, m.op, m.args = id, op, args or {}
  return m
end

function protocol.reply(id, ok, payload)
  local m = base("res")
  m.id, m.ok = id, ok and true or false
  if ok then m.data = payload else m.err = tostring(payload or "failed") end
  return m
end

function protocol.event(topic, data)
  local m = base("evt")
  m.topic, m.data = topic, data
  return m
end

--- Returns the message kind if `msg` looks like a FactoryOS message we can
--- understand, otherwise nil.
function protocol.kindOf(msg)
  if type(msg) ~= "table" or type(msg.fos) ~= "number" then return nil end
  if msg.fos > protocol.VERSION then return nil end
  if msg.kind == "req" and type(msg.op) == "string" then return "req" end
  if msg.kind == "res" and msg.id ~= nil then return "res" end
  if msg.kind == "evt" and type(msg.topic) == "string" then return "evt" end
  return nil
end

return protocol
