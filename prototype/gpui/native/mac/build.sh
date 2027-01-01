#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
out=prototype/gpui/target/native
mkdir -p "$out"
swift build --target MacPlatform --arch arm64
bin=$(swift build --arch arm64 --show-bin-path)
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
    extra+=(-D CAPTO_INSTALLED -F "$CAPTO_SPARKLE_DIR" -framework Sparkle -Xlinker -rpath -Xlinker @loader_path)
fi
swiftc "${extra[@]}" -target arm64-apple-macosx14.0 -parse-as-library -emit-library -I "$modules" \
    prototype/gpui/native/mac/Bridge.swift prototype/gpui/native/mac/CanvasText.swift Sources/Capto/SettingsWindowController.swift Sources/Capto/ImageExportFilename.swift Sources/Capto/InlineTextView.swift "${objects[@]}" -o "$out/libCaptoLab.dylib" \
    -Xlinker -install_name -Xlinker @rpath/libCaptoLab.dylib
codesign --force --sign - "$out/libCaptoLab.dylib"
