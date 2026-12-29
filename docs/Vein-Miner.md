# Vein miner

A mining turtle that digs out a whole ore vein and unloads into a Create contraption, such as
a minecart contraption with chests or vaults. There is nothing to build at the vein: park the
contraption, put the turtle in front of it, press Enter.

## What you need
| Thing | For |
|---|---|
| Mining turtle (diamond pickaxe) | Digs |
| **Two Portable Storage Interfaces** | One on the contraption, facing sideways. The other goes **into the turtle**: it puts it down itself and takes it along again. |
| Coal or charcoal in the turtle | Fuel |
| Ender or wireless modem on the turtle | To install it and get updates, and to report to main. It mines without. |
| **Geo Scanner** (Advanced Peripherals), optional | Sees ore through 8 blocks of stone. Put it into the turtle's inventory: it swaps it with the modem when it needs it. |

Why two interfaces: on an assembled contraption the interface isn't a block a turtle can reach. A
second one facing it is, and while the two are connected it works like a chest.

## Using it
1. Install it once with an [installer disk](Setup-and-Pairing#3-installer-floppy-nodes-gps-hosts-and-miners)
   in a drive next to the turtle: pick **4 Vein miner**.
2. Park the assembled contraption near the ore, with one or two free blocks in front of its interface.
3. Put the turtle in the free block right in front of that interface, at the same height and
   **facing away from the contraption**. It digs away stone where its own interface goes. With two
   free blocks, either one works.
4. Without a Geo Scanner the ore must touch the turtle, or set **Where it is** in setup: it then
   tunnels up to 24 blocks that way until it finds some.
5. Press **Enter**.

It mines, comes back whenever it is full, and at the end unloads, picks up its interface and says
**done**.

Seen from above (the contraption's interface `<`, the turtle `T`, its own interface `>`):
```
 # # # # # #
 C C < T > #      C contraption, # rock
 # # o # # #      o ore
```

## How it finds the ore
- It mines one kind of ore: the first it finds, or the one set in setup.
- Large iron and copper veins are mostly tuff or granite with ore sprinkled in. It tunnels through
  that, up to 3 blocks away from known ore. In the simulation it got about 98% of the ore.
- With a Geo Scanner it goes straight to every ore block: all of it, with about half the digging.
- It only digs natural blocks, and goes around anything built. It stays out of the space
  the contraption takes up: 8 blocks back, 4 to each side, up and down. Ore in there stays.
- Stone, tuff, granite, dirt and the like are thrown away. Setup can send them to the depot instead.

## When something is wrong
- **Contraption gone or full:** it waits at the start and keeps its items. It goes on by itself.
- **Out of fuel:** put coal into it. It returns early enough to wait at the start.
- **Restart, or its chunk was unloaded:** it carries on where it was. It checks the blocks around it
  first. If they don't fit, it stops and says it lost track: put it back in front of the
  contraption, press **F** (forget the job), then Enter.
- **It only works while its chunk is loaded**, like any turtle. So does the contraption.
- Don't move it or refuel it by hand while the program is stopped halfway: it notices and stops.

## Keys
**Enter** start or go on, **B** come back now (unload and pack up), **T** setup, **F** forget the job,
**N** rename, **U** check for updates, **Q** quit. Setup and Forget only while it isn't mining.

## Where it shows up
On the **Miners** page with ore mined, ore in sight, depot and fuel. With GPS also on the **Map** and
on **[smart glasses](Advanced-Peripherals#smart-glasses)** nearby. **B** Buildings on main lists it, to forget it.

## Settings
Press **T**, or `edit /factoryos/config/vein.cfg`:

| Setting | Default | Meaning |
|---|---|---|
| `ore` | `"first"` | `"first"` = the first it finds, `"any"` = every ore, or a kind such as `"iron"` |
| `look` | `"around"` | Where to search: `"around"`, `"up"`, `"down"`, `"left"`, `"right"`, `"ahead"`, as the turtle faces |
| `range` | 32 | Never further than this many blocks from the start |
| `gap` | 3 | Blocks without ore it searches past |
| `keepStone` | false | Bring stone, tuff and granite to the depot instead of throwing them away |
