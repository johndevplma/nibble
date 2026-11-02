#!/bin/zsh
# Runs the test suite with SwiftPM. Command Line Tools need the Swift Testing
# macro plugin passed explicitly (no Xcode installed on the dev machine).
set -e
cd "$(dirname "$0")/.."
PLUGIN=/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib
EXTRA=()
[[ -f $PLUGIN ]] && EXTRA=(-Xswiftc -load-plugin-library -Xswiftc $PLUGIN)
swift test $EXTRA "$@"
