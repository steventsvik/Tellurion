#!/usr/bin/env python3
"""Runs a CI run again when a job in it was never given a runner, and only then.

GitHub cancels a job it couldn't find a runner for, about fifteen minutes in, with no step
run. Such a run says nothing about the code, and somebody had to notice and press "Re-run".
This does that, at most four times for a run (five attempts in all), and never for a run in
which a step ran and failed or was cancelled: that is a result, and it stands.

    python3 rerun_unstarted.py <run id> [attempt]             decide, and ask GitHub to run it again
    python3 rerun_unstarted.py --dry-run <run id> [attempt]   only say what would be done

Without an attempt it is the run's latest. An attempt that isn't the latest is only ever
looked at: what came after it has already been decided.

It asks GitHub through `gh` (GH_TOKEN and GH_REPO, or --repo owner/name), and needs to read
the run's jobs and their notes and to write to Actions. It runs none of the repository's code.
"""
import json
import subprocess
import sys

MOST_ATTEMPTS = 5
# What GitHub notes on a job it gave up finding a runner for.
NO_RUNNER = "was not acquired by runner"
# A step that ran ends one of these ways; one that never began has no conclusion or was skipped.
RAN = {"success", "failure", "cancelled", "timed_out", "neutral", "action_required"}


def never_started(job):
    """True for a job that was cancelled before any of its steps began."""
    if job.get("conclusion") != "cancelled":
        return False
    return not any(step.get("conclusion") in RAN or step.get("status") == "in_progress"
                   for step in job.get("steps") or [])


def decide(attempt, jobs, notes, newer):
    """Whether to run it again, and why, in a line.

    `jobs` are the attempt's jobs as GitHub lists them, `notes` each job id's annotation
    messages, `newer` whether a later run exists for the same branch and event.
    """
    if attempt >= MOST_ATTEMPTS:
        return False, f"attempt {attempt} of {MOST_ATTEMPTS}: no more automatic runs"
    without_runner = []
    for job in jobs:
        name, conclusion = job.get("name", "?"), job.get("conclusion")
        if conclusion in ("failure", "timed_out"):
            return False, f'"{name}" ran and ended in {conclusion}: that is a result'
        if conclusion == "cancelled" and not never_started(job):
            return False, f'"{name}" was cancelled after it had started'
        if never_started(job) and any(NO_RUNNER in note.lower() for note in notes.get(job.get("id"), [])):
            without_runner.append(name)
    if not without_runner:
        return False, "no job was left without a runner"
    if newer:
        return False, "a newer run for the same branch has taken its place"
    listed = ", ".join(f'"{name}"' for name in without_runner)
    return True, f"no runner was found for {listed} (attempt {attempt} of {MOST_ATTEMPTS})"


def gh(repo, *arguments):
    out = subprocess.run(["gh", "api", *arguments], capture_output=True, text=True,
                         env=None if repo is None else {**__import__("os").environ, "GH_REPO": repo})
    if out.returncode != 0:
        raise RuntimeError(out.stderr.strip() or "gh failed")
    return json.loads(out.stdout) if out.stdout.strip() else None


def main(arguments):
    dry = "--dry-run" in arguments
    repo = None
    if "--repo" in arguments:
        repo = arguments[arguments.index("--repo") + 1]
        arguments = [a for a in arguments if a not in ("--repo", repo)]
    ids = [a for a in arguments if a.isdigit()]
    if len(ids) not in (1, 2):
        print(__doc__)
        return 2
    base = "repos/{owner}/{repo}" if repo is None else f"repos/{repo}"
    try:
        run = gh(repo, f"{base}/actions/runs/{ids[0]}")
        attempt = int(ids[1]) if len(ids) == 2 else run["run_attempt"]
        if attempt != run["run_attempt"]:
            dry = True
        jobs = gh(repo, f"{base}/actions/runs/{ids[0]}/attempts/{attempt}/jobs?per_page=100")["jobs"]
        notes = {}
        for job in jobs:
            if never_started(job):
                found = gh(repo, f"{base}/check-runs/{job['id']}/annotations") or []
                notes[job["id"]] = [note.get("message") or "" for note in found]
        later = gh(repo, "-X", "GET", f"{base}/actions/workflows/{run['workflow_id']}/runs",
                   "-f", f"branch={run['head_branch']}", "-f", f"event={run['event']}", "-f", "per_page=30")
        newer = any(other["run_number"] > run["run_number"] for other in later["workflow_runs"])
        again, why = decide(attempt, jobs, notes, newer)
        print(f"Run {run['run_number']} ({run['head_branch']}), attempt {attempt}: "
              f"{'run again' if again else 'left as it is'}. {why[0].upper()}{why[1:]}.")
        if again and not dry:
            gh(repo, "-X", "POST", f"{base}/actions/runs/{ids[0]}/rerun-failed-jobs")
            print("Asked GitHub to run the jobs that didn't succeed again.")
    except (RuntimeError, KeyError, ValueError) as problem:
        print(f"Couldn't decide: {problem}")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
