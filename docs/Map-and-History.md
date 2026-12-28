# Buildings, map and history

## Buildings
- **Monitor Buildings page and pocket Buildings page:** online status, in/out per minute
  (last 10 minutes), stock and machine health.
- **Details:** items in and out, where outgoing packages went, the last hour per minute,
  top stock and the building's gauges.
- **Notices:** a building joining or going offline sends a notice.

## Factory map
Buildings, GPS hosts and main on a top-down map, with north (-Z) up and everything fitted on
screen (`services/map.lua`, `ui/map_draw.lua`).
- Markers:
  - Building dot: status colour (green ok, orange warn, red problem, red `x` offline).
  - A digit: several buildings in one spot.
  - `+`: GPS host.
  - Arrow: a [miner](Miner), pointing the way it faces. A far away one sits at the edge.
  - Diamond: main.
- Buildings without a position are listed beside or under the map.
- Where to see it: the monitor `map` page, the Buildings page's **Map** button, or the pocket's
  Map page.
- **Positions:** nodes run `gps.locate` at start, every 60 s, and on **L**. Without a fix
  they use coordinates typed with **C** (`node.cfg` `pos`). Main uses its own GPS fix, or
  `main.cfg` `pos` (G > P).
- **Offset:** GPS gives the modem's block, not the computer's. With a fix, type the
  computer's real x y z on **C** (or Main position). The difference is stored as `posOffset`
  and added to every fix. Other inputs:
  - `o dx dy dz`: set only the offset.
  - `-`: clear both.
  - Enter: keep the current values.

## Stock history and charts
`services/history.lua` records every item's count into tiers kept in `data/history`:

| Tier | Samples |
|---|---|
| 2h | 1 min |
| 1d | 10 min |
| 1w | 1 h |
| 30d | 6 h |

Files rotate, so disk use stays flat. Tap an item on a stock grid for its chart: count,
production rate, an area chart and range buttons. `chartFromZero` in `main.cfg` decides
whether the axis starts at 0. Set `history = false` to turn recording off. That also hides
the `chart` page.
