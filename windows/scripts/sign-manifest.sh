#!/usr/bin/env bash
set -euo pipefail
release_dir="${1:?release directory}"
private_key="${2:?private RSA key outside repository}"
openssl dgst -sha256 -sign "$private_key" -sigopt rsa_padding_mode:pss -sigopt rsa_pss_saltlen:digest -out "$release_dir/capto-manifest.sig" "$release_dir/capto-manifest.json"
