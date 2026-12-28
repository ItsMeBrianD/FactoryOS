# Install and updates

The repo (`ItsMeBrianD/FactoryOS`) is the contents of `computer/1`: `factoryos/`,
`startup.lua`, `install.lua`, `README.md` and `docs/` (this wiki's source). It must be
public. Only `factoryos/` (minus per-install state) and `startup.lua` go onto a computer.

## Install from GitHub
On a fresh **Advanced Computer** with internet access (HTTP enabled), run:
```
wget run https://raw.githubusercontent.com/ItsMeBrianD/FactoryOS/main/install.lua
```
- It finds the latest commit on `main`, downloads `factoryos/` and `startup.lua` pinned to
  that commit, and checks every file's size. Nothing is written until all of them arrived.
- It writes `COMMIT`, `VERSION` and `config/github.cfg` (pointing at the same repo), then
  reboots. `config/`, `data/` and `logs/` are never touched.
- If FactoryOS is already installed it asks first. It refuses to run on a pocket, on a
  basic computer, or in a git checkout.
- **It installs main only.** Nodes, GPS hosts and pocket remotes still get their code and
  the factory key from main (installer floppy, main's disk drive).
- To install from a fork, edit `OWNER` / `REPO` / `BRANCH` at the top of `install.lua`.

## Updates from GitHub
Main checks GitHub for a new commit (`services/github.lua`, `core/ghupdate.lua`).
- **Settings:** `config/github.cfg`: `enabled`, `owner`, `repo`, `branch` (`main`),
  `autoApply` (`true`; `false` only reports "update available"), `checkMinutes` (15).
- **Check:** every `checkMinutes`, one call to `api.github.com/.../commits/<branch>`.
  GitHub allows 60 calls an hour per IP without a login. On 403 / 429 main waits until
  `X-RateLimit-Reset` (or `Retry-After`, or a doubling backoff up to 6 h).
- **Download:** the file list of the new commit, then each file from
  `raw.githubusercontent.com/<owner>/<repo>/<sha>/...`. Files that match the installed ones
  are skipped. The rest are staged in `.update/stage/`. A request that gets no answer (or a
  5xx) is tried 3 times. A missing or wrong-sized file, or too
  little disk space, aborts with nothing changed. Skipped: `config/`, `data/`, `logs/`,
  `VERSION`, `ROLE`, `SYNCED`, `REMOTE`, `COMMIT`, dotfiles and top-level files other than
  `startup.lua`.
- **If updates keep failing:** choose Exit to shell in Y System, then run the install command
  above. It replaces the code and keeps `config/`, `data/` and `logs/`.
- **Apply:** once no action is sending and no editor is open (at most 5 minutes), the old
  files move to `.update/backup/`, the new ones move in, and `COMMIT` and `VERSION` are
  written. Main restarts through the usual [auto-restart](#auto-restart-on-update) and
  nodes / remotes pull the new code from main.
- **Rollback:** `startup.lua` counts boots until main has run for a minute. If main exits
  with an error, or boots 3 times without getting there, the backup is put back, main
  reboots, and that commit is not installed again automatically. **B Roll back** in the
  menu does the same by hand.
- **Dev checkout:** if `/.git` exists (like `computer/1` here) main only checks and shows the
  latest commit. It never installs.
- **Where to see it:** **Y System > G GitHub updates** (status, installed and latest commit,
  last check, API calls left, last error; **C** check now, **I** install latest, **B** roll
  back), the monitor System page and the pocket's Net page.

- **Disk space:** FactoryOS is close to 1 MB, and CC: Tweaked gives each computer 1,000,000
  bytes by default. An update also needs room for the new files and the backup. If main says
  "not enough disk space", raise `computer_space_limit` in the server's
  `computercraft-server.toml` (4000000 is plenty) and restart the server.

## Auto-restart on update
- Every computer checks `/factoryos/VERSION` every 10 s and reboots 3 s after it changes
  (`core/updater.lua`). Main shows a banner on its monitors first.
- Main waits while an action is sending or an editor is open, for at most 5 minutes.
- Nodes, GPS hosts and remotes also ask main for its file list every 30 s
  (`code.manifest`). They download the files that changed and restart.
