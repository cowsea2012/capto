#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
dotnet_bin="${DOTNET_BIN:-$root/codex/local/dotnet/dotnet}"
cd "$root/windows"
"$dotnet_bin" run --project Capto.Core.Tests/Capto.Core.Tests.csproj -p:RestoreLockedMode=true
"$dotnet_bin" run --project Capto.Update.Tests/Capto.Update.Tests.csproj -p:RestoreLockedMode=true
