# FactoryOS

FactoryOS is a CC: Tweaked system for running a **Create 6** factory. A main
computer reads stock from a Stock Ticker. It runs send and craft actions, and it
watches machine health, GPS and building nodes. It also keeps stock history and
shows all of this on monitors and pocket remotes.

Install main (Advanced Computer) with:
```
wget run https://raw.githubusercontent.com/ItsMeBrianD/FactoryOS/main/install.lua
```

## Using it
- [Quick reference](Quick-Reference): the short player guide (also printed as the in-game guidebook)
- [Hardware](Hardware): which computers and peripherals you need
- [Setup and pairing](Setup-and-Pairing): main, the factory key, installer floppies, remotes, nodes and GPS hosts
- [Main menu](Main-Menu): main's terminal management menu and editors
- [Monitors](Monitors): monitor pages, switching pages, text size
- [Pocket remote](Pocket-Remote): the pocket's pages, menu, keys and order form

## Features
- [Actions](Actions): send actions and craft actions
- [Alerts and sound](Alerts-and-Sound): low-stock thresholds and sound cues
- [Health and GPS](Health-and-GPS): Stressometer / Speedometer health and GPS host health
- [Buildings, map and history](Map-and-History): building nodes, the factory map, stock charts
- [Install and updates](Updates): the GitHub installer, self-update, rollback and auto-restart
- [Reset all data](Reset-All-Data): what a reset wipes and what it keeps
- [Miner](Miner): drive a tracked Create: Offroad miner and keep its tunnels on the block grid
- [Vein miner](Vein-Miner): a turtle that digs out a whole ore vein and unloads into a contraption
- [Generators](Generators): switch diesel generators on and off by the stress on their network, and watch their fuel
- [Printed guidebook](Guidebook): print the quick reference as an in-game book

## Reference
- [Config files](Config-Files): every config and data file, and the computer it lives on
- [Architecture](Architecture): the module layout
- [Network protocol](Network-Protocol): rednet messages, signing and the op list
- [Extending](Extending): adding pages, menu entries, ops and modules
- [Development](Development): tests, `bump-version.sh` and git

*This wiki is generated from `docs/` in the repo. Edit it there, then run `scripts/publish-wiki.sh`.*
