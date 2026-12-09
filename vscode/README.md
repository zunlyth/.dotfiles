# vscode

Files here describe your VS Code setup without needing to sign in to anything.

| File | What it is |
|---|---|
| `settings.json`, `keybindings.json`, `snippets/`, `extensions.txt` | The plain, readable data. Edit and review these. |
| `vscode-profile.code-profile` | The same data in VS Code's profile format, for *Profiles: Import Profile*. |
| `export-profile.py` | Regenerates all of the above from your live VS Code (`python vscode/export-profile.py`). |

**Why the `.code-profile` is full of backslashes:** it is not meant to be read. VS Code stores your
`settings.json` as a string inside JSON, inside another string inside JSON, and every layer re-escapes
each quote and backslash. The plain files next to it are the readable version of the same data.

The export leaves out UI/cache state (`globalState`), settings with absolute paths of this machine, and
anything that looks like a secret.
