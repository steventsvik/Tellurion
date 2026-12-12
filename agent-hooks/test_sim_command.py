#!/usr/bin/env python3
"""Tests for `tellurion sim` (run: python3 agent-hooks/test_sim_command.py).

A stand-in `xcrun` is first on the PATH: it answers `simctl list` with two devices and
writes down every other call, so the tests check what simctl was asked without a simulator.
"""
import json
import os
import plistlib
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
if [ "$1" = list ] && [ "$2" = devicetypes ]; then
  echo '{"devicetypes": [{"identifier": "phone-kind", "name": "iPhone 16", "bundlePath": "'"$SIM_KIND"'"}]}'; exit 0
fi
if [ "$1" = list ]; then
  if [ -n "$SIM_EMPTY" ]; then echo '{"devices": {}}'; exit 0; fi
  cat <<JSON
{"devices": {
  "com.apple.CoreSimulator.SimRuntime.iOS-17-5": [{"udid": "%s", "name": "iPhone 16", "state": "Shutdown"}],
  "com.apple.CoreSimulator.SimRuntime.iOS-18-2": [{"udid": "%s", "name": "iPhone 16", "state": "${SIM_STATE:-Shutdown}", "deviceTypeIdentifier": "phone-kind"},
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
        # The kind of device, as Xcode describes it: a 1179 x 2556 screen at 3x is 393 x 852 points.
        self.kind = os.path.join(self.home, "iPhone 16.simdevicetype")
        os.makedirs(os.path.join(self.kind, "Contents", "Resources"))
        with open(os.path.join(self.kind, "Contents", "Resources", "capabilities.plist"), "wb") as out:
            plistlib.dump({"capabilities": {"ScreenDimensionsCapability": {"main-screen-width": 1179},
                           "DisplayPortCapability": [{"screenID": 2, "width": 720, "height": 480, "scale": 1},
                                                     {"screenID": 1, "width": 1179, "height": 2556, "scale": 3}]}}, out)

    def helper(self):
        """Puts a stand-in `axe` on the PATH that writes down what it was asked."""
        tool = os.path.join(self.bin, "axe")
        with open(tool, "w") as out:
            out.write('#!/bin/bash\nprintf \'axe %s\' "$*" >> "$SIM_LOG"\n'
                      'if [ "$1" = type ]; then printf \' <%s>\' "$(cat)" >> "$SIM_LOG"; fi\n'
                      'echo >> "$SIM_LOG"\n[ "$1" = describe-ui ] && echo \'{"type": "Application"}\'\nexit 0\n')
        os.chmod(tool, os.stat(tool).st_mode | stat.S_IEXEC)

    def run_sim(self, *args, **extra):
        env = {"PATH": self.bin + ":/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin", "HOME": self.home,
               "TELLURION_TEST_HOME": self.home, "SIM_LOG": self.log, "TMPDIR": self.home, "SIM_KIND": self.kind,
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

    def test_touch_needs_the_helper_and_says_how_to_get_it(self):
        self.run_sim("attach", "iPhone 16", SIM_STATE="Booted")
        status, _, err = self.run_sim("tap", "0.5", "0.5")
        self.assertEqual(status, 1)
        self.assertIn("brew install cameroncooke/axe/axe", err)

    def test_places_become_points_on_the_devices_screen(self):
        self.helper()
        self.run_sim("attach", "iPhone 16", SIM_STATE="Booted")
        self.assertEqual(self.run_sim("tap", "0.5", "0.5")[0], 0)
        self.assertEqual(self.run_sim("tap", "1", "0")[0], 0)
        self.assertEqual(self.run_sim("swipe", "0.5", "0.8", "0.5", ".2")[0], 0)
        self.assertEqual(self.calls(), [
            "axe tap -x 197 -y 426 --udid " + NEW, "axe tap -x 392 -y 0 --udid " + NEW,
            "axe swipe --start-x 197 --start-y 682 --end-x 197 --end-y 170 --udid " + NEW])

    def test_touch_by_name_typing_buttons_and_the_tree(self):
        self.helper()
        self.run_sim("attach", "iPhone 16", SIM_STATE="Booted")
        self.run_sim("tap", "--label", "Sign in")
        self.run_sim("tap", "--id", "SaveButton")
        self.run_sim("type", "it's $HOME; `x`")
        self.run_sim("button", "home")
        status, out, _ = self.run_sim("ui")
        self.assertEqual((status, json.loads(out)), (0, {"type": "Application"}))
        self.assertEqual(self.calls(), [
            "axe tap --label Sign in --wait-timeout 5 --udid " + NEW, "axe tap --id SaveButton --wait-timeout 5 --udid " + NEW,
            "axe type --stdin --udid %s <it's $HOME; `x`>" % NEW, "axe button home --udid " + NEW,
            "axe describe-ui --udid " + NEW])

    def test_places_off_the_screen_and_odd_buttons_are_refused(self):
        self.helper()
        self.run_sim("attach", "iPhone 16", SIM_STATE="Booted")
        for args in (["tap", "200", "400"], ["tap", "0.5"], ["tap", "-0.1", "0.5"], ["tap", "0.5", "1.5"],
                     ["swipe", "0.5", "0.5", "0.5"], ["button", "power; rm"], ["type"], ["tap", "--label"],
                     ["tap", "0.5\n", "0.5"], ["tap", "1e-1", "0.5"], ["tap", "$(id)", "0.5"], ["tap", "0.5", "0.5", "0.9"],
                     ["swipe", "0", "0", "1", "1", "1"], ["button", "home", "lock"], ["ui", "--point", "1,1"], ["type", ""],
                     # A name the helper would read as one of its own options.
                     ["tap", "--label", "--udid=OTHER"], ["tap", "--id", "-x"], ["tap", "--label", "a", "b"]):
            self.assertEqual(self.run_sim(*args)[0], 1, args)
        self.assertEqual(self.calls(), [])

    def test_the_far_corner_is_on_the_screen(self):
        self.helper()
        self.run_sim("attach", "iPhone 16", SIM_STATE="Booted")
        self.assertEqual(self.run_sim("tap", "1", "1")[0], 0)
        self.assertEqual(self.run_sim("swipe", "0", "0", "1.0", "1.00")[0], 0)
        self.assertEqual(self.calls(), ["axe tap -x 392 -y 851 --udid " + NEW,
                                        "axe swipe --start-x 0 --start-y 0 --end-x 392 --end-y 851 --udid " + NEW])

    def test_text_is_typed_as_given(self):
        self.helper()
        self.run_sim("attach", "iPhone 16", SIM_STATE="Booted")
        for text in ("-n", "--stdin", "two\nlines", "x" * 5000):
            self.assertEqual(self.run_sim("type", text)[0], 0)
        with open(self.log) as source:
            said = source.read()
        self.assertEqual(said, "".join("axe type --stdin --udid %s <%s>\n" % (NEW, text)
                                       for text in ("-n", "--stdin", "two\nlines", "x" * 5000)))

    def test_a_device_that_is_gone_or_a_helper_that_fails_is_said(self):
        self.helper()
        self.run_sim("attach", "iPhone 16", SIM_STATE="Booted")
        status, _, err = self.run_sim("tap", "0.5", "0.5", SIM_EMPTY="1")
        self.assertEqual(status, 1)
        self.assertIn("simulator is gone", err)
        os.remove(os.path.join(self.kind, "Contents", "Resources", "capabilities.plist"))
        status, _, err = self.run_sim("tap", "0.5", "0.5")
        self.assertEqual(status, 1)
        self.assertIn("screen size", err)
        self.assertEqual(self.run_sim("tap", "--label", "OK")[0], 0, "a tap by name needs no screen size")
        with open(os.path.join(self.bin, "axe"), "w") as out:
            out.write('#!/bin/bash\necho "Error: notBooted" >&2\nexit 3\n')
        status, _, err = self.run_sim("button", "home")
        self.assertEqual(status, 1)
        self.assertIn("notBooted", err)
        self.assertIn("tellurion sim attach", err)

    def test_detach_forgets_the_device(self):
        self.run_sim("attach", "iPhone 16", SIM_STATE="Booted")
        self.assertEqual(self.run_sim("detach")[0], 0)
        self.assertIsNone(self.record())


if __name__ == "__main__":
    unittest.main()
