#!/usr/bin/env python3
"""Install themes, fonts and tools from this dotfiles repo (Windows, Linux, macOS).

Two modes, same engine:

  python setup.py default            # sensible defaults for this OS (shows a plan, asks first)
  python setup.py custom             # interactive: pick theme, fonts, tools, apps
  python setup.py custom --theme softblue --fonts jetbrains-mono,0xproto --tools all --apps herdr,vscode --yes

Everything an agent needs is machine-readable:

  python setup.py list --json                       # catalog + the questions to ask the user
  python setup.py custom ... --dry-run --json       # the exact plan, nothing changed
  python setup.py custom ... --yes                  # apply (only after the user agreed to the plan)
  python setup.py add-tool lazygit --os linux,macos # add a tool to mise/config.toml and install it

Selections are comma lists of ids, or `all`, `none`, `default`.
Stdlib only, Python 3.11+. Run it with mise's python on a fresh machine:  mise exec python -- python setup.py ...
Exit codes: 0 ok, 1 an action failed, 2 bad usage, 3 plan not confirmed (pass --yes).
"""
from __future__ import annotations

import argparse
import hashlib
import importlib.util
import json
import os
import platform
import re
import shutil
import subprocess
import sys
import tempfile
import tomllib
import urllib.request
import zipfile
from datetime import datetime
from pathlib import Path

REPO = Path(__file__).resolve().parent
SYSTEM = {"Windows": "windows", "Linux": "linux", "Darwin": "macos"}.get(platform.system(), "linux")
ALL_OS = ["windows", "linux", "macos"]
STAMP = datetime.now().strftime("%Y%m%d-%H%M%S")
DEFAULT_THEME = "ultradark"

try:
    sys.stdout.reconfigure(encoding="utf-8")
except Exception:  # pragma: no cover
    pass


def _load_render():
    spec = importlib.util.spec_from_file_location("render", REPO / "themes" / "render.py")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


R = _load_render()


# --------------------------------------------------------------------------- environment
class Env:
    """Where things live on this machine. `sandbox` redirects every write under one folder (for tests)."""

    def __init__(self, sandbox: str | None = None):
        self.sandbox = Path(sandbox).resolve() if sandbox else None
        if self.sandbox:
            self.home = self.sandbox / "home"
            self.appdata = self.sandbox / "appdata"
            self.localappdata = self.sandbox / "localappdata"
        else:
            self.home = Path.home()
            self.appdata = Path(os.environ.get("APPDATA") or self.home / ".config")
            self.localappdata = Path(os.environ.get("LOCALAPPDATA") or self.home / ".local" / "share")
        self.xdg = self.home / ".config"
        base = self.localappdata if SYSTEM == "windows" else self.home / ".local" / "state"
        self.backup_dir = base / "dotfiles-backups" / STAMP

    def backup(self, path: Path) -> None:
        flat = re.sub(r"[\\/:*?\"<>|]", "_", str(path))
        self.backup_dir.mkdir(parents=True, exist_ok=True)
        shutil.copy2(path, self.backup_dir / (flat[-150:] + ".bak"))


def write_text(env: Env, path: Path, text: str) -> str:
    path.parent.mkdir(parents=True, exist_ok=True)
    if path.exists():
        old = path.read_text(encoding="utf-8")
        if old.replace("\r\n", "\n") == text.replace("\r\n", "\n"):
            return f"unchanged  {path}"
        env.backup(path)
    path.write_text(text, encoding="utf-8", newline="\n")
    return f"wrote      {path}"


def parse_jsonc(text: str):
    return json.loads(R.strip_jsonc(text))   # string-aware: keeps URLs in strings, drops // and /* */


# --------------------------------------------------------------------------- catalog
def load_toml(path: Path) -> dict:
    return tomllib.loads(path.read_text(encoding="utf-8"))


def themes() -> dict:
    return {p.parent.name: load_toml(p) for p in sorted((REPO / "themes").glob("*/colors.toml"))}


def fonts_catalog() -> tuple[str, dict]:
    data = load_toml(REPO / "themes" / "fonts.toml")
    version = data.pop("nerd_fonts_version", "v3.4.0")
    return version, data


def tools_catalog() -> dict:
    out = {}
    for key, val in load_toml(REPO / "mise" / "config.toml").get("tools", {}).items():
        spec = val if isinstance(val, str) else val.get("version", "latest")
        oses = ALL_OS if isinstance(val, str) else val.get("os", ALL_OS)
        out[key] = {"spec": spec, "os": list(oses)}
    return out


def mise_env() -> dict:
    e = os.environ.copy()
    e["MISE_GLOBAL_CONFIG_FILE"] = str(REPO / "mise" / "config.toml")
    return e


def mise_installed() -> set[str] | None:
    if not shutil.which("mise"):
        return None
    try:
        r = subprocess.run(["mise", "ls", "--json"], capture_output=True, text=True, env=mise_env(), timeout=60)
        data = json.loads(r.stdout)
        return {name for name, entries in data.items() if any(e.get("installed") for e in entries)}
    except Exception:
        return None


def font_dir(env: Env, archive: str) -> Path:
    if SYSTEM == "windows":
        return env.localappdata / "Microsoft" / "Windows" / "Fonts"
    if SYSTEM == "macos":
        return env.home / "Library" / "Fonts"
    return env.home / ".local" / "share" / "fonts" / "NerdFonts" / Path(archive).stem


def font_installed(env: Env, font: dict) -> bool:
    prefix = font["file_prefix"].lower()
    if SYSTEM == "windows":
        dirs = [env.localappdata / "Microsoft" / "Windows" / "Fonts"]
        if not env.sandbox:
            dirs.append(Path(os.environ.get("WINDIR", "C:/Windows")) / "Fonts")
    elif SYSTEM == "macos":
        dirs = [env.home / "Library" / "Fonts"] + ([] if env.sandbox else [Path("/Library/Fonts")])
    else:
        dirs = [env.home / ".local" / "share" / "fonts"] + ([] if env.sandbox else [Path("/usr/share/fonts"), Path("/usr/local/share/fonts")])
    for d in dirs:
        if d.exists() and any(p.name.lower().startswith(prefix) for p in d.rglob("*") if p.is_file()):
            return True
    return False


# apps a theme can be applied to ------------------------------------------------------
def wt_path(env: Env) -> Path:
    base = env.localappdata
    cands = [base / "Packages" / "Microsoft.WindowsTerminal_8wekyb3d8bbwe" / "LocalState" / "settings.json",
             base / "Packages" / "Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe" / "LocalState" / "settings.json",
             base / "Microsoft" / "Windows Terminal" / "settings.json"]
    return next((c for c in cands if c.exists()), cands[0])


def herdr_path(env: Env) -> Path:
    return (env.appdata / "herdr" if SYSTEM == "windows" else env.xdg / "herdr") / "config.toml"


APPS = {
    "windows-terminal": dict(os=["windows"], default=True, wired=True,
                             desc="Windows Terminal colour scheme, merged into settings.json (backed up)"),
    "ghostty": dict(os=["linux", "macos"], default=True, wired=True,
                    desc="Ghostty theme file + the `theme =` line in its config"),
    "herdr": dict(os=ALL_OS, default=True, wired=True,
                  desc="herdr [theme] block (between setup.py markers)"),
    "osc-shell": dict(os=["linux", "macos"], default=True, wired=True,
                      desc="xterm OSC palette script sourced by bash/zsh (for terminals without their own theme)"),
    "vscode": dict(os=ALL_OS, default=False, wired=False,
                   desc="VS Code colour-theme extension in ~/.vscode/extensions (then pick it: Preferences: Color Theme)"),
    "hyprland": dict(os=["linux"], default=False, wired=False,
                     desc="Hyprland variables file ~/.config/hypr/theme.conf (source it from hyprland.conf)"),
    "hyprlock": dict(os=["linux"], default=False, wired=False,
                     desc="Hyprlock colour variables ~/.config/hypr/hyprlock-theme.conf (replaces the colour block)"),
    "waybar": dict(os=["linux"], default=False, wired=False,
                   desc="Waybar @define-color file ~/.config/waybar/theme.css (@import it)"),
    "wofi": dict(os=["linux"], default=False, wired=False,
                 desc="Wofi @define-color file ~/.config/wofi/theme.css (@import it)"),
}


def app_detected(app: str, env: Env) -> bool:
    if app == "windows-terminal":
        return wt_path(env).exists()
    if app == "herdr":
        return bool(shutil.which("herdr")) or herdr_path(env).exists()
    if app == "ghostty":
        return bool(shutil.which("ghostty")) or (env.xdg / "ghostty").exists()
    if app == "vscode":
        return bool(shutil.which("code")) or (env.home / ".vscode").exists()
    if app == "osc-shell":
        return any((env.home / f).exists() for f in (".bashrc", ".zshrc"))
    exe = {"hyprland": "Hyprland", "hyprlock": "hyprlock", "waybar": "waybar", "wofi": "wofi"}[app]
    folder = {"hyprland": "hypr", "hyprlock": "hypr", "waybar": "waybar", "wofi": "wofi"}[app]
    return bool(shutil.which(exe)) or (env.xdg / folder).exists()


# --------------------------------------------------------------------------- theme appliers
def apply_windows_terminal(env, tid, t):
    schemes = json.loads(R.render_wt(t))
    path = wt_path(env)
    data = parse_jsonc(path.read_text(encoding="utf-8")) if path.exists() else {}
    before = json.dumps(data, sort_keys=True)
    names = {s["name"] for s in schemes}
    data["schemes"] = [s for s in data.get("schemes", []) if s.get("name") not in names] + schemes
    prof = data.setdefault("profiles", {})
    if isinstance(prof, list):
        prof = data["profiles"] = {"list": prof}
    d = prof.setdefault("defaults", {})
    d["colorScheme"] = schemes[0]["name"]
    ua = d.get("unfocusedAppearance", {})
    if len(schemes) > 1:
        ua["colorScheme"] = schemes[1]["name"]
        d["unfocusedAppearance"] = ua
    elif ua:
        ua.pop("colorScheme", None)
        if ua:
            d["unfocusedAppearance"] = ua
        else:
            d.pop("unfocusedAppearance", None)
    if json.dumps(data, sort_keys=True) == before:
        return [f"unchanged  {path}"]
    return [write_text(env, path, json.dumps(data, indent=4) + "\n")]


HERDR_BEGIN, HERDR_END = "# >>> theme (setup.py) >>>", "# <<< theme (setup.py) <<<"


def apply_herdr(env, tid, t):
    path = herdr_path(env)
    text = path.read_text(encoding="utf-8").replace("\r\n", "\n") if path.exists() else ""
    block = f"{HERDR_BEGIN}\n{R.render_herdr(t)}\n{HERDR_END}\n"
    marked = re.compile(rf"(?s){re.escape(HERDR_BEGIN)}.*?{re.escape(HERDR_END)}\n?")
    if marked.search(text):
        text = marked.sub(lambda m: block, text, count=1)       # replace in place
    else:
        text = re.sub(r"(?ms)^\[theme(?:\.[^\]\n]*)?\][ \t]*\n.*?(?=^\[|\Z)", "", text)
        text = text.rstrip("\n") + ("\n\n" if text.strip() else "") + block
    return [write_text(env, path, text)]


def apply_ghostty(env, tid, t):
    name = f"zun-{tid}"
    out = [write_text(env, env.xdg / "ghostty" / "themes" / name, R.render_ghostty(t) + "\n")]
    cfg = env.xdg / "ghostty" / "config"
    text = cfg.read_text(encoding="utf-8") if cfg.exists() else ""
    if re.search(r"(?m)^theme\s*=", text):
        text = re.sub(r"(?m)^theme\s*=.*$", f"theme = {name}", text, count=1)
    else:
        text = text.rstrip("\n") + ("\n" if text else "") + f"theme = {name}\n"
    out.append(write_text(env, cfg, text))
    return out


def apply_osc(env, tid, t):
    script = env.xdg / "dotfiles" / "theme.sh"
    out = [write_text(env, script, R.render_osc(t))]
    line = '[ -r "$HOME/.config/dotfiles/theme.sh" ] && . "$HOME/.config/dotfiles/theme.sh"'
    for rc in (".bashrc", ".zshrc"):
        p = env.home / rc
        if p.exists():
            body = p.read_text(encoding="utf-8")
            if "dotfiles: ultradark >>>" in body or "dotfiles: theme >>>" in body:
                out.append(f"ok         {p} already sources the theme")
            else:
                env.backup(p)
                p.write_text(body.rstrip("\n") + f"\n\n# >>> dotfiles: theme >>>\n{line}\n# <<< dotfiles: theme <<<\n",
                             encoding="utf-8", newline="\n")
                out.append(f"added      theme block -> {p}")
    return out


def apply_vscode(env, tid, t):
    ext = env.home / ".vscode" / "extensions" / f"zunlyth.dotfiles-{tid}-0.0.1"
    pkg = {"name": f"dotfiles-{tid}", "displayName": f"{t['name']} (dotfiles)", "publisher": "zunlyth",
           "version": "0.0.1", "engines": {"vscode": "^1.60.0"}, "categories": ["Themes"],
           "contributes": {"themes": [{"label": t["name"], "uiTheme": "vs-dark",
                                       "path": f"./themes/{tid}-color-theme.json"}]}}
    return [write_text(env, ext / "package.json", json.dumps(pkg, indent=2) + "\n"),
            write_text(env, ext / "themes" / f"{tid}-color-theme.json", R.render_vscode(t) + "\n"),
            f"next       restart VS Code, then run 'Preferences: Color Theme' and pick '{t['name']}'"]


def _simple(rel_dir, filename, renderer):
    def run(env, tid, t):
        p = env.xdg / rel_dir / filename
        return [write_text(env, p, renderer(t) + "\n"), f"next       not wired: include {filename} from your {rel_dir} config"]
    return run


APPLIERS = {
    "windows-terminal": apply_windows_terminal, "herdr": apply_herdr, "ghostty": apply_ghostty,
    "osc-shell": apply_osc, "vscode": apply_vscode,
    "hyprland": _simple("hypr", "theme.conf", R.render_hyprland),
    "hyprlock": _simple("hypr", "hyprlock-theme.conf", R.render_hyprlock),
    "waybar": _simple("waybar", "theme.css", R.render_css),
    "wofi": _simple("wofi", "theme.css", R.render_wofi),
}


# --------------------------------------------------------------------------- fonts
_archive_cache: dict[str, Path] = {}
_tmp_holder: list = []


def _tmpdir() -> Path:
    """Scratch folder for downloads, created only when a font is actually fetched."""
    if not _tmp_holder:
        _tmp_holder.append(tempfile.TemporaryDirectory(prefix="dotfiles-fonts-"))
    return Path(_tmp_holder[0].name)


def _download(url: str, dest: Path) -> None:
    req = urllib.request.Request(url, headers={"User-Agent": "dotfiles-setup"})
    with urllib.request.urlopen(req, timeout=120) as r, open(dest, "wb") as f:
        shutil.copyfileobj(r, f)


def _expected_sha(version: str, archive: str) -> str:
    sums = _tmpdir() / f"SHA-256-{version}.txt"
    if not sums.exists():
        _download(f"https://github.com/ryanoasis/nerd-fonts/releases/download/{version}/SHA-256.txt", sums)
    for line in sums.read_text(encoding="utf-8", errors="replace").splitlines():
        parts = line.split()
        if len(parts) >= 2 and parts[-1].lstrip("*") == archive:
            return parts[0].lower()
    raise RuntimeError(f"no published checksum for {archive}; re-run with --no-verify to skip verification")


def fetch_archive(version: str, archive: str, verify: bool) -> Path:
    if archive in _archive_cache:
        return _archive_cache[archive]
    dest = _tmpdir() / archive
    _download(f"https://github.com/ryanoasis/nerd-fonts/releases/download/{version}/{archive}", dest)
    if verify:
        want = _expected_sha(version, archive)
        got = hashlib.sha256(dest.read_bytes()).hexdigest()
        if got != want:
            raise RuntimeError(f"SHA-256 mismatch for {archive}: expected {want}, got {got}")
    _archive_cache[archive] = dest
    return dest


def install_archive(env: Env, version: str, archive: str, verify: bool) -> list[str]:
    zpath = fetch_archive(version, archive, verify)
    dest = font_dir(env, archive)
    dest.mkdir(parents=True, exist_ok=True)
    installed = []
    with zipfile.ZipFile(zpath) as zf:
        for m in zf.namelist():
            if m.lower().endswith((".ttf", ".otf")):
                target = dest / Path(m).name          # basename only: no path traversal
                target.write_bytes(zf.read(m))
                installed.append(target)
    if not env.sandbox:
        if SYSTEM == "windows":
            import ctypes
            import winreg
            with winreg.CreateKey(winreg.HKEY_CURRENT_USER, r"Software\Microsoft\Windows NT\CurrentVersion\Fonts") as k:
                for p in installed:
                    kind = "TrueType" if p.suffix.lower() == ".ttf" else "OpenType"
                    winreg.SetValueEx(k, f"{p.stem} ({kind})", 0, winreg.REG_SZ, str(p))
            ctypes.windll.user32.SendMessageTimeoutW(0xFFFF, 0x1D, 0, 0, 2, 1000, None)
        elif SYSTEM == "linux" and shutil.which("fc-cache"):
            subprocess.run(["fc-cache", "-f", str(dest)], check=False)
    return [f"installed  {len(installed)} font files -> {dest}", "next       restart apps that use the font"]


# --------------------------------------------------------------------------- plan
class Action:
    def __init__(self, kind, id, desc, fn):
        self.kind, self.id, self.desc, self.fn = kind, id, desc, fn
        self.result: list[str] = []
        self.ok: bool | None = None

    def json(self):
        d = {"kind": self.kind, "id": self.id, "description": self.desc}
        if self.ok is not None:
            d.update(ok=self.ok, result=self.result)
        return d


def build_plan(sel: dict, env: Env, cat: dict, detect_only: bool, verify: bool):
    actions, notes = [], []
    tid = sel.get("theme")
    if sel["apps"] and not tid:
        raise SystemExit("error: apps were selected but no theme (use --theme <id>)")
    for app in sel["apps"]:
        meta = APPS[app]
        if SYSTEM not in meta["os"]:
            notes.append(f"skip {app}: only on {', '.join(meta['os'])}")
        elif detect_only and not app_detected(app, env):
            notes.append(f"skip {app}: not detected on this machine")
        else:
            t = cat["themes"][tid]
            actions.append(Action("theme", app, f"apply {t['name']} to {app}: {meta['desc']}",
                                  (lambda a=app, t=t: APPLIERS[a](env, tid, t))))
    version, fonts = cat["fonts_version"], cat["fonts"]
    by_archive: dict[str, list[str]] = {}
    for fid in sel["fonts"]:
        f = fonts[fid]
        if font_installed(env, f):
            notes.append(f"skip font {fid}: already installed")
        else:
            by_archive.setdefault(f["archive"], []).append(fid)
    for archive, fids in by_archive.items():
        fams = ", ".join(fonts[i]["family"] for i in fids)
        actions.append(Action("font", ",".join(fids), f"download + install {archive} ({fams}), SHA-256 {'verified' if verify else 'NOT verified'}",
                              (lambda a=archive: install_archive(env, version, a, verify))))
    installed = mise_installed() if not env.sandbox else None
    for tool in sel["tools"]:
        meta = cat["tools"][tool]
        if SYSTEM not in meta["os"]:
            notes.append(f"skip tool {tool}: only on {', '.join(meta['os'])}")
        elif installed is not None and tool in installed:
            notes.append(f"skip tool {tool}: already installed")
        else:
            actions.append(Action("tool", tool, f"mise install {tool} ({meta['spec']})",
                                  (lambda n=tool: _mise_install(n))))
    for name in sel.get("add_tools", []):
        actions.append(Action("tool", name, f"add {name} to mise/config.toml and install it",
                              (lambda n=name: add_tool(n, "latest", None, False, True))))
    return actions, notes


def _mise_install(name: str) -> list[str]:
    if not shutil.which("mise"):
        raise RuntimeError("mise is not installed - run bootstrap/mise.ps1 (Windows) or bootstrap/bootstrap.sh (Linux) first")
    subprocess.run(["mise", "install", name], env=mise_env(), check=True)
    return [f"installed  {name}", "next       run install.ps1 / bootstrap.sh to sync mise/config.toml into ~/.config/mise"]


# --------------------------------------------------------------------------- add-tool
def add_tool(name: str, version: str, oses: list[str] | None, dry_run: bool, install: bool) -> list[str]:
    cfg = REPO / "mise" / "config.toml"
    raw = cfg.read_text(encoding="utf-8")
    nl = "\r\n" if "\r\n" in raw else "\n"
    if name in load_toml(cfg).get("tools", {}):
        raise RuntimeError(f"{name} is already in mise/config.toml")
    if ":" not in name:
        if not shutil.which("mise"):
            raise RuntimeError("mise is not installed, cannot check the registry")
        if subprocess.run(["mise", "registry", name], capture_output=True).returncode != 0:
            raise RuntimeError(f"'{name}' is not in the mise registry; use a backend id like github:owner/repo, cargo:crate or npm:package")
    key = name if re.fullmatch(r"[A-Za-z0-9_-]+", name) else f'"{name}"'
    value = f'"{version}"' if not oses else f'{{ version = "{version}", os = [{", ".join(chr(34) + o + chr(34) for o in oses)}] }}'
    entry = f"{key} = {value}"
    lines = raw.splitlines()
    start = next(i for i, l in enumerate(lines) if l.strip() == "[tools]")
    end = next((i for i in range(start + 1, len(lines)) if lines[i].startswith("[")), len(lines))
    last = max(i for i in range(start + 1, end) if re.match(r'^\s*"?[A-Za-z0-9_:./@-]+"?\s*=', lines[i]))
    out = [f"{'would add' if dry_run else 'added'}     {entry}  -> mise/config.toml"]
    if not dry_run:
        lines.insert(last + 1, entry)
        cfg.write_text(nl.join(lines) + nl, encoding="utf-8", newline="")
        if install:
            out += _mise_install(name)
    return out


# --------------------------------------------------------------------------- selections / questions
def catalog(env: Env) -> dict:
    version, fonts = fonts_catalog()
    return {"themes": themes(), "fonts": fonts, "fonts_version": version, "tools": tools_catalog()}


def defaults(cat: dict, env: Env) -> dict:
    return {"theme": DEFAULT_THEME if DEFAULT_THEME in cat["themes"] else next(iter(cat["themes"])),
            "fonts": [i for i, f in cat["fonts"].items() if SYSTEM in f.get("default_on", [])],
            "tools": [i for i, t in cat["tools"].items() if SYSTEM in t["os"]],
            "apps": [a for a, m in APPS.items() if SYSTEM in m["os"] and m["default"]],
            "add_tools": []}


def list_json(cat: dict, env: Env) -> dict:
    d = defaults(cat, env)
    inst = mise_installed() if not env.sandbox else None
    themes_j = [{"id": i, "name": t["name"], "default": i == d["theme"], "has_unfocused": "unfocused" in t} for i, t in cat["themes"].items()]
    fonts_j = [{"id": i, "family": f["family"], "archive": f["archive"], "default": i in d["fonts"],
                "installed": font_installed(env, f), "used_by": f.get("used_by", [])} for i, f in cat["fonts"].items()]
    tools_j = [{"id": i, "spec": t["spec"], "os": t["os"], "available_here": SYSTEM in t["os"], "default": i in d["tools"],
                "installed": None if inst is None else i in inst} for i, t in cat["tools"].items()]
    apps_j = [{"id": a, "description": m["desc"], "os": m["os"], "available_here": SYSTEM in m["os"], "default": a in d["apps"],
               "detected": app_detected(a, env) if SYSTEM in m["os"] else False, "wired": m["wired"]} for a, m in APPS.items()]
    questions = [
        {"id": "theme", "type": "single", "prompt": "Which colour theme?", "choices": [t["id"] for t in themes_j],
         "default": d["theme"], "flag": "--theme", "note": "'none' skips themes"},
        {"id": "apps", "type": "multi", "prompt": "Apply the theme to which apps?", "choices": [a["id"] for a in apps_j if a["available_here"]],
         "default": d["apps"], "flag": "--apps", "note": "unwired apps only get generated files; see each description"},
        {"id": "fonts", "type": "multi", "prompt": "Install which Nerd Fonts?", "choices": [f["id"] for f in fonts_j],
         "default": d["fonts"], "flag": "--fonts"},
        {"id": "tools", "type": "multi", "prompt": "Install which tools (via mise)?", "choices": [t["id"] for t in tools_j if t["available_here"]],
         "default": d["tools"], "flag": "--tools"},
        {"id": "add_tools", "type": "free-text-list", "prompt": "Any other tools to add? (mise registry names or backend ids like github:owner/repo)",
         "default": [], "flag": "--add-tools"},
    ]
    return {"os": SYSTEM, "sandbox": bool(env.sandbox), "themes": themes_j, "fonts": fonts_j, "tools": tools_j, "apps": apps_j,
            "default": d, "questions": questions,
            "protocol": "Ask the user the questions, run `custom ... --dry-run --json`, show the plan, and only after they agree run the same command with --yes."}


def parse_list(val, all_ids, default_ids, kind):
    if val is None or val == "none":
        return []
    if val == "all":
        return list(all_ids)
    if val == "default":
        return list(default_ids)
    ids = [x.strip() for x in val.split(",") if x.strip()]
    bad = [i for i in ids if i not in all_ids]
    if bad:
        raise SystemExit(f"error: unknown {kind}: {', '.join(bad)} (valid: {', '.join(all_ids)})")
    return ids


def ask_many(title, choices, default):
    print(f"\n{title}")
    for i, c in enumerate(choices, 1):
        print(f"  {i}. {c}{'  (default)' if c in default else ''}")
    raw = input("  numbers/ids separated by commas, a=all, n=none, Enter=defaults: ").strip().lower()
    if raw == "":
        return list(default)
    if raw == "a":
        return list(choices)
    if raw == "n":
        return []
    out = []
    for part in raw.replace(" ", "").split(","):
        out.append(choices[int(part) - 1] if part.isdigit() and 0 < int(part) <= len(choices) else part)
    bad = [o for o in out if o not in choices]
    if bad:
        raise SystemExit(f"error: unknown choice: {', '.join(bad)}")
    return out


def interactive(cat, env):
    d = defaults(cat, env)
    tids = list(cat["themes"]) + ["none"]
    print(f"Custom setup for {SYSTEM}. Press Enter to accept a default.")
    t = ask_many("Theme (pick one)", tids, [d["theme"]])
    theme = None if not t or t[0] == "none" else t[0]
    avail_apps = [a for a, m in APPS.items() if SYSTEM in m["os"]]
    apps = ask_many("Apply the theme to", avail_apps, d["apps"]) if theme else []
    fonts = ask_many("Nerd Fonts to install", list(cat["fonts"]), d["fonts"])
    tools = ask_many("Tools to install via mise", [i for i, x in cat["tools"].items() if SYSTEM in x["os"]], [])
    extra = []
    while True:
        n = input("\nAdd another tool by name (blank to finish): ").strip()
        if not n:
            break
        extra.append(n)
    return {"theme": theme, "fonts": fonts, "tools": tools, "apps": apps, "add_tools": extra}


# --------------------------------------------------------------------------- main
def run_selection(args, sel, env, cat, detect_only):
    actions, notes = build_plan(sel, env, cat, detect_only, not args.no_verify)
    if args.json and args.dry_run:
        print(json.dumps({"os": SYSTEM, "selection": sel, "actions": [a.json() for a in actions], "notes": notes}, indent=2))
        return 0
    if not args.json:
        print(f"\nPlan for {SYSTEM}{' (sandbox)' if env.sandbox else ''}:")
        for a in actions:
            print(f"  - [{a.kind}] {a.desc}")
        for n in notes:
            print(f"  . {n}")
        if not actions:
            print("  nothing to do.")
    if args.dry_run or not actions:
        return 0
    if not args.yes:
        answer = ""
        if sys.stdin.isatty() and not args.json:
            try:
                answer = input("\nApply this plan? [y/N] ").strip().lower()
            except EOFError:          # e.g. stdin is NUL on Windows: looks like a tty, is not
                answer = ""
        if answer not in ("y", "yes"):
            print("not applied: pass --yes to confirm this plan.", file=sys.stderr)
            return 3
    failed = 0
    for a in actions:
        try:
            a.result, a.ok = a.fn(), True
        except Exception as e:  # keep going: one failure should not block the rest
            a.result, a.ok, failed = [f"FAILED: {e}"], False, failed + 1
        if not args.json:
            print(f"\n[{a.kind}] {a.id}: {'ok' if a.ok else 'FAILED'}")
            for line in a.result:
                print(f"    {line}")
    if args.json:
        print(json.dumps({"os": SYSTEM, "actions": [a.json() for a in actions], "notes": notes, "failed": failed}, indent=2))
    elif env.backup_dir.exists():
        print(f"\nreplaced files were backed up in {env.backup_dir}")
    return 1 if failed else 0


def main(argv=None) -> int:
    p = argparse.ArgumentParser(prog="setup.py", description=__doc__.split("\n\n")[0])
    p.add_argument("--sandbox", help=argparse.SUPPRESS)
    sub = p.add_subparsers(dest="cmd")
    sl = sub.add_parser("list", help="show the catalog (themes, fonts, tools, apps) and the questions to ask")
    sl.add_argument("--json", action="store_true")
    for name, hlp in (("default", "apply the recommended defaults for this OS"), ("custom", "choose theme, fonts, tools and apps")):
        sp = sub.add_parser(name, help=hlp)
        sp.add_argument("--yes", "-y", action="store_true", help="apply without asking (only after the user approved the plan)")
        sp.add_argument("--dry-run", action="store_true", help="show the plan, change nothing")
        sp.add_argument("--json", action="store_true", help="machine-readable output")
        sp.add_argument("--no-verify", action="store_true", help="skip SHA-256 verification of font downloads")
        if name == "custom":
            for f, h in (("--theme", "theme id or none"), ("--apps", "app ids"), ("--fonts", "font ids"), ("--tools", "tool ids"),
                         ("--add-tools", "extra tool names to add to mise/config.toml")):
                sp.add_argument(f, help=h)
    at = sub.add_parser("add-tool", help="add a tool to mise/config.toml and install it")
    at.add_argument("name")
    at.add_argument("--version", default="latest")
    at.add_argument("--os", help="comma list of windows,linux,macos (default: all)")
    at.add_argument("--dry-run", action="store_true")
    at.add_argument("--no-install", action="store_true")
    args = p.parse_args(argv)

    env = Env(args.sandbox)
    if args.cmd is None:
        p.print_help()
        return 2
    cat = catalog(env)
    if args.cmd == "list":
        data = list_json(cat, env)
        if args.json:
            print(json.dumps(data, indent=2))
        else:
            print(f"OS: {SYSTEM}\n\nthemes: " + ", ".join(t["id"] for t in data["themes"]))
            print("fonts:  " + ", ".join(f"{f['id']}{' (installed)' if f['installed'] else ''}" for f in data["fonts"]))
            print("tools:  " + ", ".join(t["id"] for t in data["tools"] if t["available_here"]))
            print("apps:   " + ", ".join(f"{a['id']}{'' if a['detected'] else ' (not detected)'}" for a in data["apps"] if a["available_here"]))
            print("\nRun `python setup.py default` or `python setup.py custom`; add --json for agents.")
        return 0
    if args.cmd == "add-tool":
        oses = [o.strip() for o in args.os.split(",")] if args.os else None
        if oses and any(o not in ALL_OS for o in oses):
            raise SystemExit("error: --os takes windows, linux and/or macos")
        try:
            for line in add_tool(args.name, args.version, oses, args.dry_run, not args.no_install and not args.dry_run):
                print(line)
        except Exception as e:
            print(f"error: {e}", file=sys.stderr)
            return 1
        return 0
    if args.cmd == "default":
        return run_selection(args, defaults(cat, env), env, cat, detect_only=True)
    given = [args.theme, args.apps, args.fonts, args.tools, args.add_tools]
    if all(v is None for v in given):
        try:
            if not sys.stdin.isatty():
                raise EOFError
            sel = interactive(cat, env)
        except EOFError:
            print("error: custom needs flags when not interactive. Run `python setup.py list --json` for the choices.", file=sys.stderr)
            return 2
    else:
        d = defaults(cat, env)
        theme = None if args.theme in (None, "none") else args.theme
        if theme == "default":
            theme = d["theme"]
        if theme and theme not in cat["themes"]:
            raise SystemExit(f"error: unknown theme: {theme} (valid: {', '.join(cat['themes'])})")
        sel = {"theme": theme,
               "apps": parse_list(args.apps, list(APPS), d["apps"], "app"),
               "fonts": parse_list(args.fonts, list(cat["fonts"]), d["fonts"], "font"),
               "tools": parse_list(args.tools, list(cat["tools"]), d["tools"], "tool"),
               "add_tools": [x.strip() for x in (args.add_tools or "").split(",") if x.strip()]}
    return run_selection(args, sel, env, cat, detect_only=False)


if __name__ == "__main__":
    sys.exit(main())
