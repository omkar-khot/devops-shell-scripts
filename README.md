# devops-shell-scripts

Example shell scripts and Linux configs for boot persistence, log rotation and log segregation, built around a small demo app.

> **Educational example code, not a drop-in production setup.** All data is dummy data. Read the comments, understand the trade-offs, adapt to your own environment.

**Status:** v0.1.0, slice 1a. Slices 1b and 1c (other everyday scripts) and a hardened v2 are planned.

## What is in here

```
demo-app/demo-app.sh                 demo logger: file + syslog, reopens log on SIGHUP
boot-persistence/                    systemd service, timer, and a cron @reboot comparison
log-management/                      logrotate, rsyslog, journald configs
scripts/install.sh                   dry-run-by-default installer
lab/Dockerfile                       throwaway Ubuntu 26.04 with systemd, for testing
docs/                                comparisons, log guide, break-it lab, lab setup
```

## Tested with

| Item | Version | Where | What was tested |
|---|---|---|---|
| Ubuntu | 26.04 LTS | Test system (systemd-nspawn) | Everything in this table unless noted |
| systemd | 259.9 | Test system | Start, start at boot, restart after a crash, heartbeat job, timer active |
| logrotate | 3.22.0 | Test system | Two forced rotations, no deleted files held open |
| rsyslog | 8.2512.0 | Test system | Routing by program and severity |
| cron | 3.0pl1 | Test system | `@reboot` starts the app, does not restart it |
| Docker lab | Docker 29.1.3 | Ubuntu 26.04.1 laptop | Install, rotation, routing, crash restart, scheduled timer run, `docker restart` |
| `install.sh` | v0.1.0 | Test system | Dry run, `--apply` twice, `--with-journald`, `--uninstall`, three broken configs |
| ShellCheck, shfmt | 0.11.0, 3.12.0 | Ubuntu 26.04.1 laptop | `make lint` |

Verified-on date: **2026-12-23**. Details are in [docs/LOG-MANAGEMENT.md](docs/LOG-MANAGEMENT.md).
**Not tested yet:** a missed timer run (`Persistent=true`), journald limits being reached, and real network ordering at boot.

## Quick start

1. Read the dry run, which changes nothing:
   ```bash
   bash scripts/install.sh
   ```
2. Set up a throwaway lab ([docs/LAB-ENVIRONMENT.md](docs/LAB-ENVIRONMENT.md)). **Do not apply on a machine you care about.**
3. In the lab: `sudo bash scripts/install.sh --apply`
4. Remove: `sudo bash scripts/install.sh --apply --uninstall` (keeps the user and the logs on purpose).

Scripts are called with `bash` because files uploaded through the GitHub web UI lose their executable bit.

Try the demo app on its own, no root needed:

```bash
bash demo-app/demo-app.sh --log-dir "$(mktemp -d)" --count 3 --interval 1 --no-syslog
```

## Design decisions

- **systemd service for the long-running app, timer for scheduled work.** cron `@reboot` is included only as a comparison. See [docs/BOOT-PERSISTENCE-COMPARISON.md](docs/BOOT-PERSISTENCE-COMPARISON.md).
- **logrotate `postrotate` + reload instead of `copytruncate`**, so no log lines are lost.
- **Installer is a dry run unless `--apply` is passed**, and removes a config that fails validation.
- **The lab avoids `--privileged`.** Docker's default capabilities are enough. See [docs/LAB-ENVIRONMENT.md](docs/LAB-ENVIRONMENT.md).
- **journald limits are opt-in** because they are system-wide.

## Break-it lab

[Deleted file, disk still full](docs/LAB-DELETED-FILE-DISK-FULL.md): symptom, evidence with `lsof +L1`, root cause, fix.

## Known limitations

- Hardening (sandboxing options, size-based rotation, tests) is planned for v2. The service's baseline `systemd-analyze security` score is **9.2 UNSAFE** on systemd 259, which v2 improves.
- No central log shipping.

## License

MIT. See [LICENSE](LICENSE).
