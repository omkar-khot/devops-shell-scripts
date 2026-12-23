# Break-it lab: "I deleted the log but the disk is still full"

> **Educational example.** The commands below were **really run in the authoring workspace** (Linux, bash 5.2.21 with GNU tools, **not** the Ubuntu 26.04 target), using a scratch directory and the demo app. Paths are shortened to `$D`. Re-run it on your lab machine and compare.

## Scenario

An on-call engineer sees a full disk, finds a huge log, runs `rm`, and `df` does not change.

## 1. Setup

```bash
D=$(mktemp -d)
bash demo-app/demo-app.sh --log-dir "$D" --interval 1 --no-syslog >/dev/null 2>&1 &
APP=$!
```

## 2. Break it: rotate by rename only, then delete

```bash
mv "$D/demo-app.log" "$D/demo-app.log.1"     # naive "rotation": no HUP, no new file
rm "$D/demo-app.log.1"                       # "free the space"
```

## 3. Symptom

```
$ ls -l "$D"
total 4
-rw-r--r-- 1 root root 220 Nov 11 12:16 demo-app.log.1     # (before the rm) no demo-app.log was created
```

After the `rm` the directory is empty, yet the process keeps writing.

## 4. Evidence

```
$ lsof +L1 -p "$APP"
COMMAND PID USER FD TYPE DEVICE SIZE/OFF NLINK    NODE NAME
bash    505 root 3w  REG  254,0      352     0 1204356 $D/demo-app.log.1 (deleted)

$ ls -l /proc/$APP/fd/3
l-wx------ 1 root root 64 ... /proc/505/fd/3 -> $D/demo-app.log.1 (deleted)
```

- `+L1` lists open files with **link count below 1**, meaning deleted but still open.
- `SIZE/OFF` keeps growing and the space is not released until the process closes the file.

## 5. Root cause

Unlinking removes the **directory entry**. The inode and its data blocks stay until the **last open file descriptor closes**. The app still holds fd 3.

## 6. Fix

```bash
kill -HUP "$APP"          # app reopens the log path, creating a fresh file
ls -l "$D"
-rw-r--r-- 1 root root 90 Nov 11 12:16 demo-app.log
ls -l /proc/$APP/fd/3
l-wx------ 1 root root 64 ... /proc/505/fd/3 -> $D/demo-app.log
```

On a real host: `sudo systemctl reload demo-app.service`. Restarting the service also frees the space but drops the process, so prefer reload.

## 7. Prevention

- Rotate with logrotate `postrotate` (this repo), never `mv` + `rm`.
- Alert on disk usage **and** on deleted-but-open files: `lsof +L1`.

## A bug this lab found in our own code

The first version of `demo-app.sh` held the **deleted file open through its `sleep` child**, because children inherit file descriptors. The fix is `sleep ... 3>&- &`, which closes fd 3 in the child. Without it, a HUP would not free the space until the child exited.

## Same check on the real service

On an Ubuntu 26.04 test system (2026-12-23), `logrotate -f` rotated the log of the running service twice. Each time the app kept its PID, wrote to the new file, and `lsof +L1` showed no deleted files.

The break-it steps were repeated in the Docker lab on Ubuntu 26.04. After `mv` and `rm`, `ls` showed an empty directory while the app still held the file:

```
COMMAND PID     USER FD   TYPE DEVICE SIZE/OFF NLINK     NODE NAME
bash    184 demo-app 3w   REG  0,119    14651     0 28715761 /var/log/demo-app/naive.log (deleted)
```

`systemctl reload demo-app` released it, with the same PID. In the lab, run `lsof` as the app user (`docker exec -u demo-app demo-lab lsof +L1`), because root in the container may not be allowed to inspect another user's process.

## Cleanup

```bash
kill "$APP"; rm -rf "$D"
```
