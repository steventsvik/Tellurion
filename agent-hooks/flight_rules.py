#!/usr/bin/env python3
"""Flight rules: the user's own rules about what a coding agent may do, checked before a tool runs.

Tellurion writes the rules that are switched on to ~/.ghostty-extreme/flight-rules/rules.json;
the agents' pre-tool hooks ask this file for a verdict. Nothing is read from inside a
project, so a repository can't bring rules of its own.

A rule has a verdict ("deny", "ask" or "allow"), command patterns and path patterns, and
optionally the project folders it is limited to. The strictest matching rule wins.

  deny   is matched generously: anywhere in a chain of commands, through `sudo`, `sh -c`,
         `xargs` and `$(...)`, and for a path rule in whatever a command names.
  allow  is matched narrowly: every command in the chain must start with an allowed
         pattern exactly as written, and nothing may be substituted or redirected.

It is a guard against an agent doing the wrong thing by habit, not a sandbox: a command
hidden inside a script the agent writes and runs is not seen.

As a program: `flight_rules.py <agent>` reads a pre-tool hook payload on stdin and prints
{"verdict", "rule", "reason"} when a rule applies, and nothing when none does.
"""
import fnmatch
import json
import os
from pathlib import Path
import re
import shlex
import sys
import time

FOLDER = "flight-rules"
LOG_LIMIT = 512 * 1024
STRICTNESS = {"deny": 3, "ask": 2, "allow": 1}

SHELL_TOOLS = {"Bash", "exec_command", "shell", "local_shell", "shell_command", "unified_exec"}
WRITE_TOOLS = {"Edit", "Write", "MultiEdit", "NotebookEdit", "apply_patch", "write_file", "replace", "edit"}
READ_TOOLS = {"Read", "read_file", "NotebookRead"}
PATH_KEYS = ("file_path", "notebook_path", "path", "filePath")

# In front of the real command.
WRAPPERS = {"sudo", "command", "exec", "env", "time", "nohup", "nice", "builtin", "noglob", "doas", "caffeinate"}
SHELLS = {"sh", "bash", "zsh", "dash", "ksh", "fish"}
# Commands that only look: a "never touch" rule doesn't stop them.
READERS = {"cat", "ls", "head", "tail", "less", "more", "grep", "egrep", "fgrep", "rg", "ag", "wc", "file",
           "stat", "diff", "tree", "bat", "du", "cd", "pwd", "echo", "test", "[", "which", "realpath",
           "basename", "dirname", "sort", "uniq", "cut", "jq", "nl", "od", "xxd", "strings", "md5", "shasum"}
GIT_READERS = {"status", "diff", "log", "show", "blame", "ls-files", "grep", "branch", "rev-parse", "describe",
               "shortlog", "cat-file", "ls-tree", "remote"}
# Redirections that change nothing on disk.
HARMLESS_REDIRECT = re.compile(r"(?:\d*>&\d+|\d*>>?\s*/dev/null|&>\s*/dev/null|\d*<\s*/dev/null)")
ASSIGNMENT = re.compile(r"[A-Za-z_][A-Za-z0-9_]*=")
PATCH_FILE = re.compile(r"^\*\*\* (?:Add File|Update File|Delete File|Move to): (.+?)\s*$", re.MULTILINE)


def home_folder():
    """Where the app keeps .ghostty-extreme: the home folder, or a test copy's own."""
    return Path(os.environ.get("TELLURION_TEST_HOME") or Path.home())


def rules_file(home=None):
    return (home or home_folder()) / ".ghostty-extreme" / FOLDER / "rules.json"


def load(home=None):
    """The rules that are on. An unreadable file means no rules, never a failed hook."""
    try:
        with open(rules_file(home), encoding="utf-8") as stream:
            saved = json.load(stream)
    except (OSError, ValueError):
        return []
    rules = saved.get("rules") if isinstance(saved, dict) else None
    if not isinstance(rules, list):
        return []
    return [rule for rule in rules if isinstance(rule, dict) and rule.get("verdict") in STRICTNESS]


def strings(value):
    if isinstance(value, str):
        return [value]
    if isinstance(value, list):
        return [item for item in value if isinstance(item, str)]
    return []


# Commands

def split(command):
    """A command line as its separate commands, and whether it does anything an allow rule
    can't vouch for (a substitution, a redirection into a file, quotes that don't close).
    Commands inside $(...) and backticks are returned as commands of their own."""
    parts, nested, complicated = [], [], False
    current, quote, index, length = [], None, 0, len(command)
    while index < length:
        char = command[index]
        if quote:
            if char == "\\" and quote == '"' and index + 1 < length:
                current.append(command[index:index + 2])
                index += 2
                continue
            if char == quote:
                quote = None
            elif quote == '"' and (char == "`" or command.startswith("$(", index)):
                inner, index = substitution(command, index)
                nested.append(inner)
                complicated = True
                continue
            current.append(char)
            index += 1
            continue
        if char == "\\" and index + 1 < length:
            current.append(command[index:index + 2])
            index += 2
            continue
        if char in "'\"":
            quote = char
            current.append(char)
        elif char == "`" or command.startswith("$(", index) or command.startswith("<(", index) \
                or command.startswith(">(", index):
            inner, index = substitution(command, index)
            nested.append(inner)
            complicated = True
            current.append(" ")
            continue
        elif char in ";\n" or command.startswith("&&", index) or command.startswith("||", index) or char in "|&":
            harmless = HARMLESS_REDIRECT.match(command, index - 1 if index and command[index - 1] == ">" else index)
            if char == "&" and (command.startswith("&>", index) or (index and command[index - 1] in "<>")):
                # Part of a redirection (2>&1, &>file), not the end of a command.
                current.append(char)
                if not harmless and not HARMLESS_REDIRECT.match(command, index):
                    complicated = complicated or command.startswith("&>", index)
                index += 1
                continue
            parts.append("".join(current))
            current = []
            index += 2 if command.startswith(("&&", "||"), index) else 1
            continue
        else:
            current.append(char)
        index += 1
    parts.append("".join(current))
    if quote:
        complicated = True
    result = []
    for part in parts:
        if not part.strip():
            continue
        if re.search(r"[<>]", HARMLESS_REDIRECT.sub(" ", unquoted(part))):
            complicated = True
        result.append(part.strip())
    for inner in nested:
        more, _ = split(inner)
        result.extend(more)
    return result, complicated


def substitution(command, index):
    """The text inside the $(...), <(...) or `...` that starts at index, and where it ends."""
    if command[index] == "`":
        end = command.find("`", index + 1)
        end = len(command) if end < 0 else end
        return command[index + 1:end], end + 1
    depth, start = 0, index + 2
    position = index + 1
    while position < len(command):
        if command[position] == "(":
            depth += 1
        elif command[position] == ")":
            depth -= 1
            if depth == 0:
                return command[start:position], position + 1
        position += 1
    return command[start:], len(command)


def unquoted(text):
    """The text with everything inside quotes blanked, for looking at its operators."""
    return re.sub(r"'[^']*'|\"(?:\\.|[^\"\\])*\"", lambda found: " " * len(found.group()), text)


def words(part):
    try:
        return shlex.split(part, comments=False, posix=True)
    except ValueError:
        return part.split()


def unwrapped(tokens):
    """The command without what stands in front of it: assignments, sudo, env and the like."""
    tokens = list(tokens)
    while tokens:
        first = tokens[0]
        if ASSIGNMENT.match(first):
            tokens.pop(0)
        elif os.path.basename(first) in WRAPPERS:
            tokens.pop(0)
            while tokens and (tokens[0].startswith("-") or ASSIGNMENT.match(tokens[0])):
                tokens.pop(0)
        else:
            break
    return tokens


def commands_in(command, depth=0):
    """Every command a line would run, as word lists, for deny and ask rules: chains, what
    is substituted, and what is handed to a shell, xargs or find."""
    found = []
    parts, _ = split(command)
    for part in parts:
        raw = words(part)
        tokens = unwrapped(raw)
        if not tokens:
            continue
        tokens[0] = os.path.basename(tokens[0])
        found.append(tokens)
        # A rule can be about the thing in front, too ("never sudo").
        while raw and ASSIGNMENT.match(raw[0]):
            raw = raw[1:]
        if raw and os.path.basename(raw[0]) in WRAPPERS:
            found.append([os.path.basename(raw[0])] + raw[1:])
        if depth >= 4:
            continue
        name = tokens[0]
        if name in SHELLS or name == "eval":
            # `bash -lc "git push"`, `eval "git push"`: what the text would run.
            rest = tokens[1:]
            texts = rest if name == "eval" else [
                rest[at + 1] for at, word in enumerate(rest[:-1])
                if word.startswith("-") and not word.startswith("--") and "c" in word]
            for text in texts[:4]:
                found.extend(commands_in(text, depth + 1))
        elif name == "xargs":
            rest = tokens[1:]
            while rest and rest[0].startswith("-"):
                rest.pop(0)
            if rest:
                found.extend(commands_in(shlex.join(rest), depth + 1))
        elif name == "find":
            for at, word in enumerate(tokens):
                if word in ("-exec", "-execdir", "-ok"):
                    rest = []
                    for later in tokens[at + 1:]:
                        if later in (";", "+"):
                            break
                        rest.append(later)
                    if rest:
                        found.extend(commands_in(shlex.join(rest), depth + 1))
    return found


def short_flags(tokens):
    letters = set()
    for token in tokens:
        if re.fullmatch(r"-[A-Za-z]+", token):
            letters.update(token[1:])
    return letters


def runs(pattern, tokens):
    """Whether a command is the one a deny or ask pattern describes: the same program, and
    the pattern's other words after it in that order. Options in between don't hide it
    (`git -C here push`), and short flags may be split or reordered (`rm -fr`, `rm -r -f`)."""
    wanted = words(pattern)
    if not wanted or not tokens or not fnmatch.fnmatchcase(tokens[0], os.path.basename(wanted[0])):
        return False
    at = 1
    for word in wanted[1:]:
        if re.fullmatch(r"-[A-Za-z]+", word):
            if not set(word[1:]) <= short_flags(tokens[1:]):
                return False
            continue
        while at < len(tokens) and not fnmatch.fnmatchcase(tokens[at], word):
            at += 1
        if at >= len(tokens):
            return False
        at += 1
    return True


def starts(pattern, tokens):
    """Whether a command begins exactly with an allow pattern, word for word."""
    wanted = words(pattern)
    return bool(wanted) and len(tokens) >= len(wanted) and all(
        fnmatch.fnmatchcase(token, word) for token, word in zip(tokens, wanted))


def allowed(patterns, command):
    """An allow rule vouches for a command line only when it vouches for all of it."""
    parts, complicated = split(command)
    if complicated or not parts:
        return False
    return all(any(starts(pattern, words(part)) for pattern in patterns) for part in parts)


def only_reads(tokens):
    if not tokens:
        return True
    if tokens[0] == "git":
        verb = next((word for word in tokens[1:] if not word.startswith("-")), "")
        return verb in GIT_READERS
    if tokens[0] == "find":
        return not any(word in ("-delete", "-exec", "-execdir", "-ok") for word in tokens)
    if tokens[0] == "sed":
        return not any(re.fullmatch(r"-[A-Za-z]*i.*|--in-place.*", word) for word in tokens)
    return tokens[0] in READERS


# Paths

def absolute(path, cwd):
    path = os.path.expanduser(path)
    if not os.path.isabs(path):
        path = os.path.join(cwd or "/", path)
    return os.path.normpath(path)


def names(pattern, path, cwd):
    """Whether a path pattern covers a file. A plain name ("migrations", ".env", "*.sql")
    covers any file or folder of that name on the way to it; a pattern with a slash is a
    place: from the root or home when it starts there, otherwise anywhere in the path."""
    pattern = pattern.strip()
    if not pattern:
        return False
    full = absolute(path, cwd)
    if "/" not in pattern.rstrip("/"):
        plain = pattern.rstrip("/")
        return any(fnmatch.fnmatchcase(piece, plain) for piece in full.split("/") if piece)
    anchored = pattern.startswith(("/", "~"))
    place = os.path.expanduser(pattern).rstrip("/")
    expression = "".join(
        ".*" if piece == "**" else "[^/]*" if piece == "*" else "[^/]" if piece == "?" else re.escape(piece)
        for piece in re.split(r"(\*\*|\*|\?)", place))
    return re.fullmatch(("" if anchored else "(?:.*/)?") + expression + "(?:/.*)?", full) is not None


REDIRECT = re.compile(r"(?:\d*|&)>>?\|?(.*)")


def written_by_redirect(tokens):
    """The files a command's output is sent into: always a change, whatever the command."""
    found = []
    for at, token in enumerate(tokens):
        target = REDIRECT.fullmatch(token)
        if not target:
            continue
        name = target.group(1) or (tokens[at + 1] if at + 1 < len(tokens) else "")
        if name and not name.startswith("&") and name != "/dev/null":
            found.append(name)
    return found


def named_paths(tokens):
    """What in a command could be a file: every word that isn't an option, and the value of
    an --option=value."""
    found = []
    for token in tokens[1:]:
        if token.startswith("-"):
            _, separator, value = token.partition("=")
            if not separator:
                continue
            token = value
        if token and not re.fullmatch(r"(?:\d*|&)[|&;<>]+.*", token):
            found.append(token)
    return found


def patch_files(arguments):
    found = []
    for value in arguments.values() if isinstance(arguments, dict) else []:
        for text in strings(value):
            found.extend(PATCH_FILE.findall(text))
    return found


# The verdict

class Request:
    """What a tool is about to do, as the rules see it."""

    def __init__(self, payload):
        arguments = payload.get("tool_input")
        arguments = arguments if isinstance(arguments, dict) else {}
        tool = payload.get("tool_name")
        self.tool = tool if isinstance(tool, str) else ""
        short = self.tool.split(".")[-1].split("__")[-1]
        cwd = arguments.get("workdir") or arguments.get("cwd") or payload.get("cwd")
        self.cwd = cwd if isinstance(cwd, str) and cwd else os.getcwd()
        self.command = None
        self.writes, self.reads = [], []
        raw = arguments.get("command", arguments.get("cmd"))
        if short in SHELL_TOOLS and isinstance(raw, (str, list)):
            # Codex sends ["bash", "-lc", "the command"]; the rules read it as one line.
            self.command = raw if isinstance(raw, str) else shlex.join(strings(raw))
        files = [value for key in PATH_KEYS for value in strings(arguments.get(key))]
        patched = patch_files(arguments)
        if short in READ_TOOLS:
            self.reads = files
        elif short in WRITE_TOOLS or patched:
            self.writes = files + patched
        if self.command and "*** Begin Patch" in self.command:
            self.writes += PATCH_FILE.findall(self.command)

    @property
    def summary(self):
        if self.command is not None:
            return self.command
        return ", ".join(self.writes or self.reads) or self.tool


def applies(rule, request):
    projects = strings(rule.get("projects"))
    if not projects:
        return True
    here = absolute(request.cwd, "/")
    return any(here == place or here.startswith(place.rstrip("/") + "/")
               for place in (absolute(project, "/") for project in projects))


def matches(rule, request):
    """Whether a rule speaks about this request."""
    if not applies(rule, request):
        return False
    verdict = rule["verdict"]
    commands = strings(rule.get("commands"))
    paths = strings(rule.get("paths"))
    reading = rule.get("reads") is True
    if request.command is not None:
        if verdict == "allow":
            return bool(commands) and allowed(commands, request.command)
        ran = commands_in(request.command)
        if any(runs(pattern, tokens) for pattern in commands for tokens in ran):
            return True
        for tokens in ran:
            touched = written_by_redirect(tokens)
            if reading or not only_reads(tokens):
                touched = touched + named_paths(tokens)
            if any(names(pattern, path, request.cwd) for pattern in paths for path in touched):
                return True
    touched = request.writes + (request.reads if reading or verdict == "allow" else [])
    if not touched or not paths:
        return False
    covered = [any(names(pattern, path, request.cwd) for pattern in paths) for path in touched]
    # Allowed only when every file is covered; stopped as soon as one is.
    return all(covered) if verdict == "allow" else any(covered)


def decide(payload, rules):
    """The strictest rule that speaks about this request: {"verdict", "rule", "id"}, or None."""
    if not rules or not isinstance(payload, dict):
        return None
    request = Request(payload)
    best = None
    for rule in rules:
        try:
            hit = matches(rule, request)
        except Exception:  # noqa: BLE001 - one odd rule must not switch the others off
            hit = False
        if hit and (best is None or STRICTNESS[rule["verdict"]] > STRICTNESS[best["verdict"]]):
            best = rule
    if best is None:
        return None
    text = str(best.get("text") or "a flight rule").strip()
    return {"verdict": best["verdict"], "rule": text, "id": str(best.get("id") or ""),
            "what": request.summary, "cwd": request.cwd}


def reason(decision):
    """What the agent is told when it is stopped."""
    return (f"Stopped by the user's flight rule in Tellurion: \"{decision['rule']}\". "
            "Do not try to do the same thing another way; carry on without it, or ask the user.")


def record(decision, agent, home=None):
    """One line per decision, for the app's list of what the rules did. Never the hook's problem."""
    try:
        folder = rules_file(home).parent
        path = folder / "log.jsonl"
        try:
            if path.stat().st_size > LOG_LIMIT:
                kept = path.read_bytes()[-LOG_LIMIT // 2:]
                path.write_bytes(kept[kept.find(b"\n") + 1:])
        except OSError:
            pass
        entry = {"time": time.time(), "agent": agent, "verdict": decision["verdict"], "id": decision["id"],
                 "rule": decision["rule"][:200], "what": " ".join(decision["what"].split())[:300],
                 "cwd": decision["cwd"]}
        descriptor = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o600)
        with os.fdopen(descriptor, "a", encoding="utf-8") as stream:
            stream.write(json.dumps(entry, ensure_ascii=True, separators=(",", ":")) + "\n")
    except Exception:  # noqa: BLE001
        pass


def check(payload, agent, home=None):
    """The decision for a hook payload, recorded: None when no rule applies."""
    decision = decide(payload, load(home))
    if decision:
        record(decision, agent, home)
    return decision


def main():
    agent = sys.argv[1] if len(sys.argv) > 1 else "agent"
    try:
        decision = check(json.load(sys.stdin), agent)
    except Exception:  # noqa: BLE001 - a broken payload means no opinion, not a blocked tool
        return
    if decision:
        print(json.dumps({"verdict": decision["verdict"], "rule": decision["rule"], "reason": reason(decision)}))


if __name__ == "__main__":
    main()
