# Development

All paths are relative to the save's `computercraft/` folder.

**Edit code only in `computer/1/factoryos`.** Pocket, node and GPS code all live here.
Other `computer/<id>` folders are installed copies.

**Install changes:** after editing, run:
```sh
./bump-version.sh
```
It does three things:
1. It runs `pair-computers.sh`. That copies main's `auth.cfg` to FactoryOS computers without
   a key, and gives pre-pairing nodes / GPS hosts main's node files once.
2. It copies main's pocket code into pocket folders. A pocket file that is newer than main's,
   or that main doesn't have, is left alone with a warning.
3. It writes the same token, `<git short hash>[+].<HHMMSS>`, to every
   `computer/*/factoryos/VERSION`. The hash is the `computer/1` repo's `HEAD`, and the `+`
   means that repo has uncommitted changes to tracked files (`VERSION` itself doesn't count).

Running computers then restart within about 10 s. Nodes and remotes pull the new code from
main. Arguments are ignored. It never touches `config/`, `data/` or `logs/`.

**Tests:** these are plain Lua 5.1 tests with mocks, so you don't need the game. Run them from
`computercraft/`. They read the code from `computer/1/factoryos`. On this machine Lua
comes from nix:
```sh
nix shell nixpkgs#lua5_1 -c sh -c 'for t in test/*_test.lua; do echo "== $t"; lua "$t" || break; done'
```

| Test | Covers |
|---|---|
| `auth_test.lua` | SHA-256/HMAC vectors, canonical encoding, sign/verify rejections, key create/rename/rotate, signed net over mock rednet |
| `craft_test.lua` | Craft actions: recipe helpers, `setCraftingRequest` args, validation, tracking, address reset |
| `display_test.lua` | Every monitor page + node status on 1x1..8x6: auto scale, nothing off-edge or overlapping (`DUMP=2x1` or `all`) |
| `multimonitor_test.lua` | Several monitors: defaults, picker, locked pages, text size, attach/detach, identify, chart page, `display.*` ops |
| `menu_test.lua` | Terminal menu: basic computer refused, every page at 51x19 and 39x13, clicks + keys, registry API |
| `editors_test.lua` | Number field, health editor, GPS hosts page |
| `picker_test.lua` | Item/address picker, recipe grid, action/address/alert editors |
| `pocket_test.lua` | Every pocket page at 26x20, menu, send bar, registry (`POCKET_ROOT` overrides the source dir) |
| `remote_test.lua` | Pocket provisioning, pocket file set, code server sets, pocket sync, remotes registry |
| `gps_test.lua` | Trilateration, coplanar hosts, OK/WARN/CRIT rules, heartbeats, mock locate |
| `map_test.lua` | Positions + offset, node reports, `map.list`, projection, Map page and pocket map |
| `reset_test.lua` | Reset wipe/restart, node reset token, no reset control on the monitor |
| `github_test.lua` | GitHub updates with mocked http: up to date, apply, partial / damaged downloads, rate limits, dev checkout, notify only, rollback, config/data untouched |

| `github_fetch_test.lua` | In this repo: run `lua test/github_fetch_test.lua` from `computer/1`. GitHub downloads on the real app loop: finish while peripheral calls swallow events, retries, errors end the check |
| `peripherals_test.lua` | In this repo: run `lua test/peripherals_test.lua` from `computer/1`. Optional peripherals: snake_case / camelCase types, attach / detach, mod detection + override, chat alerts and commands, players, environment, ME / RS storage, World / Storage pages and pocket World page, Peripherals menu |
| `miner_test.lua` | In this repo: run `lua test/miner_test.lua` from `computer/1` (about 12 s). Miner: tunnel hold against a simulated tracked miner, driving, lost parts, setup screens, sensors, main's side, map, Miners page, glasses lines, installer, the whole app (`DUMP=1` prints screens) |
| `vein_test.lua` | In this repo: run `lua test/vein_test.lua` from `computer/1`. Vein miner: a simulated turtle in veins with gaps, contraption that leaves or is full, Geo Scanner, restarts at random moments, built blocks, fuel, setup page and the whole app on a 39x13 screen (`STATS=1` prints coverage, `DUMP=1` screens, `ONLY=text` runs some) |
| `generators_test.lua` | In this repo: run `lua test/generators_test.lua` from `computer/1`. Generators: switching against a simulated network (load, overstress, no fuel, lost parts), fuel tanks, setup page, the whole node app, main's and pocket's screens (`DUMP=1` prints them) |
| `glasses_test.lua` | In this repo: run `lua test/glasses_test.lua` from `computer/1`. Smart glasses: corner display, markers, block finder, prospecting, overlay updates, remote file set, the whole app against mock glasses (fields of Advanced Peripherals 0.8.2a) |
| `colony_test.lua` | In this repo: run `lua test/colony_test.lua` from `computer/1`. MineColonies: Advanced Peripherals 0.7 and 0.8 field names, schedule, stock comparison, raid notices, node and main sources, Colony pages at every size (`DUMP=1` prints them) |
| `pocket_stock_test.lua` | In this repo: run `lua test/pocket_stock_test.lua` from `computer/1`. Pocket Stock page: no separate Order page, old saved page falls back to Stock, select then order by tap or key |
| `guidebook_test.lua` | In this repo, not the save folder: run `lua test/guidebook_test.lua` from `computer/1`. Printed guide up to date with `docs/`, 25x21 pages, one book (16 pages), contents, page ranges, paper / ink / tray pauses, Quick reference menu keys match the menu |

`DUMP=1` prints rendered screens in the display, menu, map and multimonitor tests.
`test/monitor_mock.lua` is the shared CC mock.

**Git:**
- `computer/1` is its own git repo. Commit FactoryOS changes there.
- **Docs:** this wiki is generated from `docs/` in the repo (GitHub wiki page names, links
  like `[Text](Page-Name)`). Edit it there, then run `scripts/publish-wiki.sh`. That
  clones the wiki repo, replaces its pages with `docs/*.md`, commits and pushes. `docs/` is
  never installed onto computers.
- **Guidebook:** `docs/guidebook.txt` lists the pages printed in the in-game guidebook
  (player pages only). After editing one, run `lua scripts/build-guide.lua`, which
  regenerates `factoryos/guide/guide.lua`. See [Printed guidebook](Guidebook).
- Per-install state is ignored: `factoryos/config/` (including the key in `auth.cfg`),
  `data/`, `logs/`, `VERSION`, `ROLE`, `SYNCED`, `REMOTE`, `COMMIT` and `.update/`. Never
  commit the key. Config files are written with their defaults on first start.
- `bump-version.sh` takes its version hash from the `computer/1` repo. The save's
  `computercraft/` folder is a separate repo that holds `test/` and the scripts
  (`bump-version.sh`, `pair-computers.sh`).
