#!/usr/bin/env python3
"""Fail if the repo contains personal data it must never publish (this repo is public).

    python scripts/check-privacy.py             # scan every tracked file (what CI runs)
    python scripts/check-privacy.py --staged    # scan what is staged for commit (the pre-commit hook)
    python scripts/check-privacy.py --root DIR  # scan a plain folder (tests)

Checks: email addresses (except placeholders), browser/profile dump files, key and token patterns,
a git identity in git/.gitconfig, and - optionally - your own words from `.privacy-denylist`
(one literal per line, case-insensitive; that file is git-ignored, so it never leaves your machine).
Stdlib only.
"""
import argparse
import fnmatch
import os
import re
import subprocess
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent

EMAIL = re.compile(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}")
EMAIL_OK = re.compile(r"(@example\.(com|org|net)$|@users\.noreply\.github\.com$|^noreply@|^git@github\.com$|@anthropic\.com$)", re.I)
SECRET_PATTERNS = {
    "GitHub token": re.compile(r"\bgh[pousr]_[A-Za-z0-9]{30,}\b"),
    "API key (sk-...)": re.compile(r"\bsk-[A-Za-z0-9_-]{24,}\b"),
    "private key block": re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----"),
    "AWS access key": re.compile(r"\bAKIA[0-9A-Z]{16}\b"),
}
FORBIDDEN_FILES = ["Preferences", "Secure Preferences", "Local State", "Login Data", "Cookies", "History",
                   ".credentials*", "hosts.yml", ".claude.json", "id_rsa*", "id_ed25519*", "*.pem", "*.pfx", ".git-credentials", "*.rayconfig"]
MAX_BYTES = 2_000_000


def tracked_files(args) -> list[tuple[str, bytes]]:
    out = []
    if args.root:
        root = Path(args.root)
        for p in root.rglob("*"):
            if p.is_file() and ".git" not in p.relative_to(root).parts:
                out.append((p.relative_to(root).as_posix(), p.read_bytes()))
        return out
    cmd = ["git", "diff", "--cached", "--name-only", "--diff-filter=ACMR"] if args.staged else ["git", "ls-files"]
    names = subprocess.run(cmd, cwd=REPO, capture_output=True, text=True, check=True).stdout.splitlines()
    for n in names:
        if args.staged:
            r = subprocess.run(["git", "show", f":{n}"], cwd=REPO, capture_output=True)
            out.append((n, r.stdout))
        else:
            p = REPO / n
            if p.is_file():
                out.append((n, p.read_bytes()))
    return out


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--staged", action="store_true")
    ap.add_argument("--root")
    args = ap.parse_args()

    denylist_file = (Path(args.root) if args.root else REPO) / ".privacy-denylist"
    denylist = []
    if denylist_file.exists():
        denylist = [l.strip().lower() for l in denylist_file.read_text(encoding="utf-8").splitlines() if l.strip() and not l.startswith("#")]

    findings: list[str] = []
    for name, data in tracked_files(args):
        base = name.rsplit("/", 1)[-1]
        if base == ".privacy-denylist":
            continue            # your private word list is never scanned or committed
        if any(fnmatch.fnmatch(base, pat) for pat in FORBIDDEN_FILES):
            findings.append(f"{name}: a file like this holds account/browser/credential data and must not be committed")
        if len(data) > MAX_BYTES or b"\x00" in data[:4096]:
            continue
        text = data.decode("utf-8", errors="replace")
        for lineno, line in enumerate(text.splitlines(), 1):
            for m in EMAIL.finditer(line):
                if not EMAIL_OK.search(m.group(0)):
                    findings.append(f"{name}:{lineno}: email address {m.group(0)!r} (use a placeholder like you@example.com)")
            for label, rx in SECRET_PATTERNS.items():
                if rx.search(line):
                    findings.append(f"{name}:{lineno}: looks like a {label}")
            low = line.lower()
            for word in denylist:
                if word and word in low:
                    findings.append(f"{name}:{lineno}: contains {word!r} from your .privacy-denylist")
        if name == "git/.gitconfig" and re.search(r"(?im)^\s*\[user\]|^\s*(name|email)\s*=", text):
            findings.append("git/.gitconfig: must not contain a [user] section, name or email (installers ask per machine)")

    if findings:
        print(f"privacy check FAILED ({len(findings)} finding(s)):")
        for f in findings:
            print(f"  - {f}")
        print("\nRemove the data (or, for a false positive, change the text) and commit again.")
        return 1
    print("privacy check passed: no emails, secrets, profile dumps or git identity in the checked files.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
