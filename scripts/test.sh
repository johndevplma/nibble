#!/bin/zsh
# Runs the test suite (Swift Testing) with the Xcode toolchain.
set -e
cd "$(dirname "$0")/.."
swift test "$@"
