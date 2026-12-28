# MineColonies

FactoryOS can show a MineColonies colony next to your factory's stock. It is optional and
**read-only**: it never sends items or changes anything in the colony.

## Setup
1. Craft a **Colony Integrator** (Advanced Peripherals, 0.7 or 0.8).
2. Put it **inside the colony's borders**, touching a computer or on its wired modem:
   - a **building node** in the colony ([Setup and pairing](Setup-and-Pairing)), or
   - main itself, if main is inside the colony.
3. The **Colony** page appears on the monitors and in the pocket's page menu within about 15
   seconds. It disappears when the integrator is removed.

The colony's chunks must be loaded, like any building node. When a node stops reporting, the page
keeps the last data and shows its age.

## What it shows
- **Colony:** citizens, happiness, graves, and a red bar during a raid or attack.
- **Requests:** what the colony could not supply itself, compared with factory stock:
  **in stock**, **36/64** (some of it), **missing**, or **?** (no stock data, or too many accepted
  items to check). Requests share the stock, so two requests for 64 planks need 128.
  Narrow monitors say **ok** and **none**.
- **Building:** each work order, whether a builder has it, and what it still needs.
  These items are often in Requests too, so they are compared with the whole stock.
- **Citizens in trouble:** sick, hurt, hungry, stuck at work, no home, no job.

A raid or attack beeps on main and pops up on remotes (and in chat with a Chat Box). On the pocket,
tap a row for who asked for it.

Requests, counts and raids are read every 5 seconds. Citizens and construction are read every minute.
"Sick" and "stuck at work" need Advanced Peripherals 0.8.

To switch it off: **X** Peripherals on main, then **Colony**.

## With Create: MineColonies Link
Both can run together. That mod's Colony Warehouse Stock Link ships requests from the Create network by
itself, and FactoryOS only watches. If both use the same Create network, a **missing** request is one the
link can't fill either.

## How it works
- `adapters/colony_integrator.lua` hides the differences between Advanced Peripherals 0.7 and 0.8.
- `services/colony_reader.lua` reads it, on nodes and main, in a coroutine of its own.
- Nodes send the result with the `nodes.colony` op when it changes, and every 30 s.
- `services/colony.lua` on main (feature `mc.colony`) compares it with stock and answers `colony.info`.
- `ui/colony_rows.lua` makes the rows for both pages.

See also: [Advanced Peripherals](Advanced-Peripherals), [Extending](Extending).
