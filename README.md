This is the main controller computer

# FactoryOS

A CC: Tweaked system for running a **Create 6** factory. The main computer reads
stock from a **Stock Ticker**, runs send and craft actions, watches machine
health (Stressometers / Speedometers), GPS and building nodes, keeps stock history
for charts, and shows all of it on monitors and on pocket remotes.

This README covers the whole system. Pocket, node and GPS host code all lives
here in `computer/1/factoryos` and main hands it out over the network.

- [Computers and hardware](#computers-and-hardware)
- [First-time setup and pairing](#first-time-setup-and-pairing)
- [Main computer terminal menu](#main-computer-terminal-menu)
- [Monitors](#monitors)
- [Pocket remote](#pocket-remote)
- [Features](#features): actions, craft actions, alerts + sound, health, GPS, map, history, buildings
- [Install and updates from GitHub](#install-and-updates-from-github)
- [Reset all data](#reset-all-data)
- [Config and data files](#config-and-data-files)
- [Architecture](#architecture)
- [Network protocol](#network-protocol)
- [Extending FactoryOS](#extending-factoryos)
- [Development workflow](#development-workflow)

---

## Computers and hardware

| Role | Computer | Needs | Optional |
|---|---|---|---|
| **Main** | **Advanced Computer** (gold). On a basic computer `apps/main.lua` prints an error and stops. | Ender modem (or wireless) for the network; Stock Ticker (on a wired modem or touching) | Monitors, disk drive, speaker, Redstone Requesters, Stressometers / Speedometers, Packagers / Frogports / Postboxes, a chest (for importing addresses from a clipboard) |
| **Pocket remote** | Advanced pocket computer (26x20 screen) | Ender (or wireless) modem upgrade | Speaker upgrade |
| **Building node** | Any computer in a building | Ender or wireless modem | Stressometers / Speedometers, a Stock Ticker, Packagers (in/out counts), a monitor |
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

## First-time setup and pairing

### 1. Main computer
1. Place an **Advanced Computer** with an ender modem and a Stock Ticker within reach
   (directly or on a wired modem). Add monitors, a speaker and a disk drive if you want them.
2. Install from GitHub (see [below](#install-from-github)), or copy `factoryos/` and `startup.lua` onto it, then reboot. `startup.lua` runs
   `apps/main.lua` (or `apps/pocket.lua` on a pocket computer).
3. On its first start main creates the **factory key**, `config/auth.cfg`:
   `{ id = 16 hex, name = "My Factory", secret = 64 hex, created }`. Rename the factory under
   **F Factory**. Monitor headers show the factory name.

### 2. Factory key (pairing)
Ender modems reach the whole world, so each factory keeps its own network:
- **Scoped:** the rednet protocol is `factoryos/<factory id>` and main's hostname is
  `factoryos-main/<factory id>`.
- **Signed:** every message carries `auth = { f, s, ts, n, mac }`. The mac is an
  HMAC-SHA-256 over a canonical encoding of the message. It is pure Lua
  (`core/sha256.lua`). Receivers drop messages that are unsigned, from another
  factory, from the wrong sender id, more than 60 s old or ahead, replayed, or have a
  bad mac. This covers node reports, GPS heartbeats, pocket traffic and code sync.
  CC's own GPS pings stay open.
- **Only main hands out the key:** it goes onto installer floppies (`auth.cfg` plus
  `lib/core/auth.lua` and `lib/core/sha256.lua`) and onto pocket remotes put in main's
  drive. **Anyone holding an installer disk or a remote can join the factory.**
  `auth.cfg` is git-ignored. Never commit or share it.
- **Not paired:** a node or pocket without a key shows "Not paired" with what to do. A
  GPS host without a key still answers GPS pings but can't reach main.
- **Rotate the key** (F Factory > K New key): this makes a new secret with the same id and
  name. Every node, GPS host and remote stops working until re-paired, and old disks
  become useless. Disks left in main's drives are refreshed. The Factory page lists
  computers whose messages main dropped lately.
- **Re-pairing:** boot a node or GPS host of this factory with a current installer disk
  in a drive and it copies the new key by itself, with no reinstall. Put a pocket in main's
  drive to give it the current key.

### 3. Installer floppy (nodes and GPS hosts)
1. Put a disk drive next to main and insert a **blank** floppy. Main writes the network
   installer (`installer/disk_startup.lua` as `startup.lua`, about 10 KB, plus the key), labels it
   "FactoryOS Installer", beeps and shows a notice. Disks with other files are left
   alone. An installer disk left in the drive is refreshed whenever main's version or
   key changes. You can also (re)write a disk from **I Installer disk**.
2. Put the disk in a drive next to a fresh computer that has a modem and turn it on. It
   asks: **building node** (plus the building's name) or **GPS host**. It copies the key,
   finds main, downloads the node file set (`core/nodefiles.lua`) over the modem,
   checks every file and starts. If main doesn't answer, press R to retry. Nothing is
   written until every file arrived.
3. Take the disk out. If you leave it in, an installed node only reinstalls when you
   press R during boot. Main and pocket remotes just boot normally.

### 4. Pocket remotes
1. Put an advanced pocket computer (with an ender modem) into **main's disk drive**.
2. Main installs the pocket code (`core/pocketfiles.lua`), the key, `ROLE`, `SYNCED`,
   `VERSION`, a `REMOTE` token and `/startup.lua`. It names the remote "Remote N", beeps,
   and shows "Take it out" on the terminal and along the bottom of every monitor.
3. Take it out and turn it on. It finds main by itself and shows up under **P Remotes**.
   The remote shows `#?` until its first check-in, because the drive can't tell main
   the pocket's id.

Safety rules (`services/provision.lua`):
- Nothing on the pocket is deleted. Only code files are written, and only after main
  has read all of them.
- `config/` and `data/` on the pocket are kept, apart from `config/auth.cfg`, which is
  always updated.
- A pocket that already has FactoryOS is left alone, because it updates over the modem. To
  reinstall it, use **I Installer disk** and pick the drive. This asks first.
- A computer in the drive is only made a remote if it is blank or already a remote.
  Nodes, GPS hosts, main and anything else with files are left alone.

### 5. Building nodes
A node reports everything it can reach, directly or over a wired modem:
- **Gauges:** they join main's Health page as "<building> Stressometer" etc. and alert
  like main's own gauges.
- **Stock Ticker:** the building's own stock (top 200 items).
- **Packagers:** in/out counts from Create events. `package_received` counts as in and
  `package_created` as out. Counts are kept per minute for an hour in `data/flow.dat`. A box that a
  building packs and unpacks again within 60 s is a loop-back. It is not counted, and it
  is reported as returned.

Node terminal keys: **N** rename, **C** set coordinates, **L** locate now, **U** check
for updates, **Q** quit. Nodes report every 10 s, and gauges every 2 s while they change.
Main marks a node offline after 35 s with no report. An offline building's gauges keep
their last reading.

### 6. GPS hosts
- You need at least **4** hosts with ender modems, spread out and **not all on one Y level or plane**.
  A 5th is a spare and also lets main spot a host with wrong coordinates.
- Install each one from the installer disk and pick **GPS host**. Its position comes from
  `config/gps.cfg` on the host. If that is missing it asks 4 running hosts, and failing
  that it asks you. Press **C** on the host to change it. Use the **block the ender modem is
  mounted on** (CC GPS gives the modem's position), or every fix shifts.
- A host answers GPS pings like `gps host x y z` and sends main a heartbeat every
  10 s. Host keys: **C** coordinates, **U** check for updates, **Q** quit.

## Main computer terminal menu

The main computer's own screen is a colour menu (`views/term_menu.lua`). It runs
alongside the monitors, so the factory keeps running while you use it. You can click
rows and buttons, use Up/Down + Enter, press a row's letter, or go back with Backspace
or `< Back`. The top menu, in order:

| Key | Section | What it does |
|---|---|---|
| **S** | Status | Live overview: computer id/label, version, uptime, modem + rednet, GPS, monitors, stock ticker, devices, buildings online/offline, low-stock count, machine health |
| **F** | Factory | Name, factory id, key fingerprint, protocol, dropped messages. **N** rename (nothing needs re-pairing), **K** new key (asks first) |
| **C** | Config | **H** Health gauges, **L** Low-stock alerts + sound, **A** Actions, **D** Addresses |
| **B** | Buildings | Every node with online state and when it was last seen. Pick one for details or **Forget**. Rename a building on the node itself (N). |
| **P** | Remotes | Pocket remotes: name, id, last seen, version. Pick one to **N** rename (the pocket relabels itself on its next check-in) or **F** forget. |
| **I** | Installer disk | Each drive and what's in it. Pick one to (re)write the installer, or to (re)install a pocket remote. |
| **M** | Monitors | Each monitor's page, size and text scale. Pick one to change its page, or use **+** / **-** / **A** for the text size and **I** to identify it. **I** on the list identifies all. |
| **G** | GPS | **H** GPS hosts: remove a host by clicking it or with **R**, or by id with **#**. **E** Map entities. **P** Main position (with offset). |
| **R** | Data | **Reset all data**. It asks twice. It is *only* here, not on monitors, the pocket or the network. |
| **O** | Logs | `logs/latest.log`, scrollable and live |
| **Y** | System | **U** check for update, **G** GitHub updates, **R** reboot, **X** exit to shell (asks first) |

**A**, **D**, **H** and **L** also work straight from the top menu. The auto-updater
waits while an editor is open, for at most 5 minutes.

**Editors** (`ui/*_editor.lua`) are mouse-first. Lists of items, addresses or gauges open a
type-to-filter **picker** (`ui/picker.lua`). Numbers open a **number field**
(`ui/number_field.lua`): type digits, click - / +, use the scroll wheel, Enter = OK,
Backspace = cancel.
- **Actions:** click a row to edit. **N** new, **R** run, **E** edit, **D** delete, **U**/**J** move.
  In the form, click a field or press its letter: K kind, I item, N count/crafts, R recipe,
  O output, A address, L label, V via, P keep, E every. **S** saves, **X** cancels.
- **Addresses:** **A** add, **R** rename, **D** delete, **F** toggle default, **I** import
  from a Create clipboard in a chest touching main. Lines starting with `#` are used if any.
- **Alerts:** **A** add, **E** edit, **D** delete, **M** mute/unmute, **T** test sound.
  A threshold of 0 removes the alert.
- **Health:** click a line for its page: name, ignore, always on, min RPM, link with another
  gauge, unlink, forget. On the list: **R** rename, **S** min RPM, **L** link,
  **T** test sound, and the keys **I** ignore, **W** always on, **U** unlink, **F** forget.

## Monitors

Every monitor shows one **page** (`views/pages.lua`):

| Page id | Title | Notes |
|---|---|---|
| `tabs` | All pages (tabs) | Tabbed UI with Stock, Actions, Health, Buildings, System |
| `stock` | Stock | Item grid with pager and sort (count / name). Tap an item for its chart. |
| `actions` | Actions | Each action with a **Send** / **Make** button and its last result |
| `health` | Machine health | Gauges worst first, then logistics blocks, then GPS |
| `buildings` | Buildings | One block per node. Tap one for details. **Map** button. |
| `map` | Factory map | Only when the map service is loaded |
| `chart` | Item chart | One item's history pinned to this monitor. Tap an item to pin it, `<` unpins it. Needs `history = true`. |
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

## Pocket remote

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

## Features

### Actions
An action sends items from the Stock Ticker's network to a package address, for example
64 cobblestone to `crusher` (`services/actions.lua`, `config/actions.cfg`).
- Run one from a monitor (**Send**), the pocket (Actions), or the terminal editor (**R**).
  Set `every` to run it on a timer.
- Fields: `item`, `count`, `address`, `label`, `via`, `keep`, `every`.
  - `via`: `"ticker"` uses Stock Ticker `requestFiltered`, `"requester"` uses the first Redstone
    Requester, or give a requester's peripheral name.
  - `keep`: never take stock below this.
  - `every`: seconds between automatic runs. 0 = manual only.
- A send is done when the count stops falling for 12 s, or after 45 s if no drop is ever seen.
  Results show for 10 s (done) or 30 s (failed).
- Afterwards the ticker / requester is pointed back at `defaultAddress`, unless that is `false`.
- Hand edits to `actions.cfg` are picked up within about 3 s.

### Craft actions
`kind = "craft"`: a Redstone Requester orders a 3x3 recipe's ingredients as one package
that carries the recipe, so packager-fed Mechanical Crafters at `address` make the output
(`services/craft.lua`, `adapters/requester.lua`).
- Fields: `recipe` (9 slots, row by row, item id or `false`), `crafts` (1-256), `output`
  (display only), `address`, `label`, `via` (requester only), `every`.
- On run, the requester gets `setAddress`, then `setConfiguration("strict")`, then
  `setCraftingRequest(crafts, slots...)`, then `request()`. If stock shows an ingredient short,
  the action fails before sending ("need 12 Iron Ingot, have 3").
- Editor: Actions > New > Kind = craft > Recipe. This opens a clickable 3x3 grid
  (`ui/recipe_grid.lua`):
  - Pick a slot's item: click the slot, or press 1-9.
  - Clear a slot: right-click it, press X then 1-9, or press Delete on the highlighted slot.
  - F fills every slot, C clears all.
  - Enter = Done, Backspace = Cancel.
- Monitor rows read `Craft 4x Piston -> crafter` with a **Make** button.

### Low-stock alerts and sound
- Thresholds are in `config/alerts.cfg` on main (`L` editor). When an item drops below its
  threshold, main plays `lowStock` and pushes a `notice` to remotes.
- Main reminds you every `remindMinutes` while the item stays low, and announces restocks if
  `announceRestock` is set.
- Sound (`services/sound.lua`, `config/sound.cfg` on every computer):
  - With no speaker, everything stays quiet.
  - Settings: `enabled`, `volume` 0-3, `cooldownSeconds`, and `autoActions` (also play cues for
    timed runs).
  - `cues.<name>`: `true` (default tune), `false` (off), a note list
    `{ {"bell", 12, 0}, ... }`, or a sound id string.
  - Cues: `lowStock`, `restocked`, `actionStart`, `actionProgress`, `actionOk`, `actionFail`,
    `notice`, `machineAlarm`, `machineWarn`, `machineOk`.

### Machine health
Stressometers and Speedometers wired to main, plus every building's gauges
(`services/health.lua`, `config/health.cfg`).
- Statuses: `ok`/`idle`/`ignored`/`missing` (fine), `high` (warn: stress at or above
  `warnPercent`), `over`/`stopped`/`slow`/`lost`/`error` (problem).
- A problem must last `graceSeconds` before it alerts. Reminders follow every
  `remindMinutes`, and a recovery is announced if `announceRecovery` is set.
- Per gauge: `label`, `ignore` (shown but never alerts), `alwaysOn` (stopped counts as a
  problem even if the line hasn't run since boot), `minRpm` (speedometers), and `pair`. A
  Speedometer and a Stressometer that are paired, or that share a label, form one line.
- Cues: `machineAlarm` (problem), `machineWarn`, `machineOk` (recovered). Notices are
  pushed to remotes.
- `invertDirection` flips CW/CCW if the direction shown is backwards.

### GPS health
Main pings the GPS channel itself every 15 s without blocking, and counts who answers
(`services/gps.lua`). Hosts are saved in main's `config/gps.cfg`. A host that is gone for
good stays listed as offline until you remove it (G > H).

| Status | When |
|---|---|
| OK | A fix, 4+ hosts heartbeating, and not all on one plane |
| WARN | A fix, but fewer than 4 hosts, hosts on one plane, or a host's coordinates disagree with the rest (needs 5+ answering) |
| CRIT | No fix two checks in a row, or no wireless modem on main |

Status changes beep and pop up on remotes. A host is offline after 30 s with no heartbeat.
With no GPS hosts the section stays hidden. It shows on the Health page on monitors
and on the pocket.

### Factory map
Buildings, GPS hosts and main on a top-down map, with north (-Z) up and everything fitted on
screen (`services/map.lua`, `ui/map_draw.lua`).
- Markers:
  - Building dot: status colour (green ok, orange warn, red problem, red `x` offline).
  - A digit: several buildings in one spot.
  - `+`: GPS host.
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

### Stock history and charts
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

### Buildings
- **Monitor Buildings page and pocket Buildings page:** online status, in/out per minute
  (last 10 minutes), stock and machine health.
- **Details:** items in and out, where outgoing packages went, the last hour per minute,
  top stock and the building's gauges.
- **Notices:** a building joining or going offline sends a notice.

### Auto-restart on update
- Every computer checks `/factoryos/VERSION` every 10 s and reboots 3 s after it changes
  (`core/updater.lua`). Main shows a banner on its monitors first.
- Main waits while an action is sending or an editor is open, for at most 5 minutes.
- Nodes, GPS hosts and remotes also ask main for its file list every 30 s
  (`code.manifest`). They download the files that changed and restart.

## Install and updates from GitHub

The repo (`ItsMeBrianD/FactoryOS`) holds the contents of `computer/1`: `factoryos/`,
`startup.lua` and `install.lua`. It must be public.

### Install from GitHub
On a fresh **Advanced Computer** with internet access (HTTP enabled), run:
```
wget run https://raw.githubusercontent.com/ItsMeBrianD/FactoryOS/main/install.lua
```
- It finds the latest commit on `main`, downloads `factoryos/` and `startup.lua` pinned to
  that commit, and checks every file's size. Nothing is written until all of them arrived.
- It writes `COMMIT`, `VERSION` and `config/github.cfg` (pointing at the same repo), then
  reboots. `config/`, `data/` and `logs/` are never touched.
- If FactoryOS is already installed it asks first. It refuses to run on a pocket, on a
  basic computer, or in a git checkout.
- **It installs main only.** Nodes, GPS hosts and pocket remotes still get their code and
  the factory key from main (installer floppy, main's disk drive).
- To install from a fork, edit `OWNER` / `REPO` / `BRANCH` at the top of `install.lua`.

### Updates from GitHub
Main checks GitHub for a new commit (`services/github.lua`, `core/ghupdate.lua`).
- **Settings:** `config/github.cfg`: `enabled`, `owner`, `repo`, `branch` (`main`),
  `autoApply` (`true`; `false` only reports "update available"), `checkMinutes` (15).
- **Check:** every `checkMinutes`, one call to `api.github.com/.../commits/<branch>`.
  GitHub allows 60 calls an hour per IP without a login. On 403 / 429 main waits until
  `X-RateLimit-Reset` (or `Retry-After`, or a doubling backoff up to 6 h).
- **Download:** the file list of the new commit, then each file from
  `raw.githubusercontent.com/<owner>/<repo>/<sha>/...`. Files that match the installed ones
  are skipped. The rest are staged in `.update/stage/`. A missing or wrong-sized file, or too
  little disk space, aborts with nothing changed. Skipped: `config/`, `data/`, `logs/`,
  `VERSION`, `ROLE`, `SYNCED`, `REMOTE`, `COMMIT`, dotfiles and top-level files other than
  `startup.lua`.
- **Apply:** once no action is sending and no editor is open (at most 5 minutes), the old
  files move to `.update/backup/`, the new ones move in, and `COMMIT` and `VERSION` are
  written. Main restarts through the usual [auto-restart](#auto-restart-on-update) and
  nodes / remotes pull the new code from main.
- **Rollback:** `startup.lua` counts boots until main has run for a minute. If main exits
  with an error, or boots 3 times without getting there, the backup is put back, main
  reboots, and that commit is not installed again automatically. **B Roll back** in the
  menu does the same by hand.
- **Dev checkout:** if `/.git` exists (like `computer/1` here) main only checks and shows the
  latest commit. It never installs.
- **Where to see it:** **Y System > G GitHub updates** (status, installed and latest commit,
  last check, API calls left, last error; **C** check now, **I** install latest, **B** roll
  back), the monitor System page and the pocket's Net page.

## Reset all data

**Only on main's own terminal:** **R Data > Reset all data**, confirmed twice. There is
deliberately no monitor button and no network op (`services/reset.lua`).

| | Wiped | Kept |
|---|---|---|
| Main | `data/`: stock history, monitor page picks, per-monitor text sizes, pinned chart items. Also `config/actions.cfg` (actions + addresses), `config/alerts.cfg`, `config/health.cfg` (gauge names / settings) and `config/nodes.cfg` (known buildings) | Code, `VERSION` / `ROLE` / `SYNCED`, logs, `main.cfg`, `sound.cfg`, `gps.cfg`, `remotes.cfg`, `auth.cfg`, `reset.cfg` |
| Building nodes | `data/` (in/out counts, `flow.dat`) | Everything else, including `node.cfg` |
| Pockets, GPS hosts | nothing | everything |

- Main restarts 3 s later.
- Main also stores a new token in `config/reset.cfg` and sends it in every
  `nodes.report` reply. A node that sees a token different from the one it saved
  (`node.cfg` `resetToken`) wipes its `data/` and reboots. The first token a node ever sees
  is only stored.

## Config and data files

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
| `config/remotes.cfg` | main | Pocket remotes `{ uid, id, label, version, installedAt, lastSeen }`, `next` |
| `config/reset.cfg` | main | Current reset token |
| `config/sound.cfg` | all | `enabled`, `speaker`, `volume`, `cooldownSeconds`, `autoActions`, `cues` |
| `config/node.cfg` | node | `name`, `server`, `modem`, `monitor`, `textScale`, `resetToken`, `pos`, `posOffset` |
| `config/pocket.cfg` | pocket | `server`, `modem`, `refreshSeconds`, `timeout`, `sort`, `orderCount`, `page` |
| `data/history/` | main | Stock history tiers + `keys.txt` |
| `data/displays.dat` | main | Monitor page picks, per-monitor text sizes, and the chart item for unlocked monitors |
| `data/flow.dat` | node | Per-minute in/out counts |
| `logs/latest.log` | main, node, GPS | Log. The pocket uses `logs/pocket.log`. |
| `VERSION` | all | Version token. A change triggers a restart. |
| `ROLE` | node / GPS / pocket | `node`, `gps` or `pocket` |
| `SYNCED` | node / GPS / pocket | Version last synced from main |
| `REMOTE` | pocket | Install token, which matches the remote to main's entry |
| `config/github.cfg` | main | GitHub updates: `enabled`, `owner`, `repo`, `branch`, `autoApply`, `checkMinutes` |
| `COMMIT` | main | Commit installed from GitHub |
| `.update/` | main | GitHub update staging, backup, journal, rollback markers |

## Architecture

```
startup.lua                 pocket -> apps/pocket.lua, else apps/main.lua
factoryos/
  apps/
    main.lua                main computer: services, monitors, network, terminal menu
    pocket.lua              pocket remote
    pocket_update.lua       pocket recovery: re-fetch code from main
    node.lua                building node
    gps_host.lua            GPS host
  core/
    app.lua                 event loop: on(event), every(s), after(s), invalidate
    auth.lua                factory key, sign / verify, "Not paired" screen
    sha256.lua              pure-Lua SHA-256 + HMAC
    config.lua              /factoryos/config/<name>.cfg load/save with defaults
    devices.lua             peripheral auto-detect (kinds + scoring)
    log.lua                 levelled file logger
    net.lua                 rednet Server / Client (hello, sub, signing)
    protocol.lua            message shapes + the op / topic reference
    nodefiles.lua           node / GPS file set, manifests, checksums
    pocketfiles.lua         pocket file set (FILES + require closure)
    nodesync.lua            pull changed code from main (sets node / pocket)
    pocketlink.lua          pocket heartbeat + code sync
    position.lua            GPS / typed position with offset
    updater.lua             VERSION watcher -> reboot
    util.lua                helpers
  adapters/                 thin wrappers over mod peripherals (METHODS tables)
    stock_ticker.lua  requester.lua  kinetic.lua  speaker.lua  clipboard.lua
  services/                 state + logic, no drawing
    stock.lua               snapshots + trends
    history.lua             tiered stock history on disk
    actions.lua             actions, address book, runs, orders
    craft.lua               recipe helpers for craft actions
    alerts.lua              low-stock thresholds
    sound.lua               named cues
    health.lua              gauge polling, lines, alerts
    gps.lua                 GPS hosts, non-blocking locate, status
    nodes.lua               building registry + remote gauges
    building.lua            node side: gauges, ticker, packagers
    flow.lua                node side: per-minute in/out buckets
    map.lua                 map entities
    remotes.lua             pocket remote registry
    provision.lua           installer floppies + pocket installs
    codeserver.lua          serves code.manifest / code.file
    reset.lua               reset all data + node reset token
    api.lua                 binds services to network ops
  ui/                       drawing + input
    screen.lua              double-buffered monitor/terminal, hit-testing
    scale.lua               auto text scale
    theme.lua  tabs.lua  list.lua  chart.lua  map_draw.lua  node_status.lua
    pages.lua               monitor page registry
    displays.lua            multi-monitor manager, picker, identify, display.* ops
    menu.lua                terminal menu widgets (page, confirm, prompt, message)
    menu_registry.lua       terminal menu sections / entries
    factory_menu.lua  remotes_menu.lua  map_menu.lua       registered menu sections
    action_editor.lua  alert_editor.lua  health_editor.lua  gps_editor.lua
    picker.lua  number_field.lua  recipe_grid.lua          editor widgets
    pocket_shell.lua  pocket_menu.lua  pocket_pages.lua    pocket frame, menu, page registry
  views/
    pages.lua               registers the monitor pages
    stock_view  actions_view  health_view  buildings_view  map_view  chart_view  system_view
    term_menu.lua           main's terminal menu (built-in sections)
    pocket_pages.lua        registers the pocket pages
    pocket_stock  pocket_order  pocket_actions  pocket_runlist  pocket_buildings
    pocket_map  pocket_health  pocket_alerts  pocket_net
    pocket_runs.lua         pocket send bar / run tracking (not a page)
  installer/disk_startup.lua  network installer written to floppies
  tools/probe.lua  tools/clipboard.lua  diagnostics
```

Conventions:
- Modules load with `require("core.devices")`. Each app sets `package.path` from its own
  location.
- Never hard-code sides. Register a kind in `core/devices.lua` and call
  `devices.find(kind, cfg.override)`.
- Use `false` for "auto" in config defaults.

## Network protocol

- rednet protocol `factoryos/<factory id>`, main hosts `factoryos-main/<factory id>`.
  Every message is signed and verified by `core/net.lua` (see [pairing](#2-factory-key-pairing)).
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
| code | `code.manifest { set? }`, `code.file { path, set? }` (sets `node`, `pocket`) | `services/codeserver.lua` |
| remotes | `remotes.heartbeat`, `remotes.list` | `services/remotes.lua` |
| map | `map.list` | `services/map.lua` |
| monitors | `display.list`, `display.set { name, page?, scale? }`, `display.identify` | `ui/displays.lua` |

Topics pushed to subscribers: `stock`, `notice` (`{ level, text, sound? }`), `health`,
`runs`. Payloads are documented at the top of `core/protocol.lua` and in each
service's header.

## Extending FactoryOS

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

**Node / GPS host module:** add its path to `nodefiles.FILES` in `core/nodefiles.lua`.
The list is explicit. Main serves exactly these files (`code.*` set `node`), writes them
during installs, and `pair-computers.sh` reads the list.

**Pocket module:** nothing to do if `apps/pocket.lua` reaches it through `require`.
`core/pocketfiles.lua` takes `FILES` plus their require closure. Add a module to `FILES`
only if it is loaded some other way.

**How code sync works:**
- Main serves its own copy of each set (`services/codeserver.lua`).
- Every 30 s, nodes, GPS hosts and pockets compare main's manifest (size + Adler-32 per
  file) against their own (`core/nodesync.lua`).
- They download what differs, write it only after every file arrived, record `SYNCED` /
  `VERSION`, then restart.

## Development workflow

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

`DUMP=1` prints rendered screens in the display, menu, map and multimonitor tests.
`test/monitor_mock.lua` is the shared CC mock.

**Git:**
- `computer/1` is its own git repo. Commit FactoryOS changes there.
- Per-install state is ignored: `factoryos/config/` (including the key in `auth.cfg`),
  `data/`, `logs/`, `VERSION`, `ROLE`, `SYNCED`, `REMOTE`, `COMMIT` and `.update/`. Never
  commit the key. Config files are written with their defaults on first start.
- `bump-version.sh` takes its version hash from the `computer/1` repo. The save's
  `computercraft/` folder is a separate repo that holds `test/` and the scripts
  (`bump-version.sh`, `pair-computers.sh`).
