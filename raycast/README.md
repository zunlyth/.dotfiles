# raycast

Raycast's configuration - hotkeys, quicklinks, snippets, aliases, extensions - is what this folder is about.
Installing Raycast itself is optional and lives in `packages.toml` (`--packages raycast`).

## Why there is no config file here (yet)

Raycast keeps its settings in internal databases (`%LOCALAPPDATA%\Raycast`), not in a text file, so they cannot be
written or diffed like a dotfile. The only supported way to move them is Raycast's own **Export Settings & Data**,
which produces an encrypted `.rayconfig`, and **Import Settings & Data** on the new machine (you choose the
categories). A file exported on macOS imports on Windows and back. Windows can also back up on a schedule
(*Settings -> Scheduled Backup Location*).

> Sources: [Exporting settings & data (Windows)](https://manual.raycast.com/windows/exporting-settings-data),
> [Import & Export](https://manual.raycast.com/import-export).

## Safety: `.rayconfig` files are blocked from commits

The file is encrypted, but it holds personal data (snippets, quicklinks, hotkeys) and this repo is public, so
`scripts/check-privacy.py` (CI and the pre-commit hook) rejects `*.rayconfig`. Keep the export in a private place -
a synced folder through the scheduled backup, or a private repository - or change that rule on purpose.

## Restoring on a new machine

1. Install Raycast: `.\setup.ps1 custom --packages raycast --theme none --fonts none --tools none --yes`.
2. Open Raycast, run **Import Settings & Data**, pick your `.rayconfig` and enter its passphrase
   (*Settings -> Raycast* shows it on the machine that exported it).

## Script commands

Raycast turns every script in a *script directory* into a command (Windows support arrived in v0.49:
*Settings -> Script Commands -> Add Script Directory*). Scripts are plain files, so they can be versioned:
put them in [`script-commands/`](script-commands/) and add that folder as a script directory. Raycast does not
say whether script directories are part of an export, so re-add the folder after importing.

> Source: [Script Commands](https://manual.raycast.com/script-commands).
