#!/usr/bin/env python3
"""Flight rules: the user's own rules about what a coding agent may do, checked before a tool runs.

Tellurion writes the rules that are switched on to ~/.ghostty-extreme/flight-rules/rules.json;
the agents' pre-tool hooks ask this file for a verdict. Nothing is read from inside a
project, so a repository can't bring rules of its own.

A rule has a verdict ("deny", "ask" or "allow"), command patterns and path patterns, and
optionally the project folders it is limited to. The strictest matching rule wins.

  deny   is matched generously: anywhere in a chain of commands, through `sudo`, `sh -c`,
         `xargs`, `( ... )` and `$(...)`, and for a path rule in whatever a command names.
         A command too large or too tangled to take apart in time is searched as plain text.
  allow  is matched narrowly: every command in the chain must start with an allowed
         pattern exactly as written, and nothing may be substituted, grouped or redirected.
         For files it goes by where a file really is, links followed, inside the folder
         the agent is working in, and only for the agent's own tools.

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
WRITE_TOOLS = {"Edit", "Write", "MultiEdit", "NotebookEdit", "apply_patch", "write_file", "replace", "edit",
               "edit_file", "create_file", "move_file", "delete_file", "str_replace_editor", "write"}
READ_TOOLS = {"Read", "read_file", "NotebookRead", "Grep", "Glob", "LS", "grep", "glob", "list_directory",
              "search_files", "read_text_file", "read_multiple_files"}
PATH_KEYS = ("file_path", "notebook_path", "path", "filePath", "paths", "destination", "source", "target_file",
             "old_path", "new_path")
# Tools whose pattern names files, not text to look for.
GLOB_TOOLS = {"Glob", "glob"}

# In front of the real command. What follows one may be its own options and their values
# (`sudo -u bob`, `timeout 10`, `nice -n 5`), so every later word is tried as the command.
WRAPPERS = {"sudo", "command", "exec", "env", "time", "nohup", "nice", "builtin", "noglob", "doas", "caffeinate",
            "timeout", "gtimeout", "stdbuf", "arch", "watch", "npx", "bunx", "pnpx", "ionice", "setsid",
            "unbuffer", "chronic", "xargs", "nocorrect", "exec", "script", "chrt", "taskpolicy", "busybox"}
# Shell grammar in front of a command: `then git push`, `! git push`, `{ git push; }`.
KEYWORDS = {"if", "then", "else", "elif", "fi", "do", "done", "while", "until", "!", "{", "}", "coproc", "function"}
# The options of a wrapper that take a value of their own, and the wrappers whose first
# plain word is a number of seconds or a priority.
WRAPPER_VALUED = {"exec": "a", "sudo": "ugUhpCDRTr", "doas": "uC", "nice": "n", "ionice": "cnpP", "timeout": "ks",
                  "gtimeout": "ks", "env": "uCSP", "caffeinate": "tw", "watch": "nd", "xargs": "IEdnPsLRJa",
                  "stdbuf": "ioe", "npx": "pc", "taskpolicy": "cdgbtlm"}
# The same in their long spellings, value in the next word, and the long options that take none.
# Any other long option leaves it open which word is the command.
WRAPPER_LONG_VALUED = {"--user", "--group", "--host", "--prompt", "--close-from", "--chdir", "--role", "--type",
                       "--command-timeout", "--other-user", "--chroot", "--unset", "--split-string", "--signal",
                       "--kill-after", "--adjustment", "--max-args", "--max-procs", "--delimiter", "--arg-file",
                       "--max-chars", "--input", "--output", "--error", "--interval", "--class", "--classdata",
                       "--package", "--call"}
WRAPPER_LONG_FLAGS = {"--", "--null", "--no-run-if-empty", "--verbose", "--ignore-environment", "--preserve-env",
                      "--login", "--non-interactive", "--foreground", "--preserve-status", "--interactive",
                      "--stdin", "--set-home", "--reset-timestamp", "--differences", "--color", "--beep",
                      "--errexit", "--no-title", "--precise", "--chgexit", "--portability", "--open-tty",
                      "--yes", "--no", "--quiet", "--no-install", "--exit", "--debug"}
WRAPPER_WORDS = {"arch": ("-arch",)}
WRAPPER_COUNTED = {"timeout", "gtimeout", "chrt"}
SHELLS = {"sh", "bash", "zsh", "dash", "ksh", "fish"}
AWKS = {"awk", "gawk", "mawk", "nawk"}
# Most braces a word is spelled out for: `{a,b}{c,d}` is four words.
BRACE_LIMIT = 256
# Commands that take a whole folder with them: what is inside it counts as named.
REMOVERS = {"rm", "rmdir", "mv", "trash", "shred", "unlink"}
# Long spellings of the short flags rules are written with.
LONG_FLAGS = {"--recursive": "r", "--force": "f", "--delete": "d"}
GIT_VALUED = {"-C", "-c", "--git-dir", "--work-tree", "--namespace", "--super-prefix", "--config-env", "--attr-source"}
# Past this a command isn't taken apart, only searched: the hook has seconds, not minutes.
LARGEST = 60_000
SECONDS = 1.0
# Commands that only look: a "never touch" rule doesn't stop them.
READERS = {"cat", "ls", "head", "tail", "less", "more", "grep", "egrep", "fgrep", "rg", "ag", "wc", "file",
           "stat", "diff", "tree", "bat", "du", "cd", "pwd", "echo", "test", "[", "which", "realpath",
           "basename", "dirname", "sort", "uniq", "cut", "jq", "nl", "od", "xxd", "strings", "md5", "shasum"}
GIT_READERS = {"status", "diff", "log", "show", "blame", "ls-files", "grep", "branch", "rev-parse", "describe",
               "shortlog", "cat-file", "ls-tree", "remote"}
# Redirections that change nothing on disk.
HARMLESS_REDIRECT = re.compile(r"(?:\d*>&\d+|\d*>>?\s*/dev/null|&>\s*/dev/null|\d*<\s*/dev/null)(?=$|[\s;&|)])")
# Longest first: the | in >| and the & in >& belong to the redirection, not a pipe.
REDIRECTION = re.compile(r"(?:&>>?|>>?&?)[|!]?|<<<|<<-?|<>|<&|<")
CASE_WORD = re.compile(r"(?:case|esac)(?=$|[\s;|&)])")
# Where a command may start: the start, after an operator, or after a word that takes one.
COMMAND_PLACE = re.compile(r"(?:^|[;|&(\n{]|(?<![\w-])(?:then|do|else|elif|if|while|until|in)\s)[ \t]*$")
ASSIGNMENT = re.compile(r"[A-Za-z_][A-Za-z0-9_]*=")
VARIABLE = re.compile(r"\$\{[^{}]*\}|\$[A-Za-z_][A-Za-z0-9_]*|\$[0-9@*#?!$-]")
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
    except Exception:  # noqa: BLE001 - not there, not JSON, nested past what Python will read
        return []
    rules = saved.get("rules") if isinstance(saved, dict) else None
    if not isinstance(rules, list):
        return []
    rules = [rule for rule in rules
             if isinstance(rule, dict) and isinstance(rule.get("verdict"), str) and rule["verdict"] in STRICTNESS]
    return rules + [own_rule(home)] if rules else rules


def own_rule(home=None):
    """A rule of Tellurion's own, on whenever yours are: the rules file and the hooks that
    check against it aren't changed, moved or removed without you being asked. An agent
    that could rewrite them would be under no rules at all."""
    folder = str(Path(home) if home else home_folder()) + "/.ghostty-extreme"
    kept = [f"{folder}/{name}" for name in ("flight-rules", "agent-hooks", "bin")]
    return {"verdict": "ask", "id": "tellurion-own", "text": "Tellurion's rules and hooks aren't changed without you",
            "paths": kept + [path + "/**" for path in kept]}


class TooLong(Exception):
    """Taking a command apart is past its time: it is searched as text instead."""


class Clock:
    """The time the rules have for one tool call, shared by everything that loops."""
    until = None
    ticks = 0

    @classmethod
    def start(cls):
        cls.until = time.monotonic() + SECONDS
        cls.ticks = 0

    @classmethod
    def check(cls):
        cls.ticks += 1
        if cls.until is not None and cls.ticks % 512 == 0 and time.monotonic() > cls.until:
            raise TooLong()


def strings(value):
    if isinstance(value, str):
        return [value]
    if isinstance(value, list):
        return [item for item in value if isinstance(item, str)]
    return []


# Commands

def split(command, nested_commands=None, fed=None):
    """A command line as its separate commands, and whether it does anything an allow rule
    can't vouch for (a substitution, a redirection into a file, quotes that don't close).
    Commands inside substitutions are handed back intact through nested_commands, so their
    own here-documents can be removed before their command lines are split. What stands in
    a <(...) is handed back through fed as well: its output is a file to whoever reads it."""
    parts, nested, complicated = [], [], False
    current, quote, index, length = [], None, 0, len(command)
    while index < length:
        Clock.check()
        char = command[index]
        if quote:
            if char == "\\" and quote == '"' and index + 1 < length:
                current.append(command[index:index + 2])
                index += 2
                continue
            if char == quote:
                quote = None
            elif quote == '"' and (char == "`" or command.startswith(("$(", "$["), index)):
                arithmetic = command.startswith("$[", index) or \
                    (command.startswith("$((", index) and arithmetic_at(command, index))
                inner, index = substitution(command, index)
                nested.extend(document_substitutions(inner) if arithmetic else [inner])
                complicated = True
                continue
            current.append(char)
            index += 1
            continue
        if char == "\\" and index + 1 < length:
            current.append(command[index:index + 2])
            index += 2
            continue
        if comment_at(command, index):
            end = command.find("\n", index)
            end = length if end < 0 else end
            # Shells don't all agree on what is a comment, so an allow only covers one that
            # would run nothing if it were read as words after all.
            if re.search(r"[;&|`$<>(){}\\]", command[index:end]):
                complicated = True
            index = end
            continue
        if command.startswith("$'", index):
            _, end = ansi_quote(command, index)
            current.append(command[index:end])
            index = end
            continue
        if command.startswith("$[", index) or (command.startswith(("$((", "(("), index) and arithmetic_at(command, index)):
            inner, index = substitution(command, index)
            nested.extend(document_substitutions(inner))
            current.append(" ")
            complicated = True
            continue
        if command.startswith("${", index):
            end = parameter_end(command, index)
            if end and re.search(r"[\s;|&()<>'\"{]", command[index + 2:end]):
                # `${x#; }git push`: spaces and operators inside the braces are part of one word,
                # which may come to nothing. What it substitutes still runs.
                inside = []
                split(command[index + 2:end - 1], inside)
                nested.extend(inside)
                current.append("${_}")
                index = end
                complicated = True
                continue
        if char in "'\"":
            quote = char
            current.append(char)
        elif char == "`" or command.startswith("$(", index) or command.startswith("<(", index) \
                or command.startswith(">(", index):
            process = command.startswith("<(", index)
            inner, index = substitution(command, index)
            nested.append(inner)
            if process and fed is not None:
                fed.append(inner)
            complicated = True
            current.append(" ")
            continue
        elif char in "()":
            # A subshell, or one of zsh's ways to run something from inside a word.
            parts.append("".join(current))
            current = []
            complicated = True
        elif redirect := REDIRECTION.match(command, index):
            # Seen here, where quotes and escapes are known for certain: only one that
            # changes nothing on disk leaves the command simple.
            if not HARMLESS_REDIRECT.match(command, index):
                complicated = True
            current.append(redirect.group())
            index = redirect.end()
            continue
        elif char in ";\n" or command.startswith("&&", index) or command.startswith("||", index) or char in "|&":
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
    if nested_commands is not None:
        nested_commands.extend(nested)
    return result, complicated


def parameter_end(command, index):
    """Where the ${...} that starts at index ends: after its first closing brace outside
    quotes, and after the ones that close braces opened inside it (zsh counts those)."""
    quote, opened, at = None, 0, index + 2
    while at < len(command):
        Clock.check()
        char = command[at]
        if char == "\\" and quote != "'":
            at += 2
            continue
        if quote:
            if char == quote:
                quote = None
        elif char in "'\"":
            quote = char
        elif char == "{":
            opened += 1
        elif char == "}":
            at += 1
            while opened and at < len(command) and command[at] == "}":
                opened -= 1
                at += 1
            return at
        at += 1
    return None


def comment_at(text, at):
    """Whether the # at this place starts a comment: at the start of a word. After a
    parenthesis only when that opens a group of its own; `*(#qN)` in zsh is one word."""
    if text[at] != "#":
        return False
    if at == 0:
        return True
    # An escaped space or operator is part of the word, and so is what follows it.
    if escaped(text, at - 1):
        return False
    if text[at - 1].isspace() or text[at - 1] in ";|&":
        return True
    return text[at - 1] == "(" and (at == 1 or (not escaped(text, at - 2)
                                               and (text[at - 2].isspace() or text[at - 2] in ";|&(")))


def escaped(text, at):
    """Whether the character here has a backslash of its own in front of it."""
    count = 0
    while at - count > 0 and text[at - count - 1] == "\\":
        count += 1
    return count % 2 == 1


def joined(command):
    """The command with its continued lines joined: a backslash at the end of a line, but
    not one that is itself escaped, inside single quotes, or in a comment (a comment ends
    with its line whatever its last character)."""
    if "\\\n" not in command:
        return command
    kept, quote, at = [], None, 0
    while at < len(command):
        Clock.check()
        char = command[at]
        if quote == "'":
            if char == "'":
                quote = None
        elif char == "\\":
            if command.startswith("\\\n", at):
                at += 2
                continue
            kept.append(command[at:at + 2])
            at += 2
            continue
        elif quote:
            if char == quote:
                quote = None
        elif command.startswith("$'", at):
            _, end = ansi_quote(command, at)
            kept.append(command[at:end])
            at = end
            continue
        elif char in "'\"":
            quote = char
        elif comment_at(command, at):
            end = command.find("\n", at)
            end = len(command) if end < 0 else end
            kept.append(command[at:end])
            at = end
            continue
        kept.append(char)
        at += 1
    return "".join(kept)


def arithmetic_at(command, index):
    """Whether the (( or $(( here is arithmetic, which ends with )). `$((echo a); b)` and
    `((echo a); b)` are a subshell inside a substitution or a group, and run commands."""
    start = index + 1 if command[index] == "$" else index
    stack, quote, at = [], None, start
    while at < len(command):
        Clock.check()
        char = command[at]
        if char == "\\" and quote != "'":
            at += 2
            continue
        if quote:
            if char == quote:
                quote = None
        elif char in "'\"":
            quote = char
        elif char == "(":
            stack.append(at)
        elif char == ")":
            opened = stack.pop()
            if opened == start + 1:
                # The inner one has closed: arithmetic when the outer closes right after.
                return command.startswith(")", at + 1)
            if not stack:
                return False
        at += 1
    return False


def bracket_end(command, index, opening, closing):
    """Where the $[...] or ${...} that starts at index ends, counting nested ones."""
    depth, quote, at = 0, None, index + 1
    while at < len(command):
        Clock.check()
        char = command[at]
        if char == "\\" and quote != "'":
            at += 2
            continue
        if quote:
            if char == quote:
                quote = None
        elif char in "'\"":
            quote = char
        elif char == opening:
            depth += 1
        elif char == closing:
            depth -= 1
            if depth == 0:
                return at + 1
        at += 1
    return len(command)


def ansi_quote(text, start):
    """Decode a $'...' word without mistaking an escaped quote for its end."""
    at = start + 2
    while at < len(text):
        Clock.check()
        if text[at] == "\\":
            at += 2
        elif text[at] == "'":
            break
        else:
            at += 1
    if at >= len(text):
        raise TooLong()
    escapes = {"a": "\a", "b": "\b", "e": "\x1b", "E": "\x1b", "f": "\f", "n": "\n", "r": "\r",
               "t": "\t", "v": "\v", "\\": "\\", "'": "'", '"': '"', "?": "?"}
    def decode(match):
        value = match.group()[1:]
        if value in escapes:
            return escapes[value]
        number = int(value[1:], 16) if value[0] in "xuU" else int(value, 8)
        return chr(number) if number <= 0x10ffff else match.group()
    body = re.sub(r"\\(?:[abefnrtvE\\'\"?]|[0-7]{1,3}|x[\da-fA-F]{1,2}|u[\da-fA-F]{1,4}|U[\da-fA-F]{1,8})",
                  decode, text[start + 2:at])
    return body, at + 1


def word_end(text, start):
    """The end of a shell word, keeping quotes and escaped spaces together."""
    quote, at = None, start
    while at < len(text):
        Clock.check()
        char = text[at]
        if char == "\\" and quote != "'":
            at += 2
            continue
        if quote != "'" and (text.startswith(("$(", "$["), at) or char == "`"):
            _, at = substitution(text, at)
            continue
        if quote != "'" and text.startswith("${", at):
            # `${x#<<EOF}`: an operator inside a parameter's braces is part of its pattern.
            at = bracket_end(text, at, "{", "}")
            continue
        if quote is None and text.startswith("$'", at):
            _, at = ansi_quote(text, at)
            continue
        if quote:
            if char == quote:
                quote = None
        elif char in "'\"":
            quote = char
        elif char.isspace() or char in "<>&|;()":
            break
        at += 1
    return min(at, len(text))


def redirections(text):
    """Unquoted redirections as (start, end, operator, raw target). No spaces are needed
    around an operator; quotes and escapes make an operator ordinary text instead."""
    at = 0
    while at < len(text):
        Clock.check()
        if comment_at(text, at) or (text[at] == "#" and at and text[at - 1] == ")" and not escaped(text, at - 1)):
            # After a closing parenthesis it is a comment in bash and may be one in zsh:
            # either way nothing on the rest of the line starts a here-document.
            end = text.find("\n", at)
            at = len(text) if end < 0 else end + 1
            continue
        if text.startswith("((", at) and arithmetic_at(text, at):
            _, at = substitution(text, at)
            continue
        operator = REDIRECTION.match(text, at)
        if operator:
            start = operator.end()
            while start < len(text) and text[start] in " \t":
                start += 1
            end = word_end(text, start)
            yield at, end, operator.group(), text[start:end]
            at = max(end, operator.end())
        else:
            at = max(word_end(text, at), at + 1)


def delimiter(raw):
    """A delimiter must be one complete shell word, not an operator or a broken quote."""
    try:
        tokens = shlex.split(raw)
    except ValueError:
        return None
    return tokens[0] if len(tokens) == 1 else None


def document_bodies(command, position, declarations):
    bodies = []
    for _, _, operator, raw in declarations:
        tag = delimiter(raw)
        expanding = not any(mark in raw for mark in "'\"\\")
        body_start, end = position, len(command)
        while position < len(command):
            Clock.check()
            next_end = command.find("\n", position)
            next_end = len(command) if next_end < 0 else next_end
            line = command[position:next_end]
            if (line.lstrip("\t") if operator == "<<-" else line) == tag:
                end = position
                position = min(next_end + 1, len(command))
                break
            position = min(next_end + 1, len(command))
        bodies.append((command[body_start:end], expanding))
    return position, bodies


def heredocs(command):
    """Remove here-document bodies, retaining whether their delimiters allow expansion.
    Several documents on one command line consume their bodies in declaration order."""
    bodies = []
    while True:
        first = next((item for item in redirections(command)
                      if item[2] in ("<<", "<<-") and delimiter(item[3]) is not None), None)
        if first is None:
            return command, bodies
        line_end = command.find("\n", first[1])
        if line_end < 0:
            return command, bodies
        declarations = [item for item in redirections(command[:line_end])
                        if item[2] in ("<<", "<<-") and delimiter(item[3]) is not None]
        position, more = document_bodies(command, line_end + 1, declarations)
        bodies.extend(more)
        header = command[:line_end]
        for start, end, _, _ in reversed(declarations):
            # `1<<EOF git push`: the descriptor in front belongs to the document, not the command.
            before = start
            while before and header[before - 1].isdigit():
                before -= 1
            if before == 0 or header[before - 1] in " \t;&|(\n":
                start = before
            header = header[:start] + " " + header[end:]
        command = header + "\n" + command[position:]


def document_substitutions(body):
    """An unquoted document expands substitutions even inside literal quote characters.
    Backslashes still escape $, backticks and backslashes, as in a double-quoted word."""
    at = 0
    while at < len(body):
        Clock.check()
        if body[at] == "\\" and at + 1 < len(body) and body[at + 1] in "$`\\\n":
            at += 2
        elif body[at] == "`" or body.startswith("$(", at):
            inner, at = substitution(body, at)
            yield inner
        else:
            at += 1


def substitution(command, index):
    """A substitution or arithmetic group's contents and end. Quoted parentheses and
    here-document bodies don't close a command substitution."""
    if command[index] == "`":
        end = index + 1
        while end < len(command):
            Clock.check()
            if command[end] == "\\":
                end += 2
            elif command[end] == "`":
                break
            else:
                end += 1
        # Inside backticks a backslash is what lets another backtick, or itself, through.
        return re.sub(r"\\([`\\])", r"\1", command[index + 1:end]), end + 1
    if command.startswith("$[", index):
        end = bracket_end(command, index, "[", "]")
        return command[index + 2:max(end - 1, index + 2)], end
    arithmetic = command.startswith(("$((", "(("), index) and arithmetic_at(command, index)
    opening = index if command.startswith("((", index) else index + 1
    depth, start, quote, documents, cases = 1, opening + 1, None, [], []
    position = start
    while position < len(command):
        Clock.check()
        char = command[position]
        if char == "\\" and quote != "'":
            position += 2
            continue
        if quote != "'" and (command.startswith(("$(", "$["), position) or char == "`"):
            _, position = substitution(command, position)
            continue
        if quote:
            if char == quote:
                quote = None
            position += 1
            continue
        if command.startswith("$'", position):
            _, position = ansi_quote(command, position)
            continue
        if char in "'\"":
            quote = char
        elif not arithmetic and CASE_WORD.match(command, position) and COMMAND_PLACE.search(command[start:position]):
            # `$(case x in x) git push;; esac)`: a pattern's parenthesis closes nothing.
            if command[position] == "c":
                cases.append(depth)
            elif cases:
                cases.pop()
            position += 4
            continue
        elif char == ")" and cases and cases[-1] == depth:
            position += 1
            continue
        elif not arithmetic and comment_at(command, position):
            end = command.find("\n", position)
            position = len(command) if end < 0 else end
            continue
        elif not arithmetic and command.startswith("((", position) and arithmetic_at(command, position):
            _, position = substitution(command, position)
            continue
        elif not arithmetic and command.startswith("<<", position):
            item = next(redirections(command[position:]), None)
            if item and item[0] == 0:
                if item[2] in ("<<", "<<-") and delimiter(item[3]) is not None:
                    documents.append(item)
                position += item[1]
                continue
        elif char == "\n" and documents:
            position, _ = document_bodies(command, position + 1, documents)
            documents = []
            continue
        elif char == "(":
            depth += 1
        elif char == ")":
            depth -= 1
            if depth == 0:
                return command[start:position], position + 1
        position += 1
    return command[start:], len(command)


def unquoted(text):
    """The text with everything inside quotes blanked, for looking at its operators. A
    quote with a backslash in front of it is a character, and opens nothing."""
    return re.sub(r"\\[\s\S]|'[^']*'|\"(?:\\.|[^\"\\])*\"", lambda found: " " * len(found.group()), text)


def words(part):
    """One command's words, as the shell would hand them to it."""
    # shlex doesn't understand ANSI-C quoting. Convert only actual $'...' words, keeping
    # their decoded contents quoted so a semicolon in a string never becomes a command.
    # `plain` marks the characters that stand outside every quote and escape.
    converted, plain, quote, at = [], [], None, 0
    while at < len(part):
        Clock.check()
        char = part[at]
        if char == "\\" and quote != "'":
            if at + 1 >= len(part) and quote is None:
                # A backslash with nothing after it is dropped by the shell: `git push\` pushes.
                break
            converted.append(part[at:at + 2])
            plain.extend([False] * len(part[at:at + 2]))
            at += 2
            continue
        if quote is None and part.startswith("$'", at):
            value, at = ansi_quote(part, at)
            converted.append(shlex.quote(value))
            plain.extend([False] * len(converted[-1]))
            continue
        if quote:
            if char == quote:
                quote = None
        elif char in "'\"":
            quote = char
        else:
            converted.append(char)
            plain.append(True)
            at += 1
            continue
        converted.append(char)
        plain.append(False)
        at += 1
    text = "".join(converted)
    if "{" in text and not quote:
        at = text.find("${")
        while at >= 0:
            # The braces of `${name}` and what is inside them aren't a list to spell out.
            end = text.find("}", at)
            end = len(text) if end < 0 else end + 1
            plain[at + 1:end] = [False] * (end - at - 1)
            at = text.find("${", end)
        text = spelled_out(text, plain)
    try:
        return shlex.split(text, comments=False, posix=True)
    except ValueError:
        return text.split()


def spelled_out(text, plain):
    """The text with its brace expansions written out, as the shell does before it reads
    the words: `{git,push}` is `git push`, and `rm {a,b}/x` is `rm a/x b/x`."""
    result, start, count = [], None, [0]
    for at in range(len(text) + 1):
        space = at == len(text) or (plain[at] and text[at].isspace())
        if space and start is not None:
            for word, _ in braced(text[start:at], plain[start:at], count):
                result.append(word)
            start = None
        elif not space and start is None:
            start = at
    return " ".join(result)


def braced(word, plain, count):
    """One word as the words its braces stand for. `${name}` and a brace with neither a
    comma nor a range in it stay as they are."""
    for start, char in enumerate(word):
        Clock.check()
        if char != "{" or not plain[start] or (start and word[start - 1] == "$" and plain[start - 1]):
            continue
        depth, commas, end = 0, [], None
        for at in range(start + 1, len(word)):
            if not plain[at]:
                continue
            if word[at] == "{":
                depth += 1
            elif word[at] == "}":
                if depth == 0:
                    end = at
                    break
                depth -= 1
            elif word[at] == "," and depth == 0:
                commas.append(at)
        if end is None:
            break
        if commas:
            edges = [start] + commas + [end]
            choices = [(word[a + 1:b], plain[a + 1:b]) for a, b in zip(edges, edges[1:])]
        else:
            choices = [(item, [False] * len(item)) for item in sequence(word[start + 1:end])]
            if not choices or not all(plain[start + 1:end]):
                continue
        found = []
        for inner, inner_plain in choices:
            count[0] += 1
            if count[0] > BRACE_LIMIT:
                raise TooLong()
            found.extend(braced(word[:start] + inner + word[end + 1:],
                                plain[:start] + inner_plain + plain[end + 1:], count))
        return found
    return [(word, plain)]


def sequence(inner):
    """What `{1..3}`, `{a..c}` and `{0..10..5}` count through, or nothing."""
    numbers = re.fullmatch(r"(-?\d+)\.\.(-?\d+)(?:\.\.(-?\d+))?", inner)
    letters = re.fullmatch(r"([A-Za-z])\.\.([A-Za-z])(?:\.\.(-?\d+))?", inner)
    if not numbers and not letters:
        return []
    first, last, step = (numbers or letters).groups()
    step = abs(int(step)) if step and int(step) else 1
    first, last = (int(first), int(last)) if numbers else (ord(first), ord(last))
    values = range(first, last + 1, step) if first <= last else range(first, last - 1, -step)
    # A long count (`for i in {1..1000}`) is cut short: what it names is in its first values.
    values = list(values[:64]) + list(values[64:][-1:])
    return [str(value) if numbers else chr(value) for value in values]


def bare(tokens):
    """The words without the assignments and shell keywords in front of them."""
    tokens = list(tokens)
    if tokens and tokens[0] == "function" and "{" in tokens:
        tokens = tokens[tokens.index("{") + 1:]
    while tokens and (ASSIGNMENT.match(tokens[0]) or tokens[0] in KEYWORDS):
        tokens.pop(0)
    return tokens


def unwrapped(tokens, doubts=None):
    """The command without what stands in front of it: assignments, sudo, env and the like.
    An option that may or may not take the next word as its value is noted in doubts."""
    tokens = bare(tokens)
    while tokens:
        first = tokens[0]
        if ASSIGNMENT.match(first) or first in KEYWORDS:
            tokens.pop(0)
        elif os.path.basename(first) in WRAPPERS:
            wrapper = os.path.basename(tokens.pop(0))
            valued = WRAPPER_VALUED.get(wrapper, "")
            while tokens and (tokens[0].startswith("-") or ASSIGNMENT.match(tokens[0])):
                option = tokens.pop(0)
                if option == "--":
                    break
                # `sudo -u bob`, `nice -n 5`, `sudo --user bob`: the option's value isn't the command.
                if tokens and (option in WRAPPER_WORDS.get(wrapper, ()) or option in WRAPPER_LONG_VALUED or
                               (len(option) == 2 and option[1] in valued)):
                    tokens.pop(0)
                elif option.startswith("--") and "=" not in option and option not in WRAPPER_LONG_FLAGS \
                        and doubts is not None:
                    doubts.append(option)
            if wrapper in WRAPPER_COUNTED and len(tokens) > 1 and re.fullmatch(r"\d+(?:\.\d+)?[smhd]?", tokens[0]):
                # `timeout 10 cat`: how long, then the command.
                tokens.pop(0)
        else:
            break
    return tokens


class Guess(list):
    """A command that a wrapper's later words might be: right for a rule about commands,
    which looks everywhere, and no evidence that a file is touched."""


class Command(list):
    """Canonical command words, with git's path context retained for file rules."""
    def __init__(self, tokens, folders=(), work_tree=None, shell=None):
        super().__init__(tokens)
        self.folders = folders
        self.work_tree = work_tree
        # What an alias given on the line itself hands to a shell: `git -c alias.p='!git push' p`.
        self.shell = shell

    def directory(self, cwd):
        for folder in self.folders:
            if folder:
                cwd = absolute(folder, cwd)
        return absolute(self.work_tree, cwd) if self.work_tree is not None else cwd


def named(tokens):
    """A command as the rules compare it: the program by its name alone, and git without
    the options that come before its verb (`git -C here -c a=b push` is `git push`)."""
    tokens = list(tokens)
    if not tokens:
        return tokens
    tokens[0] = os.path.basename(tokens[0]) or tokens[0]
    if tokens[0] == "git":
        at, folders, work_tree, aliases = 1, [], None, {}
        while at < len(tokens) and tokens[at].startswith("-"):
            option = tokens[at]
            value = tokens[at + 1] if at + 1 < len(tokens) else ""
            if option == "-c" and value.lower().startswith("alias.") and "=" in value:
                aliases[value[6:].partition("=")[0]] = value.partition("=")[2]
            elif option == "-C":
                folders.append(value)
            elif option.startswith("-C"):
                folders.append(option[2:])
            elif option == "--work-tree":
                work_tree = value
            elif option.startswith("--work-tree="):
                work_tree = option.partition("=")[2]
            at += 2 if option in GIT_VALUED else 1
        rest, shell = tokens[at:], None
        if rest and rest[0] in aliases:
            # `git -c alias.p=push p` is `git push`.
            meaning = aliases[rest[0]]
            if meaning.startswith("!"):
                shell = " ".join([meaning[1:]] + [shlex.quote(word) for word in rest[1:]])
            else:
                try:
                    rest = shlex.split(meaning) + rest[1:]
                except ValueError:
                    rest = meaning.split() + rest[1:]
        return Command(["git"] + rest, folders, work_tree, shell)
    return tokens


def candidates(part):
    """The commands one piece of a line may be, as word lists: itself, and, behind a
    wrapper, what each later word would start (a wrapper's own options take values this
    doesn't know: `sudo -u bob git push`, `timeout 10 git push`)."""
    raw = bare(words(part))
    if not raw:
        return []
    found = [named(raw)]
    main = unwrapped(raw)
    if main and main != raw:
        found.append(named(main))
    if os.path.basename(raw[0]) in WRAPPERS:
        for at in range(1, min(len(raw), 10)):
            if not raw[at].startswith("-") and not ASSIGNMENT.match(raw[at]):
                found.append(Guess(named(raw[at:])))
    if "$" in part:
        # `$SUDO git push`, `${x}git push`: a variable may hold nothing, and then the rest is the command.
        emptied = [word for word in (VARIABLE.sub("", word) for word in raw) if word]
        if emptied and emptied != raw:
            found.append(Guess(named(emptied)))
            found.append(Guess(named(unwrapped(emptied))))
    unique = []
    for tokens in found:
        if tokens and tokens not in unique:
            unique.append(tokens)
    return unique


def echoed(arguments):
    arguments = list(arguments)
    while arguments and re.fullmatch(r"-[neE]+", arguments[0]):
        arguments.pop(0)
    return " ".join(arguments).replace("\\n", "\n")


def formatted(arguments):
    """What printf writes: its format once for each round of arguments (`printf 'git %s\\n' push`)."""
    arguments = list(arguments)
    if arguments[:1] == ["--"]:
        arguments.pop(0)
    if not arguments:
        return ""
    form, values, lines = arguments[0], arguments[1:], []
    for _ in range(8):
        Clock.check()
        used = len(values)

        def value(found):
            if found.group() == "%%":
                return "%"
            return values.pop(0) if values else ""
        lines.append(re.sub(r"%%|%[-+ #0]*\*?\d*(?:\.\d+)?[a-zA-Z]", value, form))
        if not values or len(values) == used:
            break
    return "".join(lines).replace("\\n", "\n").replace("\\t", " ")


def option_values(arguments, short, long):
    """The values given to one option, however it is written: `-c text`, `-ctext`,
    `--call text`, `--call=text`."""
    found = []
    for at, word in enumerate(arguments):
        following = arguments[at + 1:at + 2]
        if word == long or (word.startswith("-") and not word.startswith("--") and word.endswith(short)):
            found.extend(following)
        elif word.startswith(long + "="):
            found.append(word.partition("=")[2])
        elif word.startswith("-" + short) and len(word) > 2:
            found.append(word[2:])
    return found


def written_out(text):
    """What the commands in a text may print, where that is plain to see: what echo is
    given, any text with a space in it, and here-documents."""
    text, bodies = heredocs(joined(text))
    found = [body for body, _ in bodies]
    parts, _ = split(text)
    for part in parts:
        part, redirected = redirect_commands(part)
        found.extend(tokens[1] for tokens in redirected if tokens[0] == "__stdin__")
        tokens = unwrapped(words(part))
        if tokens and tokens[0] == "echo":
            found.append(echoed(tokens[1:]))
        if tokens and tokens[0] == "printf":
            found.append(formatted(tokens[1:]))
        found.extend(word.replace("\\n", "\n") for word in words(part) if " " in word)
    return found[:8]


def commands_in(command, depth=0):
    """Every command a line would run, as word lists, for deny and ask rules: chains, groups,
    what is substituted, and what is handed to a shell, xargs or find."""
    command = joined(command)
    command, bodies = heredocs(command)
    found, texts, piped_to_shell = [], [], False
    for body, expanding in bodies:
        if expanding:
            texts.extend(document_substitutions(body))
    fed = []
    parts, _ = split(command, texts, fed)
    stdin_texts, printed, built = [], [], []
    for part in parts:
        Clock.check()
        part, redirected = redirect_commands(part)
        found.extend(redirected)
        stdin_texts.extend(tokens[1] for tokens in redirected if tokens[0] == "__stdin__")
        for tokens in candidates(part):
            found.append(tokens)
            if depth >= 4:
                continue
            name, rest = tokens[0], tokens[1:]
            if isinstance(tokens, Command) and tokens.shell:
                texts.append(tokens.shell)
            if isinstance(tokens, Guess):
                # A guess at where a wrapper's command starts; the wrapper itself was looked at.
                pass
            elif name == "env":
                # `env -S 'git push'`: one word, split into a command by env.
                texts.extend(option_values(rest, "S", "--split-string")[:2])
            elif name in ("npx", "bunx", "pnpx"):
                texts.extend(option_values(rest, "c", "--call")[:2])
            elif name in ("su", "runuser"):
                texts.extend((option_values(rest, "c", "--command") +
                              option_values(rest, "c", "--session-command"))[:2])
            elif name == "watch":
                # watch hands its words to `sh -c` as one line.
                texts.append(" ".join(unwrapped(tokens)))
            elif name == "trap" and rest and not rest[0].startswith("-"):
                texts.append(rest[0])
            elif name == "xargs" and len(built) < 2:
                built.append(tokens)
            if name in AWKS and any(re.search(r"system|[|]", word) for word in rest):
                # `awk 'BEGIN { system("git push") }'`: the strings in a program that runs commands.
                texts.extend([text for word in rest for text in awk_strings(word)][:4])
            if name in SHELLS:
                if any(word.startswith("-") and not word.startswith("--") and "c" in word for word in rest):
                    # `bash -lc "git push"`, `bash -c -- 'git push'`: what the text would run.
                    texts.extend([word for word in rest if not word.startswith("-")][:4])
                elif (not [word for word in rest if not word.startswith("-")]
                      or any(word in ("/dev/stdin", "-") for word in rest)
                      or any(word.startswith("-") and not word.startswith("--") and "s" in word for word in rest)):
                    # A shell with nothing to run reads its commands from somewhere else.
                    piped_to_shell = True
            elif name in (".", "source") and (not rest or rest[0] in ("/dev/stdin", "/dev/fd/0", "-")):
                # `. /dev/stdin <<<'git push'`, `source <(echo git push)`.
                piped_to_shell = True
            elif name == "echo":
                printed.append(echoed(rest))
            elif name == "printf":
                printed.append(formatted(rest))
            elif name == "eval":
                texts.append(" ".join(rest))
            elif name == "find":
                for at, word in enumerate(tokens):
                    if word in ("-exec", "-execdir", "-ok"):
                        inner = []
                        for later in tokens[at + 1:]:
                            if later in (";", "+"):
                                break
                            inner.append(later)
                        if inner:
                            texts.append(shlex.join(inner))
    if piped_to_shell:
        # `echo 'git push' | sh`, or a here-document: any text on the line may be the script.
        texts.extend(body for body, _ in bodies)
        texts.extend(stdin_texts + printed)
        for text in fed:
            # `bash <(echo git push)`, `bash < <(echo git push)`: what it prints is the script.
            texts.extend(written_out(text))
        for part in parts:
            # printf and echo -e write "\n" for the end of a line.
            texts.extend(word.replace("\\n", "\n") for word in words(part) if " " in word)
    for tokens in built:
        # `echo push | xargs git`: what is plain to see on its way in becomes the command's last words.
        inner = unwrapped(tokens)
        marks = set(option_values(tokens[1:], "I", "--replace") + option_values(tokens[1:], "J", "--replace")) | {"{}"}
        for text in ([body for body, _ in bodies] + stdin_texts + printed)[:4]:
            fed_in = " ".join(text.split())
            if not inner or not fed_in:
                continue
            texts.append(" ".join([shlex.quote(word) for word in inner] + [fed_in]))
            if any(mark in word for word in inner for mark in marks):
                texts.append(" ".join(fed_in if word in marks else shlex.quote(word) for word in inner))
    if len(texts) > 16 or (texts and depth >= 4):
        raise TooLong()
    for text in texts:
        # $'...' reaches here with its dollar sign.
        found.extend(commands_in(text[1:] if text.startswith("$") else text, depth + 1))
    return found


def short_flags(tokens):
    """The single-letter options in a command, whatever their case (`rm -R` is `rm -r`),
    with the long spellings of the ones rules are written with."""
    letters = set()
    for token in tokens:
        if re.fullmatch(r"-[A-Za-z]+", token):
            letters.update(token[1:].lower())
        elif token.partition("=")[0] in LONG_FLAGS:
            letters.add(LONG_FLAGS[token.partition("=")[0]])
    return letters


def runs(pattern, tokens):
    """Whether a command is the one a deny or ask pattern describes: the same program, and
    the pattern's other words after it in that order. Options in between don't hide it
    (`git -C here push`), and short flags may be split or reordered (`rm -fr`, `rm -r -f`)."""
    wanted = words(pattern)
    if not wanted or not tokens or not fnmatch.fnmatchcase(tokens[0], os.path.basename(wanted[0])):
        return False
    at, rest = 1, wanted[1:]
    if tokens[0] == "git" and rest and not rest[0].startswith("-"):
        # git's verb is the word right after it: `git stash push` isn't `git push`.
        if len(tokens) < 2 or not fnmatch.fnmatchcase(tokens[1], rest[0]):
            return False
        at, rest = 2, rest[1:]
    for word in rest:
        if re.fullmatch(r"-[A-Za-z]+", word):
            if not set(word[1:].lower()) <= short_flags(tokens[1:]):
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
    if len(command) > LARGEST or "\\\n" in command or "$'" in command or '$"' in command:
        return False
    if command.rstrip().endswith("\\"):
        return False
    # Outside single quotes a parenthesis can run something: a subshell, and in zsh (which
    # Claude Code uses on macOS) =(...), *(e:...:) and ${(e)...}, inside double quotes too.
    if "(" in re.sub(r"'[^']*'", "", command):
        return False
    parts, complicated = split(command)
    if complicated or not parts:
        return False
    return all(any(starts(pattern, words(part)) for pattern in patterns) for part in parts)


def loosely(pattern, text):
    """Whether a pattern's words turn up in that order anywhere in a text: for a command
    that couldn't be taken apart. It errs towards stopping."""
    wanted = words(pattern)
    if not wanted:
        return False
    pieces = ["(?<![\\w-])" + re.escape(os.path.basename(word) or word).replace("\\*", "\\S*") + "(?![\\w-])"
              for word in wanted]
    try:
        return re.search(".*?".join(pieces), text, re.DOTALL) is not None
    except re.error:
        return False


def only_reads(tokens):
    """Whether ordinary file operands are inputs. Explicit output options are checked
    separately by written_by_options, so protecting an input doesn't forbid reading it."""
    if not tokens or tokens[0] in ("__read__", "__stdin__"):
        return True
    if tokens[0] in ("for", "select", "[["):
        return True
    if tokens[0] in WRAPPERS:
        doubts = []
        inner = unwrapped(tokens, doubts)
        return inner != tokens and not doubts and only_reads(named(inner))
    if tokens[0] in AWKS:
        return awk_reads(tokens)
    if tokens[0] == "git":
        verb = next((word for word in tokens[1:] if not word.startswith("-")), "")
        return verb in GIT_READERS
    if tokens[0] == "find":
        return not any(word in ("-delete", "-exec", "-execdir", "-ok") for word in tokens)
    if tokens[0] == "sed":
        return not any(re.fullmatch(r"-[A-Za-z]*i.*|--in-place.*", word) for word in tokens)
    return tokens[0] in READERS


def awk_reads(tokens):
    """Whether an awk command can only print: a program given on the line, with nothing in it
    that writes a file or runs a command (`>`, `|`, system) and no option that brings more."""
    at = 1
    while at < len(tokens) and tokens[at].startswith("-") and tokens[at] not in ("-", "--"):
        word = tokens[at]
        if word in ("-F", "-v"):
            at += 2
        elif re.match(r"-[Fv].", word) and not word.startswith("--"):
            at += 1
        else:
            return False
    return not any(re.search(r"[>|@]|system", word) for word in tokens[1:])


def awk_strings(word):
    """The "strings" in an awk program: the files it may write and the commands it may run."""
    return [text.replace('\\"', '"') for text in re.findall(r'"((?:\\.|[^"\\])*)"', word)]


def written_operands(tokens):
    """What a command that isn't a reader could change among the files it names. A copy
    changes where it copies to and only reads the rest."""
    if tokens and tokens[0] in WRAPPERS:
        doubts = []
        inner = unwrapped(tokens, doubts)
        if inner and inner != tokens and not doubts and os.path.basename(inner[0]) == "cp":
            # `sudo -u bob cp here there`: what the wrapper is given, and where the copy goes.
            return named_paths(tokens[:len(tokens) - len(inner)]) + written_operands(named(inner))
        return named_paths(tokens)
    if tokens and tokens[0] == "cp":
        options, operands = file_options(tokens[1:], "tS", {"--target-directory", "--suffix"})
        targets = [value for flag, value in options if flag in ("-t", "--target-directory")]
        if not targets and len(operands) > 1:
            targets = operands[-1:]
        if targets:
            return named_paths(["cp"] + [target for target in targets if not target.startswith("-")])
    return named_paths(tokens)


def file_options(arguments, short_values, long_values):
    """Separate options with values from file operands, including -ovalue and --out=value.
    Short options can be grouped; -- makes all remaining words operands."""
    options, operands, at = [], [], 0
    while at < len(arguments):
        Clock.check()
        word = arguments[at]
        at += 1
        if word == "--":
            operands.extend(arguments[at:])
            break
        if word.startswith("--"):
            flag, equals, value = word.partition("=")
            if flag not in long_values:
                choices = [name for name in long_values if name.startswith(flag)]
                if len(choices) == 1:
                    flag = choices[0]
            if flag in long_values:
                if not equals and at < len(arguments):
                    value = arguments[at]
                    at += 1
                options.append((flag, value))
        elif word.startswith("-") and word != "-":
            for index, flag in enumerate(word[1:], 1):
                if flag in short_values:
                    value = word[index + 1:]
                    if not value and at < len(arguments):
                        value = arguments[at]
                        at += 1
                    options.append(("-" + flag, value))
                    break
        else:
            operands.append(word)
    return options, operands


def written_by_options(tokens):
    """Reader commands that can also name an output file. Other writers (tee, cp, mv,
    in-place sed) already have their named paths checked by only_reads."""
    if tokens[0] in AWKS:
        return [text for word in tokens[1:] for text in awk_strings(word)]
    if tokens[0] == "sort":
        options, _ = file_options(tokens[1:], "koStT", {
            "--output", "--key", "--buffer-size", "--field-separator", "--temporary-directory",
            "--batch-size", "--compress-program", "--files0-from", "--parallel", "--random-source", "--sort",
        })
        return [value for flag, value in options if flag in ("-o", "--output")]
    if tokens[0] == "git":
        options, _ = file_options(tokens[2:], "", {"--output"})
        return [value for _, value in options]
    if tokens[0] == "uniq":
        _, operands = file_options(tokens[1:], "fsw", {"--skip-fields", "--skip-chars", "--check-chars"})
        return [path for path in operands[1:] if path != "-"]
    if tokens[0] == "xxd":
        # Its options are whole words behind one dash (-ps, -r, -cols 8, -c8, -s +4).
        valued = {"-c", "-cols", "-g", "-groupsize", "-l", "-len", "-n", "-name", "-o", "-s", "-seek", "-R"}
        operands, at = [], 1
        while at < len(tokens):
            word = tokens[at]
            at += 1
            if word == "--":
                operands.extend(tokens[at:])
                break
            if word.startswith("-") and word != "-":
                at += 1 if word in valued else 0
            else:
                operands.append(word)
        return operands[1:]
    if tokens[0] == "tree":
        options, _ = file_options(tokens[1:], "oLPITH", {"--filelimit", "--sort", "--charset", "--timefmt"})
        return [value for flag, value in options if flag == "-o"]
    if tokens[0] == "less":
        options, _ = file_options(tokens[1:], "oOPpxyzjtkbh", {"--log-file", "--LOG-FILE", "--pattern", "--prompt"})
        return [value for flag, value in options if flag in ("-o", "-O", "--log-file", "--LOG-FILE")]
    if tokens[0] == "find":
        outputs = {"-fprint", "-fprint0", "-fprintf", "-fls"}
        valued = outputs | {"-name", "-iname", "-path", "-ipath", "-wholename", "-iwholename", "-regex", "-iregex",
                            "-printf", "-newer", "-user", "-group", "-type", "-size", "-maxdepth", "-mindepth"}
        found, at = [], 1
        while at < len(tokens):
            option = tokens[at]
            if option in outputs and at + 1 < len(tokens):
                found.append(tokens[at + 1])
            at += 3 if option == "-fprintf" else 2 if option in valued else 1
        return found
    if tokens[0] == "sed":
        options, operands = file_options(tokens[1:], "ef", {"--expression", "--file"})
        scripts = [value for flag, value in options if flag in ("-e", "--expression")]
        if not options:
            # Without -e the script is the first operand; before it may stand the value of
            # an option that takes one in one sed and not another (`-i ''`, `-l 5`).
            scripts.extend(operands[:2] if operands[:1] and (not operands[0] or operands[0].isdigit())
                           else operands[:1])
        return [path for script in scripts for path in sed_outputs(script)]
    return []


def sed_outputs(script):
    """Find w/W commands and substitution w flags, skipping addresses, replacement text,
    comments and literal text commands. A sed filename runs to the end of its line."""
    def past_delimited(at):
        mark = script[at]
        at += 1
        while at < len(script):
            if script[at] == "\\":
                at += 2
            elif script[at] == mark:
                return at + 1
            else:
                at += 1
        return at

    found, at = [], 0
    while at < len(script):
        Clock.check()
        char = script[at]
        if char.isspace() or char in ";{}!,$+~" or char.isdigit():
            at += 1
            continue
        if char == "/":
            at = past_delimited(at)
            continue
        if char == "s" and at + 1 < len(script):
            # The replacement starts after the pattern, sharing its delimiter.
            at = past_delimited(at + 1)
            at = past_delimited(at - 1) if at <= len(script) else at
            while at < len(script) and (script[at] in "gpIiMm" or script[at].isdigit()):
                at += 1
            while at < len(script) and script[at] in " \t":
                at += 1
            if at >= len(script) or script[at] not in "wW":
                continue
            char = script[at]
        if char in "wW":
            end = script.find("\n", at)
            end = len(script) if end < 0 else end
            path = script[at + 1:end].strip()
            if path:
                found.append(path)
            at = end
        elif char in "#aicr":
            end = script.find("\n", at)
            end = len(script) if end < 0 else end
            # `a\` and the lines after it are text to add, each but the last ending in a backslash.
            while char in "aic" and script[at:end].rstrip().endswith("\\") and end < len(script):
                at = end + 1
                end = script.find("\n", at)
                end = len(script) if end < 0 else end
            at = end + 1
        elif char == "y" and at + 1 < len(script):
            at = past_delimited(at + 1)
            at = past_delimited(at - 1) if at <= len(script) else at
        else:
            at += 1
    return found


# Paths

def absolute(path, cwd):
    path = os.path.expanduser(path)
    if not os.path.isabs(path):
        path = os.path.join(cwd or "/", path)
    return os.path.normpath(path)


def names(pattern, path, cwd):
    """Whether a path pattern covers a file. A plain name ("migrations", ".env", "*.sql")
    covers any file or folder of that name on the way to it; a pattern with a slash is a
    place: from the root or home when it starts there, otherwise anywhere in the path.
    Capitals don't matter, as they don't to a Mac's disk."""
    pattern = pattern.strip()
    if not pattern or len(pattern) > 300 or pattern.count("*") > 12:
        return False
    full = absolute(path, cwd).lower()
    if "/" not in pattern.rstrip("/"):
        plain = pattern.rstrip("/").lower()
        for piece in full.split("/"):
            if not piece:
                continue
            if fnmatch.fnmatchcase(piece, plain):
                return True
            # Asked for by a pattern of its own (`.e*`, a Glob for "*.env"): one that would
            # take in the protected name.
            if piece.strip("*") and re.search(r"[*?\[]", piece) and not re.search(r"[*?\[]", plain) \
                    and fnmatch.fnmatchcase(plain, piece):
                return True
        return False
    anchored = pattern.startswith(("/", "~"))
    place = re.sub(r"(?:\*\*/?){2,}", "**/", os.path.expanduser(pattern).rstrip("/")).lower()
    expression = "".join(
        ".*" if piece == "**" else "[^/]*" if piece == "*" else "[^/]" if piece == "?" else re.escape(piece)
        for piece in re.split(r"(\*\*|\*|\?)", place))
    return re.fullmatch(("" if anchored else "(?:.*/)?") + expression + "(?:/.*)?", full) is not None


def holds(pattern, path, cwd, roots):
    """Whether an allow pattern covers a file, by where the file really is: a link inside
    an allowed folder that leads out of it takes the file out with it. A pattern that
    starts at the root or home is that place. Any other is a place in the folders the
    agent is working in (roots), so a folder of the same name elsewhere isn't covered."""
    actual = os.path.realpath(absolute(path, cwd))
    pattern = pattern.strip()
    if pattern.startswith(("/", "~")):
        return names(pattern, actual, "/") or names(real_place(pattern), actual, "/")
    for root in roots:
        root = root.rstrip("/") + "/"
        if actual[:len(root)].lower() == root.lower() and names(pattern, "/" + actual[len(root):], "/"):
            return True
    return False


def real_place(pattern):
    """A pattern from the root or home with the links in its fixed part followed, as a
    file's own are: `/tmp/out/*.txt` is `/private/tmp/out/*.txt`."""
    pieces = os.path.expanduser(pattern).split("/")
    fixed = next((at for at, piece in enumerate(pieces) if re.search(r"[*?\[]", piece)), len(pieces))
    return "/".join([os.path.realpath("/".join(pieces[:fixed]) or "/").rstrip("/")] + pieces[fixed:])


def globbed(full):
    """The files a pattern matches on disk, found a folder at a time with an eye on the
    clock: a pattern that matches little (`/*/*/*/*/x`) would otherwise search the disk."""
    found = ["/"]
    for piece in filter(None, full.split("/")):
        if not re.search(r"[*?\[]", piece):
            found = [os.path.join(base, piece) for base in found]
            continue
        matched = []
        for base in found:
            try:
                with os.scandir(base) as entries:
                    for entry in entries:
                        Clock.check()
                        # A name that starts with a dot is found only by a pattern that does.
                        if fnmatch.fnmatchcase(entry.name, piece) and \
                                (piece.startswith(".") or not entry.name.startswith(".")):
                            matched.append(entry.path)
            except OSError:
                continue
        found = matched
    hits = []
    for hit in found:
        Clock.check()
        if os.path.lexists(hit):
            hits.append(hit)
            if len(hits) > 200:
                break
    return hits


def inside(path, cwd, whole):
    """What a path stands for beyond itself: the files a pattern in it matches on disk, and
    for a command that takes a whole folder, what is in the folder. Bounded: a look, not a
    search of the disk."""
    full = absolute(path, cwd)
    found = []
    try:
        if re.search(r"[*?\[]", full):
            found.extend(globbed(full))
        if whole:
            seen = 0
            for folder in [full] + found[:20]:
                if not os.path.isdir(folder) or os.path.islink(folder):
                    continue
                for base, folders, files in os.walk(folder):
                    Clock.check()
                    folders[:] = [name for name in folders if name not in (".git", "node_modules")]
                    found.extend(os.path.join(base, name) for name in folders + files)
                    seen += len(folders) + len(files)
                    if seen > 4000:
                        return found
    except OSError:
        pass
    return found


def redirect_commands(part):
    """Take actual redirections out before shlex removes quoting information. Represent
    their targets as separate reads/writes, including a command made only of redirections."""
    found = []
    for start, end, operator, raw in reversed(list(redirections(part))):
        spelled = words(raw)
        name = "".join(spelled)
        duplicate = operator in (">&", "<&") and re.fullmatch(r"\d+-?|-", name)
        if operator == "<<<":
            found.append(["__stdin__", name])
        if name and name != "/dev/null" and not duplicate and operator not in ("<<", "<<-", "<<<"):
            # `> {a,b}` is two files to zsh.
            for target in reversed(spelled if len(spelled) > 1 else [name]):
                found.append(["__write__" if ">" in operator else "__read__", target])
        # A descriptor immediately before an operator isn't a command or an argument.
        before = start
        while before and part[before - 1].isdigit():
            before -= 1
        if before == 0 or part[before - 1].isspace():
            start = before
        part = part[:start] + " " + part[end:]
    return part, list(reversed(found))


def named_paths(tokens):
    """What in a command could be a file: every word that isn't an option, and the value of
    an --option=value."""
    found = []
    home = os.path.expanduser("~")
    for token in tokens[1:]:
        if token.startswith("-"):
            _, separator, value = token.partition("=")
            if not separator:
                continue
            token = value
        if not token or re.fullmatch(r"(?:\d*|&)[|&;<>]+.*", token):
            continue
        token = token.replace("${HOME}", home).replace("$HOME", home)
        found.append(token)
        # `dd if=.env`, `git show HEAD:.env`: the file is the last part of the word.
        for separator in ("=", ":"):
            if separator in token and not token.startswith(("/", "~", ".")):
                found.append(token.rpartition(separator)[2])
    return [name for name in found if name]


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
        # A tool of the agent's own. One that only ends in a known name (`mcp__x__Write`)
        # is somebody else's: it can be stopped like the real one, never vouched for.
        self.own = self.tool == short
        cwd = arguments.get("workdir") or arguments.get("cwd") or payload.get("cwd")
        self.cwd = cwd if isinstance(cwd, str) and cwd else os.getcwd()
        # Where the agent is working, as the agent's program says, not the tool's arguments.
        session = payload.get("cwd")
        self.session = session if isinstance(session, str) and session else os.getcwd()
        self.command = None
        self.writes, self.reads = [], []
        raw = arguments.get("command", arguments.get("cmd"))
        if short in SHELL_TOOLS and isinstance(raw, (str, list)):
            self.command = raw if isinstance(raw, str) else self.line(strings(raw))
        files = [value for key in PATH_KEYS for value in strings(arguments.get(key))]
        if short in READ_TOOLS:
            # Where a search looks: the files its glob names, and for Glob its pattern.
            files += strings(arguments.get("glob")) + strings(arguments.get("include"))
            if short in GLOB_TOOLS:
                files += strings(arguments.get("pattern"))
        patched = patch_files(arguments)
        if short in READ_TOOLS:
            self.reads = files
        elif short in WRITE_TOOLS or patched:
            self.writes = files + patched
        if self.command and "*** Begin Patch" in self.command:
            self.writes += PATCH_FILE.findall(self.command)

    @staticmethod
    def line(argv):
        """Codex's ["bash", "-lc", "the command"] is the command; any other list is one line."""
        if len(argv) == 3 and os.path.basename(argv[0]) in SHELLS and re.fullmatch(r"-[a-z]*c[a-z]*", argv[1]):
            return argv[2]
        return shlex.join(argv)

    def ran(self):
        """The commands in the line, taken apart once. None when that couldn't be done in
        time, and the line is to be searched as text."""
        if not hasattr(self, "_ran"):
            try:
                if len(self.command) > LARGEST:
                    raise TooLong()
                self._ran = commands_in(self.command)
            except (TooLong, RecursionError):
                self._ran = None
        return self._ran

    @property
    def summary(self):
        if self.command is not None:
            return self.command
        return ", ".join(self.writes or self.reads) or self.tool


def applies(rule, request):
    projects = strings(rule.get("projects"))
    if not projects:
        return True
    def place(path):
        # /tmp is /private/tmp, and capitals don't tell folders apart on a Mac.
        return os.path.realpath(absolute(path, "/")).lower()
    here = place(request.cwd)
    return any(here == there or here.startswith(there.rstrip("/") + "/") for there in map(place, projects))


def matches(rule, request):
    """Whether a rule speaks about this request."""
    if not applies(rule, request):
        return False
    verdict = rule["verdict"]
    commands = strings(rule.get("commands"))
    paths = strings(rule.get("paths"))
    reading = rule.get("reads") is True
    if verdict == "allow" and not request.own:
        return False
    if request.command is not None:
        if verdict == "allow":
            return bool(commands) and allowed(commands, request.command)
        ran = request.ran()
        if ran is None:
            # Too large or too tangled to take apart: stopped if it so much as mentions it.
            text = request.command.lower()
            return any(loosely(pattern, request.command) for pattern in commands) or \
                any(pattern.strip("*/ ").lower() in text for pattern in paths if pattern.strip("*/ "))
        if any(runs(pattern, tokens) for pattern in commands for tokens in ran):
            return True
        cwd, loops = request.cwd, {}
        for tokens in ran if paths else []:
            if tokens[0] == "cd" and len(tokens) > 1 and not tokens[-1].startswith("-"):
                # What comes after `cd there &&` happens there.
                cwd = absolute(named_paths(tokens)[0] if named_paths(tokens) else tokens[-1], cwd)
            here = tokens.directory(cwd) if isinstance(tokens, Command) else cwd
            if isinstance(tokens, Guess):
                continue

            def looped(found):
                # `for f in migrations/*; do rm $f; done`: $f is each of those in what follows.
                return found + [path.replace(form, value) for path in found for name, values in loops.items()
                                for form in ("${" + name + "}", "$" + name) if form in path for value in values]
            touched = looped(written_by_options(tokens))
            if tokens[0] in ("for", "select") and "in" in tokens[2:3]:
                loops[tokens[1]] = tokens[3:43]
            if reading or not only_reads(tokens):
                direct = looped(named_paths(tokens) if reading else written_operands(tokens))
                touched = touched + direct
                for path in direct[:40]:
                    touched = touched + inside(path, here, tokens[0] in REMOVERS)
            if any(names(pattern, path, here) for pattern in paths for path in touched):
                return True
    if verdict == "allow":
        # An Allow about reading ("allow reading docs") lets nothing be changed; one about
        # changing files lets them be read as well.
        touched = request.reads + ([] if reading else request.writes)
        if not touched or not paths:
            return False
        roots = [os.path.realpath(absolute(folder, "/"))
                 for folder in [request.session] + strings(rule.get("projects"))]
        # Allowed only when every file is covered.
        return all(any(holds(pattern, path, request.cwd, roots) for pattern in paths) for path in touched)
    touched = request.writes + (request.reads if reading else [])
    if not touched or not paths:
        return False
    # A pattern for files (a Glob for ".e*") stands for the files it finds.
    try:
        for path in touched[:40]:
            if re.search(r"[*?\[]", path):
                touched = touched + inside(path, request.cwd, False)
    except TooLong:
        # Too wide to look through in time: stopped if it so much as mentions the rule's files.
        if any(pattern.strip("*/ ").lower() in path.lower()
               for pattern in paths if pattern.strip("*/ ") for path in touched):
            return True
    # Stopped as soon as one file is covered.
    return any(names(pattern, path, request.cwd) for pattern in paths for path in touched)


def decide(payload, rules):
    """The strictest rule that speaks about this request: {"verdict", "rule", "id"}, or None."""
    if not rules or not isinstance(payload, dict):
        return None
    request = Request(payload)
    Clock.start()
    best = None
    for rule in rules:
        try:
            hit = matches(rule, request)
        except TooLong:
            # Out of time part-way through: an allow can't be vouched for, a stop still can.
            request._ran = None
            try:
                hit = rule["verdict"] != "allow" and matches(rule, request)
            except Exception:  # noqa: BLE001
                hit = False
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
                # Swapped in whole, so another hook writing now finds one file or the other.
                shorter = path.with_name(f"log.{os.getpid()}.tmp")
                descriptor = os.open(shorter, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
                with os.fdopen(descriptor, "wb") as stream:
                    stream.write(kept[kept.find(b"\n") + 1:])
                os.replace(shorter, path)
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
