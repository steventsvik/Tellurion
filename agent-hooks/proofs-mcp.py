#!/usr/bin/env python3
"""Lean 4 proof tools for any agent, as a local MCP server.

    proofs-mcp.py              serve the tools over stdio (what an agent's MCP config runs)
    proofs-mcp.py fetch        download the pinned proof engine
    proofs-mcp.py doctor       say what's installed and what's missing, as JSON
    proofs-mcp.py mathlib      build the shared Mathlib workspace (a large download, once)
    proofs-mcp.py ledger       every proof project, its lemmas and its last verification, as JSON
    proofs-mcp.py connect claude|codex|hermes      give that agent the tools, through its own CLI
    proofs-mcp.py disconnect claude|codex|hermes   take them away again

The engine is the Lean core of Nous Research's proof-finder (MIT): a warm Lean language
server, per-project workspaces, Mathlib search and a SQLite ledger of lemmas, attempts and
verification runs. It is fetched at one exact commit, which git checks by content, and loaded
without Hermes: its campaign and paper modules, which need Hermes's kanban, are never imported.

Everything stays on this Mac, under ~/.ghostty-extreme/proofs:
    engine/<commit>/   the fetched engine
    data.db            the ledger (the Proofs panel reads it)
    workspaces/        one Lean project per proof, and the shared Mathlib base
"""
import contextlib
import importlib
import json
import os
from pathlib import Path
import shutil
import sqlite3
import subprocess
import sys
import types

ENGINE_URL = "https://github.com/NousResearch/proof-finder.git"
ENGINE_COMMIT = "fed1efe2537010f8a50c6b71565f850816c7f023"
PACKAGE = "tellurion_proof_engine"
PROTOCOL = "2024-11-05"
SERVER = "tellurion-proofs"
AGENTS = ("claude", "codex", "hermes")


def home() -> Path:
    return Path(os.environ.get("TELLURION_TEST_HOME") or Path.home())


def root() -> Path:
    return home() / ".ghostty-extreme" / "proofs"


def engine_dir() -> Path:
    return root() / "engine" / ENGINE_COMMIT


def engine_present() -> bool:
    return (engine_dir() / "pf_tools.py").is_file()


def fetch_engine() -> None:
    """Fetches the engine at its pinned commit. Raises with git's message when it can't."""
    if engine_present():
        return
    target = engine_dir()
    staging = target.with_name(target.name + ".part")
    shutil.rmtree(staging, ignore_errors=True)
    staging.mkdir(parents=True)

    def git(*args: str) -> None:
        done = subprocess.run(["git", "-C", str(staging), *args], capture_output=True, text=True, timeout=120)
        if done.returncode != 0:
            raise RuntimeError(done.stderr.strip() or "git " + args[0] + " failed")

    try:
        git("init", "-q")
        git("fetch", "-q", "--depth", "1", ENGINE_URL, ENGINE_COMMIT)
        git("-c", "advice.detachedHead=false", "checkout", "-q", "FETCH_HEAD")
        done = subprocess.run(["git", "-C", str(staging), "rev-parse", "HEAD"], capture_output=True, text=True)
        if done.stdout.strip() != ENGINE_COMMIT:
            raise RuntimeError("the fetched engine isn't the pinned commit")
        shutil.rmtree(staging / ".git")
        staging.rename(target)
    finally:
        shutil.rmtree(staging, ignore_errors=True)


def configure() -> None:
    """Points the engine at Tellurion's folder, unless the user set their own."""
    os.environ.setdefault("PROOF_FINDER_DB_PATH", str(root() / "data.db"))
    os.environ.setdefault("PROOF_FINDER_WORKSPACES_ROOT", str(root() / "workspaces"))


def engine(module: str):
    """A module of the engine, imported as part of a package rooted at its folder."""
    configure()
    if PACKAGE not in sys.modules:
        package = types.ModuleType(PACKAGE)
        package.__path__ = [str(engine_dir())]
        package.__package__ = PACKAGE
        sys.modules[PACKAGE] = package
    return importlib.import_module(PACKAGE + "." + module)


def tool_specs() -> list:
    return engine("pf_tools").TOOL_SPECS


def listed_tools() -> list:
    return [{"name": name, "description": schema.get("description", ""),
             "inputSchema": schema.get("parameters") or {"type": "object", "properties": {}}}
            for name, schema, _ in tool_specs()]


def call_tool(name: str, arguments: dict) -> dict:
    handler = next((h for n, _, h in tool_specs() if n == name), None)
    if handler is None:
        return {"content": [{"type": "text", "text": "No such tool: " + name}], "isError": True}
    try:
        # Anything the engine prints must not land in the protocol stream.
        with contextlib.redirect_stdout(sys.stderr):
            text = handler(arguments or {})
    except Exception as error:  # noqa: BLE001 - the agent gets the reason, the server stays up
        return {"content": [{"type": "text", "text": type(error).__name__ + ": " + str(error)}], "isError": True}
    failed = False
    try:
        parsed = json.loads(text)
        failed = isinstance(parsed, dict) and (parsed.get("ok") is False or "error" in parsed)
    except (TypeError, ValueError):
        pass
    return {"content": [{"type": "text", "text": text if isinstance(text, str) else json.dumps(text)}],
            "isError": failed}


def handle(message: dict, problem: str):
    """The reply to one JSON-RPC message, or None for a notification."""
    method, ident = message.get("method"), message.get("id")
    if ident is None:
        return None

    def result(value):
        return {"jsonrpc": "2.0", "id": ident, "result": value}

    def error(code, text):
        return {"jsonrpc": "2.0", "id": ident, "error": {"code": code, "message": text}}

    if method == "initialize":
        asked = (message.get("params") or {}).get("protocolVersion")
        reply = {"protocolVersion": asked if isinstance(asked, str) else PROTOCOL,
                 "capabilities": {"tools": {}},
                 "serverInfo": {"name": SERVER, "version": ENGINE_COMMIT[:7]}}
        if problem:
            reply["instructions"] = "The proof tools aren't set up: " + problem
        return result(reply)
    if method == "ping":
        return result({})
    if method == "tools/list":
        return result({"tools": [] if problem else listed_tools()})
    if method == "tools/call":
        if problem:
            return result({"content": [{"type": "text", "text": "The proof tools aren't set up: " + problem}],
                           "isError": True})
        params = message.get("params") or {}
        return result(call_tool(str(params.get("name") or ""), params.get("arguments") or {}))
    return error(-32601, "Method not found: " + str(method))


def serve() -> int:
    problem = ""
    try:
        fetch_engine()
        tool_specs()
    except Exception as error:  # noqa: BLE001 - reported to the agent instead of dying silently
        problem = str(error) or type(error).__name__
        print("tellurion-proofs: " + problem, file=sys.stderr)
    out = sys.stdout
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            message = json.loads(line)
        except ValueError:
            reply = {"jsonrpc": "2.0", "id": None, "error": {"code": -32700, "message": "Parse error"}}
        else:
            reply = handle(message, problem) if isinstance(message, dict) else None
        if reply is not None:
            out.write(json.dumps(reply) + "\n")
            out.flush()
    return 0


def server_command() -> str:
    """What an agent runs: the copy Tellurion installed, or this file when there isn't one."""
    installed = home() / ".ghostty-extreme" / "agent-hooks" / "proofs-mcp.py"
    return str(installed if installed.is_file() else Path(__file__).resolve())


def connected(agent: str) -> bool:
    """Whether the agent's own config lists the server. Only reads."""
    try:
        if agent == "claude":
            config = json.loads((home() / ".claude.json").read_text())
            return SERVER in (config.get("mcpServers") or {})
        if agent == "codex":
            text = (home() / ".codex" / "config.toml").read_text()
            return any(line.strip() in ("[mcp_servers." + SERVER + "]", '[mcp_servers."' + SERVER + '"]')
                       for line in text.splitlines())
        if agent == "hermes":
            text = (home() / ".hermes" / "config.yaml").read_text()
            return any(line.strip() == SERVER + ":" for line in text.splitlines())
    except (OSError, ValueError):
        pass
    return False


def agent_cli(agent: str, connect: bool) -> list:
    if agent == "claude":
        return (["claude", "mcp", "add", "--scope", "user", SERVER, "--", server_command()] if connect
                else ["claude", "mcp", "remove", "--scope", "user", SERVER])
    if agent == "codex":
        return (["codex", "mcp", "add", SERVER, "--", server_command()] if connect
                else ["codex", "mcp", "remove", SERVER])
    if agent == "hermes":
        return (["hermes", "mcp", "add", SERVER, "--command", server_command()] if connect
                else ["hermes", "mcp", "remove", SERVER])
    raise RuntimeError("Unknown agent: " + agent + " (expected " + ", ".join(AGENTS) + ")")


def set_connected(agent: str, connect: bool) -> None:
    """Adds or removes the server with the agent's own command, so its config stays its own."""
    command = agent_cli(agent, connect)
    if connected(agent) == connect:
        return
    if shutil.which(command[0]) is None:
        raise RuntimeError(command[0] + " isn't installed")
    done = subprocess.run(command, capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=120)
    if done.returncode != 0:
        raise RuntimeError((done.stderr.strip() or done.stdout.strip() or " ".join(command[:3]) + " failed")[-600:])


def ledger() -> dict:
    """What the Proofs panel shows. Reads the database directly and never changes it."""
    configure()
    path = Path(os.environ["PROOF_FINDER_DB_PATH"]).expanduser()
    if not path.is_file():
        return {"projects": []}
    db = sqlite3.connect("file:" + str(path) + "?mode=ro", uri=True, timeout=5)
    db.row_factory = sqlite3.Row

    def listed(text) -> list:
        try:
            value = json.loads(text or "[]")
        except ValueError:
            return []
        return value if isinstance(value, list) else []

    try:
        projects = []
        for project in db.execute("SELECT * FROM projects ORDER BY updated_at DESC"):
            children = {}
            for row in db.execute(
                    "SELECT d.parent_lemma_id AS parent, d.child_lemma_id AS child FROM lemma_deps d "
                    "JOIN lemmas l ON l.id = d.parent_lemma_id WHERE l.project_id = ?", (project["id"],)):
                children.setdefault(row["parent"], []).append(row["child"])
            lemmas = [{"id": row["id"], "name": row["name"], "status": row["status"], "root": bool(row["is_root"]),
                       "module": row["module_path"], "statement": row["statement"],
                       "axioms": listed(row["axioms_json"]), "attempts": row["attempts_count"],
                       "error": row["last_error"], "children": children.get(row["id"], [])}
                      for row in db.execute(
                          "SELECT * FROM lemmas WHERE project_id = ? ORDER BY is_root DESC, created_at", (project["id"],))]
            check = db.execute("SELECT * FROM verifications WHERE project_id = ? ORDER BY id DESC LIMIT 1",
                               (project["id"],)).fetchone()
            projects.append({
                "id": project["id"], "title": project["title"], "description": project["description"],
                "status": project["status"], "workspace": project["workspace_path"],
                "challenge": project["challenge_sha256"], "theorems": listed(project["theorem_names_json"]),
                "updated": project["updated_at"], "lemmas": lemmas,
                "verification": None if check is None else {
                    "mode": check["mode"], "status": check["status"], "kernels": listed(check["kernels_json"]),
                    "started": check["started_at"], "finished": check["finished_at"]},
            })
        return {"projects": projects}
    finally:
        db.close()


def doctor() -> dict:
    report = {"engine": engine_present(), "commit": ENGINE_COMMIT, "folder": str(root()),
              "tools": {name: shutil.which(name) is not None for name in ("git", "elan", "lake", "lean", "rg")},
              "mathlib": False, "connected": {agent: connected(agent) for agent in AGENTS}}
    if engine_present():
        try:
            report["tool_count"] = len(tool_specs())
            # The engine's own test, so a download that stopped halfway doesn't count.
            runner = engine("runner")
            report["mathlib"] = bool(runner.LeanRunner(runner.load_runner_config()).detect_mathlib_template())
        except Exception as error:  # noqa: BLE001
            report["problem"] = str(error) or type(error).__name__
    return report


def main(argv: list) -> int:
    command = argv[1] if len(argv) > 1 else "serve"
    if command == "serve":
        return serve()
    if command == "fetch":
        fetch_engine()
        print("Proof engine ready at " + str(engine_dir()))
        return 0
    if command == "doctor":
        print(json.dumps(doctor(), indent=2))
        return 0
    if command == "ledger":
        print(json.dumps(ledger()))
        return 0
    if command in ("connect", "disconnect") and len(argv) > 2:
        set_connected(argv[2], command == "connect")
        print(("Connected " if command == "connect" else "Disconnected ") + argv[2])
        return 0
    if command == "mathlib":
        fetch_engine()
        runner = engine("runner")
        outcome = runner.LeanRunner(runner.load_runner_config()).bootstrap_base_template()
        print(json.dumps(outcome, indent=2, default=str))
        return 0
    print(__doc__.strip(), file=sys.stderr)
    return 2


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv))
    except (RuntimeError, OSError, sqlite3.Error, subprocess.SubprocessError) as failure:
        print("proofs-mcp: " + str(failure), file=sys.stderr)
        sys.exit(1)
