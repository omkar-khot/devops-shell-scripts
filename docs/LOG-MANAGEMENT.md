# Log management: segregation and rotation

> **Educational example.** Target: Ubuntu 26.04 LTS (logrotate 3.22.0, rsyslog 8.2512.0, systemd 259). The configs were run on 2026-12-23. See "Validation record" below.

## Data flow

```
demo-app.sh ──┬─ file (fd 3) ─────────► /var/log/demo-app/demo-app.log        (rotated by logrotate, HUP via systemctl reload)
              ├─ logger -p local3.* ──► rsyslog ──┬─► /var/log/apps/demo-app/error.log  (severity <= 3)
              │                                   └─► /var/log/apps/demo-app/all.log    (everything)
              └─ stderr ──────────────► journald  (limits in journald-demo-app.conf)
```

One app, three destinations on purpose, so each mechanism can be studied separately.

## logrotate: the key problem

The app **holds its log file open**. `rename` moves the *name*, not the open file descriptor, so the app keeps writing to the renamed file.

| Strategy | How | Trade-off |
|---|---|---|
| **postrotate + reload (used)** | rename, create a new file, tell the app to reopen (SIGHUP) | No lost lines. Needs an app that handles the signal |
| **copytruncate** | copy, then truncate the original | Works for any app, but lines written between copy and truncate are **lost**, and it doubles I/O |

**Recommendation:** postrotate whenever you control the app. `copytruncate` only for apps you cannot change.

## Directives used (and why)

| Directive | Why |
|---|---|
| `su demo-app demo-app` | The directory belongs to the service user. Rotating as root there lets a compromised service account use symlinks to make root touch other files |
| `daily`, `rotate 14` | 14 days of history |
| `compress` + `delaycompress` | Newest rotated file stays plain for one more cycle, in case a process still writes to it |
| `missingok`, `notifempty` | No error if absent, no empty rotations |
| `create 0640 ...` | New file with restrictive permissions |
| `sharedscripts` | Run `postrotate` once for all matched files |
| `postrotate` with `is-active` | A stopped service does not turn into a logrotate error |

## rsyslog

- Routing is done in RainerScript on `$programname` and `$syslogseverity`.
- `$syslogseverity <= 3` means error and worse (0 emerg, 1 alert, 2 crit, 3 err).
- `stop` at the end prevents the message also landing in `/var/log/syslog`. Remove it if you want both.
- rsyslog keeps its files open, so those need a HUP too: `systemctl kill --signal=HUP rsyslog.service`.

## journald

- Limits (`SystemMaxUse`, `MaxRetentionSec`) are **system-wide**, not per app. That is why `install.sh` makes them opt-in (`--with-journald`).
- Per-app limits are not a journald feature in this setup. Use a cgroup/unit setting or ship the logs elsewhere.

## Permissions

- App log: `0640 demo-app:demo-app` (from `UMask=0027`), directory `0750` (from `LogsDirectory=`).
- rsyslog files: `0640 syslog:adm` (set in the `action()` lines), so the `adm` group can read.
- Nothing is world-readable. Logs often contain user data.

## Validation record

Run on 2026-12-23 on a booted Ubuntu 26.04 test system (systemd-nspawn, limited to the capabilities Docker grants by default): systemd 259.9, logrotate 3.22.0, rsyslog 8.2512.0.

| Check | Command | Pass looks like | Result |
|---|---|---|---|
| logrotate config parses | `sudo logrotate -d /etc/logrotate.d/demo-app` | No errors, shows "rotating pattern" | Pass |
| Forced rotation | `sudo logrotate -f /etc/logrotate.d/demo-app` | `demo-app.log.1` appears, app writes to a **new** `demo-app.log` | Pass, same PID, no deleted files held open |
| rsyslog config parses | `sudo rsyslogd -N1` | `rsyslogd: End of config validation run. Bye.` and exit 0 | Pass |
| Routing works | `logger -t demo-app -p local3.err "test"` | line appears in `error.log` and `all.log` | Pass, and not in `/var/log/syslog` |
| journald limits applied | `journalctl --disk-usage` | within `SystemMaxUse` | 8M used. The limit itself was never reached |

### What the first run got wrong

| Finding | Fix |
|---|---|
| The app log was created `0644` until the first rotation | `UMask=0027` in the service |
| rsyslog's first files belonged to group `syslog`, not `adm` | Owner and group set in `action()` |
| `logrotate -d` only warns about a misspelled option and exits 0 | `install.sh` now treats "unknown option" as a failure |

## Known limitations

- 14 days by count of rotations, not by size. A noisy app can still fill the disk between rotations. v2 adds `maxsize`.
- No central shipping (Loki/ELK). That is a later topic.
