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

It is a guard against an agent doing the wrong thing by habit, not a sandbox: a command
hidden inside a script the agent writes and runs is not seen.

As a program: `flight_rules.py <agent>` reads a pre-tool hook payload on stdin and prints
{"verdict", "rule", "reason"} when a rule applies, and nothing when none does.
"""
import fnmatch
import glob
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
            "unbuffer", "chronic", "xargs", "nocorrect", "exec", "script", "chrt", "taskpolicy"}
# Shell grammar in front of a command: `then git push`, `! git push`, `{ git push; }`.
KEYWORDS = {"if", "then", "else", "elif", "fi", "do", "done", "while", "until", "!", "{", "}", "coproc", "function"}
SHELLS = {"sh", "bash", "zsh", "dash", "ksh", "fish"}
# Commands that take a whole folder with them: what is inside it counts as named.
REMOVERS = {"rm", "rmdir", "mv", "trash", "shred", "unlink"}
# Long spellings of the short flags rules are written with.
LONG_FLAGS = {"--recursive": "r", "--force": "f", "--delete": "d"}
GIT_VALUED = {"-C", "-c", "--git-dir", "--work-tree", "--namespace", "--super-prefix", "--config-env"}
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
REDIRECTION = re.compile(r"&>>?|>>[|!]?|>[|&!]?|<<<|<<-?|<>|<&|<")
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
    except Exception:  # noqa: BLE001 - not there, not JSON, nested past what Python will read
        return []
    rules = saved.get("rules") if isinstance(saved, dict) else None
    if not isinstance(rules, list):
        return []
    return [rule for rule in rules
            if isinstance(rule, dict) and isinstance(rule.get("verdict"), str) and rule["verdict"] in STRICTNESS]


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

def split(command):
    """A command line as its separate commands, and whether it does anything an allow rule
    can't vouch for (a substitution, a redirection into a file, quotes that don't close).
    Commands inside $(...) and backticks are returned as commands of their own."""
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
        elif char in "()":
            # A subshell, or one of zsh's ways to run something from inside a word.
            parts.append("".join(current))
            current = []
            complicated = True
        elif redirect := REDIRECTION.match(command, index):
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
    for inner in nested:
        more, _ = split(inner)
        result.extend(more)
    return result, complicated


def word_end(text, start):
    """The end of a shell word, keeping quotes and escaped spaces together."""
    quote, at = None, start
    while at < len(text):
        Clock.check()
        char = text[at]
        if char == "\\" and quote != "'":
            at += 2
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


def heredocs(command):
    """Remove here-document bodies, retaining whether their delimiters allow expansion.
    Several documents on one command line consume their bodies in declaration order."""
    bodies = []
    while True:
        first = next((item for item in redirections(command) if item[2] in ("<<", "<<-")), None)
        if first is None:
            return command, bodies
        line_end = command.find("\n", first[1])
        if line_end < 0:
            return command, bodies
        declarations = [item for item in redirections(command[:line_end]) if item[2] in ("<<", "<<-")]
        position = line_end + 1
        for _, _, operator, raw in declarations:
            tag = "".join(words(raw))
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
        header = command[:line_end]
        for start, end, _, _ in reversed(declarations):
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
    """The text inside the $(...), <(...) or `...` that starts at index, and where it ends."""
    if command[index] == "`":
        end = command.find("`", index + 1)
        end = len(command) if end < 0 else end
        return command[index + 1:end], end + 1
    depth, start = 0, index + 2
    position = index + 1
    while position < len(command):
        Clock.check()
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


def bare(tokens):
    """The words without the assignments and shell keywords in front of them."""
    tokens = list(tokens)
    while tokens and (ASSIGNMENT.match(tokens[0]) or tokens[0] in KEYWORDS):
        tokens.pop(0)
    return tokens


def unwrapped(tokens):
    """The command without what stands in front of it: assignments, sudo, env and the like."""
    tokens = bare(tokens)
    while tokens:
        first = tokens[0]
        if ASSIGNMENT.match(first) or first in KEYWORDS:
            tokens.pop(0)
        elif os.path.basename(first) in WRAPPERS:
            tokens.pop(0)
            while tokens and (tokens[0].startswith("-") or ASSIGNMENT.match(tokens[0])):
                tokens.pop(0)
        else:
            break
    return tokens


def named(tokens):
    """A command as the rules compare it: the program by its name alone, and git without
    the options that come before its verb (`git -C here -c a=b push` is `git push`)."""
    tokens = list(tokens)
    if not tokens:
        return tokens
    tokens[0] = os.path.basename(tokens[0]) or tokens[0]
    if tokens[0] == "git":
        at = 1
        while at < len(tokens) and tokens[at].startswith("-"):
            at += 2 if tokens[at] in GIT_VALUED else 1
        tokens = ["git"] + tokens[at:]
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
                found.append(named(raw[at:]))
    unique = []
    for tokens in found:
        if tokens and tokens not in unique:
            unique.append(tokens)
    return unique


def commands_in(command, depth=0):
    """Every command a line would run, as word lists, for deny and ask rules: chains, groups,
    what is substituted, and what is handed to a shell, xargs or find."""
    command = command.replace("\\\n", "")
    command, bodies = heredocs(command)
    found, texts, piped_to_shell = [], [], False
    for body, expanding in bodies:
        if expanding:
            texts.extend(document_substitutions(body))
    parts, _ = split(command)
    for part in parts:
        Clock.check()
        part, redirected = redirect_commands(part)
        found.extend(redirected)
        for tokens in candidates(part):
            found.append(tokens)
            if depth >= 4:
                continue
            name, rest = tokens[0], tokens[1:]
            if name in SHELLS:
                if any(word.startswith("-") and not word.startswith("--") and "c" in word for word in rest):
                    # `bash -lc "git push"`, `bash -c -- 'git push'`: what the text would run.
                    texts.extend([word for word in rest if not word.startswith("-")][:4])
                elif not [word for word in rest if not word.startswith("-")]:
                    # A shell with nothing to run reads its commands from somewhere else.
                    piped_to_shell = True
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
        for part in parts:
            # printf and echo -e write "\n" for the end of a line.
            texts.extend(word.replace("\\n", "\n") for word in words(part) if " " in word)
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
    if len(command) > LARGEST or "\\\n" in command:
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
    if not tokens or tokens[0] == "__read__":
        return True
    if tokens[0] == "git":
        verb = next((word for word in tokens[1:] if not word.startswith("-")), "")
        return verb in GIT_READERS
    if tokens[0] == "find":
        return not any(word in ("-delete", "-exec", "-execdir", "-ok") for word in tokens)
    if tokens[0] == "sed":
        return not any(re.fullmatch(r"-[A-Za-z]*i.*|--in-place.*", word) for word in tokens)
    return tokens[0] in READERS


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
    return []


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


def inside(path, cwd, whole):
    """What a path stands for beyond itself: the files a pattern in it matches on disk, and
    for a command that takes a whole folder, what is in the folder. Bounded: a look, not a
    search of the disk."""
    full = absolute(path, cwd)
    found = []
    try:
        if re.search(r"[*?\[]", full):
            for at, hit in enumerate(glob.iglob(full)):
                found.append(hit)
                if at >= 200:
                    break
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
        name = "".join(words(raw))
        duplicate = operator in (">&", "<&") and re.fullmatch(r"\d+-?|-", name)
        if name and name != "/dev/null" and not duplicate and operator not in ("<<", "<<-", "<<<"):
            found.append(["__write__" if ">" in operator else "__read__", name])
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
        cwd = arguments.get("workdir") or arguments.get("cwd") or payload.get("cwd")
        self.cwd = cwd if isinstance(cwd, str) and cwd else os.getcwd()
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
        cwd = request.cwd
        for tokens in ran if paths else []:
            if tokens[0] == "cd" and len(tokens) > 1 and not tokens[-1].startswith("-"):
                # What comes after `cd there &&` happens there.
                cwd = absolute(named_paths(tokens)[0] if named_paths(tokens) else tokens[-1], cwd)
            touched = written_by_options(tokens)
            if reading or not only_reads(tokens):
                direct = named_paths(tokens)
                touched = touched + direct
                for path in direct[:40]:
                    touched = touched + inside(path, cwd, tokens[0] in REMOVERS)
            if any(names(pattern, path, cwd) for pattern in paths for path in touched):
                return True
    touched = request.writes + (request.reads if reading or verdict == "allow" else [])
    if not touched or not paths:
        return False
    if verdict != "allow":
        # A pattern for files (a Glob for ".e*") stands for the files it finds.
        for path in touched[:40]:
            if re.search(r"[*?\[]", path):
                touched = touched + inside(path, request.cwd, False)
    covered = [any(names(pattern, path, request.cwd) for pattern in paths) for path in touched]
    # Allowed only when every file is covered; stopped as soon as one is.
    return all(covered) if verdict == "allow" else any(covered)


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
