# Changelog

All notable changes are recorded here. Format: [Keep a Changelog](https://keepachangelog.com/), versions follow [SemVer](https://semver.org/).

## [0.1.0] - 2026-12-23

Slice 1a: boot persistence, log rotation, log segregation. v1, targets depth L1 to L2.

### Added
- `demo-app/demo-app.sh`: demo logger that handles SIGHUP (reopen log), SIGTERM and SIGINT.
- `boot-persistence/`: `demo-app.service`, `demo-app-heartbeat.service`, `demo-app-heartbeat.timer`, and `demo-app.cron` (comparison only).
- `log-management/`: logrotate, rsyslog and journald configs.
- `scripts/install.sh`: dry-run-by-default installer with `--apply`, `--uninstall`, `--with-journald`.
- `docs/`: boot persistence comparison, log management guide, deleted-file break-it lab, lab environment guide.
- `lab/Dockerfile`: throwaway Ubuntu 26.04 with systemd.
- Repo baseline copied from `devops-portfolio-standards`.

### Fixed (before the first release)
- App log is created `0640`, not `0644` (`UMask=0027`).
- rsyslog files belong to `syslog:adm` from the start.
- `install.sh` rejects misspelled logrotate options, which `logrotate -d` only warns about.

### Known gaps
- Timer catch-up after downtime, journald limits and network ordering at boot are not tested.
- No service sandboxing yet (planned for v2).
