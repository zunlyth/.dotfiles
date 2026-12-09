# raycast

What this repo does for Raycast, and what it deliberately does not.

## Installed for you

`setup.ps1 default` installs Raycast on Windows (`winget`) and macOS (`brew`) through `packages.toml`.
It is detected correctly even when it came from the Microsoft Store.

```powershell
.\setup.ps1 custom --packages raycast --theme none --fonts none --tools none --yes
```

## Your settings (hotkeys, quicklinks, snippets, aliases, extensions)

Raycast keeps these in its own database; they cannot be written as a config file. The official way to
move them is **Export Settings & Data** -> an encrypted `.rayconfig` file, and **Import Settings & Data**
on the new machine (you pick the categories). A file exported on macOS can be imported on Windows and
back. Windows can also back up on a schedule: *Settings -> Scheduled Backup Location*.

> Sources: [Exporting settings & data (Windows)](https://manual.raycast.com/windows/exporting-settings-data),
> [Import & Export](https://manual.raycast.com/import-export).

**The `.rayconfig` is not stored in this repo.** It is encrypted, but it contains personal data
(snippets, quicklinks, hotkeys) and this repo is public. Keep it in a private place: a synced folder via
the scheduled backup, or a private repository.

## Script commands

Raycast turns every script in a *script directory* into a command (Windows support arrived in v0.49:
*Settings -> Script Commands -> Add Script Directory*). Scripts are plain files, so they can be versioned.
Put yours in [`script-commands/`](script-commands/) and add that folder as a script directory. Raycast
does not say whether script directories are part of an export, so re-add the folder after importing.

> Source: [Script Commands](https://manual.raycast.com/script-commands).

## Hotkeys that launch apps

The launch hotkeys you set in Raycast are part of the export, not of this repo. The Arch desktop keeps its
own app-launch keys in `.arch/hypr/hyprland.conf` (Super+B browser, Super+C code, ...). If you want the two
to match, mirror them by hand in Raycast.
