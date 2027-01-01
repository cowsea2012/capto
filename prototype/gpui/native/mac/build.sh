#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
out=prototype/gpui/target/native
mkdir -p "$out"
flags=(--arch arm64)
if [[ -n "${CAPTO_SPARKLE_DIR:-}" ]]; then
    flags+=(-c release -Xswiftc -file-prefix-map -Xswiftc "$HOME=/builder" -Xswiftc -debug-prefix-map -Xswiftc "$HOME=/builder")
fi
swift build --target MacPlatform "${flags[@]}"
bin=$(swift build "${flags[@]}" --show-bin-path)
modules=$bin
objects=()
if [[ -d "$bin/Modules" ]]; then
    modules=$bin/Modules
    for mod in MacPlatform PlatformContracts EditorCore; do objects+=("$bin/$mod.build/"*.swift.o); done
else
    for mod in MacPlatform PlatformContracts EditorCore; do objects+=("$bin/$mod.o"); done
fi
extra=(-O)
if [[ -n "${CAPTO_SPARKLE_DIR:-}" ]]; then
    extra+=(-file-prefix-map "$HOME=/builder" -debug-prefix-map "$HOME=/builder" -D CAPTO_INSTALLED -F "$CAPTO_SPARKLE_DIR" -framework Sparkle -Xlinker -rpath -Xlinker @loader_path)
fi
swiftc "${extra[@]}" -target arm64-apple-macosx14.0 -parse-as-library -emit-library -I "$modules" \
    prototype/gpui/native/mac/Bridge.swift prototype/gpui/native/mac/CanvasText.swift Sources/Capto/SettingsWindowController.swift Sources/Capto/ImageExportFilename.swift Sources/Capto/InlineTextView.swift "${objects[@]}" -o "$out/libCaptoLab.dylib" \
    -Xlinker -install_name -Xlinker @rpath/libCaptoLab.dylib
if [[ -n "${CAPTO_SPARKLE_DIR:-}" ]]; then
    # Remove the linker's local object paths before signing the release bridge.
    xcrun strip -S "$out/libCaptoLab.dylib"
fi
codesign --force --sign - "$out/libCaptoLab.dylib"
