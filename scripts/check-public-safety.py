#!/usr/bin/env python3
"""Read-only pre-publish safety audit for public GitHub repositories.

Scans all tracked and non-ignored untracked files (`git ls-files -co --exclude-standard`)
to block private keys, tokens, hardcoded Cloudflare account IDs, personal emails,
local user paths, and internal-only directories before committing or pushing.
"""
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]

ALLOWED_PEM_PATHS = {
    "windows/config/release-public-key.pem",
}

FORBIDDEN_PATH_PREFIXES = (
    "codex/",
    ".codex/",
    ".claude/",
)

FORBIDDEN_EXTENSIONS = {
    ".p12",
    ".p8",
    ".pfx",
    ".key",
    ".jks",
    ".keystore",
    ".mobileprovision",
    ".provisionprofile",
    ".capto",
}

SKIP_CONTENT_FILES = {
    "Cargo.lock",
    "package-lock.json",
    "packages.lock.json",
}

SELF_REL_PATH = "scripts/check-public-safety.py"

CONTENT_PATTERNS = [
    ("private_key", re.compile(r"BEGIN [A-Z ]*PRIVATE" + r" KEY")),
    (
        "secret_token",
        re.compile(
            r"("
            + r"AK" + r"IA[0-9A-Z]{16}|"
            + r"gh" + r"p_[A-Za-z0-9]{20,}|"
            + r"gh" + r"o_[A-Za-z0-9]{20,}|"
            + r"github_" + r"pat_[A-Za-z0-9_]{20,}|"
            + r"sk" + r"-[A-Za-z0-9]{20,}|"
            + r"AI" + r"za[0-9A-Za-z\-_]{35}|"
            + r"xox" + r"[baprs]-[A-Za-z0-9-]{10,}"
            + r")"
        ),
    ),
    (
        "cloudflare_account_id",
        re.compile(r"""("account_id"\s*:\s*"[0-9a-f]{32}"|ACCOUNT\s*=\s*['"][0-9a-f]{32}['"])""", re.I),
    ),
    ("local_user_path", re.compile(r"(/Us" + r"ers/[^/\s`'\"]+|[A-Z]:\\Us" + r"ers\\|Synology" + r"Drive)")),
    ("email_address", re.compile(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}")),
]

ALLOWED_EMAIL_DOMAINS = (
    "example.com",
    "example.org",
    "users.noreply.github.com",
)


def list_candidate_files() -> list[str]:
    out = subprocess.check_output(
        ["git", "ls-files", "-co", "--exclude-standard"],
        cwd=ROOT,
        text=True,
    )
    return [line for line in out.splitlines() if line]


def main() -> int:
    findings: list[str] = []
    files = list_candidate_files()

    for rel in files:
        path = ROOT / rel
        if not path.is_file():
            continue

        for prefix in FORBIDDEN_PATH_PREFIXES:
            if rel.startswith(prefix):
                findings.append(f"[forbidden-dir] {rel}")

        name = path.name
        if (name == ".env" or name.startswith(".env.") or name == ".dev.vars" or name.startswith(".dev.vars.")) and name != ".env.example":
            findings.append(f"[env-file] {rel}")

        suffix = path.suffix.lower()
        if suffix in FORBIDDEN_EXTENSIONS:
            findings.append(f"[forbidden-ext] {rel}")
        if suffix == ".pem" and rel not in ALLOWED_PEM_PATHS:
            findings.append(f"[unexpected-pem] {rel}")

        if name in SKIP_CONTENT_FILES or rel == SELF_REL_PATH:
            continue

        try:
            text = path.read_text(encoding="utf-8")
        except UnicodeDecodeError:
            continue

        for lineno, line in enumerate(text.splitlines(), 1):
            for rule, pattern in CONTENT_PATTERNS:
                for match in pattern.finditer(line):
                    if rule == "email_address":
                        domain = match.group(0).split("@", 1)[1].lower()
                        if any(domain == d or domain.endswith("." + d) for d in ALLOWED_EMAIL_DOMAINS):
                            continue
                    findings.append(f"[{rule}] {rel}:{lineno}")
                    break

    if findings:
        print(f"FAIL: found {len(findings)} potential public-safety issue(s):", file=sys.stderr)
        for item in findings:
            print(f"  - {item}", file=sys.stderr)
        return 1

    print(f"OK: audited {len(files)} file(s); no sensitive files or patterns detected.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
