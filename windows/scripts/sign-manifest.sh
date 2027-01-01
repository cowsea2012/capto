#!/usr/bin/env bash
set -euo pipefail
release_dir="${1:?release directory}"
private_key="${2:?private RSA key outside repository}"
root="$(cd "$(dirname "$0")/../.." && pwd)"
python3 "$root/scripts/release_security.py" verify-windows "$release_dir" "${3:?expected release version}"
python3 "$root/windows/scripts/make-manifest.py" "$release_dir" --verify
python3 "$root/windows/scripts/verify-artifacts.py" "$release_dir"
openssl dgst -sha256 -sign "$private_key" -sigopt rsa_padding_mode:pss -sigopt rsa_pss_saltlen:digest -out "$release_dir/capto-manifest.sig" "$release_dir/capto-manifest.json"
