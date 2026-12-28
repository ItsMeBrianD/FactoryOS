# Extending FactoryOS

**Monitor page:** write `views/<name>_view.lua` with `draw(screen)` and
`touch(id) -> bool`, then add this in `views/pages.lua`:
```lua
pages.register({ id = "power", title = "Power", order = 60,
  tab = { label = "Power", short = "Pwr" },           -- optional: also a tab on "tabs"
  available = function(ctx) return ctx.power ~= nil end,  -- optional
  create = function(ctx) return PowerView.new({ power = ctx.power }) end })
```
Optional fields: `minW`/`minH`, `ownsHeader()`, `leave()`. See `ui/pages.lua`. Put new
services into `pageCtx` in `apps/main.lua`.

**Main terminal menu entry:** create the service in `apps/main.lua`, add it to
`menuCtx`, then:
```lua
require("ui.menu_registry").register({ section = "GPS", id = "gps.x", label = "...",
  key = "x", order = 20, detail = function(ctx) return "..." end,
  run = function(ctx) ... end })
-- a section of its own:
require("ui.menu_registry").section({ id = "power", label = "Power", key = "w", order = 55,
  run = function(ctx) ... end })
```
- A new section id creates the section.
- Draw with `ui/menu.lua` (`Menu.page`, `Menu.confirm`, `Menu.prompt`, `Menu.message`).
- Return `Menu.EXIT` to leave the menu.
- Wrap editors in `ctx.edit(fn)` so the updater waits.
- Built-in entries never replace one you registered first.
- Examples: `ui/factory_menu.lua`, `ui/remotes_menu.lua`, `ui/map_menu.lua`.

**Pocket page:** write `views/pocket_<name>.lua` with `new(ctx)` returning
`draw(s, top, height)`, `status()`, `touch(id)`, `key(code)`, `char(ch)` and `capturesText()`.
Optional methods: `list`, `subtitle()`, `attention()`, `onData()`, `refresh(force)`,
`onShow()`, `tick()`, `back()`, `hidesRunBar()`. Then add this in `views/pocket_pages.lua`:
```lua
pages.register({ id = "power", label = "Power", order = 75, view = require("views.pocket_power") })
```
Use `require` (not a path string) so the pocket file set picks the view up automatically.

**Protocol op:** in a service, add `server:handle("area.verb", function(args, ctx) ... end)`,
plus `server:topic("name")` / `server:publish("name", data)` for pushes. Document it at the
top of `core/protocol.lua`. On the pocket, check `client:supports("area.verb")`.

**Node / GPS host / miner module:** add its path to `nodefiles.FILES` in `core/nodefiles.lua`.
The list is explicit. Main serves exactly these files (`code.*` set `node`), writes them
during installs, and `pair-computers.sh` reads the list.

**Pocket module:** nothing to do if `apps/pocket.lua` reaches it through `require`.
`core/pocketfiles.lua` takes `FILES` plus their require closure. Add a module to `FILES`
only if it is loaded some other way.

**Optional peripherals (add-on mods):** each mod is an add-on file in `addons/`
(`addons/advancedperipherals.lua`, `addons/toms.lua`), listed in `core/addons.lua`. It
registers with `core/peripherals.lua`:
```lua
local caps = require("core.peripherals")
caps.provider({ id = "toms_peripherals", label = "Tom's Peripherals", namespaces = { "toms_peripherals" } })
caps.capability({ id = "tm_gpu", provider = "toms_peripherals", label = "GPU", types = { "tm_gpu" } })
caps.feature({ id = "toms.gpu", label = "GPU dashboard", needs = { "tm_gpu" },   -- or any = { ... }
  events = { "tm_monitor_touch" },                                  -- optional raw CC events
  start = function(env) return require("services.gpu_dashboard").new(env) end,
  stop = function(inst) end })                                      -- optional
```
- Types match any case, ignoring `_` (so `chat_box` and `chatBox` both match). `methods`
  is a fallback. Each capability is also a `core/devices.lua` kind.
- A feature starts when its needs are attached to main and stops when they go. The
  instance may have `tick()` (every second), `event(name, ...)` and `setDevices(env)`.
  `env` has `config`, `stock`, `alerts`, `health`, `nodes`, `notice(level, text)`,
  `onNotice(fn)` and `caps` (`caps:first("tm_gpu")` gives the peripheral).
- `nodes = true` lets a feature also start when its `needs` are on a building node.
  `addons/minecolonies.lua` does this. The node has to send the data itself.
- Slow peripheral calls go in an optional `background()`. It runs every second in its own
  coroutine, so main doesn't miss network messages while it waits.
- Show things only while a feature runs: `available = function(ctx) return
  ctx.caps:active("toms.gpu") ~= nil end` on a monitor page or menu entry. Pocket pages
  check `ctx.data.caps.features["toms.gpu"]` (main pushes it on the `caps` topic).
- A mod counts as installed (`caps:modInstalled(id)`) once its block, its items or a
  building node's block was seen; `config/mods.cfg` overrides. Guidebook pages marked
  `Page [modid]` in `docs/guidebook.txt` print only then.

**How code sync works:**
- Main serves its own copy of each set (`services/codeserver.lua`).
- Every 30 s, nodes, GPS hosts and pockets compare main's manifest (size + Adler-32 per
  file) against their own (`core/nodesync.lua`).
- They download what differs, write it only after every file arrived, record `SYNCED` /
  `VERSION`, then restart.

See also: [Architecture](Architecture), [Network protocol](Network-Protocol), [Development](Development).
