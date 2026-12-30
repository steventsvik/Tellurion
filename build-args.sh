#!/bin/bash
# The arguments every xcodebuild of the app is given, written once. Sourced, not run:
#
#   . "$(dirname "$0")/build-args.sh"
#   xcodebuild "${XCODE_APP[@]}" -configuration ReleaseLocal "${XCODE_PLACE[@]}" build
#
# check.sh, pictures.sh, ci-unit-tests.sh, ci-repeat-tests.sh and CI's "Build the app" step
# use these; what each adds (a configuration, a derived-data folder, which tests) stays where
# it is used. release.sh keeps its own line on purpose: nothing a release is built with
# changes because this file did. The build in CLAUDE.md is the same arguments, written out.

# shellcheck disable=SC2034  # used by the scripts that source this

# Which project and scheme.
XCODE_APP=(-project Ghostty.xcodeproj -scheme Ghostty)

# Where the products go and what they are built for: macos/build of this checkout, wherever
# the caller stands, and Apple silicon only.
XCODE_PLACE=(SYMROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/macos" && pwd)/build" ARCHS=arm64 ONLY_ACTIVE_ARCH=YES)

# For a machine without the signing identity (CI's runners): signed ad hoc.
XCODE_UNSIGNED=(CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO)

# The Debug build the unit tests run, for a caller that keeps it in a derived-data folder
# of its own: xcodebuild "${XCODE_APP[@]}" -derivedDataPath <folder> "${XCODE_TESTS[@]}" ...
XCODE_TESTS=("${XCODE_PLACE[@]}" "${XCODE_UNSIGNED[@]}")
