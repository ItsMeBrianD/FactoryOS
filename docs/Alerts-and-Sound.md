# Low-stock alerts and sound

- Thresholds are in `config/alerts.cfg` on main (`L` editor). When an item drops below its
  threshold, main plays `lowStock` and pushes a `notice` to remotes.
- Main reminds you every `remindMinutes` while the item stays low, and announces restocks if
  `announceRestock` is set.
- Sound (`services/sound.lua`, `config/sound.cfg` on every computer):
  - With no speaker, everything stays quiet.
  - Settings: `enabled`, `volume` 0-3, `cooldownSeconds`, and `autoActions` (also play cues for
    timed runs).
  - `cues.<name>`: `true` (default tune), `false` (off), a note list
    `{ {"bell", 12, 0}, ... }`, or a sound id string.
  - Cues: `lowStock`, `restocked`, `actionStart`, `actionProgress`, `actionOk`, `actionFail`,
    `notice`, `machineAlarm`, `machineWarn`, `machineOk`.
