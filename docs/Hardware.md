# Hardware

| Role | Computer | Needs | Optional |
|---|---|---|---|
| **Main** | **Advanced Computer** (gold). On a basic computer `apps/main.lua` prints an error and stops. | Ender modem (or wireless) for the network; Stock Ticker (on a wired modem or touching) | Monitors, disk drive, speaker, Redstone Requesters, Stressometers / Speedometers, Packagers / Frogports / Postboxes, a chest (for importing addresses from a clipboard) |
| **Pocket remote** | Advanced pocket computer (26x20 screen) | Ender (or wireless) modem upgrade | Speaker upgrade |
| **Building node** | Any computer in a building | Ender or wireless modem | Stressometers / Speedometers, a Stock Ticker, Packagers (in/out counts), a monitor, Redstone Relays on [generators](Generators) and their fuel tanks |
| **Miner** | The computer on a tracked Create: Offroad miner | Avionics Controller, Multi-Channel Cable Bus ([Miner](Miner)) | Ender modem (to report to main and get updates) |
| **Vein miner** | Mining turtle | Diamond pickaxe, fuel, a Portable Storage Interface ([Vein miner](Vein-Miner)) | Geo Scanner, ender modem (the installer needs it once) |
| **GPS host** | Any computer, at least 4 of them | Ender modem (a wireless modem works within range) | none |

Devices are found automatically (`core/devices.lua`): directly attached or on a wired
modem network (right-click the wired modem so it shows as `monitor_3`, etc.). You never
type sides or names. A config value can pin a specific peripheral if several match.

| Kind (`core/devices.lua`) | Used for |
|---|---|
| `monitor` | Monitor pages. Advanced (colour, touch) monitors are preferred, then the biggest. |
| `modem` | rednet. Wireless / ender modems are preferred. |
| `stock_ticker` | Create Stock Ticker: stock list, ticker sends |
| `redstone_requester` | Create Redstone Requester: `via = "requester"` sends and craft actions |
| `stressometer`, `speedometer` | Machine health gauges |
| `logistics` | Packager / Frogport / Postbox: shown on the Health page with their address |
| `speaker` | Sound cues (speaker block or pocket speaker upgrade) |
| `drive` | Disk drive on main: installer floppies and pocket remotes |
| `inventory` | Chest or barrel holding a Create clipboard, for importing addresses |

**Monitors:** main drives every monitor it can see, from 1x1 up to 8x6 blocks, each
showing its own page at its own text scale. Monitors can be added or removed while
it runs. A building node can have one monitor (status screen).

**Diagnostics:** `/factoryos/tools/probe` lists every peripheral with its types and
methods (full output in `logs/probe.txt`). `/factoryos/tools/clipboard` dumps what CC
can read from a clipboard in an attached chest. Mod method names live in one
`METHODS` table per adapter (`adapters/*.lua`), so a Create API rename is a one-line fix.

Next: [Setup and pairing](Setup-and-Pairing).
