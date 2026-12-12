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

    def test_what_is_said_in_comments_and_strings_is_not_a_case(self):
        for text in ("let a = 1 // no repeatForever here\n",
                     "/* never repeatForever\n   /* nor TimelineView(.animation) */ still a comment: repeatForever */\n",
                     'let hint = "avoid repeatForever, and TimelineView(.animation)"\n',
                     'let hint = """\n  repeatForever\n  """\n',
                     'let hint = #"a "quoted" repeatForever"#\n',
                     'let hint = "an escaped \\" then repeatForever"\n'):
            self.write("A.swift", text)
            self.assertEqual(self.run_main()[0], 0, text)

    def test_code_beside_a_comment_or_a_string_is_still_a_case(self):
        for text in ('let u = "http://x"; a.repeatForever()\n',
                     "/* a note */ a.repeatForever() // why\n",
                     'let s = "one"; let t = "two"; a.repeatForever()\n',
                     'let s = """\n  text\n  """\na.repeatForever()\n',
                     "TimelineView\n    (.animation) { _ in }\n"):
            self.write("A.swift", text)
            self.assertEqual(self.run_main()[0], 1, text)

    def test_lines_are_counted_whether_or_not_the_last_one_ends(self):
        self.write("A.swift", "\n".join(["let a = 1"] * (ratchets.LINE_LIMIT + 1)))
        self.assertEqual(self.run_main()[0], 1)
        self.write("A.swift", "\n".join(["let a = 1"] * ratchets.LINE_LIMIT))
        self.assertEqual(self.run_main()[0], 0)

    def test_a_broken_baseline_is_said_plainly(self):
        self.write("A.swift", "struct A {}\n")
        for text in ("{not json", '["a list"]', '{"repeat-forever": ["a"]}', '{"repeat-forever": {"a.swift": "many"}}',
                     '{"repeat-forever": {"a.swift": 0}}', '{"repeat-forever": {"a.swift": true}}'):
            with open(os.path.join(self.root, ratchets.BASELINE), "w") as out:
                out.write(text)
            status, said = self.run_main()
            self.assertEqual(status, 2, text)
            self.assertIn(ratchets.BASELINE, said)

    def test_nothing_to_read_is_a_failure_not_a_pass(self):
        status, said = self.run_main()
        self.assertEqual(status, 2)
        self.assertIn("No Swift files", said)
        os.symlink("/nonexistent", os.path.join(self.root, ratchets.SOURCES, "Features", "Dead.swift"))
        self.assertEqual(self.run_main()[0], 2)
        self.write("A.swift", "struct A {}\n")
        self.assertEqual(self.run_main()[0], 0)

    def test_an_unknown_option_is_refused(self):
        self.write("A.swift", "struct A {}\n")
        status, said = self.run_main("--frobnicate")
        self.assertEqual(status, 2)
        self.assertIn("--update", said)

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
        self.write("A.swift", "a.shadowOpacity = 0.4\na.shadowPath = path\nb.shadowOpacity = 0.4\n")
        status, said = self.run_main()
        self.assertEqual(status, 1, "one path doesn't cover a second shadow")
        self.assertIn("has 1", said)
        self.write("A.swift", "if a.shadowOpacity == 0.4 { a.shadowRadius = 2 }\n")
        self.assertEqual(self.run_main()[0], 0, "reading the opacity isn't setting it")

    def test_a_pattern_must_end_strictly(self):
        self.write("A.swift", 'id.range(of: #"^tc-[0-9]+$"#, options: .regularExpression) != nil\n')
        status, said = self.run_main()
        self.assertEqual(status, 1)
        self.assertIn("pattern-ends-loosely", said)
        self.write("A.swift", 'id.range(of: "^[a-z]+$", options: .regularExpression) != nil\n')
        self.assertEqual(self.run_main()[0], 1)
        self.write("A.swift", 'id.range(of: #"^tc-[0-9]+\\z"#, options: .regularExpression) != nil\nlet price = "$"\n')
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
