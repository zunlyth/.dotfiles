#!/usr/bin/env python3
"""Install themes, fonts and tools from this dotfiles repo (Windows, Linux, macOS).

Two modes, same engine:

  python setup.py default            # sensible defaults for this OS (shows a plan, asks first)
  python setup.py custom             # interactive: pick theme, fonts, tools, apps
  python setup.py custom --theme softblue --fonts jetbrains-mono,0xproto --packages vscode,raycast --tools all --apps herdr,vscode --yes

Everything an agent needs is machine-readable:

  python setup.py list --json                       # catalog + the questions to ask the user
  python setup.py custom ... --dry-run --json       # the exact plan, nothing changed
  python setup.py custom ... --yes                  # apply (only after the user agreed to the plan)
  python setup.py add-tool lazygit --os linux,macos # add a tool to mise/config.toml and install it
  python setup.py doctor [--json]                   # what is installed / missing (mise, PowerShell 7, Windows Terminal...) and how to fix it

Every run writes a log (dotfiles-logs folder; the path is printed) and ends with a summary of what was
ok, skipped (something it needs is missing: the fix is shown) or failed (the reason is shown).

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
import traceback
import tomllib
import urllib.error
import urllib.request
import zipfile
from datetime import datetime
from pathlib import Path

REPO = Path(__file__).resolve().parent
# mise treats <repo>/mise/config.toml as a project config when it runs inside the repo and refuses it until it is
# trusted. This repo is the user's own (or the one the installer just downloaded), so trust that one file for
# every mise call made from here.
_trusted = os.environ.get("MISE_TRUSTED_CONFIG_PATHS", "")
os.environ["MISE_TRUSTED_CONFIG_PATHS"] = os.pathsep.join(p for p in (_trusted, str(REPO / "mise")) if p)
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


# --------------------------------------------------------------------------- logging, skips, friendly errors
def which(cmd: str):
    """shutil.which, except commands listed in SETUP_TEST_MISSING (comma list) count as absent (for tests)."""
    if cmd in os.environ.get("SETUP_TEST_MISSING", "").split(","):
        return None
    return shutil.which(cmd)


class Skip(Exception):
    """An action cannot run because something it needs is missing. Reported as skipped (with a fix), not failed."""

    def __init__(self, message: str, fix: str = ""):
        super().__init__(message)
        self.message, self.fix = message, fix


class Log:
    """Plain-text run log: timestamps, levels, tracebacks. Kept under dotfiles-logs, newest 20 runs."""

    def __init__(self, path: Path | None = None):
        self.path, self._f, self.t0 = path, None, datetime.now()
        if path:
            try:
                path.parent.mkdir(parents=True, exist_ok=True)
                self._f = open(path, "a", encoding="utf-8")
                for old in sorted(path.parent.glob("setup-*.log"))[:-20]:
                    old.unlink(missing_ok=True)
            except OSError:
                self.path, self._f = None, None       # logging must never stop the setup

    def _w(self, level: str, msg: str) -> None:
        if self._f:
            self._f.write(f"{datetime.now().isoformat(timespec='seconds')} [{level}] {msg}\n")
            self._f.flush()

    def info(self, msg): self._w("INFO", msg)
    def warn(self, msg): self._w("WARN", msg)
    def error(self, msg): self._w("ERROR", msg)

    def exc(self, msg: str) -> None:
        self._w("ERROR", msg + "\n" + traceback.format_exc().rstrip())

    def seconds(self) -> float:
        return (datetime.now() - self.t0).total_seconds()


LOG = Log()


def explain(e: BaseException) -> str:
    """One plain sentence for the common failures; the full traceback goes to the log."""
    if isinstance(e, urllib.error.HTTPError):
        return f"the download server answered HTTP {e.code} for {e.url}"
    if isinstance(e, urllib.error.URLError):
        return f"cannot reach the download server ({getattr(e, 'reason', e)}): check your internet connection, proxy or VPN and re-run"
    if isinstance(e, TimeoutError):
        return "the download timed out: check your connection and re-run"
    if isinstance(e, PermissionError):
        return f"permission denied for {e.filename or 'a file'}: close the program that uses it, or check the folder permissions"
    if isinstance(e, json.JSONDecodeError):
        return f"a settings file is not valid JSON ({e}); the original was left untouched - fix or delete it, then re-run"
    if isinstance(e, zipfile.BadZipFile):
        return "the downloaded archive is corrupt; re-run to download it again"
    if isinstance(e, subprocess.CalledProcessError):
        return f"a command failed (exit code {e.returncode}): {' '.join(str(c) for c in e.cmd)}"
    if isinstance(e, FileNotFoundError):
        return f"a file or program was not found: {e.filename or e}"
    return str(e) or e.__class__.__name__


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
        self.log_dir = base / "dotfiles-logs"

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
    if not which("mise"):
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
    "starship": dict(os=ALL_OS, default=True, wired=True,
                     desc="Starship prompt colours: the palette block in ~/.config/starship.toml (the prompt follows the theme; takes effect at the next prompt)"),
    "vscode": dict(os=ALL_OS, default=False, wired=False,
                   desc="VS Code colour-theme extension in ~/.vscode/extensions (then pick it: Preferences: Color Theme)"),
    "hyprland": dict(os=["linux"], default=False, wired=True,
                     desc="Hyprland border/shadow colours in ~/.config/hypr/theme.conf (already sourced by .arch/hypr/hyprland.conf; then `hyprctl reload`)"),
    "hyprlock": dict(os=["linux"], default=False, wired=False,
                     desc="Hyprlock colour variables ~/.config/hypr/hyprlock-theme.conf (NOT wired: hyprlock.conf keeps its own colours so the lock screen cannot break)"),
    "waybar": dict(os=["linux"], default=False, wired=False,
                   desc="Waybar @define-color file ~/.config/waybar/theme.css (NOT wired: the Arch setup takes colours from Omarchy's theme folder)"),
    "wofi": dict(os=["linux"], default=False, wired=False,
                 desc="Wofi @define-color file ~/.config/wofi/theme.css (NOT wired: the Arch setup takes colours from Omarchy's theme folder)"),
}


def app_detected(app: str, env: Env) -> bool:
    if app == "windows-terminal":
        return wt_path(env).exists() or bool(which("wt"))
    if app == "herdr":
        return bool(which("herdr")) or herdr_path(env).exists()
    if app == "ghostty":
        return bool(which("ghostty")) or (env.xdg / "ghostty").exists()
    if app == "vscode":
        return bool(which("code")) or (env.home / ".vscode").exists()
    if app == "osc-shell":
        return any((env.home / f).exists() for f in (".bashrc", ".zshrc"))
    if app == "starship":
        return bool(which("starship")) or (env.xdg / "starship.toml").exists()
    exe = {"hyprland": "Hyprland", "hyprlock": "hyprlock", "waybar": "waybar", "wofi": "wofi"}[app]
    folder = {"hyprland": "hypr", "hyprlock": "hypr", "waybar": "waybar", "wofi": "wofi"}[app]
    return bool(which(exe)) or (env.xdg / folder).exists()


# --------------------------------------------------------------------------- packages (system package managers via mise)
ECHO = True          # stream the output of long commands (winget, mise install...); off in --json mode
MANAGER_ORDER = {"windows": ["winget"], "macos": ["brew-cask", "brew"],
                 "linux": ["apt", "pacman", "dnf", "zypper", "flatpak"]}
MANAGER_COMMAND = {"winget": "winget", "brew": "brew", "brew-cask": "brew",
                   "apt": "apt-get", "pacman": "pacman", "dnf": "dnf", "zypper": "zypper", "flatpak": "flatpak"}
MANAGER_FIX = {
    "windows": "set up winget: install or repair 'App Installer' (Microsoft Store, or on LTSC the .msixbundle plus the dependencies zip "
               "from https://github.com/microsoft/winget-cli/releases, installed with Add-AppxPackage), then re-run",
    "macos": "install Homebrew (https://brew.sh), then re-run",
    "linux": "install apt, pacman, dnf, zypper or flatpak support for your distribution, then re-run"}


def run_logged(cmd: list[str], env: dict | None = None) -> tuple[int, str]:
    """Run a command, streaming its output to the screen and the log. Returns (exit code, last output line)."""
    LOG.info("running: " + " ".join(cmd))
    p = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, env=env,
                         encoding="utf-8", errors="replace")
    last = ""
    for line in p.stdout:
        line = line.rstrip()
        if len(line.strip()) <= 1:          # spinner and blank lines
            continue
        last = line.strip()
        LOG.info("  | " + line)
        if ECHO:
            print("      " + line)
    return p.wait(), last


def packages_catalog() -> dict:
    p = REPO / "packages.toml"
    return load_toml(p) if p.exists() else {}


_winget_ok: list[bool] = []


def winget_works() -> bool:
    """winget is not on every Windows install, and an app-execution alias can exist without the real thing
    behind it (App Installer missing or broken). Only a successful `winget --version` counts."""
    if not _winget_ok:
        ok = False
        if which("winget"):
            try:
                ok = subprocess.run(["winget", "--version"], capture_output=True, timeout=30).returncode == 0
            except Exception as ex:
                LOG.warn(f"winget --version failed: {ex!r}")
        _winget_ok.append(ok)
    return _winget_ok[0]


def manager_available(m: str) -> bool:
    if m == "winget":
        return winget_works()
    return bool(which(MANAGER_COMMAND[m]))


def package_known_for_os(entry: dict) -> bool:
    return any(m in entry for m in MANAGER_ORDER[SYSTEM])


def package_ref(entry: dict) -> str | None:
    """`manager:id` for the first manager of this OS that has an id in the entry AND exists on this machine."""
    for m in MANAGER_ORDER[SYSTEM]:
        if m in entry and manager_available(m):
            return f"{m}:{entry[m]}"
    return None


def packages_state(refs: list[str]) -> dict[str, str] | None:
    """installed/missing per `manager:id`, from `mise bootstrap packages status --json` on a throwaway config."""
    if not refs or not which("mise"):
        return None
    try:
        with tempfile.TemporaryDirectory(prefix="dotfiles-pkgs-") as td:
            tdp = Path(td)
            (tdp / "mise.toml").write_text("[bootstrap.packages]\n" + "".join(f'"{r}" = "latest"\n' for r in refs), encoding="utf-8")
            (tdp / "global.toml").write_text("", encoding="utf-8")
            e = os.environ.copy()
            e["MISE_GLOBAL_CONFIG_FILE"] = str(tdp / "global.toml")
            e["MISE_TRUSTED_CONFIG_PATHS"] = str(tdp)
            r = subprocess.run(["mise", "-C", str(tdp), "bootstrap", "packages", "status", "--json"],
                               capture_output=True, text=True, env=e, timeout=180)
            data = json.loads(r.stdout)
        return {f"{mgr}:{pkg['package']}": pkg.get("state", "") for mgr, info in data.items() for pkg in info.get("packages", [])}
    except Exception as ex:
        LOG.warn(f"could not read the package status: {ex!r}")
        return None


_winget_text: list[str] = []


def _winget_installed_text() -> str:
    """One `winget list` for the whole run (it is slow), lower-cased. Empty if winget is unusable."""
    if not _winget_text:
        try:
            r = subprocess.run(["winget", "list", "--accept-source-agreements", "--disable-interactivity"],
                               capture_output=True, text=True, timeout=120, encoding="utf-8", errors="replace")
            _winget_text.append((r.stdout or "").lower() if r.returncode == 0 else "")
        except Exception as ex:
            LOG.warn(f"winget list failed: {ex!r}")
            _winget_text.append("")
    return _winget_text[0]


def package_installed(ref: str, entry: dict, state: dict | None) -> bool | None:
    """True / False / None (unknown). mise's status misses some Windows Store (MSIX) apps, so double-check
    with the entry's `check` command and with `winget list` itself (matching the whole id, so
    Microsoft.PowerShell does not match Microsoft.PowerShell.Preview)."""
    if state and state.get(ref) == "installed":
        return True
    chk = entry.get("check")
    if chk and which(chk):
        return True
    if ref.startswith("winget:") and which("winget"):
        pid = ref.split(":", 1)[1].lower()
        if re.search(r"(?:^|[\s\\])" + re.escape(pid) + r"(?=[\s_]|$)", _winget_installed_text(), re.M):
            return True
    return None if state is None else False


def install_package(env: "Env", ref: str) -> list[str]:
    if not which("mise"):
        raise Skip("mise is not installed, so packages cannot be installed through it", MISE_FIX[SYSTEM])
    if env.sandbox:
        return [f"sandbox    would run: mise bootstrap packages apply --yes {ref}"]
    if subprocess.run(["mise", "bootstrap", "packages", "--help"], capture_output=True).returncode != 0:
        raise Skip("this mise is too old for `mise bootstrap packages`", "update it with: mise self-update")
    code, last = run_logged(["mise", "bootstrap", "packages", "apply", "--yes", ref])
    if code != 0:
        raise RuntimeError(f"mise could not install {ref} (exit code {code}): {last}. A package manager may need an elevated "
                           "(administrator/sudo) terminal; the full output is in the log")
    return [f"installed  {ref}"]


# --------------------------------------------------------------------------- prerequisites
# What to tell the user when an app is not there: (why it is missing, how to fix it).
APP_HELP = {
    "windows-terminal": ("Windows Terminal is not installed (or has never been opened)",
                         "install it (Microsoft Store 'Windows Terminal', `winget install --id Microsoft.WindowsTerminal`, "
                         "or github.com/microsoft/terminal/releases), open it once, then re-run"),
    "herdr": ("herdr is not installed", "install it with mise: `mise install herdr` (it is in mise/config.toml)"),
    "ghostty": ("Ghostty is not installed", "install it from your package manager or ghostty.org, then re-run"),
    "vscode": ("VS Code is not installed (no `code` command and no ~/.vscode)",
               "install VS Code and make sure `code` is on PATH, then re-run"),
    "osc-shell": ("no ~/.bashrc or ~/.zshrc exists", "start bash or zsh once so the file exists, then re-run"),
    "starship": ("starship is not installed and there is no ~/.config/starship.toml", "install it with mise (`mise install starship`) and run install.ps1 / bootstrap.sh, then re-run"),
    "hyprland": ("Hyprland is not installed", "this target is for the Arch desktop; skip it elsewhere"),
    "hyprlock": ("Hyprlock is not installed", "this target is for the Arch desktop; skip it elsewhere"),
    "waybar": ("Waybar is not installed", "this target is for the Arch desktop; skip it elsewhere"),
    "wofi": ("Wofi is not installed", "this target is for the Arch desktop; skip it elsewhere"),
}

# Tools that may already exist outside mise: skip installing them when the command is on PATH.
PROVIDES = {"powershell": "pwsh"}

MISE_FIX = {"windows": "run bootstrap\\mise.ps1, or the get.ps1 one-liner from the README",
            "linux": "run ./bootstrap/bootstrap.sh, or: curl -fsSL https://mise.run | sh",
            "macos": "run: curl -fsSL https://mise.run | sh"}


def _mise_version() -> str:
    try:
        r = subprocess.run(["mise", "--version"], capture_output=True, text=True, timeout=20)
        return (r.stdout or r.stderr).strip().splitlines()[0]
    except Exception:
        return ""


def check_prereqs(env: Env, need_network: bool = False) -> list[dict]:
    """Everything the setup depends on, with what a missing one affects and how to fix it."""
    out: list[dict] = []

    def add(id, title, status, detail, impact="", fix=""):
        out.append({"id": id, "title": title, "status": status, "detail": detail, "impact": impact, "fix": fix})

    add("python", "Python 3.11+", "ok", f"{sys.version.split()[0]} ({sys.executable})")

    mise = which("mise")
    if not mise:
        known = (env.localappdata / "Programs" / "mise" / "bin" / "mise.exe") if SYSTEM == "windows" \
            else env.home / ".local" / "bin" / "mise"
        if known.exists():
            add("mise", "mise", "warn", f"installed at {known} but not on PATH",
                "tools cannot be installed from this shell", "restart the terminal so the PATH change applies")
            mise = str(known)
    if mise and not any(c["id"] == "mise" for c in out):
        add("mise", "mise", "ok", f"{_mise_version() or 'installed'} ({mise})")
    elif not mise:
        add("mise", "mise", "missing", "not found",
            "tools cannot be installed and Python cannot be fetched through it", MISE_FIX[SYSTEM])

    git = which("git")
    add("git", "git", "ok" if git else "warn", git or "not found",
        "" if git else "updating with `git pull` and the git identity step need it", "" if git else
        ("install it: `mise install github:git-for-windows/git`" if SYSTEM == "windows" else "install git with your package manager"))

    managers = [m for m in MANAGER_ORDER[SYSTEM] if manager_available(m)]
    add("package-manager", "system package manager", "ok" if managers else "warn",
        ", ".join(dict.fromkeys(MANAGER_COMMAND[m] for m in managers)) or "none found",
        "" if managers else "apps from packages.toml (VS Code, Raycast, ...) cannot be installed", "" if managers else MANAGER_FIX[SYSTEM])

    if need_network:
        try:
            # a real HTTPS request, so HTTP(S)_PROXY and system proxy settings are honoured like the downloads do
            urllib.request.urlopen(urllib.request.Request("https://github.com", method="HEAD",
                                                          headers={"User-Agent": "dotfiles-setup"}), timeout=8).close()
            add("network", "internet (github.com)", "ok", "reachable")
        except OSError as e:
            add("network", "internet (github.com)", "missing", f"cannot connect ({e})",
                "fonts and tools cannot be downloaded", "check your connection, proxy or VPN, then re-run")

    if SYSTEM == "windows":
        pwsh = which("pwsh")
        add("powershell7", "PowerShell 7 (pwsh)", "ok" if pwsh else "missing", pwsh or "not found",
            "" if pwsh else "your profile (Documents\\PowerShell), psprofile.ps1 and the herdr auto-start need PowerShell 7",
            "" if pwsh else "`setup default` installs it through mise (tool: powershell); or `winget install --id Microsoft.PowerShell`")
        wt = which("wt")
        wt_cfg = wt_path(env)
        if wt_cfg.exists():
            add("windows-terminal", "Windows Terminal", "ok", f"settings at {wt_cfg}")
        elif wt:
            add("windows-terminal", "Windows Terminal", "warn", "installed but never opened (no settings.json yet)",
                "the theme will create the settings file", "open Windows Terminal once if you prefer it to create its own defaults first")
        else:
            add("windows-terminal", "Windows Terminal", "missing", APP_HELP["windows-terminal"][0],
                "the Windows Terminal theme step is skipped", APP_HELP["windows-terminal"][1])
    for app, exe in (("herdr", "herdr"), ("vscode", "code")) + ((("ghostty", "ghostty"),) if SYSTEM != "windows" else ()):
        found = app_detected(app, env)
        add(app, {"herdr": "herdr", "vscode": "VS Code", "ghostty": "Ghostty"}[app], "ok" if found else "warn",
            (which(exe) or "config found") if found else "not found",
            "" if found else f"the {app} theme step is skipped", "" if found else APP_HELP[app][1])
    if SYSTEM == "linux" and not which("fc-cache"):
        add("fc-cache", "fontconfig (fc-cache)", "warn", "not found",
            "fonts are copied but the font cache is not refreshed", "install fontconfig, or log out and in again")
    return out


def print_prereqs(prereqs: list[dict], only_problems: bool = True) -> None:
    rows = [p for p in prereqs if p["status"] != "ok"] if only_problems else prereqs
    if not rows:
        return
    print("\nPrerequisites:")
    for p in rows:
        mark = {"ok": "ok  ", "warn": "warn", "missing": "MISS"}[p["status"]]
        print(f"  [{mark}] {p['title']}: {p['detail']}")
        if p["impact"]:
            print(f"         affects: {p['impact']}")
        if p["fix"]:
            print(f"         fix:     {p['fix']}")


# --------------------------------------------------------------------------- theme appliers
def _wt_repo_font():
    """The font the repo's windows-terminal/settings.json asks for (profiles.defaults.font)."""
    try:
        d = parse_jsonc((REPO / "windows-terminal" / "settings.json").read_text(encoding="utf-8"))
        return d["profiles"]["defaults"].get("font")
    except Exception:
        return None


def apply_windows_terminal(env, tid, t):
    schemes = json.loads(R.render_wt(t))
    path = wt_path(env)
    try:
        data = parse_jsonc(path.read_text(encoding="utf-8")) if path.exists() else {}
    except json.JSONDecodeError as e:
        raise Skip(f"{path} is not valid JSON ({e}); it was left untouched",
                   "open it in Windows Terminal (Ctrl+,) -> Open JSON file, fix the syntax error, then re-run") from e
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
    notes = []
    font = _wt_repo_font()
    if font and font.get("face"):
        entry = next((f for f in fonts_catalog()[1].values() if f["family"] == font["face"]), None)
        if entry is None or font_installed(env, entry):
            d["font"] = font
        else:
            notes.append(f"next       font {font['face']} is not installed, so your current font was kept "
                         f"(install it: setup.py custom --fonts caskaydia-cove --apps windows-terminal --theme {tid})")
    if json.dumps(data, sort_keys=True) == before:
        return [f"unchanged  {path}"] + notes
    return [write_text(env, path, json.dumps(data, indent=4) + "\n")] + notes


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


def apply_starship(env, tid, t):
    """Write the theme's palette into the managed block of ~/.config/starship.toml (layout and the rest are untouched)."""
    path = env.xdg / "starship.toml"
    text = path.read_text(encoding="utf-8") if path.exists() else (REPO / "starship" / "starship.toml").read_text(encoding="utf-8")
    a, b = text.find(R.STARSHIP_BEGIN), text.find(R.STARSHIP_END)
    if not 0 <= a < b:
        raise Skip(f"{path} has no managed palette block (it is not the repo's prompt config), so it was left untouched",
                   "install the repo's config first (install.ps1 on Windows, bootstrap.sh on Linux), then re-run")
    new = text[:a] + R.STARSHIP_BEGIN + "\n" + R.render_starship(t) + "\n" + text[b:]
    return [write_text(env, path, new), "next       the new colours show at your next prompt"]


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


def _simple(rel_dir, filename, renderer, next_msg=None):
    def run(env, tid, t):
        p = env.xdg / rel_dir / filename
        return [write_text(env, p, renderer(t) + "\n"),
                next_msg or f"next       not wired: include {filename} from your {rel_dir} config yourself"]
    return run


APPLIERS = {
    "windows-terminal": apply_windows_terminal, "herdr": apply_herdr, "ghostty": apply_ghostty,
    "osc-shell": apply_osc, "vscode": apply_vscode, "starship": apply_starship,
    "hyprland": _simple("hypr", "theme.conf", R.render_hyprland, "next       run `hyprctl reload` to see the new border colours"),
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
        elif SYSTEM == "linux" and which("fc-cache"):
            subprocess.run(["fc-cache", "-f", str(dest)], check=False)
    return [f"installed  {len(installed)} font files -> {dest}", "next       restart apps that use the font"]


# --------------------------------------------------------------------------- plan
class Action:
    def __init__(self, kind, id, desc, fn):
        self.kind, self.id, self.desc, self.fn = kind, id, desc, fn
        self.result: list[str] = []
        self.status: str | None = None          # ok | skipped | failed

    def json(self):
        d = {"kind": self.kind, "id": self.id, "description": self.desc}
        if self.status is not None:
            d.update(status=self.status, ok={"ok": True, "failed": False}.get(self.status), result=self.result)
        return d


def _apply_app(app: str, env: Env, tid: str, t: dict) -> list[str]:
    if not app_detected(app, env):
        why, fix = APP_HELP[app]
        raise Skip(why, fix)
    return APPLIERS[app](env, tid, t)


def build_plan(sel: dict, env: Env, cat: dict, detect_only: bool, verify: bool):
    """Order matters: fonts first (a theme may point at a font), then tools, then themes."""
    actions, notes = [], []
    tid = sel.get("theme")
    if sel["apps"] and not tid:
        raise SystemExit("error: apps were selected but no theme (use --theme <id>)")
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
    refs: dict[str, str] = {}
    for pid in sel.get("packages", []):
        entry = cat["packages"][pid]
        if not package_known_for_os(entry):
            notes.append(f"skip package {pid}: packages.toml has no {SYSTEM} id for it")
        elif (ref := package_ref(entry)) is None and entry.get("check") and which(entry["check"]):
            notes.append(f"skip package {pid}: already installed (`{entry['check']}` found)")
        elif ref is None:
            dl = entry.get("download")
            notes.append(f"skip package {pid}: no working package manager. Fix: {MANAGER_FIX[SYSTEM]}"
                         + (f". Or download it yourself: {dl}" if dl else ""))
        else:
            refs[pid] = ref
    state = packages_state(list(refs.values())) if refs else None
    for pid, ref in refs.items():
        if package_installed(ref, cat["packages"][pid], state):
            notes.append(f"skip package {pid}: already installed")
        else:
            label = cat["packages"][pid]["name"].split(" (")[0]
            actions.append(Action("package", pid, f"install {label} with {ref.split(':')[0]} ({ref})",
                                  (lambda r=ref: install_package(env, r))))
    installed = mise_installed() if not env.sandbox else None
    for tool in sel["tools"]:
        meta = cat["tools"][tool]
        if SYSTEM not in meta["os"]:
            notes.append(f"skip tool {tool}: only on {', '.join(meta['os'])}")
        elif PROVIDES.get(tool) and which(PROVIDES[tool]):
            notes.append(f"skip tool {tool}: `{PROVIDES[tool]}` is already on PATH")
        elif installed is not None and tool in installed:
            notes.append(f"skip tool {tool}: already installed")
        else:
            actions.append(Action("tool", tool, f"mise install {tool} ({meta['spec']})",
                                  (lambda n=tool: _mise_install(n))))
    for name in sel.get("add_tools", []):
        actions.append(Action("tool", name, f"add {name} to mise/config.toml and install it",
                              (lambda n=name: add_tool(n, "latest", None, False, True))))
    scope = cat["themes"][tid].get("scope") if tid else None      # some themes are limited to certain apps
    for app in sel["apps"]:
        meta = APPS[app]
        if SYSTEM not in meta["os"]:
            notes.append(f"skip {app}: only on {', '.join(meta['os'])}")
        elif scope and app not in scope:
            notes.append(f"skip {app}: the {cat['themes'][tid]['name']} theme is limited to {', '.join(scope)} (its `scope` in colors.toml)")
        elif detect_only and not app_detected(app, env):
            why, fix = APP_HELP[app]
            notes.append(f"skip {app}: {why}. Fix: {fix}")
        else:
            t = cat["themes"][tid]
            actions.append(Action("theme", app, f"apply {t['name']} to {app}: {meta['desc']}",
                                  (lambda a=app, t=t: _apply_app(a, env, tid, t))))
    return actions, notes


def _mise_install(name: str) -> list[str]:
    if not which("mise"):
        raise Skip("mise is not installed, so tools cannot be installed", MISE_FIX[SYSTEM])
    code, last = run_logged(["mise", "install", name], env=mise_env())
    if code != 0:
        raise RuntimeError(f"mise could not install {name} (exit code {code}): {last}")
    return [f"installed  {name}", "next       run install.ps1 / bootstrap.sh to sync mise/config.toml into ~/.config/mise"]


# --------------------------------------------------------------------------- add-tool
def add_tool(name: str, version: str, oses: list[str] | None, dry_run: bool, install: bool) -> list[str]:
    cfg = REPO / "mise" / "config.toml"
    raw = cfg.read_text(encoding="utf-8")
    nl = "\r\n" if "\r\n" in raw else "\n"
    if name in load_toml(cfg).get("tools", {}):
        raise RuntimeError(f"{name} is already in mise/config.toml")
    if ":" not in name:
        if not which("mise"):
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
    return {"themes": themes(), "fonts": fonts, "fonts_version": version, "tools": tools_catalog(), "packages": packages_catalog()}


def defaults(cat: dict, env: Env) -> dict:
    return {"theme": DEFAULT_THEME if DEFAULT_THEME in cat["themes"] else next(iter(cat["themes"])),
            "fonts": [i for i, f in cat["fonts"].items() if SYSTEM in f.get("default_on", [])],
            "tools": [i for i, t in cat["tools"].items() if SYSTEM in t["os"]],
            "packages": [i for i, e in cat["packages"].items() if SYSTEM in e.get("default_on", [])],
            "apps": [a for a, m in APPS.items() if SYSTEM in m["os"] and m["default"]],
            "add_tools": []}


def list_json(cat: dict, env: Env) -> dict:
    d = defaults(cat, env)
    inst = mise_installed() if not env.sandbox else None
    themes_j = [{"id": i, "name": t["name"], "default": i == d["theme"], "has_unfocused": "unfocused" in t,
                 "scope": t.get("scope")} for i, t in cat["themes"].items()]
    fonts_j = [{"id": i, "family": f["family"], "archive": f["archive"], "default": i in d["fonts"],
                "installed": font_installed(env, f), "used_by": f.get("used_by", [])} for i, f in cat["fonts"].items()]
    tools_j = [{"id": i, "spec": t["spec"], "os": t["os"], "available_here": SYSTEM in t["os"], "default": i in d["tools"],
                "installed": None if inst is None else i in inst} for i, t in cat["tools"].items()]
    pk_state = None if env.sandbox else packages_state([r for e in cat["packages"].values() if (r := package_ref(e))])
    packages_j = [{"id": i, "name": e["name"], "available_here": package_known_for_os(e), "manager": (package_ref(e) or "").split(":")[0] or None,
                   "ref": package_ref(e), "default": i in d["packages"],
                   "installed": package_installed(package_ref(e), e, pk_state) if package_ref(e) else None}
                  for i, e in cat["packages"].items()]
    apps_j = [{"id": a, "description": m["desc"], "os": m["os"], "available_here": SYSTEM in m["os"], "default": a in d["apps"],
               "detected": app_detected(a, env) if SYSTEM in m["os"] else False, "wired": m["wired"]} for a, m in APPS.items()]
    questions = [
        {"id": "theme", "type": "single", "prompt": "Which colour theme?", "choices": [t["id"] for t in themes_j],
         "default": d["theme"], "flag": "--theme", "note": "'none' skips themes"},
        {"id": "apps", "type": "multi", "prompt": "Apply the theme to which apps?", "choices": [a["id"] for a in apps_j if a["available_here"]],
         "default": d["apps"], "flag": "--apps", "note": "unwired apps only get generated files; see each description"},
        {"id": "fonts", "type": "multi", "prompt": "Install which Nerd Fonts?", "choices": [f["id"] for f in fonts_j],
         "default": d["fonts"], "flag": "--fonts"},
        {"id": "packages", "type": "multi", "prompt": "Install which apps with the system package manager (winget / apt / flatpak / brew)?",
         "choices": [p["id"] for p in packages_j if p["available_here"]], "default": d["packages"], "flag": "--packages"},
        {"id": "tools", "type": "multi", "prompt": "Install which tools (via mise)?", "choices": [t["id"] for t in tools_j if t["available_here"]],
         "default": d["tools"], "flag": "--tools"},
        {"id": "add_tools", "type": "free-text-list", "prompt": "Any other tools to add? (mise registry names or backend ids like github:owner/repo)",
         "default": [], "flag": "--add-tools"},
    ]
    return {"os": SYSTEM, "sandbox": bool(env.sandbox), "prerequisites": check_prereqs(env),
            "themes": themes_j, "fonts": fonts_j, "packages": packages_j, "tools": tools_j, "apps": apps_j,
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
    pk_ids = [i for i, e in cat["packages"].items() if package_known_for_os(e)]
    packages = ask_many("Apps to install with the system package manager", pk_ids, [p for p in d["packages"] if p in pk_ids]) if pk_ids else []
    tools = ask_many("Tools to install via mise", [i for i, x in cat["tools"].items() if SYSTEM in x["os"]], [])
    extra = []
    while True:
        n = input("\nAdd another tool by name (blank to finish): ").strip()
        if not n:
            break
        extra.append(n)
    return {"theme": theme, "fonts": fonts, "packages": packages, "tools": tools, "apps": apps, "add_tools": extra}


# --------------------------------------------------------------------------- main
def print_summary(actions: list, env: Env, args) -> int:
    ok = [a for a in actions if a.status == "ok"]
    skipped = [a for a in actions if a.status == "skipped"]
    failed = [a for a in actions if a.status == "failed"]
    print(f"\n=== Finished in {LOG.seconds():.0f}s: {len(ok)} ok, {len(skipped)} skipped, {len(failed)} failed ===")
    for a in actions:
        label = {"ok": "ok     ", "skipped": "skipped", "failed": "FAILED "}[a.status]
        first = a.result[0].replace("FAILED: ", "") if a.result and a.status != "ok" else ""
        print(f"  {label} [{a.kind}] {a.id}{(': ' + first) if first else ''}")
        if a.status == "skipped" and len(a.result) > 1:
            print(f"           {a.result[1]}")
    if env.backup_dir.exists():
        print(f"\nreplaced files were backed up in {env.backup_dir}")
    if failed or skipped:
        print("\nFix the items above and re-run the same command: steps that already succeeded are skipped automatically.")
    if LOG.path:
        print(f"log: {LOG.path}")
    return 1 if failed else 0


def run_selection(args, sel, env, cat, detect_only):
    LOG.info(f"selection: {json.dumps(sel)}")
    actions, notes = build_plan(sel, env, cat, detect_only, not args.no_verify)
    prereqs = check_prereqs(env, need_network=any(a.kind in ("font", "tool") for a in actions))
    for p in prereqs:
        (LOG.info if p["status"] == "ok" else LOG.warn)(f"prerequisite {p['id']}: {p['status']} - {p['detail']}")
    for n in notes:
        LOG.info(f"note: {n}")
    if args.json and args.dry_run:
        print(json.dumps({"os": SYSTEM, "selection": sel, "prerequisites": prereqs, "actions": [a.json() for a in actions],
                          "notes": notes, "log": str(LOG.path) if LOG.path else None}, indent=2))
        return 0
    if not args.json:
        print_prereqs(prereqs)
        print(f"\nPlan for {SYSTEM}{' (sandbox)' if env.sandbox else ''}:")
        for a in actions:
            print(f"  - [{a.kind}] {a.desc}")
        for n in notes:
            print(f"  . {n}")
        if not actions:
            print("  nothing to do.")
    if args.dry_run or not actions:
        if LOG.path and not args.json:
            print(f"\nlog: {LOG.path}")
        return 0
    if not args.yes:
        answer = ""
        if sys.stdin.isatty() and not args.json:
            try:
                answer = input("\nApply this plan? [y/N] ").strip().lower()
            except EOFError:          # e.g. stdin is NUL on Windows: looks like a tty, is not
                answer = ""
        if answer not in ("y", "yes"):
            LOG.info("plan not confirmed; nothing applied")
            print("not applied: pass --yes to confirm this plan.", file=sys.stderr)
            return 3
    for a in actions:
        LOG.info(f"start [{a.kind}] {a.id}: {a.desc}")
        try:
            a.result, a.status = a.fn(), "ok"
            LOG.info(f"ok [{a.kind}] {a.id}: " + " | ".join(a.result))
        except Skip as s:
            a.status, a.result = "skipped", [s.message] + ([f"fix: {s.fix}"] if s.fix else [])
            LOG.warn(f"skipped [{a.kind}] {a.id}: {s.message} | fix: {s.fix}")
        except Exception as e:  # keep going: one failure should not block the rest
            a.status, a.result = "failed", [f"FAILED: {explain(e)}"]
            LOG.exc(f"failed [{a.kind}] {a.id}: {e!r}")
        if not args.json:
            print(f"\n[{a.kind}] {a.id}: {a.status}")
            for line in a.result:
                print(f"    {line}")
    failed = sum(a.status == "failed" for a in actions)
    LOG.info(f"finished: {sum(a.status == 'ok' for a in actions)} ok, {sum(a.status == 'skipped' for a in actions)} skipped, {failed} failed")
    if args.json:
        print(json.dumps({"os": SYSTEM, "actions": [a.json() for a in actions], "notes": notes, "failed": failed,
                          "skipped": sum(a.status == "skipped" for a in actions), "log": str(LOG.path) if LOG.path else None}, indent=2))
        return 1 if failed else 0
    return print_summary(actions, env, args)


def main(argv=None) -> int:
    global LOG
    p = argparse.ArgumentParser(prog="setup.py", description=__doc__.split("\n\n")[0])
    p.add_argument("--sandbox", help=argparse.SUPPRESS)
    sub = p.add_subparsers(dest="cmd")
    sl = sub.add_parser("list", help="show the catalog (themes, fonts, tools, apps) and the questions to ask")
    sl.add_argument("--json", action="store_true")
    sd = sub.add_parser("doctor", help="check the prerequisites (mise, Python, PowerShell 7, Windows Terminal, network...) and say how to fix what is missing")
    sd.add_argument("--json", action="store_true")
    for name, hlp in (("default", "apply the recommended defaults for this OS"), ("custom", "choose theme, fonts, tools and apps")):
        sp = sub.add_parser(name, help=hlp)
        sp.add_argument("--yes", "-y", action="store_true", help="apply without asking (only after the user approved the plan)")
        sp.add_argument("--dry-run", action="store_true", help="show the plan, change nothing")
        sp.add_argument("--json", action="store_true", help="machine-readable output")
        sp.add_argument("--no-verify", action="store_true", help="skip SHA-256 verification of font downloads")
        if name == "custom":
            for f, h in (("--theme", "theme id or none"), ("--apps", "app ids"), ("--fonts", "font ids"), ("--packages", "app ids from packages.toml"), ("--tools", "tool ids"),
                         ("--add-tools", "extra tool names to add to mise/config.toml")):
                sp.add_argument(f, help=h)
    at = sub.add_parser("add-tool", help="add a tool to mise/config.toml and install it")
    at.add_argument("name")
    at.add_argument("--version", default="latest")
    at.add_argument("--os", help="comma list of windows,linux,macos (default: all)")
    at.add_argument("--dry-run", action="store_true")
    at.add_argument("--no-install", action="store_true")
    args = p.parse_args(argv)

    global ECHO
    ECHO = not getattr(args, "json", False)
    env = Env(args.sandbox)
    if args.cmd is None:
        p.print_help()
        return 2
    cat = catalog(env)
    if args.cmd != "list":
        LOG = Log(env.log_dir / f"setup-{STAMP}.log")
        LOG.info(f"setup.py {' '.join(argv if argv is not None else sys.argv[1:])} | os={SYSTEM} | python={sys.version.split()[0]} | "
                 f"repo={REPO} | sandbox={bool(env.sandbox)}")
    if args.cmd == "doctor":
        prereqs = check_prereqs(env, need_network=True)
        for pr in prereqs:
            (LOG.info if pr["status"] == "ok" else LOG.warn)(f"prerequisite {pr['id']}: {pr['status']} - {pr['detail']}")
        missing = [pr for pr in prereqs if pr["status"] == "missing"]
        if args.json:
            print(json.dumps({"os": SYSTEM, "prerequisites": prereqs, "missing": [pr["id"] for pr in missing],
                              "log": str(LOG.path) if LOG.path else None}, indent=2))
        else:
            print(f"Prerequisites on {SYSTEM}:")
            for pr in prereqs:
                mark = {"ok": "ok  ", "warn": "warn", "missing": "MISS"}[pr["status"]]
                print(f"  [{mark}] {pr['title']}: {pr['detail']}")
                if pr["impact"]:
                    print(f"         affects: {pr['impact']}")
                if pr["fix"]:
                    print(f"         fix:     {pr['fix']}")
            bad = sum(pr["status"] != "ok" for pr in prereqs)
            print(f"\n=== Finished: {len(prereqs) - bad} ok, {bad} need attention ({len(missing)} missing) ===")
            if LOG.path:
                print(f"log: {LOG.path}")
        return 1 if missing else 0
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
                LOG.info(line)
        except Skip as s:
            LOG.warn(f"add-tool {args.name} skipped: {s.message} | fix: {s.fix}")
            print(f"skipped: {s.message}\nfix: {s.fix}", file=sys.stderr)
            return 1
        except Exception as e:
            LOG.exc(f"add-tool {args.name} failed: {e!r}")
            print(f"error: {explain(e)}", file=sys.stderr)
            if LOG.path:
                print(f"log: {LOG.path}", file=sys.stderr)
            return 1
        if LOG.path:
            print(f"log: {LOG.path}")
        return 0
    if args.cmd == "default":
        return run_selection(args, defaults(cat, env), env, cat, detect_only=True)
    given = [args.theme, args.apps, args.fonts, args.packages, args.tools, args.add_tools]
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
               "packages": parse_list(args.packages, list(cat["packages"]), d["packages"], "package"),
               "tools": parse_list(args.tools, list(cat["tools"]), d["tools"], "tool"),
               "add_tools": [x.strip() for x in (args.add_tools or "").split(",") if x.strip()]}
    return run_selection(args, sel, env, cat, detect_only=False)


if __name__ == "__main__":
    sys.exit(main())
