This is the main controller computer

# FactoryOS

A CC: Tweaked system for running a **Create 6** factory. A main computer reads stock
from a Stock Ticker. It runs send and craft actions, and it watches machine health,
GPS and building nodes. It also keeps stock history and shows all of this on
monitors and pocket remotes.

## Install
On an **Advanced Computer** with HTTP enabled:
```
wget run https://raw.githubusercontent.com/ItsMeBrianD/FactoryOS/main/install.lua
```
After that, main updates itself from this repo. Building nodes, GPS hosts and pocket
remotes get their code and the factory key from main. Put a blank floppy or a pocket
computer in main's disk drive.

## Hardware
- **Main:** an Advanced Computer with an ender modem and a Create Stock Ticker. A disk
  drive, monitors (1x1 to 8x6), a speaker, Redstone Requesters and Stressometers /
  Speedometers are optional.
- **Pocket remote:** an advanced pocket computer with an ender modem.
- **Building node:** any computer with an ender or wireless modem.
- **GPS hosts:** 4 or more computers with ender modems, not all on one plane.
- **Optional mods:** [Advanced Peripherals](https://github.com/ItsMeBrianD/FactoryOS/wiki/Advanced-Peripherals)
  blocks on main add chat alerts, players, weather and ME / RS storage pages. They show up
  when attached and hide when removed.

## Documentation
The full docs are in the [wiki](https://github.com/ItsMeBrianD/FactoryOS/wiki). Its source is [`docs/`](docs):
- [Hardware](https://github.com/ItsMeBrianD/FactoryOS/wiki/Hardware) · [Setup and pairing](https://github.com/ItsMeBrianD/FactoryOS/wiki/Setup-and-Pairing)
- [Main menu](https://github.com/ItsMeBrianD/FactoryOS/wiki/Main-Menu) · [Monitors](https://github.com/ItsMeBrianD/FactoryOS/wiki/Monitors) · [Pocket remote](https://github.com/ItsMeBrianD/FactoryOS/wiki/Pocket-Remote)
- [Actions](https://github.com/ItsMeBrianD/FactoryOS/wiki/Actions) · [Alerts and sound](https://github.com/ItsMeBrianD/FactoryOS/wiki/Alerts-and-Sound) · [Health and GPS](https://github.com/ItsMeBrianD/FactoryOS/wiki/Health-and-GPS) · [Buildings, map and history](https://github.com/ItsMeBrianD/FactoryOS/wiki/Map-and-History)
- [Install and updates](https://github.com/ItsMeBrianD/FactoryOS/wiki/Updates) · [Reset all data](https://github.com/ItsMeBrianD/FactoryOS/wiki/Reset-All-Data)
- [Config files](https://github.com/ItsMeBrianD/FactoryOS/wiki/Config-Files) · [Architecture](https://github.com/ItsMeBrianD/FactoryOS/wiki/Architecture) · [Network protocol](https://github.com/ItsMeBrianD/FactoryOS/wiki/Network-Protocol)
- [Extending](https://github.com/ItsMeBrianD/FactoryOS/wiki/Extending) · [Development](https://github.com/ItsMeBrianD/FactoryOS/wiki/Development)

## Development
- Edit the code in `computer/1/factoryos`, then run `./bump-version.sh` from the save's
  `computercraft/` folder. The Lua 5.1 tests are in `computercraft/test/`. See
  [Development](https://github.com/ItsMeBrianD/FactoryOS/wiki/Development).
- Edit the docs in `docs/`, then run `scripts/publish-wiki.sh` to update the wiki.
