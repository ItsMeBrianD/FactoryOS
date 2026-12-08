# Machine health and GPS

## Machine health
Stressometers and Speedometers wired to main, plus every building's gauges
(`services/health.lua`, `config/health.cfg`).
- Statuses: `ok`/`idle`/`ignored`/`missing` (fine), `high` (warn: stress at or above
  `warnPercent`), `over`/`stopped`/`slow`/`lost`/`error` (problem).
- A problem must last `graceSeconds` before it alerts. Reminders follow every
  `remindMinutes`, and a recovery is announced if `announceRecovery` is set.
- Per gauge: `label`, `ignore` (shown but never alerts), `alwaysOn` (stopped counts as a
  problem even if the line hasn't run since boot), `minRpm` (speedometers), and `pair`. A
  Speedometer and a Stressometer that are paired, or that share a label, form one line.
- Cues: `machineAlarm` (problem), `machineWarn`, `machineOk` (recovered). Notices are
  pushed to remotes.
- `invertDirection` flips CW/CCW if the direction shown is backwards.

## GPS health
Main pings the GPS channel itself every 15 s without blocking, and counts who answers
(`services/gps.lua`). Hosts are saved in main's `config/gps.cfg`. A host that is gone for
good stays listed as offline until you remove it (G > H).

| Status | When |
|---|---|
| OK | A fix, 4+ hosts heartbeating, and not all on one plane |
| WARN | A fix, but fewer than 4 hosts, hosts on one plane, or a host's coordinates disagree with the rest (needs 5+ answering) |
| CRIT | No fix two checks in a row, or no wireless modem on main |

Status changes beep and pop up on remotes. A host is offline after 30 s with no heartbeat.
With no GPS hosts the section stays hidden. It shows on the Health page on monitors
and on the pocket.
