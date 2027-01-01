#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
release_dir="${1:?Usage: release-r2.sh RELEASE_DIR [--execute]}"
mode="${2:---dry-run}"
[[ "$mode" == --dry-run || "$mode" == --execute ]] || exit 2
[[ -f "$release_dir/releases.win.json" && -f "$release_dir/capto-manifest.json" && -f "$release_dir/capto-manifest.sig" ]] || { echo 'Signed release files required' >&2; exit 2; }
python3 "$root/windows/scripts/make-manifest.py" "$release_dir" --verify >/dev/null
if [[ "$mode" == --execute ]]; then
  : "${CAPTO_R2_BUCKET:?set CAPTO_R2_BUCKET}"
  : "${CAPTO_R2_ENDPOINT:?set CAPTO_R2_ENDPOINT}"
  [[ "$CAPTO_R2_ENDPOINT" == https://* ]] || { echo 'HTTPS endpoint required' >&2; exit 2; }
  : "${CAPTO_RELEASE_PUBLIC_KEY_FILE:?set CAPTO_RELEASE_PUBLIC_KEY_FILE}"
  openssl dgst -sha256 -verify "$CAPTO_RELEASE_PUBLIC_KEY_FILE" -sigopt rsa_padding_mode:pss -sigopt rsa_pss_saltlen:digest -signature "$release_dir/capto-manifest.sig" "$release_dir/capto-manifest.json" >/dev/null
  command -v aws >/dev/null
fi
run() { if [[ "$mode" == --execute ]]; then "$@"; else printf 'DRY RUN:'; printf ' %q' "$@"; printf '\n'; fi; }
# Immutable package objects first. Feed and signed manifest are mutable and last.
for path in "$release_dir"/*.nupkg "$release_dir"/*-Portable.zip; do
  [[ -f "$path" ]] || continue
  name="$(basename "$path")"
  run aws s3api put-object --bucket "${CAPTO_R2_BUCKET:-BUCKET}" --key "windows/$name" --body "$path" --endpoint-url "${CAPTO_R2_ENDPOINT:-https://R2_ENDPOINT}" --cache-control 'public,max-age=31536000,immutable' --if-none-match '*'
done
for name in capto-manifest.json capto-manifest.sig releases.win.json; do
  run aws s3 cp "$release_dir/$name" "s3://${CAPTO_R2_BUCKET:-BUCKET}/windows/$name" --endpoint-url "${CAPTO_R2_ENDPOINT:-https://R2_ENDPOINT}" --cache-control 'public,max-age=60,must-revalidate'
done
