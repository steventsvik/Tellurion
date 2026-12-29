#!/usr/bin/env python3
"""A probe, never to be merged: a script test that fails, which must turn the run red."""
import unittest


class Probe(unittest.TestCase):
    def test_this_fails_on_purpose(self):
        self.assertEqual(1 + 1, 3)


if __name__ == "__main__":
    unittest.main()
