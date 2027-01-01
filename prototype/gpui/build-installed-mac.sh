#!/bin/bash
# Local upgrade only. Inherit this installation's signed resources and update policy.
set -euo pipefail
cd "$(dirname "$0")"
export PATH="$HOME/.cargo/bin:$PATH"
root=$(cd ../.. && pwd)
base=/Applications/Capto.app
codesign --verify --deep --strict "$base"
[ "$(plutil -extract CFBundleIdentifier raw "$base/Contents/Info.plist")" = app.capto.local ]
identity=${CAPTO_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/"Apple Development:/{print $2}')}
[[ -n "$identity" && "$identity" != - && "$identity" != *$'\n'* ]] || exit 1
mkdir -p "$root/build"
app=${CAPTO_APP_OUTPUT:-$(mktemp -d "$root/build/gpui.XXXXXX")/Capto.app}
python3 - "$app" "$root/build" <<'PY'
from pathlib import Path
import sys
app=Path(sys.argv[1])
if app.name!='Capto.app' or Path(sys.argv[2]).resolve() not in app.resolve().parents or app.exists() or app.is_symlink():
    sys.exit("Choose a new output under build/")
PY
cargo build --release --locked --features installed
CAPTO_SPARKLE_DIR="$base/Contents/Frameworks" native/mac/build.sh
mkdir -p "$(dirname "$app")"
mkdir "$app"
c="$app/Contents"
mkdir -p "$c/MacOS" "$c/Frameworks"
ditto "$base/Contents/Info.plist" "$c/Info.plist"
ditto "$base/Contents/Resources" "$c/Resources"
ditto "$base/Contents/Frameworks/Sparkle.framework" "$c/Frameworks/Sparkle.framework"
install -m 644 LICENSE-GPUI "$c/Resources/LICENSE-GPUI"
install -m 755 target/release/capto-lab "$c/MacOS/Capto"
install -m 755 target/native/libCaptoLab.dylib "$c/Frameworks/"
codesign --force --sign "$identity" "$c/Frameworks/libCaptoLab.dylib"
codesign --force --sign "$identity" --identifier app.capto.local "$app"
codesign --verify --deep --strict "$app"
diff <(codesign -dr- "$base" 2>&1 | grep '^designated') <(codesign -dr- "$app" 2>&1 | grep '^designated')
echo "$app"
