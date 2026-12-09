# themes

One place for the colours and fonts used on every system.

```
themes/
  ultradark/colors.toml   # Windows Terminal, Ghostty, herdr (default look)
  softblue/colors.toml    # the Arch desktop look (Hyprland, Waybar, Wofi, Hyprlock)
  tokyonight/colors.toml  # Tokyo Night palette (the VS Code theme in use), MIT, credit inside
  rosepine/colors.toml    # Rose Pine, for every app (matches the prompt in starship/starship.toml)
  fonts.toml              # known Nerd Fonts, their exact family names and where they are used
  render.py               # colors.toml -> Windows Terminal scheme / Ghostty theme / herdr block
```

Each `colors.toml` is a flat list of named colours (`background`, `foreground`, `accent`,
`selection_background`, `color0`..`color15`, ...), so one file describes a theme for every app.

```bash
python themes/render.py softblue ghostty   # print a Ghostty theme file
python themes/render.py softblue wt        # print a Windows Terminal scheme
python themes/render.py softblue herdr     # print herdr's [theme.custom] block
python themes/render.py softblue vscode    # VS Code colour theme (JSON)
python themes/render.py softblue hyprland  # also: hyprlock, css (waybar), wofi, osc (shell palette), starship (prompt palette)
python themes/render.py --check            # UltraDark must equal what the repo already uses
```

`render.py` only prints. To actually install a theme, fonts or tools, use the installer in the
repo root: `setup.py` (`default` / `custom` modes, see `AGENTS.md`), which calls these renderers
and writes each app's file, backing up anything it replaces.

## Where each theme is in use today

| App | UltraDark | SoftBlue |
|---|---|---|
| Windows Terminal | `windows-terminal/settings.json` | not applied |
| Ghostty | built-in `UltraDark` theme (`linux/ghostty/config`, `.arch/ghostty/config`) | not applied |
| herdr | `herdr/config.toml` (`theme = "terminal"` + custom colours) | not applied |
| Hyprland, Waybar, Wofi, Hyprlock | - | hard-coded in `.arch/` (these are the source of the colours) |

## VS Code themes

`python themes/render.py <theme> vscode` builds a full colour theme from a theme's palette:
379 workbench colours (editor, tabs, side/activity/status bars, terminal, lists, inputs, git, diff,
peek view, notifications, ...) and 36 syntax rules plus semantic tokens. It is modelled on how
[Tokyo Night](https://github.com/tokyo-night/tokyo-night-vscode-theme) is built: a handful of base
colours (background, a darker "chrome", a raised surface, muted, accent, selection) reused across
hundreds of keys. Optional keys in `colors.toml` fine-tune it: `chrome`, `surface`, `muted`,
`comment`, `string`, `orange`, `teal`, `accent_strong`. Muted/comment/line-number colours are nudged
to stay readable when a palette is too dim. For Tokyo Night itself it covers ~83% of the real
theme's colour keys with the same surfaces; it is an approximation, not a copy. Install one with
`setup.py custom --theme <id> --apps vscode`, then pick it in *Preferences: Color Theme*.

## Notes

- **SoftBlue** values in the first block of its file are copied from the `.arch/` configs. The
  16 terminal slots (`color0`..`color15`) are not defined there; they are Tokyo Night values,
  the family your old Wofi/Hyprlock colours came from.
- **Fonts:** see `fonts.toml`. The family name must match exactly what the config says, e.g.
  `CaskaydiaCove` (not "Caskadya") and `CaskaydiaMono Nerd Font Propo` for Waybar.
