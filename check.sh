#!/bin/bash
# Checks what you changed, and only that.
#
#   ./check.sh            the ratchets, SwiftLint on the Swift files you changed, a syntax check of
#                         the scripts you changed, and the script tests if agent-hooks/ changed
#   ./check.sh --tests    also the app's unit test suites for the files you changed
#   ./check.sh --build    also a ReleaseLocal build of the app
#   ./check.sh --base <ref>   compare with <ref> (origin/dev unless said)
#
# "Changed" is everything that differs from where your branch left the base, committed or not.
# CI runs the whole of each check; this is the quick one to run before you push.
set -u
cd "$(dirname "$0")" || exit 2

base=origin/dev tests=0 build=0
while [ $# -gt 0 ]; do
  case "$1" in
    --tests) tests=1 ;;
    --build) build=1 ;;
    --base) shift; base=${1:?--base needs a ref} ;;
    -h|--help) sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) printf 'Unknown option: %s\n' "$1" >&2; exit 2 ;;
  esac
  shift
done

fork=$(git merge-base HEAD "$base" 2>/dev/null) || { printf 'check: no such base: %s\n' "$base" >&2; exit 2; }
changed=()
while IFS= read -r file; do
  [ -f "$file" ] && changed+=("$file")
done < <( { git diff --name-only "$fork"; git ls-files --others --exclude-standard; } | sort -u)

failed=()
step() { printf '\n== %s\n' "$1"; }
ran() { if [ "$1" -ne 0 ]; then failed+=("$2"); fi; }

if [ ${#changed[@]} -eq 0 ]; then echo "Nothing differs from $base."; fi

step "Ratchets"
python3 ratchets.py; ran $? "ratchets"

swift=() scripts=() hooks=0
for file in ${changed[@]+"${changed[@]}"}; do
  case "$file" in
    macos/*.swift) swift+=("${file#macos/}") ;;
  esac
  case "$file" in
    agent-hooks/*) hooks=1 ;;
  esac
  case "$file" in
    macos/EditorWeb/*.js|agent-hooks/*|*.sh|*.py) scripts+=("$file") ;;
  esac
done

if [ ${#swift[@]} -gt 0 ]; then
  step "SwiftLint (${#swift[@]} files)"
  if command -v swiftlint >/dev/null 2>&1; then
    ( cd macos && swiftlint lint --quiet "${swift[@]}" ); ran $? "swiftlint"
  else
    echo "swiftlint isn't installed (brew install swiftlint)."; failed+=("swiftlint")
  fi
fi

if [ ${#scripts[@]} -gt 0 ]; then
  step "Scripts (${#scripts[@]} files)"
  for file in "${scripts[@]}"; do
    case "$file" in
      *.js) node --check "$file"; ran $? "$file" ;;
      *.py) python3 -m py_compile "$file"; ran $? "$file" ;;
      *) case "$(head -n 1 "$file")" in
           '#!/bin/bash'*|'#!/usr/bin/env bash'*) bash -n "$file"; ran $? "$file" ;;
           '#!/bin/zsh'*|'#!/usr/bin/env zsh'*) zsh -n "$file"; ran $? "$file" ;;
         esac ;;
    esac
  done
fi

if [ "$hooks" = 1 ]; then
  step "Script tests"
  for test in agent-hooks/test_*.py; do
    python3 "$test" >/dev/null 2>&1; status=$?
    printf '%s %s\n' "$([ $status -eq 0 ] && echo ok || echo FAILED)" "$test"; ran $status "$test"
  done
fi
for file in ${changed[@]+"${changed[@]}"}; do
  case "$file" in ratchets.py|test_ratchets.py) step "Ratchet tests"; python3 test_ratchets.py 2>&1 | tail -1; ran "${PIPESTATUS[0]}" "test_ratchets.py"; break ;; esac
done

# The test suites for what changed: a changed test file's own suites, and the suite named
# for a changed source file (Foo.swift is tested by FooTests).
suites=()
for file in ${swift[@]+"${swift[@]}"}; do
  case "$file" in
    Tests/*) while IFS= read -r name; do suites+=("$name"); done < <(sed -n 's/^\(final class\|struct\|class\) \([A-Za-z0-9_]*Tests\)\b.*/\2/p' "macos/$file") ;;
    Sources/*) name=$(basename "$file" .swift)Tests
               if grep -rqsE "^(final class|struct|class) $name\b" macos/Tests; then suites+=("$name"); fi ;;
  esac
done
if [ ${#suites[@]} -gt 0 ]; then
  only=()
  while IFS= read -r name; do only+=("-only-testing:GhosttyTests/$name"); done < <(printf '%s\n' "${suites[@]}" | sort -u)
  step "Unit tests for what changed: $(printf '%s\n' "${suites[@]}" | sort -u | tr '\n' ' ')"
  if [ "$tests" = 1 ]; then
    home=$(mktemp -d)
    ( cd macos && TEST_RUNNER_TELLURION_TEST_HOME="$home" xcodebuild test -project Ghostty.xcodeproj -scheme Ghostty \
        SYMROOT="$PWD/build" ARCHS=arm64 ONLY_ACTIVE_ARCH=YES "${only[@]}" 2>&1 \
        | grep -E "failed on|error:|\*\* TEST" | sort -u | tail -20; exit "${PIPESTATUS[0]}" ); ran $? "unit tests"
  else
    echo "Not run. ./check.sh --tests runs them (a minute or more)."
  fi
fi

if [ "$build" = 1 ]; then
  step "Build"
  ( cd macos && xcodebuild -project Ghostty.xcodeproj -scheme Ghostty -configuration ReleaseLocal SYMROOT="$PWD/build" \
      ARCHS=arm64 ONLY_ACTIVE_ARCH=YES build 2>&1 | grep -E "error:|\*\* BUILD" | sort -u | tail -20; exit "${PIPESTATUS[0]}" ); ran $? "build"
fi

echo
if [ ${#failed[@]} -gt 0 ]; then
  printf 'FAILED: %s\n' "${failed[*]}"; exit 1
fi
echo "All checks passed."
