# Network protocol

- rednet protocol `factoryos/<factory id>`, main hosts `factoryos-main/<factory id>`.
  Every message is signed and verified by `core/net.lua` (see [pairing](Setup-and-Pairing#2-factory-key-pairing)).
- Message shapes (`core/protocol.lua`, `fos = 1`):
  - Request: `{ kind="req", id, op, args }`
  - Response: `{ kind="res", id, ok, data | err }`
  - Event: `{ kind="evt", topic, data }`
- Clients `hello` to find main and its op list, then `sub { topics }` for pushes. Check
  `client:supports(op)` before using newer ops.

| Area | Ops | Registered in |
|---|---|---|
| built-in | `hello`, `sub`, `unsub` | `core/net.lua` |
| stock | `stock.list` | `services/api.lua` |
| actions | `actions.list`, `actions.run`, `actions.addresses`, `actions.request` | `services/api.lua` |
| orders / runs | `orders.place`, `orders.status`, `runs.list` | `services/api.lua` |
| system | `system.info`, `sound.mute`, `sound.test`, `alerts.list` | `services/api.lua` |
| health | `health.list` (includes `gps`) | `services/api.lua` |
| GPS | `gps.heartbeat`, `gps.status`, `gps.forget` | `services/gps.lua` |
| nodes | `nodes.report`, `nodes.gauges`, `nodes.list`, `nodes.detail` | `services/nodes.lua` |
| miners | `miners.report`, `miners.list` | `services/miners.lua` |
| code | `code.manifest { set? }`, `code.file { path, set? }` (sets `node`, `pocket`) | `services/codeserver.lua` |
| remotes | `remotes.heartbeat`, `remotes.list` | `services/remotes.lua` |
| map | `map.list` | `services/map.lua` |
| peripherals | `caps.list` (mods, attached capabilities, running features), `world.info` (`{ players?, environment? }`), `colony.info` ([MineColonies](MineColonies)) | `apps/main.lua`, `core/peripherals.lua` |
| monitors | `display.list`, `display.set { name, page?, scale? }`, `display.identify` | `ui/displays.lua` |

Topics pushed to subscribers: `stock`, `notice` (`{ level, text, sound? }`), `health`,
`runs`, `miners` (same as `miners.list`, after every report), `caps` (same as `caps.list`, whenever peripherals or features change). Payloads are documented at the top of `core/protocol.lua` and in each
service's header.

See also: [Extending](Extending) (adding an op), [Architecture](Architecture).
