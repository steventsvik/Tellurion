#!/usr/bin/env python3
"""Tests for ratchets.py (run: python3 test_ratchets.py)."""
import contextlib
import io
import json
import os
import tempfile
import unittest

import ratchets


class Ratchets(unittest.TestCase):
    def setUp(self):
        self.root = tempfile.mkdtemp()
        os.makedirs(os.path.join(self.root, ratchets.SOURCES, "Features"))

    def write(self, name, text):
        with open(os.path.join(self.root, ratchets.SOURCES, "Features", name), "w") as out:
            out.write(text)

    def run_main(self, *arguments):
        said = io.StringIO()
        with contextlib.redirect_stdout(said):
            status = ratchets.main(list(arguments), root=self.root)
        return status, said.getvalue()

    def baseline(self):
        with open(os.path.join(self.root, ratchets.BASELINE)) as source:
            return json.load(source)

    def test_clean_code_passes(self):
        self.write("A.swift", "struct A {}\n")
        self.assertEqual(self.run_main()[0], 0)

    def test_a_new_case_fails_and_says_what_to_do(self):
        self.write("A.swift", "withAnimation(.linear.repeatForever()) {}\n")
        status, said = self.run_main()
        self.assertEqual(status, 1)
        self.assertIn("repeat-forever: macos/Sources/Features/A.swift has 1", said)
        self.assertIn("Core Animation", said)

    def test_a_comment_is_not_a_case(self):
        self.write("A.swift", "// No repeatForever here, and no TimelineView(.animation).\n/// TimelineView { }\n")
        self.assertEqual(self.run_main()[0], 0)

    def test_an_accepted_case_passes_but_one_more_does_not(self):
        path = os.path.join(self.root, ratchets.SOURCES, "Features", "A.swift")
        self.write("A.swift", "TimelineView(.periodic(from: .now, by: 1)) { _ in }\n")
        self.assertEqual(self.run_main("--accept", "timeline-view", path)[0], 0)
        self.assertEqual(self.run_main()[0], 0)
        self.write("A.swift", "TimelineView(.animation) { _ in }\nTimelineView(.animation) { _ in }\n")
        self.assertEqual(self.run_main()[0], 1)

    def test_a_fixed_case_must_leave_the_baseline(self):
        path = os.path.join(self.root, ratchets.SOURCES, "Features", "A.swift")
        self.write("A.swift", "x.repeatForever()\ny.repeatForever()\n")
        self.run_main("--accept", "repeat-forever", path)
        self.write("A.swift", "x.repeatForever()\n")
        status, said = self.run_main()
        self.assertEqual(status, 1)
        self.assertIn("BETTER", said)
        self.assertEqual(self.run_main("--update")[0], 0)
        self.assertEqual(self.baseline()["repeat-forever"], {"macos/Sources/Features/A.swift": 1})
        self.write("A.swift", "struct A {}\n")
        self.run_main("--update")
        self.assertEqual(self.baseline()["repeat-forever"], {})
        self.assertEqual(self.run_main()[0], 0)

    def test_update_never_lets_a_new_case_in(self):
        self.write("A.swift", "x.repeatForever()\n")
        self.assertEqual(self.run_main("--update")[0], 1)
        self.assertEqual(self.baseline()["repeat-forever"], {})

    def test_a_shadow_needs_a_path(self):
        self.write("A.swift", "layer.shadowOpacity = 0.4\nlayer.shadowRadius = 8\n")
        self.assertEqual(self.run_main()[0], 1)
        self.write("A.swift", "layer.shadowOpacity = 0.4\nlayer.shadowPath = CGPath(rect: bounds, transform: nil)\n")
        self.assertEqual(self.run_main()[0], 0)

    def test_a_long_file_is_a_case(self):
        self.write("A.swift", "let a = 1\n" * (ratchets.LINE_LIMIT + 1))
        status, said = self.run_main()
        self.assertEqual(status, 1)
        self.assertIn("file-length", said)
        self.write("A.swift", "let a = 1\n" * ratchets.LINE_LIMIT)
        self.assertEqual(self.run_main()[0], 0)


if __name__ == "__main__":
    unittest.main()
