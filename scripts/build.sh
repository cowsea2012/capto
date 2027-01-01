#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
configuration=${1:-debug}
app_path="${CAPTO_APP_OUTPUT:-$PWD/build/Capto.app}"
app_path="${app_path:A}"
if pgrep -f "^${app_path}/Contents/MacOS/Capto([[:space:]]|$)" >/dev/null; then
  print -u2 '請先正常結束 Capto，再重新建置，以保留未保存工作並避免替換執行中的簽署。'
  exit 1
fi
# TCC must be able to recognize subsequent builds as the same application.
# Never silently fall back to ad-hoc signing, whose designated requirement is a cdhash.
signing_identity=${CAPTO_SIGN_IDENTITY:-}
if [[ -z "$signing_identity" ]]; then
  identities=(${(f)$(security find-identity -v -p codesigning | awk '/"Apple Development:/{print $2}')})
  if (( ${#identities} != 1 )); then
    print -u2 '需要唯一的 Apple Development 簽署憑證；如有多個，請設定 CAPTO_SIGN_IDENTITY 為所選憑證的 SHA-1。'
    exit 1
  fi
  signing_identity=$identities[1]
fi
if [[ "$signing_identity" == '-' ]]; then
  print -u2 'Capto 不使用 ad-hoc 簽署；請使用穩定的開發簽署憑證。'
  exit 1
fi
mkdir -p "$app_path"/Contents/MacOS "$app_path"/Contents/Resources
if [[ "${CAPTO_EDITOR:-swift}" == gpui ]]; then
  [[ "$configuration" == release && "$(uname -m)" == arm64 ]] || exit 2
  export PATH="$HOME/.cargo/bin:$PATH"
  swift package resolve --only-use-versions-from-resolved-file
  (cd prototype/gpui
   export RUSTFLAGS="${RUSTFLAGS:-} --remap-path-prefix=$HOME=/builder"
   cargo build --locked --release --features installed)
  install -m 755 prototype/gpui/target/release/capto-lab "$app_path/Contents/MacOS/Capto"
  install -m 644 prototype/gpui/LICENSE-GPUI "$app_path/Contents/Resources/LICENSE-GPUI"
else
  swift build -c "$configuration" --arch arm64
  bin_path=$(swift build -c "$configuration" --arch arm64 --show-bin-path)
  cp "$bin_path/Capto" "$app_path"/Contents/MacOS/Capto
fi
cp Resources/Info.plist "$app_path"/Contents/Info.plist
cp Resources/relaunch.sh "$app_path"/Contents/Resources/relaunch.sh
cp Resources/Capture.wav "$app_path"/Contents/Resources/Capture.wav
sparkle_candidates=(.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-*/Sparkle.framework(N))
if (( ${#sparkle_candidates} != 1 )); then
  print -u2 '找不到唯一的已驗checksum Sparkle.framework；請先 swift package resolve。'
  exit 1
fi
mkdir -p "$app_path/Contents/Frameworks"
ditto "${sparkle_candidates[1]}" "$app_path/Contents/Frameworks/Sparkle.framework"
cp .build/checkouts/Sparkle/LICENSE "$app_path/Contents/Resources/Sparkle-LICENSE.txt"
# Re-sign nested code from the inside out; preserve Sparkle's helper entitlements.
sparkle_root="$app_path/Contents/Frameworks/Sparkle.framework/Versions/B"
for nested in "$sparkle_root"/XPCServices/*.xpc "$sparkle_root/Autoupdate" "$sparkle_root/Updater.app"; do
  codesign --force --sign "$signing_identity" --options runtime --preserve-metadata=entitlements "$nested"
done
codesign --force --sign "$signing_identity" --options runtime "$app_path/Contents/Frameworks/Sparkle.framework"
if [[ "${CAPTO_EDITOR:-swift}" == gpui ]]; then
  CAPTO_SPARKLE_DIR="$app_path/Contents/Frameworks" ./prototype/gpui/native/mac/build.sh
  install -m 755 prototype/gpui/target/native/libCaptoLab.dylib "$app_path/Contents/Frameworks/"
  codesign --force --sign "$signing_identity" "$app_path/Contents/Frameworks/libCaptoLab.dylib"
fi
./scripts/build-icon.sh
icon_hash=$(shasum -a 256 build/AppIcon.icns | cut -c 1-16)
icon_name="AppIcon-${icon_hash}.icns"
cp build/AppIcon.icns "$app_path/Contents/Resources/$icon_name"
/usr/libexec/PlistBuddy -c "Set :CFBundleIconFile $icon_name" "$app_path"/Contents/Info.plist
codesign --force --sign "$signing_identity" --identifier app.capto.local "$app_path"
codesign --verify --deep --strict "$app_path"
# Refresh this bundle's registration after adding or replacing its icon.
touch "$app_path"
if [[ "${CAPTO_EDITOR:-swift}" != gpui ]]; then
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$app_path"
fi
printf '%s\n' "$app_path"
