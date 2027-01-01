#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
archive="$root/codex/local/mac-update/Sparkle-2.10.0.tar.xz"
tools="$root/codex/local/mac-update/sparkle-tools"
mkdir -p "$tools"
if [ ! -f "$archive" ]; then
  curl --fail --show-error --location 'https://github.com/sparkle-project/Sparkle/releases/download/2.10.0/Sparkle-2.10.0.tar.xz' --output "$archive"
fi
actual=$(shasum -a 256 "$archive" | cut -d ' ' -f 1)
[ "$actual" = c2bf58aa8387266ac179357b1415d6f2635f044da8be41042af32425dae6da0c ] || { echo 'Sparkle tools checksum mismatch' >&2; exit 1; }
tar -xf "$archive" -C "$tools"
printf '%s\n' "$tools"
