#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
dotnet_bin="${DOTNET_BIN:-$root/codex/local/dotnet/dotnet}"
version="${1:?Usage: package.sh VERSION [OUTPUT_DIR]}"
out="${2:-$root/build/windows/releases/$version}"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo 'version must be N.N.N' >&2; exit 2; }
"$(dirname "$0")/build.sh" "$version"
[[ -f "$root/build/windows/publish/Capto.exe" ]] || { echo 'Real Capto.exe publish missing' >&2; exit 2; }
mkdir -p "$out"
(cd "$root/windows" && "$dotnet_bin" tool restore >/dev/null && "$dotnet_bin" tool run vpk -- '[win]' pack --runtime win-x64 --channel win --packId Capto --packVersion "$version" --packDir "$root/build/windows/publish" --mainExe Capto.exe --packTitle Capto --noInst --delta None --outputDir "$out")
mv "$out/Capto-win-Portable.zip" "$out/Capto-win-$version-Portable.zip"
python3 "$root/windows/scripts/make-manifest.py" "$out"
