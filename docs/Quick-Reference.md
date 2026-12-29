# Quick reference

<!-- print:skip -->
A short player guide to running FactoryOS. It is also the source of the printed
guidebook (see [Guidebook](Guidebook)), so keep it short: the book must fit in one
printed book (16 pages). The full manual is this wiki.
<!-- /print:skip -->

## What you need
- **Main:** an Advanced Computer with an ender modem and a Stock Ticker (touching it
  or on a wired modem).
- **Optional on main:** monitors, a speaker, a disk drive, a printer, Stressometers and
  Speedometers.
- **Pocket remote:** an advanced pocket computer with an ender modem.
- **Building node:** any computer with a modem, in a building.
- **GPS:** at least 4 computers with ender modems, not all on one Y level.
- Devices are found by themselves. Right-click a wired modem to connect what is on it.

## First steps
1. Place main and run the install command from the wiki. It reboots into FactoryOS.
2. Rename the factory: **F** Factory, then **N**.
3. Put a blank floppy in main's disk drive. It becomes the installer disk.
4. Boot each new building computer or GPS host with that disk next to it, then pick
   node or GPS host.
5. Put a pocket computer in main's drive to make it a remote. Take it out and turn it on.
6. Add actions (**A**), low-stock alerts (**L**) and gauge names (**H**).

Anyone with an installer disk or a remote can join your factory, so keep them safe.

## Main menu
Click a row, use Up/Down and Enter, or press the row's letter. Backspace goes back.
- **S** Status: live overview of everything
- **F** Factory: name, key, new key
- **C** Config: health, alerts, actions, addresses
- **B** Buildings: nodes, online or not
- **P** Remotes: rename or forget remotes
- **I** Installer disk: write a disk or a remote
- **M** Monitors: page and text size
- **G** GPS: hosts, map, main position
- **R** Data: reset all data
- **O** Logs: the latest log
- **X** Peripherals: add-on mods and features
- **Y** System: update, guidebook, reboot

**A**, **D**, **H** and **L** open the actions, addresses, health and alerts editors
straight from the top menu. In editors, Enter is OK and Backspace cancels.

## Monitors
- Tap a monitor's title to pick its page: Stock, Actions, Health, Buildings, Map,
  Chart, System, or all of them as tabs.
- Tap an item on the Stock page for its chart.
- **Identify** in the page picker shows each monitor's name on it.
- Change the page and text size from **M** Monitors on main.

## Pocket remote
- Tap **=** or the page name, or press **M**, for the page menu.
- Left/Right change page, 1-9 jump, **r** refreshes, **?** shows help.
- **Stock**: tap an item twice to order it.
- **Order** form: digits or +/- for the count, Up/Down for the address, Enter sends,
  Tab cancels.
- **Actions**: tap twice to run. **Runs** shows sends in progress.
- Other pages: Buildings, Map, Health, Alerts and Net.
- Tap **!n** for alerts and the link dot for the network.

## Actions
- An action sends items to a package address, for example 64 cobblestone to the crusher.
- A craft action orders a 3x3 recipe for Mechanical Crafters through a Redstone
  Requester.
- Run one from a monitor (Send or Make), the pocket, or the editor (**R**).
- **keep** never takes stock below that count. **every** runs it on a timer.
- Editor: **N** new, **E** edit, **R** run, **D** delete, **S** save.

## Alerts and health
- Low-stock alerts (**L**): main beeps and tells your remotes when an item falls below
  its threshold. **T** tests the sound.
- Health (**H**): Stressometers and Speedometers on main and in buildings. Overstressed,
  stopped or slow lines alarm. Name gauges, set a min RPM, or ignore one.
- GPS shows OK, WARN or CRIT on the Health page. It needs 4 hosts.

## Buildings and map
- Each building shows online state, items in and out per minute, stock and gauges.
- On a node: **N** rename, **C** set coordinates, **L** locate, **G** generators.
- The map shows buildings, GPS hosts and main. A red **x** is an offline building.

## Troubleshooting
- **Not paired:** boot a node or GPS host with a current installer disk next to it. Put a
  pocket in main's drive.
- **Node offline:** check its modem and chunk loading. It comes back by itself.
- **New key** (**F**, then **K**): every node, host and remote must be re-paired.
- **Updates:** main updates from GitHub by itself. **Y**, then **U** checks now.
- **Reset:** **R** Data wipes history, actions, alerts and buildings. It asks twice.
- **Printer:** add paper or ink, or empty its tray, and printing carries on.
