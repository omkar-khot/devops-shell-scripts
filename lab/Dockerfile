# =============================================================================
# FILE        : lab/Dockerfile
# PURPOSE     : A throwaway Ubuntu 26.04 machine with systemd as PID 1, so
#               install.sh --apply can be tested without touching the host.
# USAGE       : docker build -t demo-lab:26.04 lab
#               Run command and flags: docs/LAB-ENVIRONMENT.md
# PREREQUISITES: Docker Engine 28 or newer on a host with cgroup v2.
# INPUTS      : None. The repository is mounted at /repo when the lab starts.
# OUTPUTS     : Image demo-lab:26.04.
# EXAMPLE OUTPUT:
#   Built and run on an Ubuntu 26.04.1 laptop, Docker 29.1.3 (2026-12-23):
#     $ docker exec demo-lab systemctl is-system-running --wait
#     running
# VERSION     : v0.1.0   (see CHANGELOG.md)
# DEPTH LEVEL : L1 works. A lab image, never a pattern for application images.
# NOTES       : - One process per container is the normal rule. This breaks it on
#                 purpose, because systemd itself is what we want to test.
#               - Package versions are not pinned: the lab should match what a
#                 current Ubuntu 26.04 machine installs.
# =============================================================================

FROM ubuntu:26.04

# update and install in ONE layer: a cached, outdated package list would
# otherwise make a later install fail.
RUN apt-get update \
  && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    cron logrotate lsof rsyslog systemd systemd-sysv \
  && rm -rf /var/lib/apt/lists/*

# Tells systemd it runs in a container, so it skips hardware-related units.
ENV container=docker

# systemd shuts down cleanly on this signal. On SIGTERM, which Docker sends by
# default, it only re-executes itself.
STOPSIGNAL SIGRTMIN+3

CMD ["/sbin/init"]
