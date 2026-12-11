#!/usr/bin/env python3
"""Ratchets: rules the code already breaks in places, kept from getting worse.

Each rule counts something we don't want more of, per Swift file under macos/Sources. The
counts as they stand are in ratchets-baseline.json. A check fails when a file has more than
its baseline (a file not listed has a baseline of none), and also when it has fewer: then
the baseline is out of date, and `--update` lowers it. The baseline only goes down that way.
To let a new case in on purpose, `--accept <rule> <file>` records it; say why in the commit.

    python3 ratchets.py                  check (CI runs this)
    python3 ratchets.py --update         lower the baseline to what the code has now
    python3 ratchets.py --accept RULE FILE
    python3 ratchets.py --list           the rules and how many cases each has left
"""
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
SOURCES = "macos/Sources"
BASELINE = "ratchets-baseline.json"
LINE_LIMIT = 800

COMMENT = re.compile(r"^\s*//")


def code_lines(text):
    return [line for line in text.splitlines() if not COMMENT.match(line)]


def count(pattern):
    found = re.compile(pattern)
    return lambda text: sum(len(found.findall(line)) for line in code_lines(text))


def shadow_without_path(text):
    lines = code_lines(text)
    sets = any(re.search(r"\bshadow(Opacity|Radius)\s*=", line) for line in lines)
    return 1 if sets and not any("shadowPath" in line for line in lines) else 0


def too_long(text):
    return 1 if text.count("\n") > LINE_LIMIT else 0


# name: (what to do instead, how many cases a file's text has)
RULES = {
    "repeat-forever": (
        "A SwiftUI repeatForever animation re-lays out its window every frame. Use Core Animation "
        "(TellurionMotion.swift, TellurionFilm.swift), capped at Motion.chromeRate.",
        count(r"\brepeatForever\b")),
    "timeline-view": (
        "A TimelineView redraws on a clock. Use Core Animation for endless motion; if a timeline "
        "is really needed, gate it on @Environment(\\.tellurionMotion) and accept it here.",
        count(r"\bTimelineView\s*[(<{]")),
    "shadow-without-path": (
        "A layer shadow without a shadowPath is redrawn from the layer's contents. Give it one.",
        shadow_without_path),
    "file-length": (
        "A Swift file over %d lines. Split it by what its parts are for." % LINE_LIMIT,
        too_long),
}


def scan(root):
    """{rule: {file: cases}} for every Swift file under the sources."""
    found = {rule: {} for rule in RULES}
    top = os.path.join(root, SOURCES)
    for folder, _, names in os.walk(top):
        for name in names:
            if not name.endswith(".swift"):
                continue
            path = os.path.join(folder, name)
            with open(path, encoding="utf-8", errors="replace") as source:
                text = source.read()
            relative = os.path.relpath(path, root)
            for rule, (_, cases) in RULES.items():
                n = cases(text)
                if n:
                    found[rule][relative] = n
    return found


def load(root):
    path = os.path.join(root, BASELINE)
    if not os.path.exists(path):
        return {rule: {} for rule in RULES}
    with open(path) as source:
        saved = json.load(source)
    return {rule: dict(saved.get(rule, {})) for rule in RULES}


def save(root, baseline):
    with open(os.path.join(root, BASELINE), "w") as out:
        json.dump({rule: dict(sorted(baseline[rule].items())) for rule in RULES}, out, indent=2)
        out.write("\n")


def check(found, baseline):
    """(worse, stale): lines to print for cases over the baseline, and under it."""
    worse, stale = [], []
    for rule in RULES:
        for path in sorted(set(found[rule]) | set(baseline[rule])):
            now, allowed = found[rule].get(path, 0), baseline[rule].get(path, 0)
            if now > allowed:
                worse.append("%s: %s has %d (the baseline allows %d)" % (rule, path, now, allowed))
            elif now < allowed:
                stale.append("%s: %s has %d now (the baseline says %d)" % (rule, path, now, allowed))
    return worse, stale


def lowered(found, baseline):
    """The baseline with every count taken down to what the code has; nothing is raised or added."""
    return {rule: {path: min(allowed, found[rule][path]) for path, allowed in baseline[rule].items() if path in found[rule]}
            for rule in RULES}


def main(arguments, root=HERE):
    found, baseline = scan(root), load(root)
    if arguments[:1] == ["--list"]:
        for rule, (advice, _) in RULES.items():
            print("%-20s %3d cases in %2d files  %s" % (rule, sum(found[rule].values()), len(found[rule]), advice))
        return 0
    if arguments[:1] == ["--update"]:
        save(root, lowered(found, baseline))
        worse, _ = check(found, load(root))
        for line in worse:
            print("still over: " + line)
        return 1 if worse else 0
    if arguments[:1] == ["--accept"]:
        if len(arguments) != 3 or arguments[1] not in RULES:
            print("Usage: ratchets.py --accept <%s> <file>" % "|".join(RULES))
            return 2
        rule, path = arguments[1], os.path.relpath(os.path.abspath(arguments[2]), root)
        if path not in found[rule]:
            print("%s has no %s case." % (path, rule))
            return 2
        baseline[rule][path] = found[rule][path]
        save(root, baseline)
        return 0
    worse, stale = check(found, baseline)
    for line in worse:
        print("WORSE  " + line)
    for rule in sorted({line.split(":")[0] for line in worse}):
        print("       " + RULES[rule][0])
    for line in stale:
        print("BETTER " + line)
    if stale:
        print("       Lower the baseline: python3 ratchets.py --update")
    return 1 if worse or stale else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
