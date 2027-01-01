#!/usr/bin/env python3
"""Read-only portable/feed audit. Does not claim native execution or publisher trust."""
import argparse
import hashlib
import json
from pathlib import Path, PurePosixPath
import struct
import xml.etree.ElementTree as ET
import zipfile


def require(condition, message):
    if not condition:
        raise ValueError(message)


def digest(path, algorithm="sha256"):
    value = hashlib.new(algorithm)
    with path.open("rb") as source:
        for block in iter(lambda: source.read(1024 * 1024), b""):
            value.update(block)
    return value.hexdigest()


def audit(directory, published=None):
    directory = directory.resolve(strict=True)
    manifest = json.loads((directory / "capto-manifest.json").read_text())
    require(isinstance(manifest, dict) and manifest, "Empty/invalid manifest")
    for name, expected in manifest.items():
        require(Path(name).name == name and "\\" not in name, "Unsafe manifest path")
        require(digest(directory / name) == expected.lower(), f"Manifest hash: {name}")
    require("releases.win.json" in manifest, "Feed not covered by manifest")
    feed = json.loads((directory / "releases.win.json").read_text())
    assets = [a for a in feed["Assets"] if a["PackageId"] == "Capto" and a["Type"] == "Full"]
    require(len(assets) == 1, "Expected one full Capto package per version directory")
    asset = assets[0]
    package = directory / asset["FileName"]
    require(asset["FileName"] in manifest, "Package not covered by manifest")
    require(package.stat().st_size == asset["Size"], "Feed package size mismatch")
    for field, algorithm in (("SHA1", "sha1"), ("SHA256", "sha256")):
        require(digest(package, algorithm) == asset[field].lower(), f"Feed {field} mismatch")
    version = asset["Version"]
    portable = directory / f"Capto-win-{version}-Portable.zip"
    require(portable.name in manifest, "ZIP not covered by manifest")
    with zipfile.ZipFile(portable) as archive:
        names = archive.namelist()
        require(len(names) == len(set(names)), "Duplicate ZIP member")
        for name in names:
            parts = PurePosixPath(name).parts
            require(not name.startswith(("/", "\\")) and ".." not in parts and "\\" not in name,
                    f"Unsafe ZIP path: {name}")
            require("Data" not in parts and not name.lower().endswith((".pfx", ".p12", ".key", ".pem")),
                    f"Unexpected user data/signing material: {name}")
        require(archive.testzip() is None, "ZIP CRC failed")
        required = {".portable", "Capto.exe", "Update.exe", "current/Capto.exe", "current/Capto.dll",
                    "current/sq.version", "current/coreclr.dll", "current/PresentationFramework.dll"}
        require(required.issubset(names), "Missing portable/runtime members")
        metadata = ET.fromstring(archive.read("current/sq.version"))
        values = {node.tag.split("}")[-1]: node.text for node in metadata.iter()}
        require(values.get("version") == version and values.get("rid") == "win-x64", "Package identity mismatch")
        runtime = json.loads(archive.read("current/Capto.runtimeconfig.json"))["runtimeOptions"]
        frameworks = {f["name"]: f["version"] for f in runtime.get("includedFrameworks", [])}
        require(frameworks == {"Microsoft.NETCore.App": "10.0.12", "Microsoft.WindowsDesktop.App": "10.0.12"},
                "Unexpected self-contained runtime versions")
        exe = archive.read("current/Capto.exe")
        pe = struct.unpack_from("<I", exe, 0x3C)[0]
        require(exe[:2] == b"MZ" and exe[pe:pe+4] == b"PE\0\0" and
                struct.unpack_from("<H", exe, pe+4)[0] == 0x8664, "App executable is not x64 PE")
        host = archive.read("current/Capto.dll")
        require("CAPTO_FIXTURE_ONLY".encode("utf-16le") not in host, "Test host in production ZIP")
        dll_hash = hashlib.sha256(host).hexdigest()
        if published:
            for name in ("Capto.dll", "Capto.Core.dll", "Capto.Update.dll"):
                require(archive.read("current/" + name) == (published / name).read_bytes(),
                        f"Current publish differs from portable: {name}")
    return {"version": version, "portable": str(portable), "portableSha256": digest(portable),
            "package": str(package), "packageSha256": digest(package), "packageBytes": package.stat().st_size,
            "appDllSha256": dll_hash, "nativeExecutionVerified": False, "publisherSignatureVerified": False}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directories", nargs="+", type=Path)
    parser.add_argument("--published", type=Path, help="Compare last version with fresh self-contained publish")
    args = parser.parse_args()
    reports = [audit(directory, args.published if i == len(args.directories)-1 else None)
               for i, directory in enumerate(args.directories)]
    if len(reports) > 1:
        require(len({r["version"] for r in reports}) == len(reports), "Duplicate release versions")
        require(len({r["appDllSha256"] for r in reports}) == len(reports), "Versions have identical application DLLs")
    print(json.dumps({"result": "pass", "artifacts": reports}, indent=2))
