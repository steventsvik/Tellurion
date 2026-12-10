#!/usr/bin/env python3
"""The proof tools' MCP server: what it says over stdio, with a stand-in for the engine so
nothing is downloaded."""
import json
import os
import re
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

HERE = Path(__file__).resolve().parent
SCRIPT = HERE / "proofs-mcp.py"
# The pinned commit, read from the script so a new pin needs no change here.
COMMIT = re.search(r'^ENGINE_COMMIT = "([0-9a-f]{40})"$', SCRIPT.read_text(), re.M).group(1)

ENGINE = '''
import json, os

def _status(args, **kwargs):
    print("noise the protocol must not see")
    return json.dumps({"db": os.environ["PROOF_FINDER_DB_PATH"], "echo": args})

def _fail(args, **kwargs):
    return json.dumps({"error": "no Mathlib"})

def _crash(args, **kwargs):
    raise ValueError("boom")

TOOL_SPECS = [
    ("proof_status", {"name": "proof_status", "description": "Status.",
                      "parameters": {"type": "object", "properties": {"id": {"type": "string"}}}}, _status),
    ("lean_check", {"name": "lean_check", "description": "Check."}, _fail),
    ("crash", {"name": "crash", "description": "Crash."}, _crash),
]
'''


class Server(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.home = Path(temporary.name).resolve()
        self.proofs = self.home / ".ghostty-extreme" / "proofs"

    def install_engine(self):
        folder = self.proofs / "engine" / COMMIT
        folder.mkdir(parents=True)
        (folder / "pf_tools.py").write_text(ENGINE)

    def run_script(self, *args, lines=(), path=None):
        env = {"TELLURION_TEST_HOME": str(self.home), "HOME": str(self.home),
               "PATH": path if path is not None else os.environ.get("PATH", "")}
        done = subprocess.run([sys.executable, str(SCRIPT), *args], capture_output=True, text=True, env=env,
                              input="".join(json.dumps(line) + "\n" for line in lines), timeout=60)
        return done

    def talk(self, *messages, path=None):
        done = self.run_script(lines=messages, path=path)
        self.assertEqual(done.returncode, 0, done.stderr)
        return {reply["id"]: reply for reply in map(json.loads, done.stdout.splitlines())}

    @staticmethod
    def request(ident, method, **params):
        return {"jsonrpc": "2.0", "id": ident, "method": method, "params": params}

    def test_lists_the_engines_tools_as_mcp_tools(self):
        self.install_engine()
        replies = self.talk(self.request(1, "initialize", protocolVersion="2025-06-18"),
                            {"jsonrpc": "2.0", "method": "notifications/initialized"},
                            self.request(2, "tools/list"))
        self.assertEqual(len(replies), 2)
        self.assertEqual(replies[1]["result"]["protocolVersion"], "2025-06-18")
        tools = replies[2]["result"]["tools"]
        self.assertEqual([tool["name"] for tool in tools], ["proof_status", "lean_check", "crash"])
        self.assertIn("id", tools[0]["inputSchema"]["properties"])
        self.assertEqual(tools[1]["inputSchema"]["type"], "object")

    def test_a_call_reaches_the_engine_and_keeps_its_ledger_in_tellurions_folder(self):
        self.install_engine()
        reply = self.talk(self.request(1, "tools/call", name="proof_status", arguments={"id": "x"}))[1]["result"]
        self.assertFalse(reply["isError"])
        said = json.loads(reply["content"][0]["text"])
        self.assertEqual(said, {"db": str(self.proofs / "data.db"), "echo": {"id": "x"}})

    def test_an_engine_error_and_a_crash_are_both_errors_the_agent_can_read(self):
        self.install_engine()
        replies = self.talk(self.request(1, "tools/call", name="lean_check"),
                            self.request(2, "tools/call", name="crash"),
                            self.request(3, "tools/call", name="missing"),
                            self.request(4, "ping"))
        self.assertTrue(replies[1]["result"]["isError"])
        self.assertIn("no Mathlib", replies[1]["result"]["content"][0]["text"])
        self.assertIn("ValueError: boom", replies[2]["result"]["content"][0]["text"])
        self.assertTrue(replies[3]["result"]["isError"])
        self.assertEqual(replies[4]["result"], {})

    def test_without_the_engine_it_stays_up_and_says_why(self):
        # No git on the path, so the engine can't be fetched.
        replies = self.talk(self.request(1, "initialize"), self.request(2, "tools/list"),
                            self.request(3, "tools/call", name="proof_status"), path="/nonexistent")
        self.assertIn("aren't set up", replies[1]["result"]["instructions"])
        self.assertEqual(replies[2]["result"]["tools"], [])
        self.assertTrue(replies[3]["result"]["isError"])
        self.assertFalse((self.proofs / "engine" / COMMIT).exists())

    def test_doctor_reports_the_engine(self):
        self.install_engine()
        report = json.loads(self.run_script("doctor").stdout)
        self.assertTrue(report["engine"])
        self.assertEqual(report["tool_count"], 3)
        self.assertFalse(report["mathlib"])


if __name__ == "__main__":
    unittest.main()
