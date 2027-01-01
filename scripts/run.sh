#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
app_path="$PWD/build/Capto.app"
if pgrep -f "^${app_path}/Contents/MacOS/Capto([[:space:]]|$)" >/dev/null; then
  open "$app_path"
  exit 0
fi
[[ -x "$app_path/Contents/MacOS/Capto" ]] || ./scripts/build.sh
open "$app_path" --args "$@"
