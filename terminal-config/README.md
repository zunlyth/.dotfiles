# terminal-config

Applies the UltraDark Windows Terminal setup from this repo.

> Originally based on [ChrisTitusTech/powershell-profile](https://github.com/ChrisTitusTech/powershell-profile).
> `0xSlyv` was my previous GitHub alias, so the old `0xSlyv/minimal-terminal-config`
> and `0xSlyv/powershell-profile` repos are now part of this one.

## Use

```powershell
.\terminal-config\psprofile.ps1                 # theme + Terminal-Icons
.\terminal-config\psprofile.ps1 -SkipIcons      # theme only
.\terminal-config\psprofile.ps1 -SkipTheme      # Terminal-Icons only
```

Or straight from GitHub (PowerShell 7):

```powershell
irm https://raw.githubusercontent.com/zunlyth/.dotfiles/main/terminal-config/psprofile.ps1 | iex
```

What it does to Windows Terminal's `settings.json` (always backed up to `settings.json.bak-<time>` first):

- adds/updates the `UltraDark` and `UltraDark (Unfocused)` schemes (your other schemes stay)
- takes `profiles.defaults` (CaskaydiaCove Nerd Font Mono, opacity, padding), `actions`, `keybindings` and the other top-level options from [`windows-terminal/settings.json`](../windows-terminal/settings.json)
- keeps the machine's own `profiles.list` and `defaultProfile` (their GUIDs differ per machine)
- if Windows Terminal has no settings yet, copies the repo file as-is

## What moved

The old script rewrote your PowerShell profile (`profile.ps1`) and applied PSReadLine settings for
one session only. Those features now live permanently in
[`powershell/Microsoft.PowerShell_profile.ps1`](../powershell/Microsoft.PowerShell_profile.ps1)
(installed by `install.ps1`): PSReadLine predictions and colors, Terminal-Icons, telemetry opt-out,
`ll` / `la` / `uptime`. `grep`, `head`, `tail`, `which` and `df` are not redefined because Git for
Windows already provides the real ones.

## Font

**CaskaydiaCove Nerd Font Mono** - get `CascadiaCode.zip` from the
[Nerd Fonts releases](https://github.com/ryanoasis/nerd-fonts/releases) and install it for your user.
