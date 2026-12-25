#!/usr/bin/env python3
"""The proof tools' MCP server: what it says over stdio, with a stand-in for the engine so
nothing is downloaded."""
import json
import os
import re
import sqlite3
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

    def test_connect_uses_the_agents_own_cli_and_only_when_needed(self):
        tools = self.home / "tools"
        tools.mkdir()
        fake = tools / "claude"
        # A stand-in `claude` that records what it was asked and writes the config a real one would.
        fake.write_text("#!/bin/sh\necho \"$@\" >> \"$HOME/asked\"\n"
                        "[ \"$2\" = add ] && echo '{\"mcpServers\": {\"tellurion-proofs\": {}}}' > \"$HOME/.claude.json\"\n"
                        "[ \"$2\" = remove ] && echo '{}' > \"$HOME/.claude.json\"\nexit 0\n")
        fake.chmod(0o755)
        path = str(tools) + ":/usr/bin:/bin"
        self.assertFalse(json.loads(self.run_script("doctor", path=path).stdout)["connected"]["claude"])
        for _ in range(2):
            self.assertEqual(self.run_script("connect", "claude", path=path).returncode, 0)
        self.assertTrue(json.loads(self.run_script("doctor", path=path).stdout)["connected"]["claude"])
        self.assertEqual(self.run_script("disconnect", "claude", path=path).returncode, 0)
        asked = (self.home / "asked").read_text().splitlines()
        self.assertEqual(asked, ["mcp add --scope user tellurion-proofs -- " + str(SCRIPT),
                                 "mcp remove --scope user tellurion-proofs"])
        missing = self.run_script("connect", "codex", path=path)
        self.assertEqual(missing.returncode, 1)
        self.assertIn("codex isn't installed", missing.stderr)

    def test_ledger_lists_projects_with_their_lemma_tree_and_last_verification(self):
        self.assertEqual(json.loads(self.run_script("ledger").stdout), {"projects": []})
        self.proofs.mkdir(parents=True)
        db = sqlite3.connect(self.proofs / "data.db")
        db.executescript("""
            CREATE TABLE projects (id TEXT, title TEXT, description TEXT, workspace_path TEXT, challenge_sha256 TEXT,
                                   theorem_names_json TEXT, status TEXT, created_at REAL, updated_at REAL);
            CREATE TABLE lemmas (id TEXT, project_id TEXT, name TEXT, module_path TEXT, statement TEXT, is_root INTEGER,
                                 status TEXT, axioms_json TEXT, last_error TEXT, attempts_count INTEGER, created_at REAL);
            CREATE TABLE lemma_deps (parent_lemma_id TEXT, child_lemma_id TEXT);
            CREATE TABLE verifications (id INTEGER PRIMARY KEY, project_id TEXT, mode TEXT, status TEXT,
                                        kernels_json TEXT, started_at REAL, finished_at REAL);
            INSERT INTO projects VALUES ('p', 'Sum', '', '/w/p', 'abc', '["main"]', 'open', 1, 2);
            INSERT INTO lemmas VALUES ('p:main', 'p', 'main', 'src/Main.lean', 'theorem main', 1, 'open', '[]', '', 2, 1);
            INSERT INTO lemmas VALUES ('p:step', 'p', 'step', 'src/Step.lean', 'lemma step', 0, 'proved',
                                       '["propext"]', '', 1, 2);
            INSERT INTO lemma_deps VALUES ('p:main', 'p:step');
            INSERT INTO verifications VALUES (1, 'p', 'plain', 'rejected', '[]', 1, 2);
            INSERT INTO verifications VALUES (2, 'p', 'plain', 'accepted', '["nanoda"]', 3, 4);
        """)
        db.commit()
        db.close()
        project = json.loads(self.run_script("ledger").stdout)["projects"][0]
        self.assertEqual((project["id"], project["theorems"], project["workspace"]), ("p", ["main"], "/w/p"))
        self.assertEqual([(l["name"], l["root"], l["children"]) for l in project["lemmas"]],
                         [("main", True, ["p:step"]), ("step", False, [])])
        self.assertEqual(project["lemmas"][1]["axioms"], ["propext"])
        self.assertEqual((project["verification"]["status"], project["verification"]["kernels"]), ("accepted", ["nanoda"]))
        self.assertIsNone(project["gate"])

    def test_gate_refuses_a_challenge_that_is_no_longer_the_locked_one(self):
        workspace = self.home / "w"
        (workspace / "src").mkdir(parents=True)
        (workspace / "Challenge.lean").write_text("theorem main : 1 = 1 := by sorry\n")
        (workspace / "src" / "Main.lean").write_text("theorem main : 1 = 1 := rfl\n")
        self.proofs.mkdir(parents=True)
        db = sqlite3.connect(self.proofs / "data.db")
        db.executescript("""
            CREATE TABLE projects (id TEXT, title TEXT, description TEXT, workspace_path TEXT, challenge_sha256 TEXT,
                                   theorem_names_json TEXT, status TEXT, created_at REAL, updated_at REAL);
            CREATE TABLE lemmas (id TEXT, project_id TEXT, name TEXT, module_path TEXT, statement TEXT, is_root INTEGER,
                                 status TEXT, axioms_json TEXT, last_error TEXT, attempts_count INTEGER, created_at REAL);
            CREATE TABLE lemma_deps (parent_lemma_id TEXT, child_lemma_id TEXT);
            CREATE TABLE verifications (id INTEGER PRIMARY KEY, project_id TEXT, mode TEXT, status TEXT,
                                        kernels_json TEXT, started_at REAL, finished_at REAL);
        """)
        db.execute("INSERT INTO projects VALUES ('p', 'P', '', ?, 'not-the-hash', '[\"main\"]', 'proved', 1, 2)",
                   (str(workspace),))
        db.commit()
        db.close()
        verdict = json.loads(self.run_script("gate", "p").stdout)
        self.assertFalse(verdict["ok"])
        self.assertIn("not the statement that was locked", verdict["problems"][0])
        saved = json.loads(self.run_script("ledger").stdout)["projects"][0]["gate"]
        self.assertEqual((saved["ok"], saved["current"]), (False, False))
        self.assertEqual(self.run_script("gate", "missing").returncode, 1)


if __name__ == "__main__":
    unittest.main()
