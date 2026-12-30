#!/bin/bash
# The lint and script checks, as CI runs them: the whole of each, not only what you changed
# (check.sh is the quick one for that).
#
#   ./ci-checks.sh              all six: SwiftLint, the editor scripts, the phone and glasses
#                               apps, the shell scripts' syntax, the Python files and their
#                               tests, the ratchets. CI runs this on macOS, and that is the check.
#   ./ci-checks.sh --portable   the ones that don't need a Mac, for CI's early answer on Linux:
#                               the Node checks and tests, the Python files, the ratchets, and
#                               the Python tests that pass anywhere. Seven test files start the
#                               shell scripts or macOS's own tools (MAC_ONLY below); they are
#                               left to the macOS run, which runs every one.
#
# Every check runs even after one has failed, so one run names everything that is wrong.
# SWIFTLINT=<path> uses that SwiftLint instead of downloading the pinned release.
set -u
cd "$(dirname "$0")" || exit 2

portable=0
case "${1:-}" in
  "") ;;
  --portable) portable=1 ;;
  -h|--help) sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
  *) printf 'Unknown option: %s\n' "$1" >&2; exit 2 ;;
esac

work=${RUNNER_TEMP:-$(mktemp -d)} || exit 2
# Python's compiled copies go beside the logs, not into agent-hooks/: the app is built from
# that folder, in the same job, while these checks run.
export PYTHONPYCACHEPREFIX="$work/pycache"
failed=()
began=$(date +%s)
step() { printf '\n== %s (at %ss)\n' "$1" "$(( $(date +%s) - began ))"; }
ran() { if [ "$1" -ne 0 ]; then failed+=("$2"); printf 'FAILED: %s\n' "$2"; fi; }

step "What runs these"
uname -sr
node --version
python3 --version

# The runner image doesn't carry SwiftLint; this is the release used locally. The checksum is
# that release's portable_swiftlint.zip as GitHub lists it: change both together, so a download
# that isn't that file is never unpacked and run.
SWIFTLINT_VERSION=0.65.1
SWIFTLINT_SHA256=c1e429b0599cf1b516f369a2d9ec04eaf0e436f3c12b637df8851fa52ff694d0
swiftlint_check() {
  local tool=${SWIFTLINT:-}
  if [ -z "$tool" ]; then
    curl -fsSL --retry 3 -o "$work/swiftlint.zip" \
      "https://github.com/realm/SwiftLint/releases/download/$SWIFTLINT_VERSION/portable_swiftlint.zip" || return 1
    echo "$SWIFTLINT_SHA256  $work/swiftlint.zip" | shasum -a 256 -c - || return 1
    mkdir -p "$work/swiftlint" && unzip -q -o "$work/swiftlint.zip" -d "$work/swiftlint" || return 1
    tool=$work/swiftlint/swiftlint
  fi
  "$tool" version || return 1
  ( cd macos && "$tool" lint --quiet )
}

editor_scripts() {
  local status=0 f
  # One at a time: given several files, node checks only the first.
  for f in macos/EditorWeb/*.js macos/EditorWebTests/*.js; do node --check "$f" || status=1; done
  node --test macos/EditorWebTests/*.test.js || status=1
  return $status
}

phone_and_glasses() {
  local status=0 f
  for f in macos/PhoneWeb/*.js macos/PhoneWeb/test/*.mjs macos/PhoneWeb/glasses/*.js macos/PhoneWeb/glasses/test/*.js; do
    node --check "$f" || status=1
  done
  # macOS's own sh is the one the script is run with.
  if [ "$portable" = 0 ]; then sh -n macos/PhoneWeb/glasses/pack/pack.sh || status=1; fi
  node --test macos/PhoneWeb/test/*.test.mjs macos/PhoneWeb/glasses/test/*.test.js || status=1
  return $status
}

shell_scripts() {
  # Every script by its shebang: the hooks and commands in agent-hooks/, and the scripts at
  # the root (release.sh is zsh). macOS's bash is 3.2, which is what users run them with.
  local status=0 f
  for f in agent-hooks/* ./*.sh; do
    [ -f "$f" ] || continue
    case "$(head -n 1 "$f")" in
      '#!/bin/bash'* | '#!/usr/bin/env bash'*) echo "bash -n $f"; bash -n "$f" || status=1 ;;
      '#!/bin/zsh'* | '#!/usr/bin/env zsh'*) echo "zsh -n $f"; zsh -n "$f" || status=1 ;;
    esac
  done
  return $status
}

python_files() { python3 -m py_compile agent-hooks/*.py; }

# The Python tests that only pass on a Mac: they run bash 3.2 scripts, or ps, lsof, security
# and the like as macOS has them. On Linux they are named and left out; on macOS nothing is.
# A new test file is run in both places unless it is added here.
MAC_ONLY="agent-hooks/test_agent_command.py agent-hooks/test_codex_hook.py agent-hooks/test_local_codex.py
agent-hooks/test_localhost.py agent-hooks/test_sim_command.py test_ci_unit_tests.py test_release_checks.py"

python_tests() {
  # Every test file there is, so a new one can't be left out: three at a time, the largest
  # first, each one's output kept together. xargs fails if any of them did.
  # shellcheck disable=SC2012,SC2016
  ls -S agent-hooks/test_*.py test_*.py | while IFS= read -r file; do
    if [ "$portable" = 1 ] && printf '%s\n' $MAC_ONLY | grep -qxF "$file"; then
      echo "left to macOS: $file" >&2
    else
      echo "$file"
    fi
  done | LOGS="$work" xargs -P 3 -I{} bash -c '
    log="$LOGS/$(basename "$1").log"
    status=0
    python3 "$1" > "$log" 2>&1 || status=1
    printf "%s\n%s\n" "== $1 (exit $status)" "$(cat "$log")"
    exit "$status"
  ' _ {}
}

if [ "$portable" = 0 ]; then
  step "SwiftLint"
  swiftlint_check; ran $? "SwiftLint"
fi

step "Editor scripts"
editor_scripts; ran $? "editor scripts"

step "Phone and glasses apps"
phone_and_glasses; ran $? "phone and glasses apps"

if [ "$portable" = 0 ]; then
  step "Shell scripts"
  shell_scripts; ran $? "shell scripts"
fi

step "Python"
python_files; ran $? "Python files"
python_tests; ran $? "Python tests"

step "Ratchets"
python3 ratchets.py; ran $? "ratchets"

printf '\n== Done (after %ss)\n' "$(( $(date +%s) - began ))"
if [ ${#failed[@]} -gt 0 ]; then
  ( IFS=,; printf 'FAILED: %s\n' "${failed[*]}" )
  exit 1
fi
echo "All of them passed."
