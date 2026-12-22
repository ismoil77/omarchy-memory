#!/usr/bin/env python3
"""Memory held by each program, for the Memory widget's popup.

Processes are grouped by the basename of argv[0], the same rule breakdown.sh
uses.
Prints one JSON object, no human words:

  {"by": "rss" | "swap", "apps": [{"name", "rss", "swap", "count", "ids"}]}   kB, largest first

"rss" is the memory a row holds: PSS (smaps_rollup) where the process can be
read, so pages that Chrome's or Electron's processes share are counted once
across them, not once per process; VmRSS otherwise (another user's process).

"ids" names the row's processes as PID:START (START: the start time, field 22
of /proc/PID/stat). A PID alone is reused by the kernel; the pair is not. Stop
acts on these pairs, never on the name. The name, the memory and the start time
of a process are read through one open /proc/PID directory (see snapshot), so
a pair never carries the start time of another process than the one counted.

  apps.py [TOP] [swap]   TOP rows (default 10, at most 50); "swap": the
                         rows holding the most swap first, instead of memory
  apps.py watch          one look at every app, a few minutes apart: prints
                         {"since", "jumps": [{"name", "from", "to", "at"}]},
                         the sudden growths of the last 12 hours, newest first

Reads /proc only; one run takes a few tens of milliseconds, more with many
large processes (smaps_rollup walks each one's mappings). Runs while the popup
is open, once for the names in a warning, and "watch" every 5 minutes.
"""
import fcntl
import json
import os
import stat
import sys
import time


def app_name(cmdline):
    """argv[0]'s basename, as `ps -o args` shows it: Chromium rewrites its argv
    into one space-separated string, so the first space ends the name too."""
    first = cmdline.split(b"\0", 1)[0].split(b" ", 1)[0]
    name = first.rsplit(b"/", 1)[-1].decode("utf-8", "replace")
    return name[:-1] if name.endswith(":") else name


def status_kb(text, key):
    i = text.find(key)
    if i < 0:
        return 0
    try:
        return int(text[i + len(key):].split(None, 1)[0])
    except (ValueError, IndexError):
        return 0


def snapshot(fd):
    """(cmdline, status text, start time) of the process behind `fd`, an open
    /proc/PID directory.

    A PID is a number the kernel hands to a new process once the old one is
    gone, so three reads of /proc/PID/... by number may describe two different
    processes. The open directory stays with the process it was opened for:
    once that process ends every read through it fails (ESRCH). All three
    values therefore belong to one process, or OSError is raised."""
    def read(name):
        with open(name, "rb", opener=lambda path, flags: os.open(path, flags, dir_fd=fd)) as f:
            return f.read()
    cmdline = read("cmdline")
    status = read("status").decode("utf-8", "replace")
    try:
        # Field 22, clock ticks since boot. The name (field 2) may hold
        # spaces and brackets: count from its end.
        start = int(read("stat").rsplit(b") ", 1)[1].split()[19])
    except (IndexError, ValueError):
        start = None
    return cmdline, status, start


def pss_kb(fd):
    """PSS of the process behind `fd` (an open /proc/PID directory), in kB:
    pages it shares with other processes split between them, so Chrome's or
    Electron's processes together count their shared memory once. None when
    smaps_rollup cannot be read (another user's process, an old kernel).
    Raises OSError when the process is gone, as snapshot() does."""
    try:
        with open("smaps_rollup", "rb", opener=lambda path, flags: os.open(path, flags, dir_fd=fd)) as f:
            rollup = f.read().decode("utf-8", "replace")
    except (PermissionError, FileNotFoundError):
        return None
    return status_kb(rollup, "\nPss:") if "\nPss:" in rollup else None


def open_process(pid, proc="/proc"):
    """The /proc/PID directory, opened; the caller closes it. OSError if gone."""
    return os.open(os.path.join(proc, str(pid)), os.O_RDONLY | os.O_DIRECTORY)


def collect(proc="/proc", by="rss"):
    groups = {}
    for pid in os.listdir(proc):
        if not pid.isdigit():
            continue
        try:
            fd = open_process(pid, proc)
        except OSError:
            continue  # gone
        try:
            cmdline, status, start = snapshot(fd)
            # smaps_rollup only for what will be counted: it walks every mapping.
            pss = pss_kb(fd) if cmdline and status_kb(status, "VmRSS:") > 0 else None
        except OSError:
            continue  # gone, or not ours to read
        finally:
            os.close(fd)
        if not cmdline:
            continue  # kernel thread
        rss = status_kb(status, "VmRSS:")
        if rss <= 0:
            continue
        if pss:
            rss = pss
        name = app_name(cmdline)
        g = groups.setdefault(name, {"name": name, "rss": 0, "swap": 0, "count": 0, "ids": []})
        g["rss"] += rss
        g["swap"] += status_kb(status, "VmSwap:")
        g["count"] += 1
        if start is not None:
            g["ids"].append("%s:%d" % (pid, start))
    return sorted(groups.values(), key=lambda g: (g[by], g["rss"]), reverse=True)


# ---------- watch: who grew suddenly ----------
WATCH_EVERY = 270        # seconds: a second bar asking sooner gets the same answer
WATCH_GAP = 1200         # an older look is from before a sleep: nothing to compare with
WATCH_KEEP = 12 * 3600
JUMP_KB = 700 * 1024     # grew by at least this within three looks (about 15 minutes) ...
SMALL_KB = 50 * 1024     # (below this an app counts as not there)
MAX_JUMPS = 5


def own_kb(proc="/proc"):
    """{app: kB} of memory that is the app's own, in RAM or in swap. From
    /proc/PID/status only: no walk over the mappings, so a look is cheap."""
    out = {}
    for pid in os.listdir(proc):
        if not pid.isdigit():
            continue
        try:
            with open(os.path.join(proc, pid, "status")) as f:
                status = f.read()
            kb = status_kb(status, "RssAnon:") + status_kb(status, "VmSwap:")
            if kb <= 0:
                continue
            with open(os.path.join(proc, pid, "cmdline"), "rb") as f:
                name = app_name(f.read())
        except (OSError, UnicodeDecodeError):
            continue
        if name:
            out[name] = out.get(name, 0) + kb
    return {name: kb for name, kb in out.items() if kb >= SMALL_KB}


def look(state, now_kb, now):
    """The state after one more look: {"since", "looks": [[time, {app: kB}]],
    "jumps": [{"name", "from", "to", "at", "seen"}]}. A jump: at least JUMP_KB
    more than the least of the last three looks, and at least twice as much."""
    looks = [l for l in state.get("looks", []) if 0 <= now - l[0] <= WATCH_GAP][-3:]
    if not looks or now - looks[-1][0] > WATCH_GAP:
        looks = []
    jumps = [j for j in state.get("jumps", []) if 0 <= now - j["at"] <= WATCH_KEEP]
    for name, kb in now_kb.items():
        if not looks:
            break
        low = min(l[1].get(name, 0) for l in looks)
        if kb - low < JUMP_KB or kb < 2 * low:
            continue
        same = [j for j in jumps if j["name"] == name and now - j["seen"] <= WATCH_GAP]
        if same:             # still the same growth
            same[-1]["to"] = max(same[-1]["to"], kb)
            same[-1]["seen"] = now
        else:
            jumps.append({"name": name, "from": low, "to": kb, "at": now, "seen": now})
    since = state.get("since", now)
    return {"since": since if 0 <= now - since <= WATCH_KEEP else now - WATCH_KEEP,
            "looks": looks + [[now, now_kb]], "jumps": jumps[-50:]}


def watch_dir():
    """$XDG_RUNTIME_DIR/ismoil-memory, only when it is ours alone. Gone at logout."""
    run = os.environ.get("XDG_RUNTIME_DIR")
    if not run:
        return None
    d = os.path.join(run, "ismoil-memory")
    try:
        os.makedirs(d, mode=0o700, exist_ok=True)
        st = os.lstat(d)
    except OSError:
        return None
    return d if stat.S_ISDIR(st.st_mode) and st.st_uid == os.getuid() and not st.st_mode & 0o077 else None


def watch(now=None, proc="/proc"):
    now = time.time() if now is None else now
    d = watch_dir()
    if not d:
        return {"since": 0, "jumps": []}
    # Every bar asks: the lock lets one look, the others read what it saw.
    lock = os.open(os.path.join(d, "lock"), os.O_WRONLY | os.O_CREAT | os.O_NOFOLLOW, 0o600)
    try:
        fcntl.flock(lock, fcntl.LOCK_EX)
        path = os.path.join(d, "watch.json")
        try:
            with open(path) as f:
                state = json.load(f)
            state["looks"][-1][0], state["jumps"], state["since"]
        except (OSError, ValueError, LookupError, TypeError):
            state = {}
        if not state or not 0 <= now - state["looks"][-1][0] < WATCH_EVERY:
            state = look(state, own_kb(proc), now)
            tmp = path + ".tmp"
            with os.fdopen(os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC | os.O_NOFOLLOW, 0o600), "w") as f:
                json.dump(state, f)
            os.replace(tmp, path)
    finally:
        os.close(lock)
    newest = sorted(state["jumps"], key=lambda j: j["at"], reverse=True)[:MAX_JUMPS]
    return {"since": state["since"], "jumps": [{k: j[k] for k in ("name", "from", "to", "at")} for j in newest]}


def main(argv):
    if argv[:1] == ["watch"]:
        print(json.dumps(watch(), ensure_ascii=False))
        return
    try:
        top = max(1, min(50, int(argv[0]))) if argv else 10
    except ValueError:
        top = 10
    by = "swap" if "swap" in argv[1:] else "rss"
    print(json.dumps({"by": by, "apps": collect(by=by)[:top]}, ensure_ascii=False))


if __name__ == "__main__":
    main(sys.argv[1:])
