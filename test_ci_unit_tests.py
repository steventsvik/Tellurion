#!/usr/bin/env python3
"""Tests for build-args.sh and ci-unit-tests.sh (run: python3 test_ci_unit_tests.py).

Nothing is built or tested here: a stand-in for xcodebuild writes down how it was called and
then passes, fails or never returns, and stand-ins for pgrep and sample play a stuck test.
"""
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
MACOS = HERE / "macos"

XCODEBUILD = r"""#!/bin/bash
printf '%s\n' "$@" > "$CALLS"
case "$MODE" in
  pass) echo "** TEST EXECUTE SUCCEEDED **"; exit 0 ;;
  fail) echo "** TEST EXECUTE FAILED **"; exit 65 ;;
  hang) echo "started"; exec /bin/sleep 60 ;;
esac
"""
PGREP = "#!/bin/bash\necho 4242\n"
SAMPLE = r"""#!/bin/bash
while [ $# -gt 0 ]; do [ "$1" = -file ] && out=$2; shift; done
echo "  + 2000 Thread_77   neverReturns()" > "$out"
"""


class BuildArguments(unittest.TestCase):
    def arguments(self, cwd):
        script = f'. "{HERE}/build-args.sh"; printf "%s\\n" "app: ${{XCODE_APP[*]}}" "place: ${{XCODE_PLACE[*]}}" ' \
                 '"unsigned: ${XCODE_UNSIGNED[*]}" "tests: ${XCODE_TESTS[*]}"'
        return subprocess.run(["/bin/bash", "-c", script], cwd=cwd, capture_output=True, text=True, check=True).stdout

    def test_they_are_the_arguments_every_caller_gave(self):
        self.assertEqual(self.arguments(MACOS).splitlines(), [
            "app: -project Ghostty.xcodeproj -scheme Ghostty",
            f"place: SYMROOT={MACOS}/build ARCHS=arm64 ONLY_ACTIVE_ARCH=YES",
            "unsigned: CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO",
            f"tests: SYMROOT={MACOS}/build ARCHS=arm64 ONLY_ACTIVE_ARCH=YES CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO"])

    def test_the_build_folder_is_this_checkouts_wherever_the_caller_stands(self):
        self.assertEqual(self.arguments("/"), self.arguments(MACOS))


class OneRound(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.TemporaryDirectory()
        self.addCleanup(self.folder.cleanup)
        self.tmp = Path(self.folder.name).resolve()
        tools = self.tmp / "bin"
        tools.mkdir()
        for name, text in (("xcodebuild", XCODEBUILD), ("pgrep", PGREP), ("sample", SAMPLE)):
            (tools / name).write_text(text)
            (tools / name).chmod(0o755)
        self.environment = {
            "PATH": f"{tools}:/usr/bin:/bin:/usr/sbin:/sbin", "HOME": str(self.tmp), "CALLS": str(self.tmp / "calls"),
            "DERIVED": str(self.tmp / "derived"), "TEST_RUNNER_TELLURION_TEST_HOME": str(self.tmp / "home")}

    def run_it(self, mode, *arguments, cwd=HERE, **changes):
        environment = {**self.environment, "MODE": mode, **changes}
        environment = {name: value for name, value in environment.items() if value is not None}
        arguments = arguments or (str(self.tmp / "unit-tests.log"), str(self.tmp / "unit-tests.xcresult"))
        return subprocess.run([str(HERE / "ci-unit-tests.sh"), *arguments], cwd=cwd, env=environment,
                              capture_output=True, text=True, timeout=60)

    def calls(self):
        return (self.tmp / "calls").read_text().splitlines()

    def test_the_command_is_cis_own(self):
        done = self.run_it("pass")
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertEqual(self.calls(), [
            "-project", "Ghostty.xcodeproj", "-scheme", "Ghostty", "-derivedDataPath", f"{self.tmp}/derived",
            f"SYMROOT={MACOS}/build", "ARCHS=arm64", "ONLY_ACTIVE_ARCH=YES",
            "CODE_SIGN_IDENTITY=-", "CODE_SIGNING_REQUIRED=NO",
            "-parallel-testing-enabled", "NO", "-only-testing:GhosttyTests",
            "-resultBundlePath", f"{self.tmp}/unit-tests.xcresult", "test-without-building"])
        self.assertEqual((self.tmp / "unit-tests.log").read_text(), "** TEST EXECUTE SUCCEEDED **\n")
        self.assertEqual(done.stdout, "")
        self.assertTrue((self.tmp / "home").is_dir())

    def test_tests_named_in_the_arguments_replace_every_test(self):
        log, results = str(self.tmp / "a.log"), str(self.tmp / "a.xcresult")
        self.run_it("pass", log, results, "-only-testing:GhosttyTests/ExperimentRunnerTests", "-quiet")
        self.assertEqual(self.calls()[11:], ["-parallel-testing-enabled", "NO",
                                             "-only-testing:GhosttyTests/ExperimentRunnerTests", "-quiet",
                                             "-resultBundlePath", results, "test-without-building"])

    def test_paths_are_from_where_the_caller_stands(self):
        done = self.run_it("pass", "logs.log", "results.xcresult", cwd=self.tmp, DERIVED="derived")
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertTrue((self.tmp / "logs.log").is_file())
        self.assertIn(f"{self.tmp}/derived", self.calls())
        self.assertIn(f"{self.tmp}/results.xcresult", self.calls())

    def test_a_failed_run_ends_as_xcodebuild_did(self):
        done = self.run_it("fail")
        self.assertEqual(done.returncode, 65)
        self.assertIn("TEST EXECUTE FAILED", (self.tmp / "unit-tests.log").read_text())
        self.assertFalse(list(self.tmp.glob("*stuck*")))

    def test_a_run_that_never_returns_is_said_sampled_and_stopped(self):
        done = self.run_it("hang", ROUND_LIMIT="1")
        self.assertEqual(done.returncode, 143)
        self.assertIn("Still running after 1 seconds.", done.stdout)
        self.assertIn("Thread_77   neverReturns()", done.stdout)
        self.assertEqual((self.tmp / "unit-tests.log").read_text().splitlines(),
                         ["started", "Still running after 1 seconds."])
        self.assertTrue((self.tmp / "unit-tests-4242.txt").is_file())

    def test_the_samples_go_where_stuck_says(self):
        self.run_it("hang", ROUND_LIMIT="1", STUCK=str(self.tmp / "round-3-stuck"))
        self.assertTrue((self.tmp / "round-3-stuck-4242.txt").is_file())

    def test_without_a_test_home_nothing_runs(self):
        done = self.run_it("pass", TEST_RUNNER_TELLURION_TEST_HOME=None)
        self.assertEqual(done.returncode, 2)
        self.assertIn("TEST_RUNNER_TELLURION_TEST_HOME", done.stderr)
        self.assertFalse((self.tmp / "calls").exists())

    def test_without_a_derived_data_folder_or_its_arguments_nothing_runs(self):
        self.assertEqual(self.run_it("pass", DERIVED=None).returncode, 2)
        self.assertEqual(self.run_it("pass", "only-a-log.log").returncode, 2)
        self.assertFalse((self.tmp / "calls").exists())


if __name__ == "__main__":
    unittest.main()
