#!/usr/bin/env python3
"""Export a SLIM VS Code profile you can import without signing in to anything.

    python vscode/export-profile.py            # reads your live VS Code, writes vscode/vscode-profile.code-profile
    python vscode/export-profile.py --dry-run  # show what would be kept/dropped, write nothing

Kept:     settings, keybindings, snippets, the extension list.
Dropped:  globalState (UI/cache state, cached theme data, command history, trusted publishers,
          remote tunnels...), settings holding absolute paths of this machine (they break elsewhere),
          and any setting whose name looks like a secret.

Import it on another machine with: Command Palette -> "Profiles: Import Profile..." -> choose the file.
Stdlib only, Python 3.11+.
"""
import argparse
import json
import os
import platform
import re
import shutil
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "themes"))
import render  # noqa: E402  (strip_jsonc lives there)

SECRET_KEY = re.compile(r"(token|secret|password|passwd|api[-_.]?key|credential)", re.I)
ABS_PATH = re.compile(r"^(?:[A-Za-z]:[\\/]|/(?:home|Users|mnt|opt|usr)/|~[\\/])")


def user_dir() -> Path:
    system = platform.system()
    if system == "Windows":
        return Path(os.environ["APPDATA"]) / "Code" / "User"
    if system == "Darwin":
        return Path.home() / "Library" / "Application Support" / "Code" / "User"
    return Path.home() / ".config" / "Code" / "User"


def has_abs_path(value) -> bool:
    if isinstance(value, str):
        return bool(ABS_PATH.match(value)) or "\\Users\\" in value or "/home/" in value
    if isinstance(value, dict):
        return any(has_abs_path(v) for v in value.values())
    if isinstance(value, list):
        return any(has_abs_path(v) for v in value)
    return False


def installed_extensions() -> list[str]:
    code = shutil.which("code")
    if not code:
        raise SystemExit("error: the `code` command is not on PATH")
    out = subprocess.run([code, "--list-extensions"], capture_output=True, text=True, check=True).stdout
    return [line.strip() for line in out.splitlines() if line.strip()]


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--user-dir", type=Path, default=None, help="VS Code User folder (default: auto)")
    ap.add_argument("--out", type=Path, default=HERE / "vscode-profile.code-profile")
    ap.add_argument("--name", default="vscode-profile")
    ap.add_argument("--dry-run", action="store_true")
    ap.add_argument("--no-plain", action="store_true", help="do not write the readable settings.json / keybindings.json / extensions.txt / snippets/")
    args = ap.parse_args()
    ud = args.user_dir or user_dir()

    settings = json.loads(render.strip_jsonc((ud / "settings.json").read_text(encoding="utf-8")))
    kept, dropped = {}, []
    for key, value in settings.items():
        if SECRET_KEY.search(key):
            dropped.append((key, "looks like a secret"))
        elif has_abs_path(value):
            dropped.append((key, "absolute path of this machine"))
        else:
            kept[key] = value

    keybindings = ud / "keybindings.json"
    snippets = {p.name: p.read_text(encoding="utf-8") for p in sorted((ud / "snippets").glob("*.json"))} \
        if (ud / "snippets").exists() else {}

    # reuse the metadata (uuid, display name) of extensions already in the committed profile
    known = {}
    if args.out.exists():
        old = json.loads(args.out.read_text(encoding="utf-8"))
        known = {e["identifier"]["id"].lower(): e for e in json.loads(old.get("extensions", "[]"))}
    extensions = [known.get(i.lower()) or {"identifier": {"id": i}, "displayName": i, "applicationScoped": False}
                  for i in installed_extensions()]

    profile = {"name": args.name,
               "settings": json.dumps({"settings": json.dumps(kept, indent=4, ensure_ascii=False) + "\n"}, ensure_ascii=False),
               "extensions": json.dumps(extensions, ensure_ascii=False)}
    if keybindings.exists():
        profile["keybindings"] = json.dumps({"keybindings": keybindings.read_text(encoding="utf-8")}, ensure_ascii=False)
    if snippets:
        profile["snippets"] = json.dumps({"snippets": snippets}, ensure_ascii=False)

    print(f"settings:    kept {len(kept)}, dropped {len(dropped)}")
    for key, why in dropped:
        print(f"   dropped   {key}  ({why})")
    print(f"keybindings: {'yes' if 'keybindings' in profile else 'none'}")
    print(f"snippets:    {len(snippets)} file(s)")
    print(f"extensions:  {len(extensions)} -> {', '.join(e['identifier']['id'] for e in extensions)}")
    print("globalState: not exported (no account/UI/cache data)")
    text = json.dumps(profile, ensure_ascii=False, separators=(",", ":"))
    print(f"size:        {len(text)} bytes")
    if args.dry_run:
        print("dry run: nothing written")
        return 0
    args.out.write_text(text, encoding="utf-8", newline="\n")
    print(f"wrote {args.out}")
    if not args.no_plain:
        # The .code-profile is JSON inside JSON inside JSON (hence the backslashes). These are the same
        # data as plain files: readable, diff-able, and what you edit by hand.
        out = args.out.parent
        (out / "settings.json").write_text(json.dumps(kept, indent=4, ensure_ascii=False) + "\n", encoding="utf-8", newline="\n")
        if keybindings.exists():
            (out / "keybindings.json").write_text(keybindings.read_text(encoding="utf-8"), encoding="utf-8", newline="\n")
        (out / "extensions.txt").write_text("".join(e["identifier"]["id"] + "\n" for e in extensions), encoding="utf-8", newline="\n")
        for fname, content in snippets.items():
            (out / "snippets").mkdir(exist_ok=True)
            (out / "snippets" / fname).write_text(content, encoding="utf-8", newline="\n")
        print(f"wrote readable copies next to it: settings.json, keybindings.json, extensions.txt, snippets/ ({out})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
