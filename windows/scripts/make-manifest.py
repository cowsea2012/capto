#!/usr/bin/env python3
"""Create or verify canonical SHA-256 manifest; signing key stays outside repository."""
import hashlib, json, pathlib, sys
verify = len(sys.argv) > 2 and sys.argv[2] == '--verify'
folder = pathlib.Path(sys.argv[1])
feed = folder / 'releases.win.json'
if not feed.is_file(): raise SystemExit('missing real Velopack feed')
assets = json.loads(feed.read_text())['Assets']
def digest(path):
    with path.open('rb') as handle: return hashlib.file_digest(handle, 'sha256').hexdigest()
files = {'releases.win.json': digest(feed)}
for asset in assets:
    name = asset['FileName']
    if pathlib.Path(name).name != name: raise SystemExit('unsafe asset name')
    path = folder / name
    if not path.is_file(): raise SystemExit(f'missing real asset: {name}')
    files[name] = digest(path)
for path in folder.glob('*-Portable.zip'):
    files[path.name] = digest(path)
content = json.dumps(files, sort_keys=True, separators=(',', ':')).encode()
manifest = folder / 'capto-manifest.json'
if verify:
    if not manifest.is_file() or json.loads(manifest.read_bytes()) != files: raise SystemExit('manifest differs from actual files; re-sign release')
    print('Release manifest matches actual files.')
else:
    manifest.write_bytes(content)
    print(f'Prepared {len(files)} hashes; unsigned until capto-manifest.sig is added.')
