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
                         the sudden growths of the last 12 hours, newest first,
                         and what sits quiet: "idle": [{"name", "kb", "quiet", "ids"}]
                         (apps), "tabs": [{"name", "kb", "count", "quiet", "ids"}]
                         (browser tabs), "servers": the same with "run" (names of
                         its processes, "/" between) and "port"; "quiet" is since
                         when, in unix seconds; "swap": how much of "kb" is there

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


QUIET_FOR = 3600         # an hour without work ...
QUIET_CPU = 0.01         # ... is under 1% of one core, for an app or for one tab
IDLE_APP_KB = 400 * 1024 # and it must hold enough to be worth closing
IDLE_TABS_KB = 300 * 1024
TICKS = os.sysconf("SC_CLK_TCK")
BROWSERS = ("chrome", "chromium", "brave", "vivaldi-bin", "vivaldi", "msedge", "opera", "thorium", "helium")


def scan(proc="/proc"):
    """[{"name", "kb", "id": PID:START, "ticks": CPU time, "tab", "mine", "tty",
    "swap", "pid", "ppid", "gradle"}] for
    every process with memory of its own, in RAM or in swap. From status, stat
    and cmdline only: no walk over the mappings, so a look is cheap."""
    out = []
    me = os.getuid()
    for pid in os.listdir(proc):
        if not pid.isdigit():
            continue
        try:
            with open(os.path.join(proc, pid, "status")) as f:
                status = f.read()
            swap = status_kb(status, "VmSwap:")
            kb = status_kb(status, "RssAnon:") + swap
            if kb <= 0:
                continue
            with open(os.path.join(proc, pid, "cmdline"), "rb") as f:
                cmdline = f.read()
            with open(os.path.join(proc, pid, "stat"), "rb") as f:
                fields = f.read().rsplit(b") ", 1)[1].split()
            ticks, start = int(fields[11]) + int(fields[12]), int(fields[19])
        except (OSError, UnicodeDecodeError, IndexError, ValueError):
            continue
        name = app_name(cmdline)
        if not name:
            continue
        args = cmdline.replace(b"\0", b" ").split(b" ")
        out.append({"name": name, "kb": kb, "id": "%s:%d" % (pid, start), "ticks": ticks,
                    "swap": swap, "pid": int(pid), "ppid": int(fields[1]), "gradle": b"GradleDaemon" in cmdline,
                    "mine": status_kb(status, "\nUid:") == me,
                    "tty": fields[4] != b"0",       # started from a terminal and still tied to it
                    # The same rule as breakdown.sh: extensions and the browser's own pages are not tabs.
                    "tab": name in BROWSERS and b"--type=renderer" in args
                           and b"--extension-process" not in args and b"--top-chrome-webui" not in args})
    return out


def own_kb(procs):
    """{app: kB} of the memory that is the app's own."""
    out = {}
    for p in procs:
        out[p["name"]] = out.get(p["name"], 0) + p["kb"]
    return {name: kb for name, kb in out.items() if kb >= SMALL_KB}


def worked(procs, ticks):
    """CPU ticks since `ticks` ({PID:START: ticks}) was taken, per process and
    per app. A process that was not there then counts with all it has used."""
    each = {p["id"]: max(0, p["ticks"] - ticks.get(p["id"], 0)) for p in procs}
    apps = {}
    for p in procs:
        apps[p["name"]] = apps.get(p["name"], 0) + each[p["id"]]
    return each, apps


# ---------- servers left behind ----------
# A development server whose starter (a terminal, an editor, an agent) is gone
# keeps running and holds its memory. It is one when all of this is true: its
# parent is systemd, it is no systemd service and in no terminal, it listens on
# a port, and nobody outside it is connected to that port.
RUNTIMES = ("node", "bun", "deno", "php", "ruby", "next-server", "vite", "uvicorn", "gunicorn", "flask", "puma")
STARTERS = ("sh", "bash", "zsh", "dash", "fish", "npm", "npx", "pnpm", "yarn", "bunx", "make", "uv")


def runtime(p):
    return p["name"] in RUNTIMES or p["name"].startswith("python") or p["gradle"]


def sockets(proc):
    """[(local port, remote port, "listen" | "up", inode)] of every TCP socket."""
    out = []
    for table in ("tcp", "tcp6"):
        try:
            with open(os.path.join(proc, "net", table)) as f:
                lines = f.read().splitlines()[1:]
        except OSError:
            continue
        for line in lines:
            c = line.split()
            state = {"0A": "listen", "01": "up"}.get(c[3])
            if state:
                out.append((int(c[1].rsplit(":", 1)[1], 16), int(c[2].rsplit(":", 1)[1], 16), state, c[9]))
    return out


def inodes(proc, pid):
    """The sockets a process holds, by inode."""
    out = set()
    try:
        for fd in os.listdir(os.path.join(proc, str(pid), "fd")):
            try:
                to = os.readlink(os.path.join(proc, str(pid), "fd", fd))
            except OSError:
                continue
            if to.startswith("socket:["):
                out.add(to[8:-1])
    except OSError:
        pass
    return out


def is_service(proc, pid):
    try:
        with open(os.path.join(proc, str(pid), "cgroup")) as f:
            return f.read().strip().endswith(".service")
    except OSError:
        return True


def servers(procs, proc="/proc"):
    """[{"name": project, "port", "used", "procs": [...]}], the root process first."""
    by_pid = {p["pid"]: p for p in procs}
    below = {}
    for p in procs:
        below.setdefault(p["ppid"], []).append(p)
    out, net = [], None
    for root in procs:
        parent = by_pid.get(root["ppid"])
        if not (root["ppid"] == 1 or parent and parent["name"] == "systemd"):
            continue
        if not (runtime(root) or root["name"] in STARTERS):
            continue
        tree = [root]
        for p in tree:              # grows while it is walked: children of children
            tree += below.get(p["pid"], [])
        if sum(p["kb"] for p in tree) < IDLE_APP_KB or not all(p["mine"] and not p["tty"] for p in tree) \
                or any(p["name"].startswith("claude") for p in tree) or is_service(proc, root["pid"]):
            continue
        net = sockets(proc) if net is None else net
        held = {p["pid"]: inodes(proc, p["pid"]) for p in tree}
        own = set().union(*held.values())
        ports = {s[0] for s in net if s[2] == "listen" and s[3] in own}
        host = next((p for p in tree if runtime(p) and any(s[0] == min(ports) and s[2] == "listen" and s[3] in held[p["pid"]] for s in net)), None) if ports else None
        if not host:
            continue
        # Its own parts talk to each other over its ports: that is not a visitor.
        inner = {s[0] for s in net if s[2] == "up" and s[1] in ports and s[3] in own}
        used = any(s[2] == "up" and s[0] in ports and s[1] not in inner for s in net)
        try:
            folder = os.readlink(os.path.join(proc, str(host["pid"]), "cwd"))
        except OSError:
            folder = "/"
        project = "" if folder == os.path.expanduser("~") else os.path.basename(folder)
        out.append({"name": "Gradle" if host["gradle"] else (project or host["name"]).replace(",", " "),
                    "port": 0 if host["gradle"] else min(ports), "used": used, "procs": tree})
    return out


def quiet_servers(old, found, each, now, before):
    """{root PID:START: quiet since}, as quiet_look does for apps. A visitor is work too."""
    limit = QUIET_CPU * TICKS * (now - before) if before is not None else 0
    return {s["procs"][0]["id"]: old.get(s["procs"][0]["id"], before)
            if before is not None and not s["used"] and sum(each[p["id"]] for p in s["procs"]) <= limit else now
            for s in found}


def left_behind(q, found, each, now, at):
    """The servers that have been quiet for an hour and still are."""
    out = []
    for s in found:
        since = q.get("servers", {}).get(s["procs"][0]["id"], now)
        if s["used"] or now - since < QUIET_FOR or sum(each[p["id"]] for p in s["procs"]) > QUIET_CPU * TICKS * max(30, now - at):
            continue
        out.append({"name": s["name"], "port": s["port"], "run": "/".join(sorted({p["name"] for p in s["procs"]})), "quiet": since,
                    "kb": sum(p["kb"] for p in s["procs"]), "swap": sum(p["swap"] for p in s["procs"]), "ids": [p["id"] for p in s["procs"]]})
    return sorted(out, key=lambda r: r["kb"], reverse=True)[:10]


def quiet_look(old, procs, now, before):
    """{"ticks": {id: ticks}, "tabs": {id: quiet since}, "apps": {name: quiet since}}
    after one more look. `before`: when `old` was taken, None when there is
    nothing to compare with (the first look, or one from before a sleep)."""
    old = old if before is not None else {}
    each, apps = worked(procs, old.get("ticks", {}))
    limit = QUIET_CPU * TICKS * (now - before) if before is not None else 0
    quiet = lambda was, used, key: was.get(key, before) if before is not None and used <= limit else now
    return {"ticks": {p["id"]: p["ticks"] for p in procs if p["mine"]},
            "tabs": {p["id"]: quiet(old.get("tabs", {}), each[p["id"]], p["id"]) for p in procs if p["tab"] and p["mine"]},
            "apps": {name: quiet(old.get("apps", {}), used, name) for name, used in apps.items()}}


def sleepers(q, procs, now, at):
    """What has been quiet for an hour and still is: (apps, tabs). `at`: when `q` was taken.
    A program that runs in a terminal is a session waiting for its user, not an app left open."""
    each, apps = worked(procs, q["ticks"])
    limit = QUIET_CPU * TICKS * max(30, now - at)
    by_name = {}
    for p in procs:
        by_name.setdefault(p["name"], []).append(p)
    idle, tabs = [], []
    for name, group in by_name.items():
        since = q["apps"].get(name, now)
        kb = sum(p["kb"] for p in group)
        if all(p["mine"] and not p["tty"] for p in group) and now - since >= QUIET_FOR and apps[name] <= limit and kb >= IDLE_APP_KB:
            idle.append({"name": name, "kb": kb, "swap": sum(p["swap"] for p in group), "quiet": since, "ids": [p["id"] for p in group]})
            continue
        still = [p for p in group if p["tab"] and now - q["tabs"].get(p["id"], now) >= QUIET_FOR and each[p["id"]] <= limit]
        kb = sum(p["kb"] for p in still)
        if kb >= IDLE_TABS_KB:
            tabs.append({"name": name, "kb": kb, "swap": sum(p["swap"] for p in still), "count": len(still), "quiet": max(q["tabs"][p["id"]] for p in still),
                         "ids": [p["id"] for p in still]})
    biggest = lambda rows: sorted(rows, key=lambda r: r["kb"], reverse=True)[:10]
    return biggest(idle), biggest(tabs)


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
        return {"since": 0, "jumps": [], "idle": [], "tabs": [], "servers": []}
    # Every bar asks: the lock lets one look, the others read what it saw.
    lock = os.open(os.path.join(d, "lock"), os.O_WRONLY | os.O_CREAT | os.O_NOFOLLOW, 0o600)
    try:
        fcntl.flock(lock, fcntl.LOCK_EX)
        path = os.path.join(d, "watch.json")
        try:
            with open(path) as f:
                state = json.load(f)
            state["looks"][-1][0], state["jumps"], state["since"]
            q = state.get("quiet") or {}
            q = q if all(isinstance(q.get(k), dict) for k in ("ticks", "tabs", "apps")) else {}
        except (OSError, ValueError, LookupError, TypeError):
            state, q = {}, {}
        procs = scan(proc)
        found = servers(procs, proc)
        at = state["looks"][-1][0] if state else None
        if not state or not q or not 0 <= now - state["looks"][-1][0] < WATCH_EVERY:
            before = at if q and 0 < now - at <= WATCH_GAP else None
            waiting = quiet_servers(q.get("servers", {}), found, worked(procs, q.get("ticks", {}))[0], now, before)
            q = quiet_look(q, procs, now, before)
            q["servers"] = waiting
            state = look(state, own_kb(procs), now)
            state["quiet"] = q
            at = now
            tmp = path + ".tmp"
            with os.fdopen(os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC | os.O_NOFOLLOW, 0o600), "w") as f:
                json.dump(state, f)
            os.replace(tmp, path)
    finally:
        os.close(lock)
    newest = sorted(state["jumps"], key=lambda j: j["at"], reverse=True)[:MAX_JUMPS]
    idle, tabs = sleepers(q, procs, now, at)
    return {"since": state["since"], "jumps": [{k: j[k] for k in ("name", "from", "to", "at")} for j in newest],
            "idle": idle, "tabs": tabs, "servers": left_behind(q, found, worked(procs, q["ticks"])[0], now, at)}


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
