#!/usr/bin/env python3
"""Tests for the agent side of `tellurion`: task, session, note (run: python3 agent-hooks/test_agent_command.py).

The command runs on a terminal of its own, as it does in a Tellurion tab, with a stand-in for
the app: it reads the request the command wrote and writes the reply, and the test checks
the event that announced the request.
"""
import json
import os
import re
import signal
import subprocess
import tempfile
import threading
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
TELLURION = os.path.join(HERE, "tellurion")
TOKEN = "0123456789abcdef0123456789abcdef"
EVENT = re.compile(r"\x1b\]777;notify;([^;]*);(\{[^\x07]*\})\x07")


def run(args, reply=None, inside=True):
    """Runs `tellurion <args>` on a terminal of its own (`script` makes one), as in a Tellurion
    tab; `reply(request)` is the app's answer. Returns (status, lines printed, request, seen)."""
    home = tempfile.mkdtemp()
    control = os.path.join(home, ".ghostty-extreme", "control")
    env = {"PATH": os.environ["PATH"], "HOME": home, "TELLURION_TEST_HOME": home}
    if inside:
        env.update(GHOSTTY_EXTREME_AGENT_EVENTS="1", GHOSTTY_EXTREME_EVENT_TOKEN=TOKEN)
    process = subprocess.Popen(["script", "-q", "/dev/null", "/bin/bash", TELLURION] + args, env=env, cwd=home,
                               stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                               start_new_session=True)
    seen = {}

    def app():
        deadline = time.time() + 10
        while time.time() < deadline and process.poll() is None:
            names = [n for n in (os.listdir(control) if os.path.isdir(control) else [])
                     if n.endswith(".json") and not n.endswith(".reply.json")]
            if names and reply:
                path = os.path.join(control, names[0])
                try:
                    with open(path) as handle:
                        seen["request"] = json.load(handle)
                except ValueError:
                    time.sleep(0.02)  # still being written
                    continue
                seen["mode"] = oct(os.stat(path).st_mode & 0o777)
                os.remove(path)
                answer = dict(reply(seen["request"]), id=seen["request"]["id"])
                temporary = path + ".tmp"
                with open(temporary, "w") as handle:
                    json.dump(answer, handle)
                os.rename(temporary, path[:-len(".json")] + ".reply.json")
                return
            time.sleep(0.02)

    worker = threading.Thread(target=app)
    worker.start()
    try:
        out, _ = process.communicate(timeout=20)
    except subprocess.TimeoutExpired:
        os.killpg(process.pid, signal.SIGKILL)
        out, _ = process.communicate()
    worker.join()
    text = out.decode()
    event = EVENT.search(text)
    seen["event"] = event.group(0) if event else ""
    seen["title"] = event.group(1) if event else ""
    seen["body"] = json.loads(event.group(2)) if event else None
    # Without the event and the terminal's own echo of the end of input.
    text = EVENT.sub("", text).replace("^D\b\b", "")
    # jq colors what it prints on a terminal.
    text = re.sub(r"\x1b\[[0-9;]*m", "", text)
    return process.returncode, [line for line in text.replace("\r", "").split("\n") if line], seen.get("request"), seen


class AgentCommand(unittest.TestCase):
    def test_outside_tellurion_it_does_nothing(self):
        status, lines, request, seen = run(["task", "status"], inside=False)
        self.assertEqual(status, 2)
        self.assertEqual(lines, ["tellurion: this works only in a terminal Tellurion opened."])
        self.assertIsNone(request)
        self.assertEqual(seen["event"], "")

    def test_usage(self):
        for args in (["task"], ["session"], ["session", "read"], ["task", "create", "--bogus", "x"],
                     ["session", "read", "932a9b61", "five"]):
            status, lines, request, seen = run(args)
            self.assertEqual(status, 2, args)
            self.assertTrue(lines, args)
            self.assertIsNone(request, args)
            self.assertEqual(seen["event"], "", args)

    def test_a_task_carries_its_prompt_as_written(self):
        prompt = "Fix the cart's \"total\" test; don't touch $HOME `or` this"
        status, lines, request, seen = run(
            ["task", "create", "--agent", "codex", "--worktree", prompt],
            reply=lambda r: {"ok": True, "message": "Started the task in a new tab.", "session": "ab12cd34",
                             "branch": "tellurion/fix/codex", "folder": "/work/shop"})
        self.assertEqual(status, 0)
        self.assertEqual(request["action"], "task")
        self.assertEqual(request["agent"], "codex")
        self.assertEqual(request["prompt"], prompt)
        self.assertIs(request["worktree"], True)
        self.assertTrue(request["cwd"].startswith("/"))
        self.assertRegex(request["id"], r"^tc-[0-9]{1,12}-[0-9]{1,6}$")
        # Only the user can read a request; the event names it with this launch's token and
        # says nothing else.
        self.assertEqual(seen["mode"], "0o600")
        self.assertEqual(seen["title"], "ghostty-extreme://control")
        self.assertEqual(seen["body"], {"t": TOKEN, "id": request["id"]})
        self.assertEqual(lines, ["Started the task in a new tab.", "session ab12cd34",
                                 "branch tellurion/fix/codex", "folder /work/shop"])

    def test_a_session_names_no_agent_unless_asked(self):
        status, _, request, _ = run(["session", "start", "Review", "the", "diff"],
                                    reply=lambda r: {"ok": True, "message": "ok", "session": "s", "folder": "/w"})
        self.assertEqual(status, 0)
        self.assertEqual(request["action"], "session")
        self.assertEqual(request["prompt"], "Review the diff")
        self.assertNotIn("agent", request)
        self.assertIs(request["worktree"], False)

    def test_a_refusal_is_an_error(self):
        status, lines, _, _ = run(["task", "create", "x"],
                                  reply=lambda r: {"ok": False, "message": "Not started: you chose not to in Tellurion."})
        self.assertEqual(status, 1)
        self.assertEqual(lines, ["tellurion: Not started: you chose not to in Tellurion."])

    def test_status_lists_sessions(self):
        rows = [{"id": "07b2dacf", "you": True, "agent": "Claude Code", "state": "Working", "branch": "feat/coupons",
                 "task": "Add coupon codes", "folder": "/w"},
                {"id": "932a9b61", "you": False, "agent": "Terminal", "state": "", "branch": "", "task": "", "folder": "/w"}]
        status, lines, request, _ = run(["task", "status"], reply=lambda r: {"ok": True, "message": "", "sessions": rows})
        self.assertEqual(status, 0)
        self.assertEqual(request["action"], "sessions")
        self.assertEqual(len(lines), 3)
        self.assertTrue(lines[1].startswith("*07b2dacf"))
        self.assertIn("Add coupon codes", lines[1])
        self.assertTrue(lines[2].startswith(" 932a9b61"))
        status, lines, _, _ = run(["task", "status", "--json"], reply=lambda r: {"ok": True, "message": "", "sessions": rows})
        self.assertEqual(json.loads("".join(lines)), rows)

    def test_read_and_note(self):
        status, lines, request, _ = run(["session", "read", "932a9b61", "5"],
                                        reply=lambda r: {"ok": True, "message": "", "text": "$ npm test\nok"})
        self.assertEqual((status, lines), (0, ["$ npm test", "ok"]))
        self.assertEqual((request["action"], request["target"], request["lines"]), ("read", "932a9b61", 5))
        status, lines, request, _ = run(["note", "Tests", "pass."],
                                        reply=lambda r: {"ok": True, "message": "Left the note in Tellurion's sidebar."})
        self.assertEqual((status, lines), (0, ["Left the note in Tellurion's sidebar."]))
        self.assertEqual((request["action"], request["text"]), ("note", "Tests pass."))


    def test_send_carries_the_message_as_written(self):
        text = 'The API changed: use "total", not $sum; see notes.md'
        status, lines, request, _ = run(["session", "send", "932A9B61", text],
                                        reply=lambda r: {"ok": True, "message": "Sent to Codex (932a9b61)."})
        self.assertEqual((status, lines), (0, ["Sent to Codex (932a9b61)."]))
        self.assertEqual((request["action"], request["target"], request["text"]), ("send", "932A9B61", text))
        status, lines, _, seen = run(["session", "send", "932a9b61"])
        self.assertEqual(status, 2)
        self.assertNotIn("request", seen)

    def test_wait_ends_when_the_agent_stops(self):
        rows = [{"id": "932a9b61", "you": False, "agent": "Codex", "state": "Needs input", "task": "", "branch": "", "folder": "/w"}]
        status, lines, request, _ = run(["session", "wait", "932A9B61", "30"],
                                        reply=lambda r: {"ok": True, "message": "", "sessions": rows})
        self.assertEqual((status, lines, request["action"]), (0, ["Needs input"], "sessions"))
        status, lines, _, _ = run(["session", "wait", "ffffffff"], reply=lambda r: {"ok": True, "message": "", "sessions": rows})
        self.assertEqual(status, 1)
        self.assertIn('no session "ffffffff"', lines[-1])
        self.assertEqual(run(["session", "wait", "932a9b61", "soon"])[0], 2)

    def test_wait_takes_a_sensible_time_and_a_readable_answer(self):
        rows = [{"id": "932a9b61", "you": False, "agent": "Codex", "state": "Working", "task": "", "branch": "", "folder": "/w"}]
        # A number the shell can't compare would never be reached; nothing is asked of the app.
        for seconds in ("99999999999999999999999", "86401", "-5", "1.5"):
            status, _, _, seen = run(["session", "wait", "932a9b61", seconds])
            self.assertEqual((status, "request" in seen), (2, False), seconds)
        self.assertEqual(run(["session", "wait", "932a9b61", "5", "more"])[0], 2)
        status, lines, _, _ = run(["session", "wait", "932a9b61", "0"], reply=lambda r: {"ok": True, "message": "", "sessions": rows})
        self.assertEqual((status, lines), (3, ["tellurion: still working after 0 s."]))
        self.assertEqual(run(["session", "wait", "932a9b61", "08"], reply=lambda r: {"ok": True, "message": "", "sessions": []})[0], 1)
        for answer in ({"ok": True, "message": ""}, {"ok": True, "message": "", "sessions": "none"}):
            status, lines, _, _ = run(["session", "wait", "932a9b61", "5"], reply=lambda r, answer=answer: answer)
            self.assertEqual((status, lines), (1, ["tellurion: Tellurion's answer couldn't be read."]), answer)

    def test_ask_prints_the_answer_picked(self):
        status, lines, request, _ = run(["ask", "Rebase or merge?", "Rebase", "Merge main in"],
                                        reply=lambda r: {"ok": True, "message": "", "answer": r["options"][1]})
        self.assertEqual((status, lines), (0, ["Merge main in"]))
        self.assertEqual((request["action"], request["text"], request["options"]),
                         ("ask", "Rebase or merge?", ["Rebase", "Merge main in"]))
        # One answer isn't a choice, and five are too many.
        for args in (["ask", "Sure?", "Yes"], ["ask", "Pick", "1", "2", "3", "4", "5"], ["ask"]):
            status, _, request, _ = run(args)
            self.assertEqual(status, 2, args)
            self.assertIsNone(request, args)
        status, lines, _, _ = run(["ask", "Rebase or merge?", "Rebase", "Merge"],
                                  reply=lambda r: {"ok": False, "message": "The user dismissed the question without answering."})
        self.assertEqual(status, 1)
        self.assertEqual(lines, ["tellurion: The user dismissed the question without answering."])

    def test_remember(self):
        status, lines, request, _ = run(["remember", "CI", "needs", "Node 22."],
                                        reply=lambda r: {"ok": True, "message": "Remembered for Scout's next run."})
        self.assertEqual((status, lines), (0, ["Remembered for Scout's next run."]))
        self.assertEqual((request["action"], request["text"]), ("remember", "CI needs Node 22."))

    def test_an_automation_is_only_proposed(self):
        status, lines, request, _ = run(["automation", "propose", "--weekdays", "09:00", "Check the open pull requests."],
                                        reply=lambda r: {"ok": True, "message": "Proposed. Nothing is scheduled yet."})
        self.assertEqual((status, lines), (0, ["Proposed. Nothing is scheduled yet."]))
        self.assertEqual((request["action"], request["when"], request["prompt"]),
                         ("propose", "weekdays 09:00", "Check the open pull requests."))
        status, _, request, _ = run(["automation", "propose", "--every", "6", "Look", "at", "CI."],
                                    reply=lambda r: {"ok": True, "message": ""})
        self.assertEqual((status, request["when"], request["prompt"]), (0, "every 6", "Look at CI."))
        # No time, no prompt, or anything but proposing: nothing is asked.
        for args in (["automation", "propose", "Check things."], ["automation", "propose", "--daily", "09:00"],
                     ["automation", "approve"], ["automation"]):
            status, _, request, _ = run(args)
            self.assertEqual(status, 2, args)
            self.assertIsNone(request, args)


if __name__ == "__main__":
    unittest.main()
