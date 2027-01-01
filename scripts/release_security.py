"""Release policy shared by the local signer and publisher."""
import json
import os
from pathlib import Path
import re
import subprocess
import zipfile

ROOT = Path(__file__).resolve().parents[1]
REPO = "cowsea2012/capto"
WORKFLOW = REPO + "/.github/workflows/build-windows.yml"


def revision():
    def git(*args):
        return subprocess.check_output(["git", *args], cwd=ROOT, text=True).strip()

    if git("status", "--porcelain"):
        raise ValueError("Commit the reviewed source before signing")
    head = git("rev-parse", "HEAD")
    requested = os.environ.get("CAPTO_BUILD_COMMIT", head)
    if not re.fullmatch("[0-9a-f]{40}", requested) or git("rev-parse", requested + "^{tree}") != git("rev-parse", "HEAD^{tree}"):
        raise ValueError("Windows build source differs from the reviewed tree")
    return requested


def verify_provenance(folder, version, commit, gh="gh"):
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version):
        raise ValueError("Invalid version")
    expected = {f"Capto-win-{version}-Portable.zip", f"Capto-{version}-full.nupkg", "releases.win.json"}
    entries = list(folder.iterdir())
    if any(p.is_symlink() or not p.is_file() for p in entries) or (
        {p.name for p in entries} - {"capto-manifest.json", "capto-manifest.sig"} != expected
    ):
        raise ValueError("Expected one clean, version-specific Windows artifact directory")
    for name in sorted(expected):
        subprocess.run([gh, "attestation", "verify", str(folder / name), "--repo", REPO,
                        "--signer-workflow", WORKFLOW, "--source-ref", "refs/heads/main",
                        "--source-digest", commit, "--deny-self-hosted-runners"], check=True)


def check_release(gh, repo, version):
    if repo != REPO:
        raise ValueError("Unexpected publication repository")

    def api(endpoint):
        return json.loads(subprocess.check_output([gh, "api", f"repos/{repo}/{endpoint}"]))

    if not api("immutable-releases").get("enabled"):
        raise ValueError("Release immutability is required")
    latest = api("releases/latest")["tag_name"]
    if not re.fullmatch(r"v[0-9]+\.[0-9]+\.[0-9]+", latest) or (
        tuple(map(int, version.split("."))) <= tuple(map(int, latest[1:].split(".")))
    ):
        raise ValueError(f"Choose a newer version than {latest}")
    tag = f"refs/tags/v{version}"
    if any(ref["ref"] == tag for ref in api(f"git/matching-refs/tags/v{version}")):
        raise ValueError("Release tag already exists")


def audit_mac(archive):
    markers = (bytes(str(Path.home()), "utf-8"), b"/Us" + b"ers/", b"BEGIN PRIVATE" + b" KEY")
    with zipfile.ZipFile(archive) as bundle:
        for member in bundle.infolist():
            data = bundle.read(member)
            if any(marker in data or marker in member.filename.encode() for marker in markers):
                raise ValueError(f"Private build path or signing material in {member.filename}")


if __name__ == "__main__":
    import sys
    if len(sys.argv) == 3 and sys.argv[1] == "audit-mac":
        audit_mac(Path(sys.argv[2]))
    elif len(sys.argv) == 4 and sys.argv[1] == "verify-windows":
        verify_provenance(Path(sys.argv[2]), sys.argv[3], revision(), os.environ.get("GH_BIN", "gh"))
    else:
        raise SystemExit("Expected audit-mac ARCHIVE or verify-windows DIR VERSION")
