#!/usr/bin/env python3
"""Tests for rerun_unstarted.py (run: python3 test_rerun_unstarted.py)."""
import unittest

import rerun_unstarted
from rerun_unstarted import decide

NO_RUNNER = "The job was not acquired by Runner of type hosted even after multiple attempts"
REPLACED = "Canceling since a higher priority waiting request for ci-refs/pull/372/merge-pr exists"


def job(number, name, conclusion, steps=()):
    return {"id": number, "name": name, "conclusion": conclusion,
            "steps": [{"name": f"step {i}", "conclusion": c} for i, c in enumerate(steps)]}


class Decide(unittest.TestCase):
    def test_a_job_without_a_runner_is_run_again(self):
        jobs = [job(1, "Build and test the app", "success", ["success", "success"]),
                job(2, "Launch on macos-15", "cancelled")]
        again, why = decide(1, jobs, {2: [NO_RUNNER]}, newer=False)
        self.assertTrue(again)
        self.assertIn('"Launch on macos-15"', why)

    def test_a_job_that_ran_and_failed_is_never_run_again(self):
        jobs = [job(1, "Build and test the app", "failure", ["success", "failure"]),
                job(2, "Early checks on Linux", "cancelled")]
        again, why = decide(1, jobs, {2: [NO_RUNNER]}, newer=False)
        self.assertFalse(again)
        self.assertIn("that is a result", why)

    def test_a_job_that_ran_out_of_time_is_a_result_too(self):
        jobs = [job(1, "Build and test the app", "timed_out", ["success", "cancelled"]),
                job(2, "Launch on macos-15", "cancelled")]
        self.assertFalse(decide(1, jobs, {2: [NO_RUNNER]}, newer=False)[0])

    def test_a_job_cancelled_after_it_started_is_left(self):
        jobs = [job(1, "Build and test the app", "cancelled", ["success", "cancelled"]),
                job(2, "Launch on macos-15", "cancelled")]
        again, why = decide(1, jobs, {2: [NO_RUNNER]}, newer=False)
        self.assertFalse(again)
        self.assertIn("after it had started", why)

    def test_a_run_replaced_by_a_newer_push_is_left(self):
        jobs = [job(1, "Build and test the app", "cancelled"), job(2, "Launch on ${{ matrix.os }}", "cancelled")]
        self.assertFalse(decide(1, jobs, {1: [REPLACED], 2: []}, newer=True)[0])
        # Even if nothing newer is found, what GitHub noted isn't "no runner".
        again, why = decide(1, jobs, {1: [REPLACED], 2: []}, newer=False)
        self.assertFalse(again)
        self.assertEqual(why, "no job was left without a runner")

    def test_a_run_somebody_cancelled_while_it_waited_is_left(self):
        jobs = [job(1, "Build and test the app", "cancelled")]
        self.assertFalse(decide(1, jobs, {1: []}, newer=False)[0])
        self.assertFalse(decide(1, jobs, {}, newer=False)[0])

    def test_no_runner_but_a_newer_run_exists(self):
        jobs = [job(1, "Build and test the app", "cancelled")]
        again, why = decide(1, jobs, {1: [NO_RUNNER]}, newer=True)
        self.assertFalse(again)
        self.assertIn("newer run", why)

    def test_four_runs_again_and_no_more(self):
        jobs = [job(1, "Build and test the app", "cancelled")]
        for attempt in (1, 2, 3, 4):
            self.assertTrue(decide(attempt, jobs, {1: [NO_RUNNER]}, newer=False)[0], attempt)
        for attempt in (5, 6, 9):
            again, why = decide(attempt, jobs, {1: [NO_RUNNER]}, newer=False)
            self.assertFalse(again, attempt)
            self.assertIn("no more automatic runs", why)

    def test_a_green_run_is_left(self):
        jobs = [job(1, "Build and test the app", "success", ["success"]), job(2, "Launch on macos-15", "skipped")]
        self.assertFalse(decide(1, jobs, {}, newer=False)[0])

    def test_steps_that_never_began_dont_make_a_job_started(self):
        waiting = job(1, "Build and test the app", "cancelled", [None, "skipped"])
        self.assertTrue(rerun_unstarted.never_started(waiting))
        self.assertTrue(decide(1, [waiting], {1: [NO_RUNNER]}, newer=False)[0])
        begun = job(2, "Build and test the app", "cancelled", ["success", None])
        self.assertFalse(rerun_unstarted.never_started(begun))
        running = {"id": 3, "name": "x", "conclusion": "cancelled", "steps": [{"status": "in_progress", "conclusion": None}]}
        self.assertFalse(rerun_unstarted.never_started(running))

    def test_a_wrong_command_line_changes_nothing(self):
        self.assertEqual(rerun_unstarted.main([]), 2)
        self.assertEqual(rerun_unstarted.main(["--dry-run", "not a number"]), 2)


if __name__ == "__main__":
    unittest.main()
