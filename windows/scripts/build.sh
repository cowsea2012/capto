#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
dotnet_bin="${DOTNET_BIN:-$root/codex/local/dotnet/dotnet}"
version="${1:-0.1.0}"
"$dotnet_bin" publish "$root/windows/Capto.Windows/Capto.Windows.csproj" -c Release -r win-x64 --self-contained true -p:PublishSingleFile=false -p:Version="$version" -p:AssemblyVersion="$version.0" -p:RestoreLockedMode=true -o "$root/build/windows/publish"
