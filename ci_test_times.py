#!/usr/bin/env python3
"""Says where a run of the unit tests spent its time: each suite, each test, and the rest.

CI shows only the last lines of the tests' log, so which suite or test is slow, and how much
of the step is not tests at all, could not be read from a run. This reads the result bundle
xcodebuild wrote (every test with its suite and its seconds) and the log (when xcodebuild
began and ended, when the app that hosts the tests was up, how long the tests say they ran).

    python3 ci_test_times.py --results <.xcresult> [--log <log>] [--out <folder>] [--top 20]

It prints a summary in Markdown: the parts of the step, the slowest suites, the slowest
tests. With --out it also writes summary.md, suites.tsv and tests.tsv (every suite and every
test, slowest first) into that folder.

It only reports. It runs no test and changes no result, and whatever it can't read it says
and leaves out: it ends with 0 unless its arguments are wrong.
"""
import argparse
import json
import os
import re
import subprocess
import sys
import time


def test_cases(nodes, found=None):
    """Every test in xcresulttool's tree, as (suite, test, seconds, result)."""
    found = [] if found is None else found
    for node in nodes or []:
        if node.get("nodeType") == "Test Case":
            name = node.get("name") or "?"
            identifier = node.get("nodeIdentifier") or name
            suite = identifier[:-len(name)].rstrip("/") if identifier.endswith(name) else identifier.rpartition("/")[0]
            seconds = node.get("durationInSeconds")
            if not isinstance(seconds, (int, float)):
                seconds = 0.0
            found.append((suite or "(no suite)", name, float(seconds), node.get("result") or "?"))
        else:
            test_cases(node.get("children"), found)
    return found


def by_suite(tests):
    """(suite, seconds, how many tests), slowest first."""
    totals = {}
    for suite, _, seconds, _ in tests:
        spent, count = totals.get(suite, (0.0, 0))
        totals[suite] = (spent + seconds, count + 1)
    return sorted(((suite, spent, count) for suite, (spent, count) in totals.items()),
                  key=lambda row: (-row[1], row[0]))


def from_log(text):
    """What the log says: when the test host was up, and how long the tests say they ran.

    XCTest's first line has a date in the machine's own time; Swift Testing's last line has
    the seconds of its whole run. Either is None when the log doesn't have it.
    """
    host_up = None
    began = re.search(r"^Test Suite '.*' started at (\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)\.(\d{3})", text, re.M)
    if began:
        host_up = time.mktime(time.strptime(began.group(1), "%Y-%m-%d %H:%M:%S")) + int(began.group(2)) / 1000
    ran = None
    runs = re.findall(r"Test run with \d+ tests? in \d+ suites? \w+ after ([\d.]+) seconds", text)
    if runs:
        ran = float(runs[-1])
    return host_up, ran


def parts(began, ended, run_began, host_up, ran):
    """The step in consecutive parts, as (what, seconds or None). None is "not known"."""
    def between(start, end):
        if start is None or end is None or end < start:
            return None
        return end - start
    run_ended = host_up + ran if host_up is not None and ran is not None else None
    return [
        ("xcodebuild starts and reads the project", between(began, run_began)),
        ("The app is started as the test host, and the tests are found", between(run_began, host_up)),
        ("The tests run", ran),
        ("The results are written and xcodebuild ends", between(run_ended, ended)),
        ("All of it, from xcodebuild's start to its end", between(began, ended)),
    ]


def seconds_text(seconds):
    return "not known" if seconds is None else f"{seconds:.1f}"


def summary(tests, step_parts, top):
    """The Markdown that goes on the run's page."""
    in_tests = sum(seconds for _, _, seconds, _ in tests)
    suites = by_suite(tests)
    lines = ["## Where the unit tests' time went", ""]
    lines += ["| Part of the step | Seconds |", "|---|---|"]
    lines += [f"| {what} | {seconds_text(seconds)} |" for what, seconds in step_parts]
    lines += [f"| Inside the tests themselves ({len(tests)} tests in {len(suites)} suites) | {in_tests:.1f} |", ""]
    lines += [f"### The {min(top, len(suites))} slowest suites", "", "| Seconds | Tests | Suite |", "|---|---|---|"]
    lines += [f"| {spent:.1f} | {count} | `{suite}` |" for suite, spent, count in suites[:top]]
    slowest = sorted(tests, key=lambda row: (-row[2], row[0], row[1]))
    lines += ["", f"### The {min(top, len(slowest))} slowest tests", "", "| Seconds | Test | Result |", "|---|---|---|"]
    lines += [f"| {seconds:.2f} | `{suite}/{name}` | {result} |" for suite, name, seconds, result in slowest[:top]]
    return "\n".join(lines) + "\n"


def write_tables(folder, tests, text):
    os.makedirs(folder, exist_ok=True)
    with open(os.path.join(folder, "summary.md"), "w", encoding="utf-8") as out:
        out.write(text)
    with open(os.path.join(folder, "suites.tsv"), "w", encoding="utf-8") as out:
        out.write("seconds\ttests\tsuite\n")
        for suite, spent, count in by_suite(tests):
            out.write(f"{spent:.3f}\t{count}\t{suite}\n")
    with open(os.path.join(folder, "tests.tsv"), "w", encoding="utf-8") as out:
        out.write("seconds\tresult\tsuite\ttest\n")
        for suite, name, seconds, result in sorted(tests, key=lambda row: (-row[2], row[0], row[1])):
            out.write(f"{seconds:.3f}\t{result}\t{suite}\t{name}\n")


def xcresult(what, bundle):
    """One of xcresulttool's reports on the bundle, as it parses."""
    answer = subprocess.run(["xcrun", "xcresulttool", "get", "test-results", what, "--path", bundle, "--compact"],
                            capture_output=True, text=True, timeout=300, check=True)
    return json.loads(answer.stdout)


def report(results, log, out, top):
    tests = test_cases(xcresult("tests", results).get("testNodes"))
    run_began = xcresult("summary", results).get("startTime")
    began = ended = host_up = ran = None
    if log and os.path.isfile(log):
        made = os.stat(log)
        # The log is made as xcodebuild starts and last written as it ends.
        began, ended = getattr(made, "st_birthtime", None), made.st_mtime
        with open(log, encoding="utf-8", errors="replace") as file:
            host_up, ran = from_log(file.read())
    text = summary(tests, parts(began, ended, run_began, host_up, ran), top)
    if out:
        write_tables(out, tests, text)
    return text


def main(arguments=None):
    parser = argparse.ArgumentParser(description="Where a run of the unit tests spent its time.")
    parser.add_argument("--results", required=True, help="the .xcresult bundle xcodebuild wrote")
    parser.add_argument("--log", help="xcodebuild's own output, as a file")
    parser.add_argument("--out", help="a folder for summary.md, suites.tsv and tests.tsv")
    parser.add_argument("--top", type=int, default=20, help="how many of the slowest to show")
    options = parser.parse_args(arguments)
    if not os.path.isdir(options.results):
        print(f"No result bundle at {options.results}: the tests did not get that far, so there are no times.")
        return 0
    try:
        print(report(options.results, options.log, options.out, max(options.top, 1)), end="")
    except Exception as problem:  # pylint: disable=broad-except
        # Reporting only: a bundle this can't read must not turn a run of passing tests red.
        print(f"The tests' times could not be read ({type(problem).__name__}: {problem}).")
    return 0


if __name__ == "__main__":
    sys.exit(main())
