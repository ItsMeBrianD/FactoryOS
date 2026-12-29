# Config and data files

All paths are under `/factoryos/`. Config files are Lua tables that are written with their
defaults on first load, and you can edit them in game (`edit /factoryos/config/main.cfg`).
`false` means "auto / unset".

| File | Computer | Holds |
|---|---|---|
| `config/auth.cfg` | all | Factory key `{ id, name, secret, created }`. **Secret, git-ignored.** |
| `config/main.cfg` | main | `monitor`, `stockTicker` (pins), `textScale`, `refreshSeconds` (5), `trendWindowSeconds`, `sort`, `page` (start tab), `monitors` (locked pages), `history`, `chartFromZero`, `pos`, `posOffset` |
| `config/actions.cfg` | main | `actions`, `addresses`, `defaultAddress` |
| `config/alerts.cfg` | main | `enabled`, `thresholds` `{ [item] = n }`, `remindMinutes`, `announceRestock` |
| `config/health.cfg` | main | `enabled`, `pollSeconds`, `warnPercent`, `graceSeconds`, `remindMinutes`, `announceRecovery`, `invertDirection`, `gauges` |
| `config/gps.cfg` | main | Known GPS hosts `{ [id] = { label, x, y, z } }` |
| `config/gps.cfg` | GPS host | The host's own position `{ x, y, z }` |
| `config/gps_host.cfg` | GPS host | `server`, `modem` |
| `config/nodes.cfg` | main | Known buildings `{ [id] = { name, pos, posSource } }` |
| `config/miners.cfg` | main | Known miners `{ [id] = { name, pos } }` (last position) |
| `config/miner.cfg` | miner | `name`, `server`, `modem`, `controllers`, `inputs`, `drive`, `turn`, `maxRpm`, `drillRpm`, `drillRamp`, `forward`, `hold` ([Miner](Miner#settings)) |
| `config/remotes.cfg` | main | Pocket remotes `{ uid, id, label, version, installedAt, lastSeen }`, `next` |
| `config/reset.cfg` | main | Current reset token |
| `config/sound.cfg` | all | `enabled`, `speaker`, `volume`, `cooldownSeconds`, `autoActions`, `cues` |
| `config/node.cfg` | node | `name`, `server`, `modem`, `monitor`, `textScale`, `resetToken`, `pos`, `posOffset` |
| `config/generators.cfg` | node | `gauge`, `startPercent`, `stopPercent`, `stopSeconds`, `keep`, `list` `{ relay, name, mode }`, `tanks` `{ tank, name, full, seen }`, `fuelWarn` ([Generators](Generators)) |
| `config/pocket.cfg` | pocket | `server`, `modem`, `refreshSeconds`, `timeout`, `sort`, `orderCount`, `page` |
| `config/glasses.cfg` | smart glasses | `show`, `corner`, `textSize`, `background`, `status`, `problems`, `lowStock`, `orders`, `miners`, `maxLines`, `markers`, `markWarnings`, `beams`, `markerSize`, `markerDelay`, `dimension`, `finder` (`on`, `opacity`, `labels`, `distance`, `targets`, `colours`, `added`), `prospect` (`on`, `times`, `marks`, `ores`), `server`, `modem` |
| `config/prospects.cfg` | smart glasses | Written by the glasses: per dimension, how many chunks were counted (`chunks`), ore totals (`sums`), the best chunks (`best`) |
| `data/history/` | main | Stock history tiers + `keys.txt` |
| `data/displays.dat` | main | Monitor page picks, per-monitor text sizes, and the chart item for unlocked monitors |
| `data/flow.dat` | node | Per-minute in/out counts |
| `logs/latest.log` | main, node, GPS | Log. The pocket uses `logs/pocket.log`, smart glasses `logs/glasses.log`. |
| `VERSION` | all | Version token. A change triggers a restart. |
| `config/vein.cfg` | vein miner | `name`, `server`, `modem`, `ore`, `look`, `range`, `gap`, `keepStone` ([Vein miner](Vein-Miner#settings)) |
| `data/vein.job`, `vein.map`, `vein.pos` | vein miner | The job, the blocks it knows and where it is, to carry on after a restart |
| `ROLE` | node / GPS / miner / pocket | `node`, `gps`, `miner`, `vein` or `pocket` |
| `SYNCED` | node / GPS / miner / pocket | Version last synced from main |
| `REMOTE` | pocket | Install token, which matches the remote to main's entry |
| `config/mods.cfg` | main | Optional mods: `advancedperipherals`, `toms_peripherals` = `"auto"` / `true` / `false`; `features` `{ ["ap.chat"] = false }` switches a feature off ([Advanced Peripherals](Advanced-Peripherals)) |
| `config/chat.cfg` | main | Chat Box: `enabled`, `prefix`, `levels`, `player`, `toast`, `range`, `commands`, `command`, `allow` |
| `config/players.cfg` | main | Player Detector: `range` (32), `pollSeconds`, `announce` |
| `data/mods.dat` | main | Mods detected so far and how (block, items, building node) |
| `config/github.cfg` | main | GitHub updates: `enabled`, `owner`, `repo`, `branch`, `autoApply`, `checkMinutes` |
| `COMMIT` | main | Commit installed from GitHub |
| `.update/` | main | GitHub update staging, backup, journal, rollback markers |
