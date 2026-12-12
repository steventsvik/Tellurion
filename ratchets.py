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

class Problem(Exception):
    """Something that stops the check, said in a line."""


def code(text):
    """The text without its comments and the insides of its string literals; line breaks stay.

    Swift's comments nest, and its strings come plain, in three quotes, and raw (#"..."#).
    What is inside an interpolation is left out with the rest of its string.
    """
    out, i, n = [], 0, len(text)
    while i < n:
        two = text[i:i + 2]
        if two == "//":
            while i < n and text[i] != "\n":
                i += 1
        elif two == "/*":
            depth, i = 1, i + 2
            while i < n and depth:
                if text[i:i + 2] == "/*":
                    depth, i = depth + 1, i + 2
                elif text[i:i + 2] == "*/":
                    depth, i = depth - 1, i + 2
                else:
                    if text[i] == "\n":
                        out.append("\n")
                    i += 1
        elif text[i] == '"' or (text[i] == "#" and re.match(r'#+"', text[i:i + 8])):
            hashes = len(text[i:]) - len(text[i:].lstrip("#"))
            i += hashes
            quote = '"""' if text[i:i + 3] == '"""' else '"'
            close = quote + "#" * hashes
            i += len(quote)
            out.append('""')
            while i < n and text[i:i + len(close)] != close:
                if text[i] == "\\" and not hashes:
                    i += 1
                elif text[i] == "\n":
                    if quote == '"':
                        break  # a plain string ends with its line, closed or not
                    out.append("\n")
                i += 1
            else:
                i += len(close)
        else:
            out.append(text[i])
            i += 1
    return "".join(out)


def count(pattern):
    found = re.compile(pattern)
    return lambda text: len(found.findall(code(text)))


def shadow_without_path(text):
    """How many more layers a file gives a shadow than it gives a shadow path."""
    text = code(text)
    return max(0, len(re.findall(r"\bshadowOpacity\s*=[^=]", text)) - len(re.findall(r"\bshadowPath\s*=[^=]", text)))


def loose_end(text):
    """Patterns for `range(of:options: .regularExpression)` that end in `$`. Counted in the
    text as written: the pattern is inside a string."""
    return len(re.findall(r'\$"#?, options: \.regularExpression', text))


def too_long(text):
    return 1 if len(text.splitlines()) > LINE_LIMIT else 0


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
        "A layer shadow without a shadowPath is redrawn from the layer's contents. Give each shadow one.",
        shadow_without_path),
    "pattern-ends-loosely": (
        "A pattern ending in $ lets a line break follow what it checks (an id read from JSON "
        "got one past). End it with \\z.",
        loose_end),
    "file-length": (
        "A Swift file over %d lines. Split it by what its parts are for." % LINE_LIMIT,
        too_long),
}


def scan(root):
    """{rule: {file: cases}} for every Swift file under the sources."""
    found = {rule: {} for rule in RULES}
    top = os.path.join(root, SOURCES)
    read = 0
    for folder, _, names in os.walk(top):
        for name in names:
            path = os.path.join(folder, name)
            if not name.endswith(".swift") or not os.path.isfile(path):
                continue
            with open(path, encoding="utf-8", errors="replace") as source:
                text = source.read()
            read += 1
            relative = os.path.relpath(path, root)
            for rule, (_, cases) in RULES.items():
                n = cases(text)
                if n:
                    found[rule][relative] = n
    if not read:
        raise Problem("No Swift files under %s. Run it from the repository." % top)
    return found


def load(root):
    path = os.path.join(root, BASELINE)
    if not os.path.exists(path):
        return {rule: {} for rule in RULES}
    try:
        with open(path) as source:
            saved = json.load(source)
        baseline = {rule: dict(saved.get(rule, {})) for rule in RULES}
    except (ValueError, AttributeError, TypeError):
        raise Problem("%s isn't the baseline it should be: an object of rules, each an object of file: count." % BASELINE)
    for rule in RULES:
        for path, allowed in baseline[rule].items():
            if type(allowed) is not int or allowed < 1:
                raise Problem("%s: the count for %s under %s must be a whole number above 0." % (BASELINE, path, rule))
    return baseline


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
    try:
        return run(arguments, root)
    except Problem as problem:
        print("ratchets: %s" % problem)
        return 2


def run(arguments, root):
    if arguments and arguments[0] not in ("--list", "--update", "--accept"):
        print(__doc__.strip().split("\n\n")[-1])
        return 2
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
