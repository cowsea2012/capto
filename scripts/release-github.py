#!/usr/bin/env python3
"""Verify signed macOS/Windows release assets and publish to GitHub Releases.

Default mode is dry-run (verifies signatures, hashes, and URLs without uploading).
Pass --execute to create a new immutable GitHub Release and upload assets.
"""
import argparse
import base64
import tempfile
from release_security import audit_mac, check_release, revision, verify_provenance
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
DEFAULT_REPO = os.environ.get("CAPTO_GITHUB_REPO", "cowsea2012/capto").strip()
MAC_PUBKEY = ROOT / "Resources/UpdatePublicKey.txt"
WIN_PUBKEY = ROOT / "windows/config/release-public-key.pem"
NS = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"


def sha256(path: Path) -> str:
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def verify_mac(mac_dir: Path, repo: str, expected_version: str) -> tuple[list[Path], dict]:
    data = json.loads((mac_dir / "release.json").read_text())
    version = data["version"]
    if version != expected_version:
        raise ValueError(f"Mac version {version} != expected {expected_version}")
    if not re.fullmatch(r"\d+\.\d+\.\d+", version) or not str(data["build"]).isdigit():
        raise ValueError("Invalid Mac version/build")
    archive = mac_dir / f"Capto-mac-{version}-arm64.zip"
    appcast = mac_dir / "appcast.xml"
    if sha256(archive) != data["sha256"] or archive.stat().st_size != data["bytes"]:
        raise ValueError("Mac ZIP differs from release.json")
    if MAC_PUBKEY.read_text().strip() != data["publicKey"]:
        raise ValueError("Mac public key mismatch")
    subprocess.run(
        ["swift", str(ROOT / "scripts/verify-macos-signature.swift"), str(archive), data["signature"], str(MAC_PUBKEY)],
        check=True,
    )
    tools = subprocess.check_output(["sh", str(ROOT / "scripts/fetch-sparkle-tools.sh")], text=True).strip()
    key = Path(os.environ.get("CAPTO_MAC_RELEASE_KEY_FILE", str(Path.home() / ".config/capto/release-signing/macos-ed25519-private.key")))
    if not key.is_file():
        raise ValueError("Mac appcast verification key is required")
    for extra in ([str(archive), data["signature"]], [str(appcast)]):
        subprocess.run([str(Path(tools) / "bin/sign_update"), "--ed-key-file", str(key), "--verify", *extra], check=True)
    item = ET.parse(appcast).getroot().find("channel/item")
    enclosure = item.find("enclosure")
    expected_url = f"https://github.com/{repo}/releases/download/v{version}/{archive.name}"
    if (
        enclosure.get("url") != expected_url
        or enclosure.get(NS + "edSignature") != data["signature"]
        or enclosure.get("length") != str(data["bytes"])
        or item.findtext(NS + "version") != str(data["build"])
    ):
        raise ValueError(f"Mac appcast mismatch (expected enclosure url {expected_url}, got {enclosure.get('url')})")
    return [archive, appcast], data


def verify_win(win_dir: Path, expected_version: str) -> tuple[list[Path], dict]:
    audit = subprocess.run(
        ["python3", str(ROOT / "windows/scripts/verify-artifacts.py"), str(win_dir)],
        check=True,
        capture_output=True,
        text=True,
    )
    metadata = json.loads(audit.stdout)["artifacts"][0]
    version = metadata["version"]
    if version != expected_version:
        raise ValueError(f"Windows version {version} != expected {expected_version}")
    subprocess.run(
        [
            "openssl", "dgst", "-sha256", "-verify", str(WIN_PUBKEY),
            "-sigopt", "rsa_padding_mode:pss", "-sigopt", "rsa_pss_saltlen:digest",
            "-signature", str(win_dir / "capto-manifest.sig"),
            str(win_dir / "capto-manifest.json"),
        ],
        check=True,
    )
    assets = [
        Path(metadata["portable"]),
        Path(metadata["package"]),
        win_dir / "releases.win.json",
        win_dir / "capto-manifest.json",
        win_dir / "capto-manifest.sig",
    ]
    return assets, metadata


def sign_downloads(payload: bytes, private_key: Path, public_key: Path) -> str:
    opts = ["-sigopt", "rsa_padding_mode:pss", "-sigopt", "rsa_pss_saltlen:digest"]
    signature = subprocess.check_output(
        ["openssl", "dgst", "-sha256", "-sign", str(private_key), *opts], input=payload)
    with tempfile.NamedTemporaryFile() as sig:
        sig.write(signature)
        sig.flush()
        subprocess.run(["openssl", "dgst", "-sha256", "-verify", str(public_key),
                        "-signature", sig.name, *opts], input=payload, check=True)
    return base64.b64encode(signature).decode("ascii")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--version", required=True, help="Release version X.Y.Z (tag will be vX.Y.Z)")
    parser.add_argument("--mac-dir", type=Path, help="Prepared macOS release directory")
    parser.add_argument("--win-dir", type=Path, help="Prepared signed Windows release directory")
    parser.add_argument("--repo", default=DEFAULT_REPO, help="GitHub owner/repo")
    parser.add_argument("--gh", default=os.environ.get("GH_BIN", "gh"), help="Path to gh CLI")
    parser.add_argument("--notes", default="", help="Optional release notes text")
    parser.add_argument("--execute", action="store_true", help="Actually publish to GitHub Releases")
    args = parser.parse_args()

    if not re.fullmatch(r"(?:0|[1-9][0-9]{0,8})(?:\.(?:0|[1-9][0-9]{0,8})){2}", args.version):
        raise ValueError("Version must match X.Y.Z")
    if not args.mac_dir or not args.win_dir:
        raise ValueError("Both platforms are required for the shared latest release")
    commit = revision()
    check_release(args.gh, args.repo, args.version)
    verify_provenance(args.win_dir, args.version, commit, args.gh)

    tag = f"v{args.version}"
    assets: list[Path] = []
    summary_lines = [f"## Capto {args.version}", ""]

    mac_assets, mac_meta = verify_mac(args.mac_dir.resolve(strict=True), args.repo, args.version)
    audit_mac(mac_assets[0])
    assets.extend(mac_assets)
    summary_lines.append(f"- **macOS (Apple Silicon)**: `Capto-mac-{args.version}-arm64.zip` (SHA-256: `{mac_meta['sha256']}`)")
    win_assets, win_meta = verify_win(args.win_dir.resolve(strict=True), args.version)
    assets.extend(win_assets)
    summary_lines.append(f"- **Windows (x64 Portable)**: `Capto-win-{args.version}-Portable.zip` (SHA-256: `{win_meta['portableSha256']}`)")
    if args.notes and "capto-downloads-v1" in args.notes:
        raise ValueError("Reserved release metadata marker")
    if args.notes:
        summary_lines.extend(["", args.notes])
    summary_lines.extend([
        "",
        "> macOS 版以 Apple Development 簽署（尚未公證），更新經 Sparkle Ed25519 驗證；Windows 版無 Authenticode 簽章，更新經 RSA-PSS／SHA-256 清單驗證。",
    ])
    notes_body = "\n".join(summary_lines)

    print(f"Repo: {args.repo}; tag: {tag}; assets: {len(assets)}")
    for asset in assets:
        print(f"  - {asset.name} ({asset.stat().st_size} bytes, sha256={sha256(asset)})")

    if not args.execute:
        print("DRY RUN: pass --execute to publish to GitHub Releases.")
        return 0

    key = Path(os.environ.get("CAPTO_WIN_RELEASE_KEY_FILE", str(Path.home() / ".config/capto/release-signing/windows-release-private.pem")))
    payload = f"capto-downloads-v1 {args.version} {mac_meta['sha256']} {win_meta['portableSha256']}".encode("ascii")
    signature = sign_downloads(payload, key, WIN_PUBKEY)
    notes_body += "\n\n<!-- capto-downloads-v1 " + signature + " -->"
    subprocess.run(
        [args.gh, "release", "create", tag, "-R", args.repo, "--target", commit, "--title", f"Capto {args.version}", "--notes", notes_body, "--latest", *[str(a) for a in assets]],
        check=True,
    )
    print(f"Published: https://github.com/{args.repo}/releases/tag/{tag}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
