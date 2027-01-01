#!/usr/bin/env python3
"""Local Capto upgrade or rollback. Keep both bundles and all user data."""
import hashlib
import os
from pathlib import Path
import subprocess as sp
import sys
import tempfile
import time

root = Path(__file__).resolve().parents[2]
live = Path('/Applications/Capto.app')
backup = root / 'codex/local'
process = r'^/.*/Contents/MacOS/(Capto|capto-lab)( |$)'


def check_idle():
    if sp.run(['pgrep', '-f', process]).returncode != 1:
        sys.exit('Quit Capto and Capto Lab normally before switching.')


def digest(path):
    result = hashlib.sha256()
    for item in sorted(path.rglob('*')):
        key = (str(item.relative_to(path)), item.lstat().st_mode)
        result.update(repr(key).encode())
        if item.is_symlink():
            result.update(os.readlink(item).encode())
        elif item.is_file():
            result.update(hashlib.sha256(item.read_bytes()).digest())
    return result.hexdigest()


def verify(path):
    sp.run(['codesign','--verify','--deep','--strict',path],check=True)
    dr = sp.check_output(['codesign','-dr-',path],stderr=sp.STDOUT).decode()
    return next(line for line in dr.splitlines() if line.startswith('designated =>'))


def require(ok):
    if not ok:
        raise RuntimeError('Capto verification failed')


def switch(source):
    check_idle()
    require(source.name == 'Capto.app' and
            any(base.resolve() in source.parents for base in (root/'build', backup)))
    require(not live.is_symlink() and live.is_dir())
    dr = verify(live)
    require('identifier "app.capto.local"' in dr and verify(source) == dr)
    old, new = digest(live), digest(source)
    require(old != new)
    backup.mkdir(exist_ok=True,parents=True)
    saved = Path(tempfile.mkdtemp(prefix='capto-switch-',dir=backup)) / live.name
    require(saved.parent.stat().st_dev == live.stat().st_dev)
    stage = Path(tempfile.mkdtemp(prefix='.capto-',dir=live.parent)) / live.name
    sp.run(['ditto',source,stage],check=True)
    require(digest(stage)==new and verify(stage)==dr and digest(live)==old)
    print('SHA256 previous',old,saved,'replacement',new,flush=True)
    check_idle()
    live.rename(saved)
    try:
        require(verify(saved)==dr and digest(saved)==old)
        stage.rename(live)
        require(verify(live)==dr and digest(live)==new)
        sp.run(['open',live],check=True)
        time.sleep(4)
        require(sp.run(['pgrep','-f','^/Applications/Capto.app/Contents/MacOS/Capto( |$)']).returncode==0)
    except BaseException:
        check_idle()
        if live.exists():
            live.rename(stage)
        saved.rename(live)
        require(verify(live)==dr and digest(live)==old)
        raise
    stage.parent.rmdir()
    print('Verified installed and backup bundles. Rollback source:',saved)


if __name__ == '__main__':
    switch(Path(sys.argv[1]).resolve(strict=True))
