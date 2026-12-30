#!/usr/bin/env python3
"""Tests for ci_paths.py (run: python3 test_ci_paths.py)."""
import subprocess
import sys
import unittest
from pathlib import Path

from ci_paths import LISTED_AT_MOST, is_safe, needs_mac

HERE = Path(__file__).resolve().parent


class NeedsMac(unittest.TestCase):
    def test_the_changelog_alone_skips(self):
        self.assertFalse(needs_mac(["CHANGELOG.md"]))

    def test_documents_and_the_website_skip(self):
        self.assertFalse(needs_mac(["README.md", "CLAUDE.md", "docs/index.html", "docs/guide/sidebar.png"]))

    def test_one_other_file_among_documents_runs_everything(self):
        self.assertTrue(needs_mac(["CHANGELOG.md", "macos/Sources/App/AppDelegate.swift"]))

    def test_what_the_app_is_built_from_runs(self):
        for path in ["macos/Sources/App/AppDelegate.swift", "macos/Tests/Pages/SidebarPagesTests.swift",
                     "src/main.zig", "build.zig", "build.zig.zon", "pkg/freetype/build.zig", "include/ghostty.h",
                     "vendor/glad/src/gl.c", "macos/Ghostty.xcodeproj/project.pbxproj", "images/Tellurion.icon/icon.json",
                     "agent-hooks/claude-hook.sh", "po/de.po"]:
            self.assertTrue(needs_mac([path]), path)

    def test_scripts_and_the_workflows_run(self):
        for path in ["ci-checks.sh", "check.sh", "release.sh", "launch-test.sh", "ci_paths.py", "test_ci_paths.py",
                     "ratchets.py", "ratchets-baseline.json", ".github/workflows/ci.yml",
                     ".github/workflows/rerun-unstarted.yml", ".github/dependabot.yml", ".swiftlint.yml"]:
            self.assertTrue(needs_mac([path]), path)

    def test_markdown_anywhere_else_runs(self):
        # A Markdown file inside the app's folders can be something the app carries.
        for path in ["macos/STYLEGUIDE.md", "macos/Sources/Features/Setup/notes.md", "agent-hooks/README.md",
                     "src/README.md", ".github/pull_request_template.md"]:
            self.assertTrue(needs_mac([path]), path)

    def test_what_is_not_clearly_a_document_runs(self):
        for path in ["LICENSE", "Makefile", "docs", "README.md.sh", "notes.MD", "docs/../macos/a.swift",
                     "./CHANGELOG.md", "/CHANGELOG.md", "CHANGELOG.md ", "a\\b.md"]:
            self.assertTrue(needs_mac([path]), path)

    def test_a_rename_out_of_the_app_still_runs(self):
        # The list has both names of a renamed file.
        self.assertTrue(needs_mac(["NOTES.md", "macos/Sources/App/Notes.swift"]))

    def test_no_files_runs(self):
        self.assertTrue(needs_mac([]))
        self.assertTrue(needs_mac(["", ""]))

    def test_a_list_that_may_be_cut_short_runs(self):
        self.assertFalse(needs_mac(["CHANGELOG.md"] * (LISTED_AT_MOST - 1)))
        self.assertTrue(needs_mac(["CHANGELOG.md"] * LISTED_AT_MOST))

    def test_safe_is_only_those_two_places(self):
        self.assertTrue(is_safe("SECURITY.md"))
        self.assertTrue(is_safe("docs/assets/app.css"))
        self.assertFalse(is_safe("docs"))
        self.assertFalse(is_safe("documents/a.md"))


class NothingBuiltFromWhatSkips(unittest.TestCase):
    """The rule holds only while the app is built from none of the skipped files. If the Xcode
    project or the core's build files come to name one, this fails and the rule is looked at."""

    def built_from(self):
        files = [HERE / "macos/Ghostty.xcodeproj/project.pbxproj", HERE / "build.zig"]
        files += sorted((HERE / "src/build").glob("*.zig"))
        return [(file, file.read_text(errors="replace")) for file in files if file.exists()]

    def test_the_project_and_build_files_name_nothing_under_docs(self):
        for file, text in self.built_from():
            for line in text.splitlines():
                self.assertNotRegex(line, r'(^|["\s=(/])docs/', f"{file.name} names docs/")

    def test_they_name_no_markdown_file_at_the_top(self):
        names = sorted(path.name for path in HERE.glob("*.md"))
        self.assertIn("CHANGELOG.md", names)
        for file, text in self.built_from():
            for name in names:
                self.assertNotIn(name, text, f"{file.name} names {name}")


class CommandLine(unittest.TestCase):
    def say(self, text):
        return subprocess.run([sys.executable, str(HERE / "ci_paths.py")], input=text,
                              capture_output=True, text=True, check=True).stdout

    def test_it_prints_one_word(self):
        self.assertEqual(self.say("CHANGELOG.md\ndocs/index.html\n"), "false\n")
        self.assertEqual(self.say("CHANGELOG.md\nmacos/Sources/App/AppDelegate.swift\n"), "true\n")
        self.assertEqual(self.say(""), "true\n")


class Probe(unittest.TestCase):
    def test_the_probe_fails_on_purpose(self):
        self.fail("A probe: this script test fails on purpose.")


if __name__ == "__main__":
    unittest.main()
