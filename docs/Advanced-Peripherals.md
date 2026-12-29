# Advanced Peripherals

## Advanced Peripherals
FactoryOS uses blocks from the Advanced Peripherals mod when they are attached to main
(touching it, or on a wired modem). Each feature starts when its block is attached and stops
when it is removed. Its pages and menu rows appear and disappear with it.

- **Chat Box:** low stock, machine problems and buildings going offline go to game
  chat. Type **$fos help** in chat for commands: **$fos stock iron**, **$fos low**,
  **$fos status**. The **$** hides your message. Answers go only to you.
- **Player Detector:** the **World** page lists who is online. Players near the factory
  are green with a *. Joins and leaves pop up as notices.
- **Environment Detector:** the World page also shows weather, daylight and the moon.
- **ME Bridge / RS Bridge:** the **Storage** page shows your AE2 or Refined Storage
  items, with trends, like the Stock page.
- **Smart Glasses:** with an Overlay Module and ender modem, put them in main's disk
  drive. Worn, they show problems and mark buildings in trouble.
- **Colony Integrator:** inside a MineColonies colony, on main or a building node. The
  **Colony** page shows requests against your stock, construction and raids.
- **X** Peripherals on main shows the mod, attached blocks and features. Pick a feature
  to switch it off or on.

<!-- print:skip -->
## Smart glasses
A corner display lists problems, low stock and orders. A red marker stands over each
building in trouble, seen through walls, with its distance.

1. Sneak + right-click the glasses. Add an **Overlay Module** and an **ender modem**.
   A **Hotkey Module** is optional: its key shows or hides everything.
2. Take them off and put them in main's disk drive. Main sets them up like a remote.
3. Take them out, open them again to start them, and put them on.
4. Choose what is shown on the glasses' own screen. With a **Smart Glasses Interface** you
   can open it while wearing them.

Within 64 blocks of a [miner](Miner) the corner also shows what it is doing: direction,
distance from the line, cargo, fuel and warnings. Switch it off with **Miner nearby**.

A building needs a position on the map to get a marker.

**Finding ores and other blocks:** add a **Geo Scanner** to the glasses. Blocks you pick
within 16 blocks glow through walls, the closest with their distance. It works without main
or GPS. On the glasses' own screen, open **Block finder**:

- Tap a block to switch it on or off (or Up/Down and Enter). Ancient debris starts switched
  on and is only looked for in the Nether.
- Type to search. It knows common ores, sculk shriekers, sculk sensors and spawners, plus
  every block it has scanned near you. **Any "..."** finds all blocks with that text in
  their id.
- Tap the colored square (or Left/Right) to change a block's color. **Glow strength** goes
  from 5% to 60%.
- **Labels** sets how many of the closest finds show their distance: off, 1, 3, 5, 10 or
  all.
- **Distance** sets how far finds show, from 8 to 128 blocks or no limit (32 at first).
  Finds you leave more than 8 blocks past it are forgotten.
- Finds you passed stay marked within that distance until you change dimension, and
  disappear once dug out.

**Prospecting:** with the same **Geo Scanner**, the glasses count the ores in every chunk
(16 x 16 blocks, bedrock to sky) you walk or ride through. After 10 chunks they know what is
usual and tell you when you are in a chunk that is rich in an ore you picked. A sign marks
rich chunks within 96 blocks. Open **Prospecting** on the glasses' own screen:

- Tap an ore to switch it on or off. Iron, copper, zinc and diamond start switched on.
- Each ore shows how much this chunk has, and what is usual (**here/usual**). Select one to
  see where the best chunk so far is.
- **Rich from** sets how much counts as rich: 1.5x, 2x, 3x or 4x the usual amount.
- **Signs over rich chunks** hides the signs and keeps the line in the corner.

The count doesn't say where in the chunk the ore is. Switch the ore on in **Block finder**
too, and it glows once you dig within 16 blocks of it.

- Needs Advanced Peripherals **0.8.2a or newer** (older versions draw differently).
- Machine problems are marked after 6 s (`markerDelay`), offline buildings at once.
  Warnings (high stress) show in the corner, and get a marker only with **Warnings too**.
- Markers show only in the factory's dimension. If that isn't the overworld, stand in the
  factory and tap **Factory is in**.
- Finder: the glasses scan again after you walk 6 blocks, or every 5 s next to a find. If
  the server allows a smaller range, or charges fuel for 16, they use the free 8 blocks.
- Prospecting: a chunk is counted when you enter it and every 30 s while you stay. The
  scanner allows one scan per 2 s, shared with the finder, so moving very fast skips chunks.
  What is usual is kept per dimension in `config/prospects.cfg` on the glasses; delete it
  to start over.
- They only read from main. Code, pairing and updates work as for a pocket remote, and
  they are listed under **P** Remotes.

## Settings

All in `factoryos/config/` on main ([Config files](Config-Files)):

| File | Setting | Default | Meaning |
|---|---|---|---|
| `chat.cfg` | `levels` | `{ warn = true, error = true }` | Which notices go to chat (`info` too if you like) |
| | `player` | `false` | Send notices only to this player |
| | `toast` | `false` | With `player`: a toast pop-up instead of a chat line |
| | `range` | `false` | Only players this many blocks from the Chat Box |
| | `commands`, `command` | `true`, `"fos"` | Chat commands and their word |
| | `allow` | `{}` | Players allowed to use commands (empty = anyone) |
| `players.cfg` | `range` | `32` | "Near the factory" distance from the detector |
| | `announce` | `true` | Notice when a player joins or leaves |
| `glasses.cfg` (on the glasses) | | | See [Config files](Config-Files) |
| `mods.cfg` | `advancedperipherals` | `"auto"` | `true` / `false` forces the mod on or off |
| | `features` | none | `{ ["ap.chat"] = false }` switches a feature off |

## How the mod is detected

ComputerCraft can't list installed mods. FactoryOS counts Advanced Peripherals as installed
once it sees any sign of it: one of its blocks on main or on a building node, or one of its
items (`advancedperipherals:`) in the Stock Ticker or an ME / RS Bridge. That is remembered
in `data/mods.dat`, so it stays after the block is removed. **X** Peripherals shows how it
was found. Pick the mod there to force it On or Off (`mods.cfg`).

When the mod is installed, the printed guidebook includes this page.

Tom's Peripherals is detected the same way (GPU, keyboard, redstone port). It has no
features yet: see [Extending](Extending).
<!-- /print:skip -->
