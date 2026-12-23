# Boot persistence: how to make a process survive a reboot

> **Educational example.** Target: Ubuntu 26.04 LTS, systemd 259. Verified-on dates are in the README.

**Question this answers:** a script must run after every boot, and some work must run on a schedule. Which mechanism should you use, and why?

## Options compared

| Mechanism | Starts at boot | Restarts on crash | Catches up missed runs | Logs | Dependency ordering | Verdict |
|---|---|---|---|---|---|---|
| **systemd service** (`demo-app.service`) | Yes (`enable`) | Yes (`Restart=`) | n/a | journald + `LogsDirectory=` | Yes (`After=`, `Wants=`) | **Use for long-running processes** |
| **systemd timer** (`demo-app-heartbeat.timer`) | Yes (timer is enabled) | Per run | **Yes** (`Persistent=true`) | journald, one unit per run | Yes | **Use for scheduled work** |
| **cron `@reboot`** (`demo-app.cron`) | Yes | **No** | No | Whatever you redirect | **No** (cron does not know about the network) | Legacy only |
| **SysV init script** | Via compatibility layer | No | No | Manual | Crude | **Do not use**. Ubuntu 26.04 is the last release with SysV compatibility, removal is announced for 26.10 |

## Recommendation

1. **Long-running process → systemd service.** You get supervision, ordering, log capture, resource limits and sandboxing for free.
2. **Scheduled job → systemd timer + oneshot service.** Missed runs are caught up, each run has its own status and log, and `systemctl list-timers` shows the next run.
3. **cron `@reboot`** only when you cannot touch systemd (a shared host, a user without root). Nothing restarts it if it dies.

## Why `After=network-online.target` needs `Wants=`

- `After=` only **orders** two units *if both are being started*. It does not start the other one.
- `Wants=network-online.target` is what pulls the target into the boot.
- You need both for "start me after the network is up".
- `demo-app` does not use the network, so this is in the unit **to teach the pattern**. For a real service without a network dependency, remove both lines: waiting for `network-online` can lengthen boot.

## `enable` vs `start`

- `enable` creates a symlink in `multi-user.target.wants`. It controls **the next boot**.
- `start` runs the unit **now**.
- `enable --now` does both. Forgetting `enable` is the classic "works until the first reboot" bug.

## Cron vs timer: the missed-run difference

If a machine is off at 10:15 and the job is due at 10:15:

- **cron**: the run is silently skipped.
- **timer with `Persistent=true`**: systemd records the last trigger time on disk and runs the job soon after boot.

## Caveats

- **Tested on Ubuntu 26.04 (2026-12-23):** `@reboot` works inside `/etc/cron.d/` with a user field. After the process was killed, cron did not restart it. The systemd service did restart.
- **Not tested:** the timer catching up a missed run (`Persistent=true`).
- A container cannot reproduce real boot ordering. See [LAB-ENVIRONMENT.md](LAB-ENVIRONMENT.md).

## Interview angles

- "Why not cron `@reboot`?" No supervision, no ordering, no catch-up.
- "What does `Persistent=true` do?" See above.
- "`After=` without `Wants=`?" Ordering only, no dependency.
