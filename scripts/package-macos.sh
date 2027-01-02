#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 2
out="${1:-$root/build/macos/releases/$version}"
mkdir -p "$out"
out="$(cd "$out" && pwd)"
archive="$out/Capto-mac-$version-arm64.zip"
[[ ! -e "$archive" ]] || { echo 'Archive already exists; do not overwrite a version. Use a fresh draft directory before publishing.' >&2; exit 2; }
key="${CAPTO_MAC_RELEASE_KEY_FILE:-$HOME/.config/capto/release-signing/macos-ed25519-private.key}"
[[ -f "$key" ]] || { echo 'Mac release signing key required outside repository.' >&2; exit 2; }
tools=$(sh scripts/fetch-sparkle-tools.sh)
[[ ! -e "$out/Capto.app" ]] || { echo 'Choose a fresh staging directory.' >&2; exit 2; }
CAPTO_EDITOR=gpui CAPTO_APP_OUTPUT="$out/Capto.app" ./scripts/build.sh release
ditto -c -k --sequesterRsrc --keepParent "$out/Capto.app" "$archive"
python3 scripts/release_security.py audit-mac "$archive"
signature=$("$tools/bin/sign_update" --ed-key-file "$key" -p "$archive")
"$tools/bin/sign_update" --ed-key-file "$key" --verify "$archive" "$signature"
swift scripts/verify-macos-signature.swift "$archive" "$signature" Resources/UpdatePublicKey.txt
python3 - "$out" "$signature" <<'PY'
import os,sys,plistlib,hashlib,json,xml.etree.ElementTree as ET
from pathlib import Path
from email.utils import formatdate
out=Path(sys.argv[1]); signature=sys.argv[2]
repo=os.environ.get('CAPTO_GITHUB_REPO','cowsea2012/capto').strip()
info=plistlib.loads((out/'Capto.app/Contents/Info.plist').read_bytes())
version=info['CFBundleShortVersionString']; build=info['CFBundleVersion']
archive=out/f'Capto-mac-{version}-arm64.zip'
download_base=os.environ.get('CAPTO_MAC_DOWNLOAD_BASE',f'https://github.com/{repo}/releases/download/v{version}').rstrip('/')
ns='http://www.andymatuschak.org/xml-namespaces/sparkle'
ET.register_namespace('sparkle',ns)
rss=ET.Element('rss',{'version':'2.0'});channel=ET.SubElement(rss,'channel')
ET.SubElement(channel,'title').text='Capto for Mac'
ET.SubElement(channel,'link').text=f'https://github.com/{repo}/releases'
ET.SubElement(channel,'description').text='Capto macOS updates'
ET.SubElement(channel,'language').text='zh-Hant'
item=ET.SubElement(channel,'item');ET.SubElement(item,'title').text=f'Capto {version}'
ET.SubElement(item,'pubDate').text=formatdate(usegmt=True)
ET.SubElement(item,f'{{{ns}}}version').text=build
ET.SubElement(item,f'{{{ns}}}shortVersionString').text=version
ET.SubElement(item,f'{{{ns}}}minimumSystemVersion').text='14.0'
ET.SubElement(item,f'{{{ns}}}hardwareRequirements').text='arm64'
ET.SubElement(item,'description').text='Redesigned editor, custom colors and eyedropper, screen and window previews, and undo across document switches. 全新編輯介面、自選顏色與吸管、螢幕及視窗選擇器，切換工作後可復原。 Apple Development 簽署，尚未公證。'
ET.SubElement(item,'enclosure',{'url':f'{download_base}/{archive.name}','length':str(archive.stat().st_size),'type':'application/octet-stream',f'{{{ns}}}edSignature':signature})
ET.indent(rss);ET.ElementTree(rss).write(out/'appcast.xml',encoding='utf-8',xml_declaration=True)
metadata={'version':version,'build':build,'sha256':hashlib.sha256(archive.read_bytes()).hexdigest(),'bytes':archive.stat().st_size,'signature':signature,'publicKey':info['SUPublicEDKey']}
(out/'release.json').write_text(json.dumps(metadata,indent=2)+'\n')
PY
"$tools/bin/sign_update" --ed-key-file "$key" "$out/appcast.xml"
"$tools/bin/sign_update" --ed-key-file "$key" --verify "$out/appcast.xml"
printf 'Mac release prepared: %s\n' "$out"
