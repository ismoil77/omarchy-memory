"""apps.py against a fake /proc: grouping, kernel threads, swap, unreadable pids."""
import os
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import apps  # noqa: E402


def row(name, kb, pid=1, ticks=0, tab=False, mine=True, tty=False, ppid=0):
    return {"name": name, "kb": kb, "id": "%d:9" % pid, "ticks": ticks, "tab": tab, "mine": mine, "tty": tty,
            "swap": 0, "pid": pid, "ppid": ppid, "gradle": False}


def proc(root, pid, cmdline, rss, swap=0):
    d = os.path.join(root, str(pid))
    os.makedirs(d)
    with open(os.path.join(d, "cmdline"), "wb") as f:
        f.write(cmdline)
    with open(os.path.join(d, "status"), "w") as f:
        f.write("Name:\tx\nVmRSS:\t%d kB\nVmSwap:\t%d kB\n" % (rss, swap))
    with open(os.path.join(d, "stat"), "w") as f:  # start time (field 22) = the PID
        f.write("%d (x) %s\n" % (pid, " ".join(["S"] + ["0"] * 18 + [str(pid)])))


class Apps(unittest.TestCase):
    def test_groups_like_ps_args(self):
        with tempfile.TemporaryDirectory() as root:
            proc(root, 1, b"/opt/google/chrome/chrome\0--type=renderer\0", 100, 5)
            # Chromium helpers rewrite argv into one space-separated string.
            proc(root, 2, b"/opt/google/chrome/chrome --type=gpu-process", 50, 1)
            proc(root, 3, b"node\0server.js\0", 300)
            proc(root, 4, b"", 999)                      # kernel thread
            proc(root, 5, b"sshd:\0", 10)               # "sshd:" -> "sshd"
            proc(root, 6, b"idle\0", 0)                  # no resident memory
            os.makedirs(os.path.join(root, "self"))
            os.makedirs(os.path.join(root, "7"))        # vanished: no files
            out = apps.collect(root)
        self.assertEqual([(g["name"], g["rss"], g["swap"], g["count"]) for g in out],
                         [("node", 300, 0, 1), ("chrome", 150, 6, 2), ("sshd", 10, 0, 1)])

    def test_rows_name_their_processes_by_pid_and_start_time(self):
        with tempfile.TemporaryDirectory() as root:
            proc(root, 1, b"node\0a.js\0", 300)
            proc(root, 2, b"node\0b.js\0", 100)
            for pid, comm, start in ((1, "node", 111), (2, "a) R (b", 222)):  # a name may hold ") "
                rest = ["S"] + ["0"] * 18 + [str(start)] + ["0"] * 5
                with open(os.path.join(root, str(pid), "stat"), "w") as f:
                    f.write("%d (%s) %s\n" % (pid, comm, " ".join(rest)))
            out = apps.collect(root)
        self.assertEqual(sorted(out[0]["ids"]), ["1:111", "2:222"])

    def test_a_pid_reused_during_the_scan_does_not_mix_two_processes(self):
        # Right after PID 1 was opened it ends and "other" gets the number.
        # The row must describe one process: the old one with its own start
        # time (as here, where the old directory can still be read), or none.
        def stat(root, pid, start):
            with open(os.path.join(root, str(pid), "stat"), "w") as f:
                f.write("%d (x) %s\n" % (pid, " ".join(["S"] + ["0"] * 18 + [str(start)])))

        with tempfile.TemporaryDirectory() as root:
            proc(root, 1, b"node\0a.js\0", 300)
            stat(root, 1, 111)
            real_open = apps.open_process

            def reused(pid, base="/proc"):
                fd = real_open(pid, base)
                os.rename(os.path.join(root, "1"), os.path.join(root, "old"))
                proc(root, 1, b"other\0", 5)
                stat(root, 1, 999)
                return fd

            with mock.patch.object(apps, "open_process", reused):
                out = apps.collect(root)
        self.assertEqual([(g["name"], g["rss"], g["ids"]) for g in out], [("node", 300, ["1:111"])])

    def test_pss_counts_shared_pages_once_and_rss_stands_in_without_it(self):
        with tempfile.TemporaryDirectory() as root:
            proc(root, 1, b"chrome\0--type=renderer\0", 400)
            proc(root, 2, b"chrome\0--type=gpu-process\0", 300)
            proc(root, 3, b"node\0a.js\0", 120)              # no smaps_rollup
            proc(root, 4, b"code\0", 90)
            for pid, pss in ((1, 150), (2, 100)):
                with open(os.path.join(root, str(pid), "smaps_rollup"), "w") as f:
                    f.write("00400000-7fff [rollup]\nRss:\t%d kB\nPss:\t%d kB\n" % (pss * 2, pss))
            rollup = os.path.join(root, "4", "smaps_rollup")
            with open(rollup, "w") as f:
                f.write("Pss:\t1 kB\n")
            os.chmod(rollup, 0)                                # another user's process
            out = apps.collect(root)
        names = [(g["name"], g["rss"]) for g in out]
        if os.geteuid() == 0:  # root reads a mode-0 file: then its Pss line is used
            names = [n for n in names if n[0] != "code"]
        else:
            self.assertIn(("code", 90), names)
        self.assertEqual([n for n in names if n[0] != "code"], [("chrome", 250), ("node", 120)])

    def test_by_swap_puts_a_swapped_out_app_first(self):
        with tempfile.TemporaryDirectory() as root:
            proc(root, 1, b"big\0", 900, 10)
            proc(root, 2, b"asleep\0", 20, 700)
            proc(root, 3, b"mid\0", 500, 10)
            self.assertEqual([g["name"] for g in apps.collect(root)], ["big", "mid", "asleep"])
            self.assertEqual([g["name"] for g in apps.collect(root, by="swap")], ["asleep", "big", "mid"])

    def test_the_answer_says_what_it_is_sorted_by(self):
        import contextlib, io, json
        for argv, by in ((["5"], "rss"), (["5", "swap"], "swap"), (["swap"], "rss"), ([], "rss")):
            out = io.StringIO()
            with mock.patch.object(apps, "collect", lambda by: []), contextlib.redirect_stdout(out):
                apps.main(argv)
            self.assertEqual(json.loads(out.getvalue()), {"by": by, "apps": []}, argv)

    def test_a_jump_is_seen_once_and_slow_growth_or_a_first_look_is_not(self):
        mb = 1024
        s = apps.look({}, {"big": 5000 * mb}, 1000)
        self.assertEqual(s["jumps"], [], "the first look has nothing to compare with")
        s = apps.look(s, {"big": 5900 * mb, "new": 900 * mb, "app": 400 * mb}, 1300)
        self.assertEqual([(j["name"], j["from"], j["to"]) for j in s["jumps"]], [("new", 0, 900 * mb)], "big did not double")
        s = apps.look(s, {"new": 1500 * mb, "app": 1200 * mb}, 1600)
        self.assertEqual([(j["name"], j["from"], j["to"]) for j in s["jumps"]],
                         [("new", 0, 1500 * mb), ("app", 0, 1200 * mb)])
        self.assertEqual(len(apps.look(s, {"new": 9000 * mb}, 1600 + 7200)["jumps"]), 2, "after a sleep: a first look again")
        self.assertEqual(apps.look(s, {}, 1600 + 13 * 3600)["jumps"], [], "older than 12 hours")
        t = {}
        for i in range(12):
            t = apps.look(t, {"slow": (1000 + i * 100) * mb}, i * 300)
        self.assertEqual(t["jumps"], [])

    def test_watch_looks_once_for_all_bars_and_keeps_it_private(self):
        with tempfile.TemporaryDirectory() as run, mock.patch.dict(os.environ, {"XDG_RUNTIME_DIR": run}):
            seen = []
            def scan(proc):
                seen.append(1)
                return [row("x", 900 * 1024)] if len(seen) > 1 else []
            with mock.patch.object(apps, "scan", scan):
                self.assertEqual(apps.watch(1000), {"since": 1000, "jumps": [], "idle": [], "tabs": [], "servers": []})
                self.assertEqual(apps.watch(1001)["jumps"], [], "too soon for a second look")
                self.assertEqual(apps.watch(1300)["jumps"], [{"name": "x", "from": 0, "to": 900 * 1024, "at": 1300}])
            d = os.path.join(run, "ismoil-memory")
            self.assertEqual(os.stat(d).st_mode & 0o777, 0o700)
            self.assertEqual(os.stat(os.path.join(d, "watch.json")).st_mode & 0o777, 0o600)
            with open(os.path.join(d, "watch.json"), "w") as f:
                f.write("{broken")
            self.assertEqual(apps.watch(2000)["jumps"], [])

    def test_quiet_for_an_hour_is_advice_and_work_or_a_sleep_ends_it(self):
        gb = 1024 * 1024
        def look(q, at, now, **ticks):
            procs = [row("ide", 3 * gb, 1, ticks.get("ide", 0)), row("chrome", gb, 2, ticks.get("chrome", 0)),
                     row("chrome", gb, 3, 0, tab=True), row("chrome", gb // 100, 4, 0, tab=True), row("sshd", gb, 5, 0, mine=False)]
            return apps.quiet_look(q, procs, now, at), procs
        q, busy = look({}, None, 0), 0
        q = q[0]
        for i in range(1, 14):
            busy += 100 * apps.TICKS                      # chrome itself works, its tabs and the IDE do not
            q, procs = look(q, (i - 1) * 300, i * 300, chrome=busy)
        idle, tabs = apps.sleepers(q, procs, 3900, 3900)
        self.assertEqual([(a["name"], a["kb"], a["ids"]) for a in idle], [("ide", 3 * gb, ["1:9"])])
        self.assertEqual([(t["name"], t["count"], t["ids"]) for t in tabs], [("chrome", 2, ["3:9", "4:9"])])
        # Runs in a terminal: a session that waits, not advice.
        self.assertEqual(apps.sleepers(q, [dict(procs[0], tty=True)], 3900, 3900)[0], [])
        # Used again since that look: no longer advice.
        self.assertEqual(apps.sleepers(q, [dict(procs[0], ticks=5 * apps.TICKS)], 4000, 3900)[0], [])
        self.assertEqual(apps.sleepers(look(q, None, 4200)[0], procs, 4200, 4200), ([], []), "after a sleep it counts anew")

    def test_a_server_left_behind(self):
        gb = 1024 * 1024
        base = [row("systemd", 9, 1, mine=False), row("npm", 10, 10, ppid=1), row("sh", 10, 11, ppid=10), row("node", gb, 12, ppid=11)]
        net = [(3013, 0, "listen", "a"), (24678, 0, "listen", "a"), (3013, 5000, "up", "a"), (5000, 3013, "up", "b")]
        def look(procs, sockets, service=False):
            with mock.patch.object(apps, "sockets", lambda proc: sockets), mock.patch.object(apps, "is_service", lambda proc, pid: service), \
                 mock.patch.object(apps, "inodes", lambda proc, pid: {"a", "b"} if pid == 12 else set()), \
                 mock.patch.object(apps.os, "readlink", lambda path: "/home/u/shop"):
                return apps.servers(procs)
        found = look(base, net)
        self.assertEqual([(s["name"], s["port"], s["used"], len(s["procs"])) for s in found], [("shop", 3013, False, 3)])
        self.assertTrue(look(base, net + [(3013, 6000, "up", "a")])[0]["used"], "a browser is connected")
        self.assertEqual(look(base, net, service=True), [], "a systemd service")
        self.assertEqual(look(base, []), [], "listens on nothing")
        self.assertEqual(look([dict(p, tty=True) for p in base], net), [], "in a terminal")
        self.assertEqual(look(base[:1] + [row("claude", 9, 9, ppid=1), dict(base[1], ppid=9)] + base[2:], net), [], "its starter lives")
        self.assertEqual(look(base[:1] + [dict(base[1], name="phpstorm")] + base[2:], net), [], "part of an app")

        each = {p["id"]: 0 for p in base}
        since = apps.quiet_servers({}, found, each, 300, 0)
        self.assertEqual(since, {"10:9": 0})
        self.assertEqual(apps.quiet_servers(since, [dict(found[0], used=True)], each, 600, 300), {"10:9": 600}, "a visitor starts the hour anew")
        out = apps.left_behind({"servers": since}, found, each, 3700, 3600)
        self.assertEqual([(s["name"], s["run"], s["ids"]) for s in out], [("shop", "node/npm/sh", ["10:9", "11:9", "12:9"])])
        self.assertEqual(apps.left_behind({"servers": since}, found, each, 3500, 3400), [])
        self.assertEqual(apps.left_behind({"servers": since}, found, dict(each, **{"12:9": 9999}), 3700, 3600), [])

    def test_app_name(self):
        self.assertEqual(apps.app_name(b"/usr/bin/python3\0x.py"), "python3")
        self.assertEqual(apps.app_name(b"php-fpm: pool www"), "php-fpm")
        self.assertEqual(apps.app_name(b"\xff\xfe\0"), "��")

    def test_status_kb(self):
        self.assertEqual(apps.status_kb("VmRSS:\t  42 kB\n", "VmRSS:"), 42)
        self.assertEqual(apps.status_kb("nothing", "VmSwap:"), 0)


if __name__ == "__main__":
    unittest.main()
