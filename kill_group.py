#!/usr/bin/env python3
"""Signal the processes a row of the popup's list was drawn from.

  kill_group.py NAME SIGNAL PID:START...     (SIGNAL: TERM or KILL)

A process is named by PID:START, START being its start time (field 22 of
/proc/PID/stat), as apps.py and breakdown.sh print it. The popup passes the
pairs of the row as it was when the user pressed the first button, and for
Force the pairs that Stop really signalled. Nothing is ever looked up by name:
a program started later, or restarted under the same name, is not in the list.

A PID is only a number, and the kernel reuses it once its process is gone.
So each process is first held by a pidfd, then its name and start time are
read, then the signal goes through that pidfd. A PID that went to another
process has another start time (and maybe another name) and is skipped; a
process that ends after the check is not signalled at all.

Nothing is filtered by owner: the kernel decides what may be signalled. A
refused signal (EPERM) is reported with the owner of the process.

Prints: NAME \\t signalled \\t denied \\t owners-of-denied \\t signalled PID:START
(owners and pairs space separated)
An empty NAME, a SIGNAL other than TERM/KILL, no PID:START or an argument of
another form signals nothing, prints nothing and exits 2. A system without
pidfds (Linux before 5.3, Python before 3.9) signals nothing and exits 3.
"""
import os
import pwd
import re
import signal
import sys

from apps import app_name, start_time, status_kb

SIGNALS = {"TERM": signal.SIGTERM, "KILL": signal.SIGKILL}


def row_name(pid, proc="/proc"):
    """The row a process belongs to, or None (gone, a kernel thread, a zombie)."""
    try:
        with open(os.path.join(proc, str(pid), "cmdline"), "rb") as f:
            cmdline = f.read()
        with open(os.path.join(proc, str(pid), "status")) as f:
            status = f.read()
    except OSError:
        return None
    if not cmdline or status_kb(status, "VmRSS:") <= 0:
        return None
    return app_name(cmdline)


def owner(pid, proc="/proc"):
    try:
        uid = os.stat(os.path.join(proc, str(pid))).st_uid
    except OSError:
        return ""
    try:
        return pwd.getpwuid(uid).pw_name
    except KeyError:
        return str(uid)


def signal_group(name, sig, ids, proc="/proc"):
    """`ids`: {pid: start time} of the processes to signal.
    Returns (signalled PID:START list, denied, owners of the denied)."""
    done = []
    denied = 0
    owners = []
    for pid, start in ids.items():
        try:
            fd = os.pidfd_open(pid)
        except OSError:
            continue  # gone already
        try:
            # Read after the pidfd is held: see the module text.
            if row_name(pid, proc) != name or start_time(pid, proc) != start:
                continue  # the number went to another process
            signal.pidfd_send_signal(fd, sig)
            done.append("%d:%d" % (pid, start))
        except PermissionError:
            denied += 1
            who = owner(pid, proc)
            if who and who not in owners:
                owners.append(who)
        except ProcessLookupError:
            pass  # ended in between: nothing to report
        finally:
            os.close(fd)
    return done, denied, owners


def main(argv):
    name = argv[0] if argv else ""
    sig = SIGNALS.get(argv[1] if len(argv) > 1 else "TERM")
    if not name or sig is None or len(argv) < 3 or not all(re.fullmatch(r"\d+:\d+", a) for a in argv[2:]):
        print("kill_group.py: usage: NAME TERM|KILL PID:START...", file=sys.stderr)
        return 2
    if not hasattr(os, "pidfd_open") or not hasattr(signal, "pidfd_send_signal"):
        print("kill_group.py: this system has no pidfds, nothing was signalled", file=sys.stderr)
        return 3
    done, denied, owners = signal_group(name, sig, dict(map(int, a.split(":")) for a in argv[2:]))
    print("%s\t%d\t%d\t%s\t%s" % (name, len(done), denied, " ".join(owners), " ".join(done)))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
