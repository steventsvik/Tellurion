#!/usr/bin/env python3
"""Says whether a pull request needs CI's macOS jobs, from the files it changed.

    gh api ... pulls/<n>/files | python3 ci_paths.py      prints "true" or "false"

"false" only when every changed file is one the app is not built from and no test reads:
a Markdown file at the top of the repository (the changelog, the README, CLAUDE.md and the
like) or something under docs/ (the website). Anything else says "true", and so does
whatever this can't be sure of: no files at all, a list as long as GitHub will give (it may
be cut short), an odd path. The rules are test_ci_paths.py's.
"""
import sys

# GitHub lists at most this many of a pull request's files; at that many, some may be missing.
LISTED_AT_MOST = 3000


def is_safe(path):
    """A file whose change the macOS jobs could not notice."""
    if not path or path != path.strip() or path.startswith("/") or "\\" in path:
        return False
    parts = path.split("/")
    if any(part in ("", ".", "..") for part in parts):
        return False
    if len(parts) == 1:
        return path.endswith(".md")
    return parts[0] == "docs"


def needs_mac(paths):
    paths = [path for path in paths if path != ""]
    if not paths or len(paths) >= LISTED_AT_MOST:
        return True
    return not all(is_safe(path) for path in paths)


def main():
    print("true" if needs_mac(sys.stdin.read().split("\n")) else "false")


if __name__ == "__main__":
    main()
