# Reset all data

**Only on main's own terminal:** **R Data > Reset all data**, confirmed twice. There is
deliberately no monitor button and no network op (`services/reset.lua`).

| | Wiped | Kept |
|---|---|---|
| Main | `data/`: stock history, monitor page picks, per-monitor text sizes, pinned chart items. Also `config/actions.cfg` (actions + addresses), `config/alerts.cfg`, `config/health.cfg` (gauge names / settings) `config/nodes.cfg` (known buildings) and `config/miners.cfg` (known miners) | Code, `VERSION` / `ROLE` / `SYNCED`, logs, `main.cfg`, `sound.cfg`, `gps.cfg`, `remotes.cfg`, `auth.cfg`, `reset.cfg` |
| Building nodes | `data/` (in/out counts, `flow.dat`) | Everything else, including `node.cfg` |
| Pockets, GPS hosts | nothing | everything |

- Main restarts 3 s later.
- Main also stores a new token in `config/reset.cfg` and sends it in every
  `nodes.report` reply. A node that sees a token different from the one it saved
  (`node.cfg` `resetToken`) wipes its `data/` and reboots. The first token a node ever sees
  is only stored.
