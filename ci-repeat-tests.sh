#!/bin/bash
# Runs the app's unit tests several times over and says which test failed in which round.
#
# A test that fails one run in twenty is found here, away from anybody's pull request, and
# with its log kept: CI's scheduled run (.github/workflows/repeat-tests.yml) calls this.
# Nothing is run again to make it pass. A round that fails is a failure of the whole run.
#
#   ./ci-repeat-tests.sh [rounds, default 5] [more xcodebuild arguments for the tests]
#
#   e.g. ./ci-repeat-tests.sh 3 -only-testing:GhosttyTests/ExperimentRunnerTests
#
# The app is compiled once, in Debug, then tested each round without building, one test at
# a time, as CI's own unit tests are. Set TEST_RUNNER_TELLURION_TEST_HOME to an empty folder
# first (CLAUDE.md); without it this stops. LOGS is where each round's log and result bundle
# go (a new temporary folder unless set), DERIVED the build's derived-data folder.
set -u
cd "$(dirname "$0")/macos" || exit 2

rounds=${1:-5}
case "$rounds" in ''|*[!0-9]*|0) echo "How many rounds? \"$rounds\" isn't a number above 0." >&2; exit 2 ;; esac
[ $# -gt 0 ] && shift
[ -n "${TEST_RUNNER_TELLURION_TEST_HOME:-}" ] || { echo "Set TEST_RUNNER_TELLURION_TEST_HOME to an empty folder first." >&2; exit 2; }
mkdir -p "$TEST_RUNNER_TELLURION_TEST_HOME" || exit 2

LOGS=${LOGS:-$(mktemp -d)} || exit 2
DERIVED=${DERIVED:-$LOGS/derived}
mkdir -p "$LOGS" || exit 2
# A round that is still going after this long has a test that never returned.
LIMIT=${ROUND_LIMIT:-1800}
build=(-project Ghostty.xcodeproj -scheme Ghostty -derivedDataPath "$DERIVED"
       SYMROOT="$PWD/build" ARCHS=arm64 ONLY_ACTIVE_ARCH=YES CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO)

# Every unit test, unless the arguments name some.
only=(-only-testing:GhosttyTests)
case " $* " in *" -only-testing:"*) only=() ;; esac

echo "== Debug build for the tests"
if ! xcodebuild "${build[@]}" -only-testing:GhosttyTests build-for-testing > "$LOGS/build.log" 2>&1; then
  grep -E 'error:|\*\* ' "$LOGS/build.log" | sort -u | tail -n 60
  tail -n 40 "$LOGS/build.log"
  echo "The tests didn't build (log: $LOGS/build.log)."
  exit 1
fi

# The names of the tests a round's log says failed, one a line: xcodebuild's own list at the
# end of a run, or, when it never got that far, each test's own line (XCTest's and Swift
# Testing's).
failures() {
  local listed
  listed=$(awk '/^Failing tests:/ { on = 1; next } on && /^[[:space:]]*$/ { on = 0 } on { sub(/^[[:space:]]+/, ""); print }' "$1" | sort -u)
  if [ -n "$listed" ]; then printf '%s\n' "$listed"; return; fi
  { sed -n "s/.*Test case '\(.*\)' failed on .*/\1/p" "$1"
    sed -n 's/.*✘ Test \(.*\) recorded an issue.*/\1/p' "$1"
  } | sed -e 's/^"//' -e 's/"$//' | sort -u
}

failed_rounds=0
summary=$LOGS/summary.md
printf '## The unit tests, %s times over\n\n| Round | Result | Seconds | Failed |\n|---|---|---|---|\n' "$rounds" > "$summary"
round=1
while [ "$round" -le "$rounds" ]; do
  log=$LOGS/round-$round.log
  echo "== Round $round of $rounds"
  began=$(date +%s)
  xcodebuild "${build[@]}" -parallel-testing-enabled NO ${only[@]+"${only[@]}"} "$@" \
    -resultBundlePath "$LOGS/round-$round.xcresult" test-without-building > "$log" 2>&1 &
  run=$!
  (
    sleep "$LIMIT"
    kill -0 "$run" 2>/dev/null || exit 0
    echo "Still running after $LIMIT seconds." >> "$log"
    for stuck in $(pgrep -f 'build/Debug/.*/Contents/MacOS/' || true); do
      sample "$stuck" 2 -file "$LOGS/round-$round-stuck-$stuck.txt" > /dev/null 2>&1 || true
    done
    kill "$run" 2>/dev/null || true
  ) 2>/dev/null &
  watch=$!
  status=0
  wait "$run" || status=$?
  pkill -P "$watch" 2>/dev/null || true
  kill "$watch" 2>/dev/null || true
  wait "$watch" 2>/dev/null || true
  seconds=$(( $(date +%s) - began ))
  names=$(failures "$log")
  if [ "$status" -eq 0 ]; then
    result=passed
    grep -E 'Test run with|Executed [0-9]+ tests' "$log" | tail -n 1
  else
    failed_rounds=$((failed_rounds + 1))
    if grep -q '^Still running after' "$log"; then
      result="never returned"
      # The last test that began and wasn't said to have ended.
      names=$(grep -E "◇ Test .* started|Test case '.*' started" "$log" | tail -n 1 | sed -e 's/.*◇ Test //' -e "s/.*Test case '//" -e "s/' started.*//" -e 's/ started.*//')
    else
      result=failed
    fi
    echo "Round $round $result (exit $status):"
    printf '%s\n' "${names:-(the log names no test: $log)}" | sed 's/^/  /'
    tail -n 15 "$log"
  fi
  printf '| %s | %s | %s | %s |\n' "$round" "$result" "$seconds" "$(printf '%s' "$names" | tr '\n' ',' | sed 's/,/, /g')" >> "$summary"
  round=$((round + 1))
done

echo
cat "$summary"
[ -n "${GITHUB_STEP_SUMMARY:-}" ] && cat "$summary" >> "$GITHUB_STEP_SUMMARY"
echo
if [ "$failed_rounds" -gt 0 ]; then
  echo "$failed_rounds of $rounds rounds failed. Logs and result bundles: $LOGS"
  exit 1
fi
echo "All $rounds rounds passed."
