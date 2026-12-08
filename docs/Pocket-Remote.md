# Pocket remote

Layout (`ui/pocket_shell.lua`, 26x20):
- **Row 1** is the header: page name and subtitle, `!n` when n low-stock alerts fire, the link
  dot and the `=` menu button.
- **The page** fills the rows below.
- **The send bar** appears above the bottom line while anything is queued or sending.
- **The bottom line** shows status and toasts.

**Menu** (`ui/pocket_menu.lua`): tap `=` or the page name, or press **M** / **Tab**.
It has one row per page (`!` = needs attention, `<` = current), then **Refresh all**,
**Keys + help** and **Quit remote**. Pick by tap, Up/Down + Enter, or 1-9. The last page is
saved in `pocket.cfg`.

Keys outside the menu:
- Left/Right: previous/next page
- 1-9: jump to a page
- r: refresh
- ? or h: help
- Backspace: back
- q: back, or quit

Taps outside the menu:
- `!n` opens Alerts.
- The link dot opens Net.
- The send bar opens Runs.

| # | Page | What it shows |
|---|---|---|
| 1 | Stock | Searchable, sortable stock. Tap an item, then tap again (or Enter / `o`) to order it. |
| 2 | Order | Same list, but one tap opens the order form |
| 3 | Actions | Main's actions. Tap twice (or Enter) to run. `confirm` actions need a second press. Each row shows its live state. |
| 4 | Runs | Every queued / sending / done / failed send with progress |
| 5 | Buildings | Nodes with link and in/out per minute. Open one for items, stock and machines. The Map row opens the map. |
| 6 | Map | Factory map, with `@` marking this pocket when GPS finds it. Tap a marker for its coordinates. Tap a building again to open it. |
| 7 | Health | Main's gauges worst first, logistics blocks, GPS status and hosts |
| 8 | Alerts | Firing alerts first (count vs threshold, how long low), then items that are fine |
| 9 | Net | Link, both computers' versions and speakers (with mute buttons), main's devices and low-stock count |
| - | World | Only while main has an Advanced Peripherals Player or Environment Detector: weather, daylight, moon, players online (* = near the factory) |

**Order form** (`views/pocket_order.lua`):
- Count: type digits, `-`/`+` or Left/Right, `[`/`]` for presets, `*`/`/` to double or halve.
- Address: Up/Down, or a letter to jump. The default address is marked `*`.
- Enter sends, Tab cancels. Esc can't cancel, because CC closes the pocket screen on Esc.

Main tracks an order like an action, with sounds, progress, and an address reset afterwards.

Settings are in `config/pocket.cfg`: `server` pins main's id, `modem` pins a modem, and
`refreshSeconds`, `timeout`, `sort`, `orderCount` and `page` are also kept there.
The pocket checks in every 30 s (`remotes.heartbeat`). Main shows it offline after
75 s. If `apps/pocket.lua` fails to start, `/startup.lua` runs `apps/pocket_update.lua`,
which re-fetches the pocket code from main.

See also: [Setup and pairing](Setup-and-Pairing#4-pocket-remotes), [Extending](Extending) (adding a pocket page).
