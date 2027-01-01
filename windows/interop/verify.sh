#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$root"
dotnet_bin="${DOTNET_BIN:-$root/codex/local/dotnet/dotnet}"
./windows/interop/build.sh
output="$root/codex/local/windows-interop/run-$(date +%Y%m%d-%H%M%S)-$$"
mkdir -p "$output"
./codex/local/windows-interop/swift-interop generate "$output/mac.capto"
"$dotnet_bin" run --project windows/Capto.Core.Tests/Capto.Core.Tests.csproj -p:RestoreLockedMode=true -- --roundtrip "$output/mac.capto" "$output/windows.capto"
./codex/local/windows-interop/swift-interop verify "$output/mac.capto" "$output/windows.capto"
./codex/local/windows-interop/swift-interop generate-expanded "$output/mac-v2.capto"
"$dotnet_bin" run --project windows/Capto.Core.Tests/Capto.Core.Tests.csproj -p:RestoreLockedMode=true -- --roundtrip "$output/mac-v2.capto" "$output/windows-v2.capto"
./codex/local/windows-interop/swift-interop verify "$output/mac-v2.capto" "$output/windows-v2.capto"
"$dotnet_bin" run --project windows/Capto.Core.Tests/Capto.Core.Tests.csproj -p:RestoreLockedMode=true -- --generate-expanded "$output/windows-original-v2.capto"
./codex/local/windows-interop/swift-interop resave "$output/windows-original-v2.capto" "$output/mac-resaved-v2.capto"
"$dotnet_bin" run --project windows/Capto.Core.Tests/Capto.Core.Tests.csproj -p:RestoreLockedMode=true -- --roundtrip "$output/mac-resaved-v2.capto" "$output/windows-resaved-v2.capto"
./codex/local/windows-interop/swift-interop verify "$output/windows-original-v2.capto" "$output/windows-resaved-v2.capto"
printf 'Synthetic evidence: %s\n' "$output"
