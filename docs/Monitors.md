# Monitors

Every monitor shows one **page** (`views/pages.lua`):

| Page id | Title | Notes |
|---|---|---|
| `tabs` | All pages (tabs) | Tabbed UI with Stock, Actions, Health, Buildings, World and Storage (when available), System |
| `stock` | Stock | Item grid with pager and sort (count / name). Tap an item for its chart. |
| `actions` | Actions | Each action with a **Send** / **Make** button and its last result |
| `health` | Machine health | Gauges worst first, then logistics blocks, then GPS |
| `miners` | Miners | What each [miner](Miner) and [vein miner](Vein-Miner) is doing. Available once one has reported in. |
| `buildings` | Buildings | One block per node. Tap one for details. **Map** button. |
| `map` | Factory map | Only when the map service is loaded |
| `chart` | Item chart | One item's history pinned to this monitor. Tap an item to pin it, `<` unpins it. Needs `history = true`. |
| `world` | Players + world | [Advanced Peripherals](Advanced-Peripherals) Player / Environment Detector on main: players online and near, weather, daylight, moon. Hidden without them. |
| `colony` | Colony | [MineColonies](MineColonies) requests against stock, construction, citizens in trouble. Needs a Colony Integrator on main or a building node. |
| `storage` | ME / RS storage | Advanced Peripherals ME or RS Bridge on main: that storage as a stock grid. Hidden without one. |
| `system` | System | Version, id, uptime, buildings. Read-only. |

**Switching pages**
- On the monitor, tap the title on the header row. On the tabs page, tap the tab that is
  already open. The picker lists every page and has **Identify**, which shows each
  monitor's name, page and size on it in large text.
- From the terminal, use **M Monitors**, pick a monitor, then **P Page**.
- Picks are saved in `data/displays.dat`, not in `main.cfg`.
- **Locked pages:** a monitor listed in `main.cfg` `monitors` always shows that page and
  has no picker. An entry can be a table: `{ page = "chart", item = "minecraft:iron_ingot", textScale = 1 }`.
  To change one, edit `main.cfg` and restart main.
- Monitors with no setting get a default. The main one (`cfg.monitor`, otherwise the biggest)
  shows `tabs`, and the others each get the next page that no other monitor shows. An unknown
  page id falls back to `tabs`.

**Text size**
- The default is `"auto"`: the largest scale that still shows at least 50x18 characters.
  Building nodes use 18x5.
- Set it per monitor from **M Monitors**, which applies immediately. The sizes stop at the biggest
  one that still leaves 15x10 characters.
- Order: a monitor's own `textScale` in `main.cfg` (fixed) > the size set in the menu
  (`data/displays.dat`) > `main.cfg`'s global `textScale`.
- Pages adapt to narrow monitors: short tab labels ("Acts", "Hlth", "Bldg"), shorter
  wording, one-column details, a single cycling range button on charts. The smallest
  supported size is a 1x1 monitor (15x10 characters).

See also: [Main menu](Main-Menu) (M Monitors), [Config files](Config-Files) (`main.cfg`, `data/displays.dat`).
