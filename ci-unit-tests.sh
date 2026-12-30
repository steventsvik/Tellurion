#!/bin/bash
# Runs the app's unit tests once, as CI does, and stops them if they never return.
#
# CI's own job (.github/workflows/ci.yml) and each round of the daily repeat
# (ci-repeat-tests.sh) call this, so there is one command and one meaning of "stuck".
#
#   DERIVED=<derived-data folder> ./ci-unit-tests.sh <log> <result bundle> [more xcodebuild arguments]
#
# Nothing is compiled: the Debug build has to be in DERIVED already (build-for-testing).
# One test at a time: all at once, a small Mac ran each so slowly that tests of how long
# something takes failed, a different one each run. Every unit test, unless the arguments
# name some (-only-testing:...).
#
# xcodebuild's output goes to <log>. If it is still going after ROUND_LIMIT seconds (1800
# unless set), something never returned: that is said, here and at the end of the log; what
# is running and where each test process is stuck are printed; each process's sample is kept
# as <STUCK>-<process id>.txt (STUCK is <log> without ".log" unless set); and the run is
# stopped. Ends as xcodebuild did. Set TEST_RUNNER_TELLURION_TEST_HOME to an empty folder
# first (CLAUDE.md); without it this stops with 2.
set -u
[ $# -ge 2 ] || { echo "Usage: DERIVED=<folder> $0 <log> <result bundle> [more xcodebuild arguments]" >&2; exit 2; }
log=$1 results=$2
shift 2
[ -n "${DERIVED:-}" ] || { echo "Set DERIVED to the derived-data folder the tests were built into." >&2; exit 2; }
[ -n "${TEST_RUNNER_TELLURION_TEST_HOME:-}" ] || { echo "Set TEST_RUNNER_TELLURION_TEST_HOME to an empty folder first." >&2; exit 2; }
mkdir -p "$TEST_RUNNER_TELLURION_TEST_HOME" || exit 2
# A round that is still going after this long has a test that never returned.
LIMIT=${ROUND_LIMIT:-1800}
STUCK=${STUCK:-${log%.log}}
# The paths are the caller's: said from where it stands, used from macos/.
absolute() { case "$1" in /*) printf '%s\n' "$1" ;; *) printf '%s\n' "$PWD/$1" ;; esac; }
log=$(absolute "$log") results=$(absolute "$results") DERIVED=$(absolute "$DERIVED") STUCK=$(absolute "$STUCK")

cd "$(dirname "$0")/macos" || exit 2
# shellcheck source=build-args.sh
. ../build-args.sh

# Every unit test, unless the arguments name some.
only=(-only-testing:GhosttyTests)
case " $* " in *" -only-testing:"*) only=() ;; esac

xcodebuild "${XCODE_APP[@]}" -derivedDataPath "$DERIVED" "${XCODE_TESTS[@]}" \
  -parallel-testing-enabled NO ${only[@]+"${only[@]}"} "$@" \
  -resultBundlePath "$results" test-without-building > "$log" 2>&1 &
run=$!
(
  sleep "$LIMIT"
  kill -0 "$run" 2>/dev/null || exit 0
  echo "Still running after $LIMIT seconds." | tee -a "$log"
  # Everything that could be what it waits for, not one process by name.
  # shellcheck disable=SC2009
  ps -axo pid,etime,command | grep -E 'build/Debug|xctest|tailscale|git |jj ' | grep -v grep || true
  for stuck in $(pgrep -f 'build/Debug/.*/Contents/MacOS/' || true); do
    sample "$stuck" 2 -file "$STUCK-$stuck.txt" > /dev/null 2>&1 || true
    grep -E 'Thread_|ghostty\.debug\.dylib|GhosttyTests|semaphore|waitUntilExit|__ulock|psynch' "$STUCK-$stuck.txt" \
      | sed -E 's/^[ +!:|]*//' | cut -c1-240 | sed -n '1,900p' || true
  done
  kill "$run" 2>/dev/null || true
) 2>/dev/null &
watch=$!
status=0
wait "$run" || status=$?
pkill -P "$watch" 2>/dev/null || true
kill "$watch" 2>/dev/null || true
wait "$watch" 2>/dev/null || true
exit "$status"
