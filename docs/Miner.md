# Miner

A computer on a tracked **Create: Offroad** miner. You drive with a control desk, without
redstone links, and FactoryOS keeps the tunnel straight: on the block grid, facing exactly
north, east, south or west. It reports to main like a building does.

## What you need on the miner
| Block | From | For |
|---|---|---|
| Computer, with an **ender modem** | CC: Tweaked | Runs the miner. Without the modem it still drives, but gets no updates and doesn't show up on main. |
| **Avionics Controller**, touching the computer | Create: Avionics | Lets the computer reach the other parts, without cables |
| **Multi-Channel Cable Bus** | Drive-By-Sable | Brings the controls to the computer |
| Control desk with a steering wheel and throttle | Create Aeroworks 1.5.0 or newer | The driver's seat. Add a switch or button for the drill and one for tunnel hold. |
| A **Directional Gearshift** for the left track and one for the right track | Create: Simulated | What the computer drives. A Rotation Speed Controller works too, but takes more room. See [below](#gearshifts-or-speed-controllers). |
| A **Clutch** for the drill, or one per drill head | Create | Switches the drill on and off. An **Analog Transmission** (Create: Simulated) also sets its speed. |
| Create Propulsion: Simulated | | Tunnel hold needs its position and heading. Driving works without it. |

Cable each control on the desk to **its own channel** of the cable bus. Don't cable anything
to the tracks: only the computer may set their speed. FactoryOS finds the channels itself.

**Place the computer in the middle of the hull** (left to right). Tunnel hold puts the middle
of that block on the middle of a block of the world, so the whole hull lines up with the grid.

### Gearshifts or speed controllers
Each track runs on a gearshift or a speed controller, the drill on any of the four. You can mix them.
- **Directional Gearshift**, one block: the engine turns it, and it turns the axle of a cogwheel
  of the track. The track must be from **Bits 'n' Tracks CE 3.2.0** or newer: its brake sets the
  speed, in 15 steps up to the speed that comes in. Needs Create: Avionics 0.8.2 or newer. On a
  drill it is only on, off and reverse, at the engine's speed. Standing still, the miner has its
  brakes on.
- **Clutch**, one block, drill only: on and off, at the engine's speed. It can't reverse, but a
  borehead digs the same either way round. Needs Create: Avionics 0.8.2 or newer. Until it's
  picked in setup, the drill turns whenever the engine runs.
  With several drill heads, use **Add a drill head** in setup: they switch on and off together. Use
  Create's own Clutch: a computer can't switch the Inverted Clutch from Create: Connected.
- **Analog Transmission**, one block, drill only: off, or one of 15 speeds. Which side the engine is
  on matters. Engine on the **cogwheel** and drill on the shaft: faster than the engine, up to
  16 times, but never over 256 rpm (`maxRpm`). Engine on the shaft and drill on the cogwheel:
  only slower. Setup finds out which way it is, **D** sets the speed. One can turn all drill heads,
  or each can have its own. It can't reverse. Until it's picked in setup, the drill turns whenever
  the engine runs, at the engine's speed. Faster takes more stress from the engine.
- **Rotation Speed Controller** with a large cogwheel on top: any speed, for any kind of track.

A compact drivetrain, from above, 5 blocks wide (T = track):
```
 .  .  W  .  .   cutting wheels
 T  .  B  .  T   borehead bearing
 T  .  C  .  T   clutch for the drill
 T  D  X  D  T   gearshift, gearbox, gearshift
 T  .  E  .  T   engine, its shaft towards the gearbox
```
The gearbox turns the two sides opposite ways. That's fine: setup asks which way each track pulls.

## Setting it up
1. Boot the computer with an [installer disk](Setup-and-Pairing#3-installer-floppy-nodes-gps-hosts-and-miners)
   and pick **3 Miner**. An older startup program is replaced after asking.
2. Start the engine, keep clear and press **T**. The page lists the tracks, the drill heads and the
   desk controls, and what each one is bound to. Open **Left track** and pick a part. It turns for
   2 seconds: say which way the track pulled. Do the same for the right track and the drill.
3. Open each control and move it on the desk: its channel is selected, press Enter. For the drill and
   tunnel hold, say if it's a button (press for on, press again for off) or a switch.
4. Drive straight for a few blocks. That tells it which way the tracks push.

### Changing something later
Press **T** (or **C** to start at the controls) and open only what you want to change. The rest stays
as it is.
- The list of parts shows which are free and which are in use. Picking one that's in use swaps the two.
- **Test** turns the selected part for 2 seconds. Choose it with the arrow keys, then press T.
- A control you move on the desk turns green and shows its value.
- **Reverse** turns a track or drill the other way. **Unbind** leaves a part to redstone again.

## Tunnel hold
Point the miner roughly the way you want to dig, switch **tunnel hold** on and drive.
- It takes the nearest line of the grid and the nearest direction, and creeps forward until it
  is lined up. This needs some room: up to about 40 blocks in the simulation for a slow turning
  miner that starts 20 degrees off, much less when it starts nearly straight.
- The **drill waits** until it is lined up. A drill that is already running keeps running.
- It only steers while you drive. Steering by hand always wins. Let go and it takes the
  nearest line again.
- Pushed more than 1.5 blocks off, it stops steering and says so. Steer, or switch it off and on.
- Tracks can't correct height: on a slope the tunnel slopes too.

## Safety
- Tracks and drill stop when the program stops or restarts, when a cable bus, gearshift, clutch,
  transmission, track cogwheel or speed controller goes missing, and while a setup screen is open.
- Updates from main wait until you have let go of the controls for 3 seconds.
- A drill switched on with a button stays off after a restart. A switch or lever that is still
  on takes effect again.

## Where it shows up
- **Miners** page on the monitors: what it does, distance from the line, cargo, fuel, stress
  and warnings.
- **Map**: an arrow the way it faces.
- **[Smart glasses](Advanced-Peripherals#smart-glasses)**: the same in short, within 64 blocks.
- **B** Buildings on main lists miners. Pick one to forget it.

Main shows a miner as offline when its chunks aren't loaded, with its last position.

## Keys on the miner
**T** setup, **C** setup at the desk controls, **D** drill speed, **N** rename, **S** suspension report (what to change on the
wheel mounts, after some driving), **U** check for updates, **Q** quit.

## Settings
`edit /factoryos/config/miner.cfg` on the miner, then reboot:

| Setting | Default | Meaning |
|---|---|---|
| `drive` | 64 | Track speed at full throttle (rpm). With a gearshift: at most what the engine gives it |
| `turn` | 48 | Speed difference at full steering (rpm) |
| `maxRpm` | 256 | Never faster than this |
| `drillRpm`, `drillRamp` | 256, 64 | Drill speed (**D**), and how fast it spins up (rpm per second) |
| `hold` | `{}` | Tunnel hold tuning, such as `{ maxAngle = 8 }`. All values are at the top of `services/tunnel_hold.lua`. |
| `controllers`, `inputs`, `forward` | | Filled in by setup and driving |

## Coming from borehud
FactoryOS replaces its router, transmitter and glasses display on the miner. Not carried over:
the pages that list every peripheral, `router scan`, redstone link controls and snapping to
90 degrees without tunnel hold.
