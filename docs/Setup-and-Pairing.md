# Setup and pairing

## 1. Main computer
1. Place an **Advanced Computer** with an ender modem and a Stock Ticker within reach
   (directly or on a wired modem). Add monitors, a speaker and a disk drive if you want them.
2. Install it with the one-line command on [Install and updates](Updates#install-from-github),
   or copy `factoryos/` and `startup.lua` onto it and reboot.
3. On its first start main creates the **factory key**, `config/auth.cfg`:
   `{ id = 16 hex, name = "My Factory", secret = 64 hex, created }`. Rename the factory under
   **F Factory**. Monitor headers show the factory name.

## 2. Factory key (pairing)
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

## 3. Installer floppy (nodes, GPS hosts and miners)
1. Put a disk drive next to main and insert a **blank** floppy. Main writes the network
   installer (`installer/disk_startup.lua` as `startup.lua`, about 10 KB, plus the key), labels it
   "FactoryOS Installer", beeps and shows a notice. Disks with other files are left
   alone. An installer disk left in the drive is refreshed whenever main's version or
   key changes. You can also (re)write a disk from **I Installer disk**.
2. Put the disk in a drive next to a fresh computer that has a modem and turn it on. It
   asks: **building node** (plus the building's name), **GPS host** **miner** (plus its name, see [Miner](Miner)) or, on a turtle, **vein miner** (see [Vein miner](Vein-Miner)). It copies the key,
   finds main, downloads the node file set (`core/nodefiles.lua`) over the modem,
   checks every file and starts. If main doesn't answer, press R to retry. Nothing is
   written until every file arrived.
3. Take the disk out. If you leave it in, an installed node only reinstalls when you
   press R during boot. Main and pocket remotes just boot normally.

## 4. Pocket remotes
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

## 5. Building nodes
A node reports everything it can reach, directly or over a wired modem:
- **Gauges:** they join main's Health page as "<building> Stressometer" etc. and alert
  like main's own gauges.
- **Stock Ticker:** the building's own stock (top 200 items).
- **Packagers:** in/out counts from Create events. `package_received` counts as in and
  `package_created` as out. Counts are kept per minute for an hour in `data/flow.dat`. A box that a
  building packs and unpacks again within 60 s is a loop-back. It is not counted, and it
  is reported as returned.

Node terminal keys: **N** rename, **C** set coordinates, **L** locate now, **G** [generators](Generators), **U** check
for updates, **Q** quit. Nodes report every 10 s, and gauges every 2 s while they change.
Main marks a node offline after 35 s with no report. An offline building's gauges keep
their last reading.

## 6. GPS hosts
- You need at least **4** hosts with ender modems, spread out and **not all on one Y level or plane**.
  A 5th is a spare and also lets main spot a host with wrong coordinates.
- Install each one from the installer disk and pick **GPS host**. Its position comes from
  `config/gps.cfg` on the host. If that is missing it asks 4 running hosts, and failing
  that it asks you. Press **C** on the host to change it. Use the **block the ender modem is
  mounted on** (CC GPS gives the modem's position), or every fix shifts.
- A host answers GPS pings like `gps host x y z` and sends main a heartbeat every
  10 s. Host keys: **C** coordinates, **U** check for updates, **Q** quit.

See also: [Hardware](Hardware), [Main menu](Main-Menu), [Install and updates](Updates).
