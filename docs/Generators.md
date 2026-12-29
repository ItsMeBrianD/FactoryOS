# Generators

A building computer can switch **Create Diesel Generators** on and off by the stress on their
network, so only as many run (and burn fuel) as the factory needs.

Not tried in game yet. How the engines, relays and Stressometer behave comes from the source of
Create Diesel Generators 1.3.16, CC: Tweaked and Create 6.0.10.

## What to build
1. A **Redstone Relay** (CC: Tweaked) for each generator, with its **front against the
   generator**. A full redstone signal stops a diesel engine and no signal lets it run. Only the
   front gives the signal, so the relay's other sides may touch other generators. When you place
   a relay, its front points away from you: stand so that you look toward the generator. The
   front can't point up or down, so put the relay beside the generator, not on top.
   Normal and modular diesel engines may stand side by side. **Huge** engines pass the signal on
   to an engine that touches them, so leave a block between those.
2. A **Stressometer** on the shafts the generators share.
3. A **wired modem** on every relay, on the Stressometer and on the building computer, joined
   by networking cable. Right-click the modems on the relays and the Stressometer: they turn red.

The computer also needs its ender or wireless modem, like every [building node](Setup-and-Pairing).

## Setup
Press **G** on the building computer. One page has everything:
- **Add a generator...** lists the relays it can reach. **T** switches the selected one the
  other way for 4 seconds, so you can see which generator it is. Enter adds it.
- Open a generator to change its **name** (shown everywhere in place of `redstone_relay_3`), its
  relay, or its place in the order, and to remove it. **Switching** can be automatic, always on
  or always off, for example while you work on it.
- The rules, under **Switching**:

| Setting | Default | What it does |
|---|---|---|
| Stressometer | the only one there is | Pick one when the building has several |
| Start another at | 80% load | High load for 3 seconds starts the next generator. Overstressed or standing still starts it at once. |
| Stop one if the rest stay under | 60% load | Stops the last one only if the others can carry the load with room to spare |
| Wait before stopping | 30 s | Low load has to last this long |
| Always keep running | 1 | Set 0 only if something else, like water wheels, turns the same network |

Generators start from the top of the list and stop from the bottom. FactoryOS measures what each
one adds when it switches it, so they don't have to be the same size.

## When something is wrong
- **A generator never stops:** the front of its relay isn't against it. Check with **T**.
- **no power:** it was started but added nothing, most likely because it has no fuel. It stays
  on and the next one is started.
- **relay missing:** the relay or its cable is gone. That generator can't be switched.
- **Stressometer missing or unreadable:** every automatic generator runs.
- **The program is closed** (Q or Ctrl+T): every automatic generator runs.
- **The computer is broken, turned off or crashes:** relays keep their last signal, so stopped generators stay
  stopped until it is back. After a world restart relays send nothing, and all generators run
  until the computer has stopped the ones it doesn't need.

The building's page on main's monitors and on the pocket remote lists the generators. They
can only be changed on the building computer.
