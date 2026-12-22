#!/usr/bin/env python3
"""Signal the processes a row of the popup's list was drawn from.

  kill_group.py NAME SIGNAL PID:START...     (SIGNAL: TERM or KILL)

NAME may hold several names with "/" between them (a server and its helpers):
a program's own name never has one.

A process is named by PID:START, START being its start time (field 22 of
/proc/PID/stat), as apps.py and breakdown.sh print it. The popup passes the
pairs of the row as it was when the user pressed the first button, and for
Force the pairs that Stop really signalled. Nothing is ever looked up by name:
a program started later, or restarted under the same name, is not in the list.

A PID is only a number, and the kernel reuses it once its process is gone.
So /proc/PID is opened once as a directory and everything goes through that
one handle: the name and the start time are read through it and the signal is
sent through it (pidfd_send_signal takes such a directory). The handle stays
with the process it was opened for, so what is checked is what is signalled;
a process that ends in between is not signalled at all, whoever has its
number by then.

Nothing is filtered by owner: the kernel decides what may be signalled. A
refused signal (EPERM) is reported with the owner of the process.

Prints: NAME \\t signalled \\t denied \\t owners-of-denied \\t signalled PID:START
(owners and pairs space separated)
An empty NAME, a SIGNAL other than TERM/KILL, no PID:START or an argument of
another form signals nothing, prints nothing and exits 2. A system without
pidfd_send_signal (Linux before 5.1, Python before 3.9) signals nothing and exits 3.
"""
import os
import pwd
import re
import signal
import sys

from apps import app_name, open_process, snapshot, status_kb

SIGNALS = {"TERM": signal.SIGTERM, "KILL": signal.SIGKILL}


def owner(fd):
    uid = os.fstat(fd).st_uid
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
            fd = open_process(pid, proc)
        except OSError:
            continue  # gone already
        try:
            cmdline, status, started = snapshot(fd)
            # Not the listed process: the number went to another one, or it is
            # a zombie or a kernel thread (no row shows those).
            if started != start or not cmdline or status_kb(status, "VmRSS:") <= 0 or app_name(cmdline) not in name.split("/"):
                continue
            signal.pidfd_send_signal(fd, sig)
            done.append("%d:%d" % (pid, start))
        except PermissionError:
            denied += 1
            who = owner(fd)
            if who not in owners:
                owners.append(who)
        except OSError:
            pass  # ended in between (ESRCH): nothing to report
        finally:
            os.close(fd)
    return done, denied, owners


def main(argv):
    name = argv[0] if argv else ""
    sig = SIGNALS.get(argv[1] if len(argv) > 1 else "TERM")
    if not name or sig is None or len(argv) < 3 or not all(re.fullmatch(r"\d+:\d+", a) for a in argv[2:]):
        print("kill_group.py: usage: NAME TERM|KILL PID:START...", file=sys.stderr)
        return 2
    if not hasattr(signal, "pidfd_send_signal"):
        print("kill_group.py: this system has no pidfd_send_signal, nothing was signalled", file=sys.stderr)
        return 3
    done, denied, owners = signal_group(name, sig, dict(map(int, a.split(":")) for a in argv[2:]))
    print("%s\t%d\t%d\t%s\t%s" % (name, len(done), denied, " ".join(owners), " ".join(done)))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
