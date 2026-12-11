#!/usr/bin/env python3
"""Tests for `tellurion sim` (run: python3 agent-hooks/test_sim_command.py).

A stand-in `xcrun` is first on the PATH: it answers `simctl list` with two devices and
writes down every other call, so the tests check what simctl was asked without a simulator.
"""
import json
import os
import stat
import subprocess
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
TELLURION = os.path.join(HERE, "tellurion")
OLD = "11111111-2222-3333-4444-555555555555"
NEW = "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"
PAD = "99999999-8888-7777-6666-555555555555"

XCRUN = """#!/bin/bash
[ "$1" = simctl ] || exit 64
shift
if [ "$1" = help ]; then exit 0; fi
if [ "$1" = list ]; then
  if [ -n "$SIM_EMPTY" ]; then echo '{"devices": {}}'; exit 0; fi
  cat <<JSON
{"devices": {
  "com.apple.CoreSimulator.SimRuntime.iOS-17-5": [{"udid": "%s", "name": "iPhone 16", "state": "Shutdown"}],
  "com.apple.CoreSimulator.SimRuntime.iOS-18-2": [{"udid": "%s", "name": "iPhone 16", "state": "${SIM_STATE:-Shutdown}"},
                                                  {"udid": "%s", "name": "iPad Air", "state": "Shutdown"}]}}
JSON
  exit 0
fi
printf '%%s\\n' "$*" >> "$SIM_LOG"
if [ "$1" = io ]; then : > "${@: -1}"; fi
exit 0
""" % (OLD, NEW, PAD)


class Sim(unittest.TestCase):
    def setUp(self):
        self.home = os.path.realpath(tempfile.mkdtemp())
        self.bin = os.path.join(self.home, "bin")
        os.mkdir(self.bin)
        tool = os.path.join(self.bin, "xcrun")
        with open(tool, "w") as out:
            out.write(XCRUN)
        os.chmod(tool, os.stat(tool).st_mode | stat.S_IEXEC)
        self.project = os.path.join(self.home, "project")
        os.mkdir(self.project)
        self.log = os.path.join(self.home, "calls")

    def run_sim(self, *args, **extra):
        env = {"PATH": self.bin + ":/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin", "HOME": self.home,
               "TELLURION_TEST_HOME": self.home, "SIM_LOG": self.log, "TMPDIR": self.home,
               "GIT_CEILING_DIRECTORIES": self.home}
        env.update(extra)
        done = subprocess.run(["/bin/bash", TELLURION, "sim"] + list(args), env=env, cwd=self.project,
                              capture_output=True, text=True, timeout=20)
        return done.returncode, done.stdout.strip(), done.stderr.strip()

    def calls(self):
        if not os.path.exists(self.log):
            return []
        with open(self.log) as log:
            return log.read().splitlines()

    def record(self):
        folder = os.path.join(self.home, ".ghostty-extreme", "sim")
        names = os.listdir(folder) if os.path.isdir(folder) else []
        if not names:
            return None
        with open(os.path.join(folder, names[0])) as record:
            return json.load(record)

    def test_list_names_every_device(self):
        status, out, _ = self.run_sim("list")
        self.assertEqual(status, 0)
        self.assertIn("iPhone 16 (iOS 18.2)  " + NEW, out)
        self.assertIn("iPad Air (iOS 18.2)", out)
        self.assertEqual(self.calls(), [])

    def test_attach_starts_the_newest_and_records_it(self):
        status, out, _ = self.run_sim("attach", "iphone 16")
        self.assertEqual(status, 0)
        self.assertIn("Attached iPhone 16 (iOS 18.2)", out)
        self.assertEqual(self.calls(), ["boot " + NEW, "bootstatus " + NEW + " -b"])
        self.assertEqual(self.record(), {"root": self.project, "udid": NEW, "name": "iPhone 16 (iOS 18.2)"})
        listed = json.loads(self.run_sim("list", "--json")[1])
        self.assertEqual([d["udid"] for d in listed if d["attached"]], [NEW])

    def test_attach_leaves_a_running_device_alone(self):
        self.assertEqual(self.run_sim("attach", NEW, SIM_STATE="Booted")[0], 0)
        self.assertEqual(self.calls(), [])

    def test_an_unknown_name_lists_the_real_ones(self):
        status, _, err = self.run_sim("attach", "Pixel 9")
        self.assertEqual(status, 1)
        self.assertIn("iPad Air", err)
        self.assertIsNone(self.record())

    def test_a_mac_without_simulators_says_where_to_get_one(self):
        status, _, err = self.run_sim("attach", "iPhone 16", SIM_EMPTY="1")
        self.assertEqual(status, 1)
        self.assertIn("no simulators", err)

    def test_nothing_runs_before_attach(self):
        for args in (["shot"], ["open", "https://example.com"], ["launch", "com.example.app"], ["shutdown"]):
            status, _, err = self.run_sim(*args)
            self.assertEqual(status, 1, args)
            self.assertIn("tellurion sim attach", err)
        self.assertEqual(self.calls(), [])

    def test_the_attached_device_is_the_one_driven(self):
        self.run_sim("attach", "iPhone 16", SIM_STATE="Booted")
        status, path, _ = self.run_sim("shot")
        self.assertEqual(status, 0)
        self.assertTrue(os.path.exists(path))
        self.run_sim("open", "https://example.com/a?b=1")
        self.run_sim("launch", "com.example.app")
        self.run_sim("stop", "com.example.app")
        self.run_sim("appearance", "dark")
        self.run_sim("shutdown")
        self.assertEqual(self.calls(), [
            "io %s screenshot --type=png %s" % (NEW, path), "openurl %s https://example.com/a?b=1" % NEW,
            "launch %s com.example.app" % NEW, "terminate %s com.example.app" % NEW,
            "ui %s appearance dark" % NEW, "shutdown " + NEW])

    def test_odd_arguments_are_refused(self):
        self.run_sim("attach", "iPhone 16", SIM_STATE="Booted")
        self.assertEqual(self.run_sim("launch", "com.example.app; rm -rf x")[0], 1)
        self.assertEqual(self.run_sim("open", "not a link")[0], 1)
        self.assertEqual(self.run_sim("appearance", "pink")[0], 1)
        self.assertEqual(self.run_sim("install", "/nowhere.app")[0], 1)
        self.assertEqual(self.calls(), [])

    def test_detach_forgets_the_device(self):
        self.run_sim("attach", "iPhone 16", SIM_STATE="Booted")
        self.assertEqual(self.run_sim("detach")[0], 0)
        self.assertIsNone(self.record())


if __name__ == "__main__":
    unittest.main()
