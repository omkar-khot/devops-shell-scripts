# Lab environment: where to run `install.sh --apply`

> **Educational example.** `install.sh --apply` writes to `/etc`, creates a user and restarts rsyslog. **Never run it on your daily machine.**

**Test status (2026-12-23):** run on an Ubuntu 26.04.1 laptop with Docker 29.1.3: state `running`, install, rotation, routing, crash restart, a scheduled timer run and `docker restart` all passed. The first try ended `degraded` because `--tmpfs /tmp` was missing.

## Options compared

| Option | Real systemd as PID 1 | Real reboot / boot ordering | Isolation | Setup effort | Verdict |
|---|---|---|---|---|---|
| **Docker container running systemd** | Yes | **No** (`docker restart` only approximates) | Shares the host kernel | Low | **Good enough for slice 1a** |
| **VM (Multipass or KVM)** | Yes | **Yes** | Strong | Medium | Better for boot-ordering labs (later) |
| Your host | Yes | Yes | None | None | **No** |

## Start the lab

Needs Docker Engine 28 or newer and cgroup v2. Check both first:

```bash
docker version --format '{{.Server.Version}}'
docker info --format 'cgroup v{{.CgroupVersion}}'
```

From the root of this repository:

```bash
docker build -t demo-lab:26.04 lab
docker run -d --name demo-lab \
  --cgroupns=private \
  --security-opt writable-cgroups=true \
  --tmpfs /run --tmpfs /run/lock --tmpfs /tmp \
  -v "$PWD":/repo:ro \
  demo-lab:26.04

# "Container started" is not "systemd is ready": wait until systemd answers.
timeout 30 bash -c 'until docker exec demo-lab systemctl show-environment >/dev/null 2>&1; do sleep 1; done'
docker exec demo-lab systemctl is-system-running --wait
```

A pass prints `running`. `degraded` means a unit failed: look with `docker exec demo-lab systemctl --failed`.

### Why these flags, and not `--privileged`

| Flag | Why |
|---|---|
| `--security-opt writable-cgroups=true` | systemd must create cgroups for its services. Docker mounts them read-only by default |
| `--cgroupns=private` | The container sees only its own cgroups, not the host's |
| `--tmpfs /run`, `/run/lock` | systemd expects an empty, writable `/run` at boot |
| `--tmpfs /tmp` | systemd wants to mount `/tmp` itself, which the container may not do. Without this, `tmp.mount` fails and the state is `degraded` |
| `-v "$PWD":/repo:ro` | The lab can read the repository but not change it |

Many guides use `--privileged` with the host's `/sys/fs/cgroup` mounted. That gives the container the host's devices and nearly full root access, which this lab does not need.

## Run the test

```bash
docker exec demo-lab bash /repo/scripts/install.sh            # dry run, read it
docker exec demo-lab bash /repo/scripts/install.sh --apply    # installs inside the lab only
docker exec demo-lab systemctl status demo-app.service --no-pager
docker exec demo-lab logrotate -f /etc/logrotate.d/demo-app
docker exec demo-lab ls -l /var/log/demo-app /var/log/apps/demo-app
docker restart demo-lab                                       # approximates a reboot
docker exec demo-lab systemctl is-active demo-app.service
```

More checks: the validation table in [LOG-MANAGEMENT.md](LOG-MANAGEMENT.md).

## What a container cannot prove

- Real boot ordering, `network-online.target` timing, and a true power cycle.
- Timer catch-up after the machine was **off** (`Persistent=true`). `docker restart` is only a rough stand-in.

## Cleanup (rollback)

```bash
docker rm -f demo-lab
docker rmi demo-lab:26.04
```

The container is disposable, so nothing on your host is changed.
