#!/usr/bin/env bash
# =============================================================================
# FILE        : scripts/install.sh
# PURPOSE     : Install (or remove) the demo app, its systemd units, and the
#               log configuration on a Linux machine. Safe by default: it only
#               PRINTS what it would do unless you pass --apply.
# USAGE       : scripts/install.sh                      dry run (changes nothing)
#               sudo scripts/install.sh --apply         install
#               sudo scripts/install.sh --apply --with-journald
#               sudo scripts/install.sh --apply --uninstall
# PREREQUISITES: bash >= 4, root for --apply, and on the target machine: systemd,
#               logrotate, rsyslog, systemd-analyze, useradd, install.
#               Run --apply in the lab (see docs/LAB-ENVIRONMENT.md), NOT on a
#               machine you care about: it writes to /etc and restarts rsyslog.
# INPUTS      : Options below. Source files from this repository.
# OUTPUTS     : Files under /usr/local/bin, /etc/systemd/system, /etc/logrotate.d,
#               /etc/rsyslog.d (and /etc/systemd/journald.conf.d with
#               --with-journald). Exit codes: 0 ok, 1 error, 2 bad usage.
# EXAMPLE OUTPUT:
#   Real dry run in the authoring workspace (timestamps removed, paths shortened
#   to <repo>; the demo-app user already existed there, so useradd is not shown):
#     $ scripts/install.sh
#     [INFO] DRY RUN: nothing will be changed. Use --apply to make the changes.
#     [INFO] User demo-app already exists
#     [INFO] [dry-run] install -D -m 0755 <repo>/demo-app/demo-app.sh /usr/local/bin/demo-app.sh
#     [INFO] [dry-run] install -D -m 0644 <repo>/boot-persistence/demo-app.service /etc/systemd/system/demo-app.service
#     ... (heartbeat service, timer, logrotate and rsyslog installs) ...
#     [INFO] [dry-run] systemd-analyze verify /etc/systemd/system/demo-app.service ...
#     [INFO] [dry-run] check_logrotate /etc/logrotate.d/demo-app
#     [INFO] [dry-run] rsyslogd -N1
#     [INFO] [dry-run] systemctl daemon-reload
#     [INFO] [dry-run] systemctl restart rsyslog.service
#     [INFO] [dry-run] systemctl enable demo-app.service demo-app-heartbeat.timer
#     [INFO] [dry-run] systemctl restart demo-app.service
#     [INFO] [dry-run] systemctl start demo-app-heartbeat.timer
#     [INFO] Done                                   (exit 0)
#   An unknown option prints usage and exits 2. check_logrotate is a helper in this
#   script that runs `logrotate -d`.
#   --apply, a second --apply, --with-journald and --uninstall were run on a
#   booted Ubuntu 26.04 test system (systemd-nspawn, 2026-12-23): all exit 0.
#   --apply was also run in the Docker lab (docs/LAB-ENVIRONMENT.md): exit 0.
# VERSION     : v0.1.0   (see CHANGELOG.md)
# DEPTH LEVEL : L2 production-grade
# NOTES       : - Default is dry run. The classic template uses --dry-run to opt
#                 IN to safety; for a script that edits /etc it is safer to make
#                 the dangerous mode the one you must ask for.
#               - Every change goes through run(), so the dry run shows exactly
#                 what --apply would execute.
#               - Idempotent: running --apply twice gives the same result
#                 (install overwrites, the user is only created if missing).
#               - Config files are validated after install. If the rsyslog or
#                 logrotate check fails the new file is removed, so a typo cannot
#                 break logging at the next restart or reboot. Tested with a broken
#                 rsyslog file, a missing brace and a misspelled logrotate option.
#               - journald limits are SYSTEM-WIDE, so they are opt-in.
#               - Uninstall keeps the user and the log files on purpose: deleting
#                 logs is not something an uninstaller should decide.
#               - No temporary files, so there is no cleanup trap to register.
# =============================================================================

# -e: exit on error, -u: error on unset variables, -o pipefail: a pipeline
# fails if any command in it fails. Together they stop silent partial failure.
set -euo pipefail

SCRIPT_NAME=$(basename "$0")
readonly SCRIPT_NAME
# Resolve the repository root from this file's location, so the script works
# from any current directory.
SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
readonly SCRIPT_DIR
REPO_ROOT=$(dirname "$SCRIPT_DIR")
readonly REPO_ROOT

readonly APP_USER=demo-app
readonly BIN_DEST=/usr/local/bin/demo-app.sh
readonly UNIT_DIR=/etc/systemd/system
readonly LOGROTATE_DEST=/etc/logrotate.d/demo-app
readonly RSYSLOG_DEST=/etc/rsyslog.d/30-demo-app.conf
readonly JOURNALD_DEST=/etc/systemd/journald.conf.d/50-demo-app.conf

APPLY=false
UNINSTALL=false
WITH_JOURNALD=false

log() {
  local level=$1
  shift
  printf '%s [%s] %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$level" "$*" >&2
}

info() {
  log INFO "$@"
}

warn() {
  log WARN "$@"
}

die() {
  log ERROR "$@"
  exit 1
}

usage() {
  cat <<EOF
Usage: ${SCRIPT_NAME} [options]

Without options this is a DRY RUN: it prints what it would do and changes nothing.

Options:
  --apply           Actually make the changes (needs root)
  --uninstall       Remove what was installed (combine with --apply)
  --with-journald   Also install the SYSTEM-WIDE journald limits
  -h, --help        Show this help

Exit codes: 0 ok, 1 error, 2 bad usage
EOF
}

bad_usage() {
  printf '%s: %s\n\n' "$SCRIPT_NAME" "$1" >&2
  usage >&2
  exit 2
}

# Run a command, or only print it in dry-run mode. Route EVERY change through
# this so the dry run is trustworthy.
run() {
  if "$APPLY"; then
    info "run: $*"
    "$@"
  else
    info "[dry-run] $*"
  fi
}

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "Required command not found: $1"
}

require_root() {
  [[ $EUID -eq 0 ]] || die "--apply needs root. Re-run with sudo, or omit --apply for a dry run."
}

# Run a validation command. If it fails, remove the file that was just
# installed and stop, so a broken config is never left behind.
check_or_remove() {
  local file=$1
  shift
  if ! run "$@"; then
    warn "Check failed: $*"
    run rm -f "$file"
    die "Removed ${file}. Fix the source file in the repository and run again."
  fi
}

# `logrotate -d` exits 0 when it meets a misspelled option: it prints "unknown
# option" and ignores the line. Treat that as a failure too.
check_logrotate() {
  local output
  output=$(logrotate -d "$1" 2>&1) || {
    printf '%s\n' "$output" >&2
    return 1
  }
  printf '%s\n' "$output" >&2
  if grep -q 'unknown option' <<<"$output"; then
    return 1
  fi
}

ensure_user() {
  if id -u "$APP_USER" >/dev/null 2>&1; then
    info "User ${APP_USER} already exists"
  else
    run useradd --system --no-create-home --shell /usr/sbin/nologin "$APP_USER"
  fi
}

install_files() {
  run install -D -m 0755 "${REPO_ROOT}/demo-app/demo-app.sh" "$BIN_DEST"
  run install -D -m 0644 "${REPO_ROOT}/boot-persistence/demo-app.service" "${UNIT_DIR}/demo-app.service"
  run install -D -m 0644 "${REPO_ROOT}/boot-persistence/demo-app-heartbeat.service" "${UNIT_DIR}/demo-app-heartbeat.service"
  run install -D -m 0644 "${REPO_ROOT}/boot-persistence/demo-app-heartbeat.timer" "${UNIT_DIR}/demo-app-heartbeat.timer"
  run install -D -m 0644 "${REPO_ROOT}/log-management/logrotate-demo-app.conf" "$LOGROTATE_DEST"
  run install -D -m 0644 "${REPO_ROOT}/log-management/rsyslog-demo-app.conf" "$RSYSLOG_DEST"
  if "$WITH_JOURNALD"; then
    run install -D -m 0644 "${REPO_ROOT}/log-management/journald-demo-app.conf" "$JOURNALD_DEST"
  fi
}

validate() {
  run systemd-analyze verify \
    "${UNIT_DIR}/demo-app.service" \
    "${UNIT_DIR}/demo-app-heartbeat.service" \
    "${UNIT_DIR}/demo-app-heartbeat.timer"
  check_or_remove "$LOGROTATE_DEST" check_logrotate "$LOGROTATE_DEST"
  check_or_remove "$RSYSLOG_DEST" rsyslogd -N1
}

activate() {
  run systemctl daemon-reload
  run systemctl restart rsyslog.service
  if "$WITH_JOURNALD"; then
    run systemctl restart systemd-journald.service
  fi
  run systemctl enable demo-app.service demo-app-heartbeat.timer
  # restart (not just start) so a re-run picks up a changed script or unit
  run systemctl restart demo-app.service
  run systemctl start demo-app-heartbeat.timer
}

uninstall() {
  local unit
  for unit in demo-app-heartbeat.timer demo-app.service; do
    if systemctl cat "$unit" >/dev/null 2>&1; then
      run systemctl disable --now "$unit"
    fi
  done
  run rm -f \
    "${UNIT_DIR}/demo-app.service" \
    "${UNIT_DIR}/demo-app-heartbeat.service" \
    "${UNIT_DIR}/demo-app-heartbeat.timer" \
    "$BIN_DEST" "$LOGROTATE_DEST" "$RSYSLOG_DEST"
  if [[ -e "$JOURNALD_DEST" ]]; then
    run rm -f "$JOURNALD_DEST"
    run systemctl restart systemd-journald.service
  fi
  run systemctl daemon-reload
  run systemctl restart rsyslog.service
  info "Kept on purpose: user ${APP_USER}, /var/log/demo-app and /var/log/apps/demo-app"
}

main() {
  if "$APPLY"; then
    local cmd
    for cmd in install systemctl systemd-analyze useradd logrotate rsyslogd; do
      require_cmd "$cmd"
    done
    require_root
    warn "Applying changes to /etc and restarting rsyslog. Use the lab, not a machine you care about."
  else
    info "DRY RUN: nothing will be changed. Use --apply to make the changes."
  fi

  if "$UNINSTALL"; then
    uninstall
  else
    ensure_user
    install_files
    validate
    activate
  fi
  info "Done"
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --apply)
      APPLY=true
      shift
      ;;
    --uninstall)
      UNINSTALL=true
      shift
      ;;
    --with-journald)
      WITH_JOURNALD=true
      shift
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      bad_usage "unknown option: $1"
      ;;
  esac
done

main
