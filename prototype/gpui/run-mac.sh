#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export PATH="$HOME/.cargo/bin:$PATH"
app="$PWD/target/Capto Lab.app"
if pgrep -f "^$app/Contents/MacOS/capto-lab" >/dev/null; then
  open "$app"
  exit
fi
if [[ "${1:-}" != "--package-built" ]]; then
  cargo build --locked
  native/mac/build.sh
fi
# A cdhash-only designated requirement invalidates Screen Recording consent
# on each native rebuild. Keep Lab's identity distinct from the installed app.
identity=${CAPTO_SIGN_IDENTITY:-}
if [[ -z "$identity" ]]; then
  identity=$(security find-identity -v -p codesigning | awk '/"Apple Development:/{print $2}')
fi
if [[ -z "$identity" || "$identity" == "-" || "$identity" == *$'
'* ]]; then
  echo '請指定唯一 Apple Development 憑證的 CAPTO_SIGN_IDENTITY。' >&2
  exit 1
fi
stage=$(mktemp -d "$PWD/target/lab-stage.XXXXXX")
bundle="$stage/Capto Lab.app"
mkdir -p "$bundle/Contents/"{MacOS,Frameworks,Resources}
cp target/debug/capto-lab "$bundle/Contents/MacOS/"
cp target/native/libCaptoLab.dylib "$bundle/Contents/Frameworks/"
cp ../../Resources/Capture.wav "$bundle/Contents/Resources/"
cat > "$bundle/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Capto Lab</string>
<key>CFBundleIdentifier</key><string>app.capto.gpui.lab</string>
<key>CFBundleExecutable</key><string>capto-lab</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSAudioCaptureUsageDescription</key><string>只有開啟系統聲音錄影時才會擷取系統輸出。</string>
</dict></plist>
PLIST
codesign --force --sign "$identity" "$bundle/Contents/Frameworks/libCaptoLab.dylib"
codesign --force --sign "$identity" --identifier app.capto.gpui.lab "$bundle"
codesign --verify --deep --strict "$bundle"
if pgrep -f "^$app/Contents/MacOS/capto-lab" >/dev/null; then
  echo "Lab is running. Staged bundle retained at $bundle" >&2; exit 1
fi
old="$stage/previous.app"
if [[ -d "$app" ]]; then mv "$app" "$old"; fi
if ! mv "$bundle" "$app" || ! codesign --verify --deep --strict "$app" || ! open "$app"; then
  if [[ -d "$app" ]]; then mv "$app" "$stage/failed.app"; fi
  if [[ -d "$old" ]]; then mv "$old" "$app"; fi
  exit 1
fi
if [[ -d "$old" ]]; then
  mkdir -p "$PWD/../../codex/local"
  backup=$(mktemp -d "$PWD/../../codex/local/gpui-lab.XXXXXX")
  hash=$(shasum -a 256 "$old/Contents/MacOS/capto-lab" | cut -d' ' -f1)
  mv "$old" "$backup/Capto Lab.app"
  test "$(shasum -a 256 "$backup/Capto Lab.app/Contents/MacOS/capto-lab" | cut -d' ' -f1)" = "$hash"
  codesign --verify --deep --strict "$backup/Capto Lab.app"
  echo "Prior Lab retained at $backup/Capto Lab.app"
fi
rmdir "$stage"
