#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
swift build --target DocumentStore --arch arm64
bin_path=$(swift build --arch arm64 --show-bin-path)
mkdir -p codex/local/windows-interop
objects=()
if [[ -d "$bin_path/Modules" ]]; then
  modules="$bin_path/Modules"
  for module in EditorCore PlatformContracts DocumentStore; do
    for object in "$bin_path/$module.build/"*.swift.o; do objects+=("$object"); done
  done
else
  # Swift 6.4's swiftbuild engine places modules beside aggregate object files.
  modules="$bin_path"
  for module in EditorCore PlatformContracts DocumentStore; do objects+=("$bin_path/$module.o"); done
fi
swiftc -I "$modules" windows/interop/main.swift "${objects[@]}" -o codex/local/windows-interop/swift-interop
