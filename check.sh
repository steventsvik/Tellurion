#!/bin/bash
# Checks what you changed, and only that.
#
#   ./check.sh            keys and personal paths, the ratchets, SwiftLint on the Swift files you
#                         changed, a syntax check of the scripts you changed, and the script tests
#                         if agent-hooks/ changed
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
    --base) shift; [ $# -gt 0 ] || { echo "--base needs a branch or commit." >&2; exit 2; }; base=$1 ;;
    -h|--help) sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) printf 'Unknown option: %s\n' "$1" >&2; exit 2 ;;
  esac
  shift
done

fork=$(git merge-base HEAD "$base" 2>/dev/null) || { printf 'check: no such base: %s\n' "$base" >&2; exit 2; }
changed=()
while IFS= read -r file; do
  [ -f "$file" ] && changed+=("$file")
done < <( { git -c core.quotepath=off diff --name-only "$fork"; git -c core.quotepath=off ls-files --others --exclude-standard; } | sort -u)

failed=()
step() { printf '\n== %s\n' "$1"; }
ran() { if [ "$1" -ne 0 ]; then failed+=("$2"); fi; }

if [ ${#changed[@]} -eq 0 ]; then echo "Nothing differs from $base."; fi

# Once pushed, a leak is public: looked for here, before that, with the release's own search.
# Every commit is read, since one taken out again by a later commit is still in what's pushed.
step "Keys and personal paths"
changes=$(mktemp) || exit 2
plain=(--no-ext-diff --no-color)
if git log -p --format= "${plain[@]}" "$fork"..HEAD > "$changes" && git diff "${plain[@]}" HEAD >> "$changes"; then
  # --no-index ends with 1 when it has a difference to show, which for a new file is always.
  while IFS= read -r -d '' file; do git diff "${plain[@]}" --no-index -- /dev/null "$file" >> "$changes"; done \
    < <(git ls-files -z --others --exclude-standard)
  ./release-checks.sh secrets "$changes"; ran $? "something that looks like a key or token"
  ./release-checks.sh mentions "$changes" "$HOME"; ran $? "a path in your home folder"
else
  echo "Couldn't read your changes."; failed+=("keys and personal paths")
fi
rm -f "$changes"

step "Ratchets"
python3 ratchets.py; ran $? "ratchets"

swift=() scripts=() hooks=0 glasses=0
for file in ${changed[@]+"${changed[@]}"}; do
  case "$file" in
    macos/*.swift) swift+=("${file#macos/}") ;;
  esac
  case "$file" in
    agent-hooks/*) hooks=1 ;;
    macos/PhoneWeb/glasses/*|macos/PhoneWeb/test/*|macos/PhoneWeb/app.js) glasses=1 ;;
  esac
  case "$file" in
    *.js|*.mjs|agent-hooks/*|*.sh|*.py) scripts+=("$file") ;;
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
      *.js|*.mjs) node --check "$file"; ran $? "$file" ;;
      # Parsed, not compiled: compiling would leave a cache folder beside the file.
      *.py) python3 -c 'import ast, sys; ast.parse(open(sys.argv[1], "rb").read(), sys.argv[1])' "$file" 2>&1 | tail -n 4
            ran "${PIPESTATUS[0]}" "$file" ;;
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
if [ "$glasses" = 1 ]; then
  step "Phone and glasses app tests"
  node --test macos/PhoneWeb/test/*.test.mjs macos/PhoneWeb/glasses/test/*.test.js 2>&1 | grep -E "^# (pass|fail) |^not ok " | tr '\n' ' '; ran "${PIPESTATUS[0]}" "phone and glasses tests"; echo
fi
for file in ${changed[@]+"${changed[@]}"}; do
  case "$file" in ratchets.py|test_ratchets.py) step "Ratchet tests"; python3 test_ratchets.py 2>&1 | tail -1; ran "${PIPESTATUS[0]}" "test_ratchets.py"; break ;; esac
done

# The test suites for what changed: a changed test file's own suites, the suites it adds
# tests to (a big suite is split over files that hold "extension FooTests"), and the suite
# named for a changed source file (Foo.swift is tested by FooTests).
suites=()
for file in ${swift[@]+"${swift[@]}"}; do
  case "$file" in
    Tests/*) while IFS= read -r name; do suites+=("$name"); done \
               < <(grep -oE '(struct|class|extension) [A-Za-z0-9_]+Tests([^A-Za-z0-9_]|$)' "macos/$file" | sed -E 's/^[a-z]+ ([A-Za-z0-9_]+).*/\1/') ;;
    Sources/*) name=$(basename "$file" .swift)Tests
               if grep -rqsE "(struct|class) $name([^A-Za-z0-9_]|\$)" macos/Tests; then suites+=("$name"); fi ;;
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
