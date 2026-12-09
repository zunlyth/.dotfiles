# dotfiles — Windows · Linux / WSL · Arch · PowerShell 7 · mise

Configuration for my machines: Windows 10 IoT LTSC, Linux/WSL and Arch. Tool **versions**
are owned by [mise](https://mise.jdx.dev); this repo records *which* tools, and the shell /
agent / git / theme behaviour around them.

## Install

**One line, with nothing installed first.** It downloads this repo, installs mise, shows a
plan (themes, fonts, tools) and asks before changing anything.

```powershell
# Windows - works in the PowerShell that ships with Windows
powershell -ExecutionPolicy Bypass -c "irm https://raw.githubusercontent.com/zunlyth/.dotfiles/main/get.ps1 | iex"
```

```bash
# Linux / macOS
curl -fsSL https://raw.githubusercontent.com/zunlyth/.dotfiles/main/get.sh | bash
```

Then apply the shell / git / mise configs (each backs up whatever it replaces and asks for
your git name and email, see *Git identity* below):

```powershell
cd ~\code\dotfiles ; .\install.ps1            # Windows
```
```bash
cd ~/code/dotfiles && ./bootstrap/bootstrap.sh --dry-run   # Linux: preview first, then run without --dry-run
```

### Install with your agent

Using Claude Code, Codex, Cursor or another coding agent? Paste this prompt:

> Set up my machine from https://github.com/zunlyth/.dotfiles. Read `AGENTS.md` in that repo and
> follow it: run `list --json`, ask me what to install (theme, fonts, tools, apps), show me the
> plan, and only apply it after I say yes. Ask me for my git name and email; never invent them.

The agent drives `setup.py` (machine-readable output; nothing is applied without your yes), and
you can also ask it for extra tools later (`add-tool`). Details: [`AGENTS.md`](AGENTS.md).

### More ways to install

| You want | Run |
|---|---|
| A guided choice of theme, fonts, tools | `.\setup.ps1 custom` (`./setup.sh custom` on Linux) |
| The recommended set, no questions about what | `.\setup.ps1 default` |
| Apps like VS Code, Raycast or zsh | `.\setup.ps1 custom --packages vscode,raycast --theme none --fonts none --tools none --yes` (uses winget on Windows, apt/pacman/dnf/flatpak on Linux, brew on macOS) |
| To see what exists and what is installed | `.\setup.ps1 list` (add `--json` for agents) |
| Offline / from a USB stick | set `DOTFILES_LOCAL=<folder>` before `get.ps1` / `get.sh` |
| A reproducible install | set `DOTFILES_REF=<tag or commit>` before `get.ps1` / `get.sh` (default is `main`) |
| Everything step by step | see *Fresh machine* below |

### Git identity

Your git name and email are **never stored in this repo**. `install.ps1` / `bootstrap.sh` keep
`~/.gitconfig` as a real, local file, add an `[include]` of the shared `git/.gitconfig`
(aliases, LFS, `init.defaultBranch`), and ask for the identity if the machine has none. Skip the
prompt with `-GitName` / `-GitEmail` (Windows) or `--git-name` / `--git-email` (Linux), or skip git
entirely with `-SkipGit`.

### If something goes wrong

Every script says what it is doing, and when a step fails it says **why** and **how to fix it**, then
ends with a "Finished" summary and the path of a log file (`%LOCALAPPDATA%\dotfiles-logs\` on Windows,
`~/.local/state/dotfiles-logs/` on Linux). To see what your machine is missing before installing anything:

```powershell
.\setup.ps1 doctor        # mise, Python, git, internet, PowerShell 7, Windows Terminal, herdr, VS Code...
```

A step that cannot run because something is not installed (for example Windows Terminal) is reported as
**skipped** with the fix, not as a failure; install the missing piece and re-run, finished steps are skipped.

### Updating and undoing

`git pull` in a clone, then re-run `install.ps1` / `bootstrap.sh` (both are idempotent). The
one-line scripts reuse an existing `~\code\dotfiles`; delete it to fetch a fresh copy. Everything
replaced is backed up under `%LOCALAPPDATA%\dotfiles-backups\<time>` (Windows) or
`~/.local/state/dotfiles-backups/<time>` (Linux); copy a file back to undo.

## Layout

| Path in repo | Installs to | Purpose |
|---|---|---|
| `mise/config.toml` | `~/.config/mise/config.toml` | Global tool pins (node, bun, rust, java, pnpm, git, git-lfs, gh, claude, herdr, ghidra, fresh) |
| `mise/extract-git-full.py` | `~/.config/mise/extract-git-full.py` | Workaround: extract Git for Windows' `.tar.bz2` without symlink privilege |
| `powershell/Microsoft.PowerShell_profile.ps1` | `~/Documents/PowerShell/Microsoft.PowerShell_profile.ps1` | mise activation + guarded herdr auto-launch |
| `git/.gitconfig` | included from `~/.gitconfig` (never copied over it) | `init.defaultBranch=main`, `core.autocrlf=input`, 10 aliases, LFS filters. No name/email: asked per machine |
| `claude/settings.json.template` | `~/.claude/settings.json` | `DISABLE_UPDATES=1` (mise owns the version) + Git Bash path for the Bash tool |
| `herdr/config.toml` | `%APPDATA%\herdr\config.toml` | herdr preferences. On Windows `install.ps1` also sets `[terminal] default_shell = "pwsh"` so herdr panes run PowerShell 7 and load your profile (without it herdr falls back to Windows PowerShell 5.1: no mise, no starship) |
| `gh/config.yml` | `%APPDATA%\GitHub CLI\config.yml` | gh preferences and aliases (no credentials) |
| `bootstrap/mise.ps1` | — | Install mise from the official release, SHA-256 verified |
| `bootstrap/install-tools.ps1` | — | `mise install`, reshim, user env vars |
| `bootstrap/bootstrap.sh` | `~/.config/mise`, `~/.gitconfig`, `~/.config/gh` (symlinks), `~/.bashrc`/`~/.zshrc` | Linux/WSL counterpart of `install.ps1`; `--dry-run` first |
| `starship/starship.toml` | `~/.config/starship.toml` (`install.ps1` on Windows, `bootstrap.sh` on Linux) | The prompt: username, directory, git branch/status, language and time pills, with a lightning-bolt prompt symbol (the layout is the Stellar "Rose Pine" preset, credited in the file). Its colours follow the active theme (UltraDark by default): `setup.py custom --theme <id> --apps starship`. Loads in PowerShell (profile line), bash and zsh once the `starship` tool is installed; needs a Nerd Font |
| `packages.toml` | installed by `setup.py` | Apps for the system package manager (winget / apt / pacman / dnf / flatpak / brew): VS Code, Windows Terminal, Raycast, zsh, ... |
| `raycast/` | — | Installing Raycast, moving its settings (`.rayconfig`, kept out of this public repo) and versioning script commands |
| `vscode/` | `vscode-profile.code-profile` imports via *Profiles: Import Profile* (no sign-in) | Slim VS Code profile plus the same data as readable files (`settings.json`, `keybindings.json`, `extensions.txt`, `snippets/`). Regenerate with `python vscode/export-profile.py`; see `vscode/README.md` |
| `windows-terminal/settings.json` | Windows Terminal `settings.json` (via `terminal-config/psprofile.ps1`) | UltraDark look, CaskaydiaCove Nerd Font Mono, pane keybinds |
| `terminal-config/psprofile.ps1` | — | Merges the Windows Terminal theme (backed up first) and installs Terminal-Icons; leaves your PowerShell profile alone |
| `linux/ghostty/config`, `linux/ultradark.sh` | `~/.config/ghostty/config`; sourced from `~/.bashrc`/`~/.zshrc` | Same UltraDark look on any Linux (Ghostty, or an OSC palette for default terminals) |
| `themes/` | — | Shared colour themes (`ultradark`, `softblue`), known fonts (`fonts.toml`) and `render.py`; see `themes/README.md` |
| `setup.py` (+ `setup.ps1`, `setup.sh`) | themes, fonts, tools | One installer for every OS: `default` or `custom` mode, `--json` for agents; see `AGENTS.md` |
| `AGENTS.md` | — | Protocol an AI agent follows to ask you what to install and then do it |
| `browser/flags.txt` | applied by hand in `brave://flags` / `~/.config/<browser>-flags.conf` | Browser experiment flags and launch switches, for any Chromium-family browser |
| `.arch/` | `~/.config/{hypr,waybar,wofi,ghostty}` | Arch Linux desktop (Hyprland, Waybar, Wofi, Ghostty, Brave Nightly); see `.arch/README.md` |
| `docs/windows-toolchain.md` | — | Native prerequisites mise cannot provide (MSVC, WebView2, Ghidra, caveats) |
| `docs/rea-mcp-registration.md` | — | REA MCP registration + tool-catalog sizing notes |
| `office/install.ps1` | — | Microsoft 365 user setup (runs the four steps below in order) |
| `office/bilingual-proofing/` | `%APPDATA%\Microsoft\Word\STARTUP\BilingualProofing.dotm`, `%APPDATA%\Microsoft\AddIns\BilingualProofing.ppam` | Word/PowerPoint add-ins: re-detect English/Spanish per paragraph on open (VBA source, built via COM) |
| `office/normal/Hide-BuiltInStyles.ps1` | `%APPDATA%\Microsoft\Templates\Normal.dotm` | Empty style gallery: every built-in except Normal hidden |
| `office/templates/Build-TesisTemplate.ps1` | `~/Documents/Custom Office Templates/Tesis Académica.dotx` | Selectable thesis template (A4, Times 12, numbered headings, cover, TOC) |
| `telemetry/Apply.ps1`, `Revert.ps1` | registry, services, scheduled tasks | **Admin.** Office + Windows telemetry off; every prior value saved for `Revert.ps1` |

## Apply to this machine

```powershell
cd C:\Users\<you>\code\dotfiles
.\install.ps1                 # copies configs, backing up anything replaced
```

`install.ps1` is idempotent, compares hashes before overwriting, and stores every
replaced file under `%LOCALAPPDATA%\dotfiles-backups\<timestamp>\`.

### Fresh machine, nothing installed yet

The one-liner at the top does the first part for you (it runs in the Windows PowerShell 5.1 that
ships with Windows). To pass arguments to it, use the scriptblock form:

```powershell
powershell -ExecutionPolicy Bypass -c "& ([scriptblock]::Create((irm https://raw.githubusercontent.com/zunlyth/.dotfiles/main/get.ps1))) custom"
```

On Linux/macOS add `-s -- custom` after `bash`. The URLs work once the repo is pushed to GitHub.

Step by step, from a clone or the downloaded folder:

```powershell
.\bootstrap\mise.ps1           # mise -> %LOCALAPPDATA%\Programs\mise (+ user PATH); restart the terminal
.\install.ps1                  # shell / git / agent configs (puts mise/config.toml in place)
.\bootstrap\install-tools.ps1  # mise install from that config, reshim, env vars
.\setup.ps1 default            # themes + fonts (+ any missing tools); see AGENTS.md
```

Then complete the native prerequisites in `docs/windows-toolchain.md` (MSVC Build
Tools needs an elevated install; mise cannot do it).

## Linux / WSL

```bash
./bootstrap/bootstrap.sh --dry-run   # preview; replaced files are backed up
./bootstrap/bootstrap.sh             # symlink configs, activate mise in bash/zsh
./bootstrap/bootstrap.sh --install   # ...then mise install
```

`bootstrap.sh` also sets up **zsh** when it is installed: autocomplete for many more commands (zsh-completions, case-insensitive with an arrow-key menu), autosuggestions (a grey suggestion from your history, accepted with Right arrow or Ctrl+Space) and syntax highlighting, cloned into `~/.local/share/zsh/plugins` and sourced from `~/.zshrc`. Re-running it updates that block in place. Install zsh itself with `./setup.sh custom --packages zsh --yes`. (In PowerShell the equivalent is already on: PSReadLine predictions.)

Windows-only tools in `mise/config.toml` carry `os = ["windows"]`, so the same file works everywhere. `dev` jumps to `/opt` on Linux and `~/code` elsewhere: a `[shell_alias]` in mise for bash/zsh/fish, a function in the PowerShell profile (mise emits no aliases for pwsh).

### Themes, fonts and tools in one go

```powershell
.\setup.ps1 list                      # what exists and what is already installed (add --json for agents)
.\setup.ps1 default                   # recommended for this OS: shows a plan, asks before applying
.\setup.ps1 custom                    # pick theme, fonts, tools and apps interactively
.\setup.ps1 custom --theme softblue --fonts 0xproto --apps herdr,vscode --yes
.\setup.ps1 add-tool lazygit --os linux,macos
```

On Linux/macOS use `./setup.sh` with the same arguments. Details and the agent protocol are in `AGENTS.md`.

### Look: UltraDark everywhere

One palette, defined in `windows-terminal/settings.json` (`Ultradark`): Windows Terminal reads it directly, Ghostty uses its `UltraDark` theme (`linux/ghostty/config`), other Linux terminals get it from `linux/ultradark.sh`, and herdr (`herdr/config.toml`, `theme = "terminal"`) follows whichever terminal it runs in. Font: **CaskaydiaCove Nerd Font Mono** ([download](https://github.com/ryanoasis/nerd-fonts/releases), `CascadiaCode.zip`) - Windows Terminal falls back to another font if it is not installed.

## Microsoft 365 (Word / PowerPoint)

```powershell
.\office\install.ps1                   # Word and PowerPoint closed; no admin
.\office\install.ps1 -Skip NormalStyles,Tesis
```

- **Prerequisite, manual:** the Spanish proofing tools. Click-to-Run rejects scripted
  `ProofingTools` installs on retail builds, so the script stops with these steps if
  `MSSP7ES.LEX` is missing: *support.microsoft.com → Language Accessory Pack for
  Microsoft 365 → Spanish (Mexico) → 64-bit*, then *Word → File → Options → Language →
  Add a language → Spanish (Latin America)*.
- Editing languages: en-GB (preferred), en-US, es-ES, es-419.
- The add-ins live in Office trusted locations, so they load without macro prompts.
  Building them toggles `AccessVBOM` on for the duration of the build only.
- Uninstall the add-ins: delete the `.dotm` / `.ppam` above and
  `HKCU\Software\Microsoft\Office\16.0\PowerPoint\AddIns\BilingualProofing`.

## Telemetry (admin)

```powershell
.\telemetry\Apply.ps1      # elevated pwsh
.\telemetry\Revert.ps1     # restores everything Apply changed
```

Office (HKCU policies, 16.0): diagnostic data, connected experiences (incl.
`disconnectedstate=2`, which also blocks in-app OneDrive/SharePoint), feedback/surveys,
animations, start screen in Word/Excel/PowerPoint; disables the *Office Feature Updates*,
*Feature Updates Logon* and *Performance Monitor* tasks. *Office Automatic Updates 2.0* is
left alone. Windows: `AllowTelemetry=0`, CEIP, app telemetry/inventory, WER, advertising
ID, activity history, tailored experiences, feedback prompts; `DiagTrack` and
`dmwappushservice` disabled; 17 telemetry scheduled tasks disabled. Windows animations,
SysMain and Search are untouched.

The backup of prior values is machine state and lives outside the repo at
`%LOCALAPPDATA%\dotfiles-backups\telemetry\backup.json`; `Apply.ps1` refuses to run while
one exists, so the original state is never overwritten.

## Keeping personal data out

The repo is public, so CI (`.github/workflows/check.yml`) runs `scripts/check-privacy.py` on every push: no
email addresses (except placeholders), browser/profile dumps, tokens or git identity. To run it before each
commit too: `git config core.hooksPath .githooks`. Add your own words (your name, work domains) to a local,
git-ignored `.privacy-denylist` (one per line) and the check fails if they ever appear.

## What this repo deliberately does NOT contain

These exist on the machine but must never be committed — they carry live
credentials or unique machine state:

| File | Why excluded |
|---|---|
| `%APPDATA%\GitHub CLI\hosts.yml` | gh OAuth token |
| `~/.claude.json` | Claude Code `oauthAccount`, `userID`, `machineID`, MCP registration state |
| `~/.dsh/.credentials.yaml` | harness credentials |
| `~/.git-credentials` | plaintext git credentials (should not exist at all) |
| `%APPDATA%\herdr\session.json`, `session-snapshots\` | live session data |
| git `user.name` / `user.email` in `~/.gitconfig` | personal identity; asked per machine by the installers, never committed |

Secrets are re-established interactively: `gh auth login`, `claude` (browser
login), never by copying files.

## Machine assumptions

- Windows 10/11 x64, PowerShell 7 (`pwsh`), Windows Terminal
- User-scope installs only — no admin required except the MSVC Build Tools step and `telemetry/`
- mise owns PATH via `%LOCALAPPDATA%\Programs\mise\bin` and `%LOCALAPPDATA%\mise\shims`

## Restore trigger

After `install.ps1`, **restart Windows Terminal** so the new user environment
(PATH, `GHIDRA_INSTALL_DIR`) is inherited by new shells.

## Also here

| Folder | What |
|---|---|
| `terminal-config/` | Minimal PowerShell terminal setup script |
| `windows-terminal/` | Windows Terminal settings (UltraDark-inspired) |
| `.arch/` | Arch Linux dotfiles (Hyprland, waybar, ghostty, wofi) |

