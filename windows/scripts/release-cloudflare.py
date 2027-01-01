#!/usr/bin/env python3
"""Publish a signed release via the configured Wrangler account; default is dry-run.

Requires `npm ci` in infrastructure/update-site and an authenticated Wrangler login.
Immutable objects are checked before writing. Run one publisher at a time.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
SITE = ROOT / 'infrastructure/update-site'
WRANGLER = SITE / 'node_modules/.bin/wrangler'
ACCOUNT = os.environ.get('CLOUDFLARE_ACCOUNT_ID', '').strip()
BUCKET = os.environ.get('CAPTO_R2_BUCKET', 'capto-updates').strip()
PUBLIC_KEY = ROOT / 'windows/config/release-public-key.pem'


def require_account():
    account = ACCOUNT or os.environ.get('CLOUDFLARE_ACCOUNT_ID', '').strip()
    if not account:
        raise RuntimeError('CLOUDFLARE_ACCOUNT_ID environment variable is required to access Cloudflare R2.')
    return account


def sha(path):
    with path.open('rb') as source:
        return hashlib.file_digest(source, 'sha256').hexdigest()


def cli(*args, check=True):
    environment = {**os.environ, 'CLOUDFLARE_ACCOUNT_ID': require_account(), 'NO_COLOR': '1'}
    result = subprocess.run([str(WRANGLER), *args], cwd=SITE, env=environment, capture_output=True, text=True)
    if check and result.returncode:
        raise RuntimeError(result.stdout + result.stderr)
    return result


def existing(key, target):
    result = cli('r2', 'object', 'get', f'{BUCKET}/{key}', '--remote', '--file', str(target), check=False)
    if result.returncode == 0:
        return True
    # Authentication, transport, permission and all other failures abort publication.
    if 'The specified key does not exist.' in result.stdout + result.stderr:
        return False
    raise RuntimeError(result.stdout + result.stderr)


def put(key, path, immutable=True):
    with tempfile.TemporaryDirectory(prefix='capto-publish-') as directory:
        remote = Path(directory) / 'object'
        if immutable and existing(key, remote):
            if sha(path) != sha(remote):
                raise RuntimeError(f'Refusing to overwrite immutable release object: {key}')
            print(f'Already verified: {key}', flush=True)
            return
        mime = 'application/json' if path.suffix == '.json' else 'application/zip' if path.suffix == '.zip' else 'application/octet-stream'
        cli('r2', 'object', 'put', f'{BUCKET}/{key}', '--remote', '--file', str(path), '--content-type', mime,
            '--cache-control', 'public,max-age=31536000,immutable' if immutable else 'no-store')
        if not existing(key, remote) or sha(path) != sha(remote):
            raise RuntimeError(f'Remote verification failed: {key}')
        print(f'Uploaded and verified: {key}', flush=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('release_directory', type=Path)
    parser.add_argument('--execute', action='store_true')
    args = parser.parse_args()
    release = args.release_directory.resolve(strict=True)
    audit = subprocess.run(['python3', str(ROOT / 'windows/scripts/verify-artifacts.py'), str(release)], check=True, capture_output=True, text=True)
    metadata = json.loads(audit.stdout)['artifacts'][0]
    subprocess.run(['openssl', 'dgst', '-sha256', '-verify', str(PUBLIC_KEY), '-sigopt', 'rsa_padding_mode:pss',
                    '-sigopt', 'rsa_pss_saltlen:digest', '-signature', str(release / 'capto-manifest.sig'),
                    str(release / 'capto-manifest.json')], check=True)
    version = metadata['version']
    jobs = [(f'windows/packages/{Path(metadata[field]).name}', Path(metadata[field])) for field in ('portable', 'package')]
    jobs += [(f'windows/releases/{version}/{name}', release / name) for name in ('capto-manifest.json', 'capto-manifest.sig', 'releases.win.json')]
    print(f'Account: {ACCOUNT or "<from CLOUDFLARE_ACCOUNT_ID>"}; bucket: {BUCKET}; version: {version}', flush=True)
    if not args.execute:
        for key, _ in jobs:
            print('DRY RUN immutable:', key)
        print('DRY RUN last: windows/latest.json')
        return
    # Reject accidental rollbacks. Re-publishing the same immutable release is idempotent.
    with tempfile.TemporaryDirectory(prefix='capto-pointer-') as directory:
        pointer = Path(directory) / 'latest.json'
        if existing('windows/latest.json', pointer):
            old = json.loads(pointer.read_text())
            if tuple(map(int, old['version'].split('.'))) > tuple(map(int, version.split('.'))):
                raise RuntimeError('Refusing to publish an older version over the current release')
        for key, path in jobs:
            put(key, path)
        pointer.write_text(json.dumps({'version': version, 'sha256': metadata['portableSha256']}) + '\n')
        # All immutable assets and signatures are verified remotely before visibility switches.
        put('windows/latest.json', pointer, immutable=False)
    print(f'Published: https://capto.update.kenlao.net/ (version {version})')


if __name__ == '__main__':
    main()
