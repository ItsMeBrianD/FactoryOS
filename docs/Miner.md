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
| A Rotation Speed Controller for the left track, one for the right track, one for the drill | Create | What the computer drives |
| Create Propulsion: Simulated | | Tunnel hold needs its position and heading. Driving works without it. |

Cable each control on the desk to **its own channel** of the cable bus. Don't cable anything
to the tracks: only the computer may set their speed. FactoryOS finds the channels itself.

**Place the computer in the middle of the hull** (left to right). Tunnel hold puts the middle
of that block on the middle of a block of the world, so the whole hull lines up with the grid.

## Setting it up
1. Boot the computer with an [installer disk](Setup-and-Pairing#3-installer-floppy-nodes-gps-hosts-and-miners)
   and pick **3 Miner**. An older startup program is replaced after asking.
2. Press **T**. Each speed controller turns for 2 seconds. Say what moved: left track, right
   track, drill or something else.
3. Press **C**. Move each control when it asks. Buttons work as on / off switches.
4. Drive straight for a few blocks. That tells it which way the tracks push.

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
- Tracks and drill stop when the program stops or restarts, when a cable bus or speed
  controller goes missing, and while a setup screen is open.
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
**T** tracks, **C** controls, **N** rename, **S** suspension report (what to change on the
wheel mounts, after some driving), **U** check for updates, **Q** quit.

## Settings
`edit /factoryos/config/miner.cfg` on the miner, then reboot:

| Setting | Default | Meaning |
|---|---|---|
| `drive` | 64 | Track speed at full throttle (rpm) |
| `turn` | 48 | Speed difference at full steering (rpm) |
| `maxRpm` | 256 | Never faster than this |
| `drillRpm`, `drillRamp` | 256, 64 | Drill speed, and how fast it spins up (rpm per second) |
| `hold` | `{}` | Tunnel hold tuning, such as `{ maxAngle = 8 }`. All values are at the top of `services/tunnel_hold.lua`. |
| `controllers`, `inputs`, `forward` | | Filled in by **T**, **C** and driving |

## Coming from borehud
FactoryOS replaces its router, transmitter and glasses display on the miner. Not carried over:
the pages that list every peripheral, `router scan`, redstone link controls and snapping to
90 degrees without tunnel hold.
