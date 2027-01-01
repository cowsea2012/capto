#!/usr/bin/env python3
"""Publish a Sparkle-signed Mac release to the existing private R2 bucket."""
import argparse
import importlib.util
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('capto_cloudflare', ROOT / 'windows/scripts/release-cloudflare.py')
cloudflare = importlib.util.module_from_spec(spec)
spec.loader.exec_module(cloudflare)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('release_directory', type=Path)
    parser.add_argument('--execute', action='store_true')
    args = parser.parse_args()
    release = args.release_directory.resolve(strict=True)
    data = json.loads((release / 'release.json').read_text())
    version = data['version']
    if not re.fullmatch(r'\d+\.\d+\.\d+', version) or not str(data['build']).isdigit():
        raise ValueError('Invalid release version/build')
    archive = release / f'Capto-mac-{version}-arm64.zip'
    if cloudflare.sha(archive) != data['sha256'] or archive.stat().st_size != data['bytes']:
        raise ValueError('Archive differs from release metadata')
    if (ROOT / 'Resources/UpdatePublicKey.txt').read_text().strip() != data['publicKey']:
        raise ValueError('Release public key mismatch')
    subprocess.run(['swift', str(ROOT / 'scripts/verify-macos-signature.swift'), str(archive), data['signature'], str(ROOT / 'Resources/UpdatePublicKey.txt')], check=True)
    tools = subprocess.check_output(['sh', str(ROOT / 'scripts/fetch-sparkle-tools.sh')], text=True).strip()
    key = Path(os.environ.get('CAPTO_MAC_RELEASE_KEY_FILE', str(Path.home() / '.config/capto/release-signing/macos-ed25519-private.key')))
    for extra in ([str(archive), data['signature']], [str(release / 'appcast.xml')]):
        subprocess.run([str(Path(tools) / 'bin/sign_update'), '--ed-key-file', str(key), '--verify', *extra], check=True)
    item = ET.parse(release / 'appcast.xml').getroot().find('channel/item')
    enclosure = item.find('enclosure')
    ns = '{http://www.andymatuschak.org/xml-namespaces/sparkle}'
    if (enclosure.get('url') != f'https://capto.update.kenlao.net/macos/{archive.name}' or enclosure.get(ns + 'edSignature') != data['signature'] or enclosure.get('length') != str(data['bytes']) or item.findtext(ns + 'version') != str(data['build'])):
        raise ValueError('Appcast/ZIP metadata mismatch')
    jobs = [(f'macos/packages/{archive.name}', archive), (f'macos/releases/{version}/appcast.xml', release / 'appcast.xml')]
    print(f'Account: {cloudflare.ACCOUNT or "<from CLOUDFLARE_ACCOUNT_ID>"}; bucket: {cloudflare.BUCKET}; Mac {version}', flush=True)
    if not args.execute:
        for key, _ in jobs:
            print('DRY RUN immutable:', key)
        print('DRY RUN last: macos/latest.json')
        return
    with tempfile.TemporaryDirectory(prefix='capto-mac-publish-') as folder:
        pointer = Path(folder) / 'latest.json'
        if cloudflare.existing('macos/latest.json', pointer):
            old = json.loads(pointer.read_text())
            if int(old['build']) > int(data['build']):
                raise ValueError('Refusing Mac build rollback')
        for name, path in jobs:
            cloudflare.put(name, path)
        pointer.write_text(json.dumps({'version': version, 'build': data['build'], 'sha256': data['sha256']}) + '\n')
        cloudflare.put('macos/latest.json', pointer, immutable=False)
    print(f'Published Mac {version}: https://capto.update.kenlao.net/')


if __name__ == '__main__':
    main()
