#!/usr/bin/env bash
# =============================================================================
# FILE        : demo-app/demo-app.sh
# PURPOSE     : A tiny stand-in for a real service. It writes log lines forever,
#               keeps its log file OPEN, and reopens it on SIGHUP. That is what
#               makes log rotation interesting: rotating a file a process still
#               holds open is the classic way to fill a disk without noticing.
# USAGE       : demo-app.sh [--log-dir DIR] [--interval SECONDS] [--count N]
#                           [--message TEXT] [--no-syslog] [--help]
# PREREQUISITES: bash >= 4 (target: 5.3), logger from util-linux (for syslog
#               output; the script disables syslog with a warning if it fails).
# INPUTS      : Options above. Signals: TERM or INT stop cleanly, HUP reopens
#               the log file (this is what logrotate's postrotate sends).
# OUTPUTS     : Appends to DIR/demo-app.log (default DIR: /var/log/demo-app).
#               Lifecycle messages go to stderr (journald when run by systemd).
#               Messages also go to syslog facility local3 unless --no-syslog.
#               Exit codes: 0 ok, 1 error, 2 bad usage.
# EXAMPLE OUTPUT:
#   Real run in the authoring workspace (bash 5.2.21, GNU coreutils, not the
#   Ubuntu 26.04 target): demo-app.sh --log-dir DIR --count 12 --interval 1 --no-syslog
#   DIR/demo-app.log (lines 1-3, 5 and 10 of 12 shown):
#     2026-11-11T12:12:16Z [INFO] heartbeat (n=1)
#     2026-11-11T12:12:17Z [INFO] heartbeat (n=2)
#     2026-11-11T12:12:18Z [INFO] heartbeat (n=3)
#     2026-11-11T12:12:20Z [WARN] heartbeat (n=5)
#     2026-11-11T12:12:25Z [ERROR] heartbeat (n=10)
#   stderr (path shortened):
#     2026-11-11T12:12:16Z [INFO] Starting demo-app.sh pid=260 log=.../demo-app.log interval=1s count=12
#     2026-11-11T12:12:27Z [INFO] Stopping after 12 message(s)
# VERSION     : v0.1.0   (see CHANGELOG.md)
# DEPTH LEVEL : L2 production-grade (it is a demo, but the signal handling and
#               validation are written as real services should do them)
# NOTES       : - Two output streams on purpose: stderr (lifecycle, goes to
#                 journald) and a log FILE (what logrotate manages).
#               - The file is opened once on file descriptor 3 and kept open.
#                 That is the behaviour that breaks naive rotation.
#               - `sleep N & wait $!` instead of a plain `sleep N`: bash only
#                 runs a trap after the foreground command finishes, so a plain
#                 sleep would delay SIGHUP/SIGTERM by up to N seconds. `wait`
#                 is interrupted immediately by a trapped signal.
#               - Known limitation: a signal that arrives in the instant between
#                 the loop test and `wait` is acted on after one full interval.
#               - Only basic `date -u +FORMAT` is used so it does not depend on
#                 GNU-only date features (Ubuntu 26.04 ships uutils coreutils).
# =============================================================================

# -e: exit on error, -u: error on unset variables, -o pipefail: a pipeline
# fails if any command in it fails. Together they stop silent partial failure.
set -euo pipefail

SCRIPT_NAME=$(basename "$0")
# Declared separately from the assignment on purpose: combining
# `readonly X=$(cmd)` hides cmd's exit status (ShellCheck SC2155).
readonly SCRIPT_NAME
readonly TAG=demo-app

LOG_DIR=/var/log/demo-app
INTERVAL=5
COUNT=0
MESSAGE=heartbeat
USE_SYSLOG=true

# Flags set by signal handlers. Handlers only set a flag; the main loop acts on
# it. Doing real work inside a handler is a classic source of subtle bugs.
running=true
reopen=false
LOG_FILE=
SLEEP_PID=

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

Options:
  --log-dir DIR      Directory for demo-app.log (default: ${LOG_DIR})
  --interval SECONDS Seconds between messages, integer >= 1 (default: ${INTERVAL})
  --count N          Stop after N messages; 0 means run until stopped (default: ${COUNT})
  --message TEXT     Message text (default: ${MESSAGE})
  --no-syslog        Do not send messages to syslog
  -h, --help         Show this help

Signals: TERM/INT stop cleanly, HUP reopens the log file.
Exit codes: 0 ok, 1 error, 2 bad usage
EOF
}

bad_usage() {
  printf '%s: %s\n\n' "$SCRIPT_NAME" "$1" >&2
  usage >&2
  exit 2
}

# Send one message to syslog. If logger is missing or fails, warn ONCE and
# disable syslog instead of failing silently or killing the app.
to_syslog() {
  local severity=$1 msg=$2
  "$USE_SYSLOG" || return 0
  if ! command -v logger >/dev/null 2>&1; then
    warn "logger not found; syslog output disabled"
    USE_SYSLOG=false
    return 0
  fi
  if ! logger -t "$TAG" -p "local3.${severity}" -- "$msg"; then
    warn "logger failed (no syslog socket?); syslog output disabled"
    USE_SYSLOG=false
  fi
}

# Write one line to the open log file (fd 3) and to syslog.
emit() {
  local level=$1 msg=$2 severity
  case "$level" in
    WARN) severity=warning ;;
    ERROR) severity=err ;;
    *) severity=info ;;
  esac
  printf '%s [%s] %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$level" "$msg" >&3
  to_syslog "$severity" "$msg"
}

open_log() {
  exec 3>>"$LOG_FILE"
}

on_term() {
  running=false
}

on_hup() {
  reopen=true
}

cleanup() {
  # Runs on every exit path, including errors.
  if [[ -n "$SLEEP_PID" ]]; then
    kill "$SLEEP_PID" 2>/dev/null || true
  fi
  exec 3>&-
}

main() {
  [[ -d "$LOG_DIR" && -w "$LOG_DIR" ]] || die "Log directory missing or not writable: ${LOG_DIR}"
  LOG_FILE="${LOG_DIR}/demo-app.log"
  open_log
  info "Starting ${SCRIPT_NAME} pid=$$ log=${LOG_FILE} interval=${INTERVAL}s count=${COUNT}"

  local n=0 level
  while "$running"; do
    if "$reopen"; then
      # logrotate renamed our file and sent HUP. Close the old descriptor
      # (the renamed file) and open the path again, which creates a new file.
      exec 3>&-
      open_log
      reopen=false
      info "Log file reopened after SIGHUP"
    fi

    n=$((n + 1))
    if ((n % 10 == 0)); then
      level=ERROR
    elif ((n % 5 == 0)); then
      level=WARN
    else
      level=INFO
    fi
    emit "$level" "${MESSAGE} (n=${n})"

    if ((COUNT > 0 && n >= COUNT)); then
      break
    fi

    # `3>&-` closes the log descriptor for the child. Without it, `sleep`
    # inherits fd 3 and would keep a rotated or deleted log file alive on its
    # own, even after the main process released it (found with lsof +L1).
    sleep "$INTERVAL" 3>&- &
    SLEEP_PID=$!
    # `wait` returns >128 when a trapped signal interrupts it, which set -e
    # would treat as failure. Interruption is expected here, so tolerate it.
    wait "$SLEEP_PID" || true
    kill "$SLEEP_PID" 2>/dev/null || true
    SLEEP_PID=
  done
  info "Stopping after ${n} message(s)"
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --log-dir | --interval | --count | --message)
      [[ $# -ge 2 ]] || bad_usage "option $1 needs a value"
      case "$1" in
        --log-dir) LOG_DIR=$2 ;;
        --interval) INTERVAL=$2 ;;
        --count) COUNT=$2 ;;
        --message) MESSAGE=$2 ;;
      esac
      shift 2
      ;;
    --no-syslog)
      USE_SYSLOG=false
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

[[ $INTERVAL =~ ^[1-9][0-9]*$ ]] || bad_usage "--interval must be an integer >= 1, got '${INTERVAL}'"
[[ $COUNT =~ ^[0-9]+$ ]] || bad_usage "--count must be an integer >= 0, got '${COUNT}'"

trap on_term TERM INT
trap on_hup HUP
trap cleanup EXIT

main
