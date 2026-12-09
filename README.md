# dotfiles — Windows 10 IoT LTSC · PowerShell 7 · mise

Configuration for this Windows development machine. Tool **versions** are owned by
[mise](https://mise.jdx.dev); this repo records *which* tools, and the shell /
agent / git behaviour around them.

## Layout

| Path in repo | Installs to | Purpose |
|---|---|---|
| `mise/config.toml` | `~/.config/mise/config.toml` | Global tool pins (node, bun, rust, java, pnpm, git, git-lfs, gh, claude, herdr, ghidra, fresh) |
| `mise/extract-git-full.py` | `~/.config/mise/extract-git-full.py` | Workaround: extract Git for Windows' `.tar.bz2` without symlink privilege |
| `powershell/Microsoft.PowerShell_profile.ps1` | `~/Documents/PowerShell/Microsoft.PowerShell_profile.ps1` | mise activation + guarded herdr auto-launch |
| `git/.gitconfig` | `~/.gitconfig` | `init.defaultBranch=main`, `core.autocrlf=input`, 10 aliases, LFS filters |
| `claude/settings.json.template` | `~/.claude/settings.json` | `DISABLE_UPDATES=1` (mise owns the version) + Git Bash path for the Bash tool |
| `herdr/config.toml` | `%APPDATA%\herdr\config.toml` | herdr preferences |
| `gh/config.yml` | `%APPDATA%\GitHub CLI\config.yml` | gh preferences and aliases (no credentials) |
| `bootstrap/mise.ps1` | — | Install mise from the official release, SHA-256 verified |
| `bootstrap/install-tools.ps1` | — | `mise install`, reshim, user env vars |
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

```powershell
.\bootstrap\mise.ps1           # mise -> %LOCALAPPDATA%\Programs\mise (+ user PATH)
.\bootstrap\install-tools.ps1  # mise install from mise/config.toml, reshim, env vars
.\install.ps1                  # shell / git / agent configs
```

Then complete the native prerequisites in `docs/windows-toolchain.md` (MSVC Build
Tools needs an elevated install; mise cannot do it).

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

