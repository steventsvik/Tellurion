#!/usr/bin/env python3
"""Tests for ci_test_times.py (run: python3 test_ci_test_times.py)."""
import contextlib
import io
import tempfile
import time
import unittest
from pathlib import Path

import ci_test_times
from ci_test_times import by_suite, from_log, main, parts, summary, test_cases, write_tables


def case(suite, name, seconds=None, result="Passed"):
    node = {"nodeType": "Test Case", "name": name, "nodeIdentifier": f"{suite}/{name}", "result": result}
    if seconds is not None:
        node["durationInSeconds"] = seconds
    return node


# The shape xcresulttool gives: a plan, a bundle, suites, tests, and a test's own arguments.
TREE = [{"nodeType": "Test Plan", "name": "Ghostty", "children": [
    {"nodeType": "Unit test bundle", "name": "GhosttyTests", "children": [
        {"nodeType": "Test Suite", "name": "SlowTests", "children": [
            case("SlowTests", "waits()", 6.5),
            dict(case("SlowTests", "counts(_:)", 0.25), children=[
                {"nodeType": "Arguments", "name": "1", "durationInSeconds": 0.1},
                {"nodeType": "Arguments", "name": "2", "durationInSeconds": 0.15}]),
            case("SlowTests", "left out()", None, "Skipped")]},
        {"nodeType": "Test Suite", "name": "Outer", "children": [
            {"nodeType": "Test Suite", "name": "Inner", "children": [case("Outer/Inner", "nested()", 1.0, "Failed")]}]},
    ]}]}]

LOG = """Test Suite 'Selected tests' started at 2026-12-29 12:58:01.359.
Test Suite 'Selected tests' passed at 2026-12-29 12:58:01.360.
◇ Test run started.
✔ Test waits() passed after 6.500 seconds.
✔ Test run with 4 tests in 3 suites passed after 61.829 seconds.
** TEST EXECUTE SUCCEEDED **
"""


class Reading(unittest.TestCase):
    def test_every_test_is_found_with_its_suite_and_seconds(self):
        self.assertEqual(test_cases(TREE), [
            ("SlowTests", "waits()", 6.5, "Passed"),
            ("SlowTests", "counts(_:)", 0.25, "Passed"),
            ("SlowTests", "left out()", 0.0, "Skipped"),
            ("Outer/Inner", "nested()", 1.0, "Failed")])

    def test_a_tests_arguments_are_not_counted_as_tests(self):
        self.assertEqual(len(test_cases(TREE)), 4)

    def test_an_empty_or_missing_tree_has_no_tests(self):
        self.assertEqual(test_cases(None), [])
        self.assertEqual(test_cases([{"nodeType": "Test Plan"}]), [])

    def test_a_test_without_an_identifier_still_counts(self):
        self.assertEqual(test_cases([{"nodeType": "Test Case", "name": "alone()", "durationInSeconds": 2}]),
                         [("(no suite)", "alone()", 2.0, "?")])

    def test_suites_are_summed_and_the_slowest_is_first(self):
        self.assertEqual(by_suite(test_cases(TREE)), [("SlowTests", 6.75, 3), ("Outer/Inner", 1.0, 1)])

    def test_the_log_says_when_the_host_was_up_and_how_long_the_tests_ran(self):
        host_up, ran = from_log(LOG)
        self.assertEqual(ran, 61.829)
        self.assertEqual(time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(host_up)), "2026-12-29 12:58:01")
        self.assertAlmostEqual(host_up % 1, 0.359, places=3)

    def test_a_log_without_those_lines_says_nothing(self):
        self.assertEqual(from_log("error: the tests did not build\n"), (None, None))

    def test_a_failed_run_still_gives_its_seconds(self):
        self.assertEqual(from_log("✘ Test run with 2373 tests in 253 suites failed after 263.094 seconds with 1 issue.")[1],
                         263.094)


class Parts(unittest.TestCase):
    def test_the_parts_follow_each_other_and_add_up(self):
        got = parts(began=100.0, ended=170.0, run_began=104.5, host_up=106.8, ran=61.8)
        seconds = [round(value, 1) for _, value in got]
        self.assertEqual(seconds, [4.5, 2.3, 61.8, 1.4, 70.0])
        self.assertAlmostEqual(sum(seconds[:4]), seconds[4])

    def test_what_is_not_known_is_left_out_not_guessed(self):
        got = dict(parts(began=None, ended=170.0, run_began=104.5, host_up=None, ran=61.8))
        self.assertEqual([value for value in got.values()], [None, None, 61.8, None, None])

    def test_times_out_of_order_are_not_known(self):
        self.assertIsNone(parts(began=200.0, ended=100.0, run_began=None, host_up=None, ran=None)[4][1])


class Report(unittest.TestCase):
    def test_the_summary_names_the_slowest_and_the_totals(self):
        text = summary(test_cases(TREE), parts(100.0, 170.0, 104.5, 106.8, 61.8), top=1)
        self.assertIn("| The tests run | 61.8 |", text)
        self.assertIn("Inside the tests themselves (4 tests in 2 suites) | 7.8 |", text)
        self.assertIn("| 6.8 | 3 | `SlowTests` |", text)
        self.assertIn("| 6.50 | `SlowTests/waits()` | Passed |", text)
        self.assertNotIn("nested()", text)

    def test_not_known_is_said(self):
        self.assertIn("| The tests run | not known |", summary([], parts(None, None, None, None, None), top=20))

    def test_the_tables_have_every_suite_and_test(self):
        with tempfile.TemporaryDirectory() as folder:
            write_tables(folder, test_cases(TREE), "the summary\n")
            self.assertEqual(Path(folder, "summary.md").read_text(), "the summary\n")
            self.assertEqual(Path(folder, "suites.tsv").read_text().splitlines(),
                             ["seconds\ttests\tsuite", "6.750\t3\tSlowTests", "1.000\t1\tOuter/Inner"])
            self.assertEqual(Path(folder, "tests.tsv").read_text().splitlines()[:3],
                             ["seconds\tresult\tsuite\ttest", "6.500\tPassed\tSlowTests\twaits()",
                              "1.000\tFailed\tOuter/Inner\tnested()"])


class CommandLine(unittest.TestCase):
    def run_main(self, *arguments):
        said = io.StringIO()
        with contextlib.redirect_stdout(said):
            status = main(list(arguments))
        return status, said.getvalue()

    def test_no_result_bundle_is_said_and_is_not_a_failure(self):
        status, said = self.run_main("--results", "/nowhere/unit-tests.xcresult")
        self.assertEqual(status, 0)
        self.assertIn("No result bundle", said)

    def test_a_bundle_that_cant_be_read_is_said_and_is_not_a_failure(self):
        def broken(what, bundle):
            raise ValueError("not JSON")
        real = ci_test_times.xcresult
        ci_test_times.xcresult = broken
        try:
            with tempfile.TemporaryDirectory() as bundle:
                status, said = self.run_main("--results", bundle)
        finally:
            ci_test_times.xcresult = real
        self.assertEqual(status, 0)
        self.assertIn("could not be read (ValueError: not JSON)", said)

    def test_the_whole_report_from_a_bundle_and_a_log(self):
        def canned(what, bundle):
            return {"testNodes": TREE} if what == "tests" else {"startTime": 104.5}
        real = ci_test_times.xcresult
        ci_test_times.xcresult = canned
        try:
            with tempfile.TemporaryDirectory() as folder:
                log = Path(folder, "unit-tests.log")
                log.write_text(LOG, encoding="utf-8")
                status, said = self.run_main("--results", folder, "--log", str(log), "--out", str(Path(folder, "out")))
                self.assertTrue(Path(folder, "out", "tests.tsv").is_file())
        finally:
            ci_test_times.xcresult = real
        self.assertEqual(status, 0)
        self.assertIn("| The tests run | 61.8 |", said)
        self.assertIn("### The 2 slowest suites", said)

    def test_wrong_arguments_are_an_error(self):
        with self.assertRaises(SystemExit) as stopped, contextlib.redirect_stderr(io.StringIO()):
            main([])
        self.assertEqual(stopped.exception.code, 2)


if __name__ == "__main__":
    unittest.main()
