#!/bin/bash
# Pictures of single components, drawn in the unit-test host: no app window opens.
#
#   ./pictures.sh [part of a name]
#
# They land in macos/build/pictures/. The components are listed in
# macos/Tests/Component Pictures/ComponentPicturesTests.swift.
set -u
cd "$(dirname "$0")/macos" || exit 2
out="$PWD/build/pictures"
rm -rf "${out:?}"; mkdir -p "$out"
TEST_RUNNER_TELLURION_TEST_HOME="$(mktemp -d)" TEST_RUNNER_TELLURION_PICTURES="$out" TEST_RUNNER_TELLURION_PICTURES_ONLY="${1:-}" \
  xcodebuild test -project Ghostty.xcodeproj -scheme Ghostty SYMROOT="$PWD/build" ARCHS=arm64 ONLY_ACTIVE_ARCH=YES \
  -only-testing:GhosttyTests/ComponentPicturesTests 2>&1 | grep -E "failed on|error:|recorded an issue|\*\* TEST" | sort -u | tail -10
status=${PIPESTATUS[0]}
if ! ls "$out"/*.png 2>/dev/null; then
  if [ -n "${1:-}" ]; then echo "No pictures were made: no component has \"$1\" in its name."; else echo "No pictures were made."; fi
  exit 1
fi
# A component that failed to draw fails the run even when others drew.
exit "$status"
