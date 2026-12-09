# AGENTS.md - installing themes, fonts and tools from this repo

This repo can set up a machine (Windows, Linux, macOS) with one tool: `setup.py`
(launchers: `setup.ps1` on Windows, `setup.sh` on Linux/macOS). If a user asks you to
"set up my machine", "install the theme / fonts / tools", or "add the tool X", follow this.

## Protocol (always in this order)

0. **Check the prerequisites** - run `python setup.py doctor --json`. Each entry has a `status`
   (`ok`, `warn`, `missing`), what a missing one `impact`s and the `fix`. Tell the user what is
   missing (mise, PowerShell 7, Windows Terminal, internet...) and offer the fix; do not install
   things they did not agree to.
1. **Discover** - run `python setup.py list --json` (or `.\setup.ps1 list --json`).
   It returns the OS, `prerequisites`, every theme, font, tool and app with `installed` / `detected` /
   `available_here` flags, the `default` selection, and a `questions` array.
2. **Ask the user** - put each entry of `questions` to them (one message is fine), showing
   the choices and the default. Do not guess answers for them. If they just want the
   recommended setup, use **default mode** and skip to step 3.
3. **Plan** - run the matching command with `--dry-run --json` and show the plan in plain words.
   - default mode: `python setup.py default --dry-run --json`
   - custom mode:  `python setup.py custom --theme <id|none> --apps <ids> --fonts <ids> --packages <ids> --tools <ids> --add-tools <names> --dry-run --json`
4. **Get a clear yes** from the user for that exact plan.
5. **Apply** - run the same command with `--yes` instead of `--dry-run`. Every action ends as
   `ok`, `skipped` (something it needs is missing - the message includes the fix, e.g. "Windows
   Terminal is not installed") or `failed` (the plain-language reason is in `result`). Report all three
   to the user, with the `log` path from the JSON; `failed > 0` means some action failed (the rest still ran).

Never pass `--yes` before step 4. Without `--yes` and without a terminal, `setup.py`
refuses to apply (exit code 3), so a forgotten confirmation is safe.

## Modes

| Mode | What it does |
|---|---|
| `default` | UltraDark on the apps detected on this machine (Windows Terminal, herdr, Ghostty, shell palette), the Nerd Fonts marked `default_on` for this OS, and every missing tool in `mise/config.toml` for this OS. |
| `custom` | Exactly what the flags say. A missing flag means *none* for that category. Values are comma lists of ids, or `all`, `none`, `default`. No flags and a terminal = interactive prompts. |

## Selections

- **themes** (`themes/<id>/colors.toml`): `ultradark`, `softblue`, `tokyonight`, `rosepine`. One theme per run, or `none`. A theme may limit itself with a
  `scope` list in its colors.toml (none do today); other apps are then skipped with a note.
- **apps** (where the theme goes): `windows-terminal`, `herdr`, `ghostty`, `osc-shell`, `starship` (the prompt colours), `vscode`,
  `hyprland`, `hyprlock`, `waybar`, `wofi`. Each has an `os` list in `list --json`; apps not
  available on this OS are skipped with a note. `wired: false` apps (vscode, hyprland, hyprlock,
  waybar, wofi) only get generated files - tell the user the `next` line printed for each.
- **packages** (`packages.toml`): apps for the system package manager - `vscode`, `windows-terminal`, `raycast`,
  `git`, `zsh`, `obsidian`, `brave`, `godot`. `setup.py` picks the first manager the OS has (winget; apt, pacman, dnf,
  zypper, flatpak; brew) and installs through `mise bootstrap packages apply`. Already-installed apps (including
  Microsoft Store ones) are skipped. A package manager may ask for administrator/sudo rights: tell the user.
  winget is not on every Windows install (LTSC, or App Installer missing/broken): `setup.py` only counts it when
  `winget --version` works; otherwise the app is skipped with the fix and its vendor download link (`download` in
  packages.toml). Do not assume Chocolatey or scoop; this setup uses mise and winget only.
  Flag: `--packages <ids>`. `default` installs only those marked `default_on` for this OS.
- **fonts** (`themes/fonts.toml`): `caskaydia-cove`, `caskaydia-mono`, `jetbrains-mono`, `0xproto`.
  Downloaded from the Nerd Fonts release and SHA-256 verified (`--no-verify` only if the user asks).
  Installed per user (no admin). Already-installed fonts are skipped.
- **tools** (`mise/config.toml` `[tools]`): installed with `mise install`. Entries with an `os`
  filter only apply on those systems.

## Tools the user asks for

If the user wants a tool that is not in the catalog:

```
python setup.py add-tool <name> [--os linux,macos] [--version latest] [--dry-run]
```

`<name>` is a mise registry name (checked) or a backend id such as `github:owner/repo`, `cargo:crate`,
`npm:package`. It appends the tool to `mise/config.toml` and installs it. Tell the user that
`install.ps1` (Windows) or `bootstrap/bootstrap.sh` (Linux) syncs that file into `~/.config/mise`.
Ask which systems it should apply to if it is not obviously cross-platform.

## Safety rules

- Everything `setup.py` replaces is backed up first (`%LOCALAPPDATA%\dotfiles-backups\<time>` on
  Windows, `~/.local/state/dotfiles-backups/<time>` elsewhere). Re-running is idempotent.
- It never touches credentials, SSH keys, or auth files.
- **Git identity is personal and per machine.** Never write a name or email into this repo (not in
  `git/.gitconfig`, not in docs, not in commits you make for the user). `install.ps1` /
  `bootstrap.sh` keep `~/.gitconfig` local, include the shared `git/.gitconfig`, and ask for the
  identity. If you run them, ask the user for their name and email and pass them
  (`.\install.ps1 -GitName "..." -GitEmail "..."`, `./bootstrap/bootstrap.sh --git-name ... --git-email ...`);
  never guess them, and never `git config --global` through a symlink into the repo.
- To rehearse without changing the machine, add `--dry-run`; to test applies, use a throwaway
  folder with the hidden `--sandbox <dir>` option (all writes land under it).
- Do not run the Linux scripts inside WSL unless the user asked for that: WSL has its own setup.
- Exit codes: 0 ok (skips are not failures), 1 an action failed, 2 bad usage, 3 plan not confirmed.
- Logs: every run writes a log (`%LOCALAPPDATA%\dotfiles-logs\` on Windows, `~/.local/state/dotfiles-logs/`
  elsewhere: `setup-*.log`, `get-*.log`, `install-*.log`, `bootstrap-*.log`) and prints its path. When
  something fails, read the log before guessing.
- Before committing anything in this repo run `python scripts/check-privacy.py --staged` (CI runs the
  full check): no emails, profile dumps, tokens or git identity may ever be committed.

## Fresh machine (no git, mise or Python yet)

Use the entry scripts; they need nothing installed beforehand. Pass the same setup.py arguments
and follow the protocol above (the default with no arguments is `default`, which only shows a
plan and asks before changing anything):

```
Windows:  powershell -ExecutionPolicy Bypass -c "& ([scriptblock]::Create((irm https://raw.githubusercontent.com/zunlyth/.dotfiles/main/get.ps1))) list --json"
Linux:    curl -fsSL https://raw.githubusercontent.com/zunlyth/.dotfiles/main/get.sh | bash -s -- list --json
```

They print four numbered steps (get the repo, mise, Python 3.12 through mise, run setup), say plainly
why and how to fix anything that fails, write a log, and end with a "Finished" banner. They download the
repo (no git), install mise, then run `setup.ps1` / `setup.sh`, which use mise's Python 3.12 (mise fetches
it on first use; the system Python is only a fallback). Set `DOTFILES_LOCAL=<folder>` to copy the repo from
disk instead of downloading (offline) and `DOTFILES_REF=<tag|branch|commit>` to pin a version.

Afterwards the per-OS config step is still separate: `.\install.ps1` (Windows) or
`./bootstrap/bootstrap.sh` (Linux). Offer it to the user; do not run it unasked.

## Related

- `themes/README.md` - colour files, `render.py`, which app uses which theme today.
- `README.md` - repo layout and the per-OS install scripts (`install.ps1`, `bootstrap/bootstrap.sh`).
