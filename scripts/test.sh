#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
# CLT 27's SwiftPM can omit TestingMacros when incrementally adding test files.
# Resolve the installed compiler plugin instead of assuming a full Xcode path.
swiftc_path=$(xcrun --find swiftc)
testing_plugin="${swiftc_path:h:h}/lib/swift/host/plugins/testing/libTestingMacros.dylib"
if [[ -f "$testing_plugin" ]]; then
  swift test -Xswiftc -load-plugin-library -Xswiftc "$testing_plugin" "$@"
else
  swift test "$@"
fi
