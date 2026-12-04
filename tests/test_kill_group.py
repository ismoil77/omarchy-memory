"""kill_group.py: a signal reaches only the listed process, held by a pidfd."""
import os
import signal
import subprocess
import sys
import unittest
from unittest import mock

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import kill_group  # noqa: E402


class PidReuse(unittest.TestCase):
    def setUp(self):
        self.kid = subprocess.Popen(["sleep", "60"])
        self.addCleanup(lambda: self.kid.poll() is None and self.kid.kill())
        fd = kill_group.open_process(self.kid.pid)
        self.start = kill_group.snapshot(fd)[2]
        os.close(fd)
        self.ids = {self.kid.pid: self.start}
        self.name = "%d:%d" % (self.kid.pid, self.start)

    def test_a_process_that_ends_after_the_check_is_not_signalled_by_number(self):
        # The process ends (and is reaped, so its PID is free for reuse) right
        # after its name and start time were read and found to match. A signal
        # sent to the number could now hit whoever got that PID.
        real_kill, real_snapshot = os.kill, kill_group.snapshot  # os.kill is trapped below

        def match_then_gone(fd):
            seen = real_snapshot(fd)
            real_kill(self.kid.pid, signal.SIGKILL)
            self.kid.wait()
            return seen

        with mock.patch.object(kill_group, "snapshot", match_then_gone), \
                mock.patch.object(os, "kill", side_effect=AssertionError("signalled by PID number")):
            self.assertEqual(kill_group.signal_group("sleep", signal.SIGTERM, self.ids), ([], 0, []))

    def test_what_is_checked_and_what_is_signalled_is_one_handle(self):
        # No second lookup of the PID between the check and the signal.
        opened, signalled = [], []
        real_open = kill_group.open_process

        def opening(pid, proc="/proc"):
            opened.append(real_open(pid, proc))
            return opened[-1]

        with mock.patch.object(kill_group, "open_process", opening), \
                mock.patch.object(signal, "pidfd_send_signal", lambda fd, sig: signalled.append(fd)), \
                mock.patch.object(os, "pidfd_open", side_effect=AssertionError("a second handle"), create=True):
            kill_group.signal_group("sleep", signal.SIGTERM, self.ids)
        self.assertEqual(signalled, opened)
        self.assertEqual(len(opened), 1)

    def test_a_live_listed_process_is_signalled_through_its_pidfd(self):
        with mock.patch.object(os, "kill", side_effect=AssertionError("signalled by PID number")):
            self.assertEqual(kill_group.signal_group("sleep", signal.SIGTERM, self.ids), ([self.name], 0, []))
        self.assertEqual(self.kid.wait(timeout=5), -signal.SIGTERM)

    def test_a_pid_that_now_belongs_to_another_program_is_left_alone(self):
        self.assertEqual(kill_group.signal_group("not-sleep", signal.SIGKILL, self.ids), ([], 0, []))
        self.assertIsNone(self.kid.poll())

    def test_a_reused_pid_under_the_same_name_is_left_alone(self):
        # Same number, same program name, another start time: not the listed process.
        stale = {self.kid.pid: self.start - 1}
        self.assertEqual(kill_group.signal_group("sleep", signal.SIGKILL, stale), ([], 0, []))
        self.assertIsNone(self.kid.poll())

    def test_only_listed_processes_are_looked_at(self):
        # A second process of the same name, started later (a restart), is not in the list.
        other = subprocess.Popen(["sleep", "60"])
        self.addCleanup(other.kill)
        self.assertEqual(kill_group.signal_group("sleep", signal.SIGKILL, self.ids), ([self.name], 0, []))
        self.assertIsNone(other.poll())


class Arguments(unittest.TestCase):
    def test_bad_arguments_signal_nothing(self):
        with mock.patch.object(kill_group, "signal_group", side_effect=AssertionError("signalled")):
            for argv in ([], ["", "TERM", "12:5"], ["x", "BOGUS", "12:5"], ["x", "TERM"], ["x", "TERM", "12:5", "-1"],
                         ["x", "TERM", "abc"], ["x", "TERM", "12"]):
                self.assertEqual(kill_group.main(argv), 2, argv)

    def test_without_pidfds_nothing_is_signalled(self):
        with mock.patch.object(kill_group, "signal_group", side_effect=AssertionError("signalled")), \
                mock.patch.object(kill_group.signal, "pidfd_send_signal", create=True):
            del kill_group.signal.pidfd_send_signal
            self.assertEqual(kill_group.main(["x", "TERM", "12:5"]), 3)


if __name__ == "__main__":
    unittest.main()
