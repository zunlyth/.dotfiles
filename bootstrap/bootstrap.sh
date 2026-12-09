#!/usr/bin/env bash
# Apply this dotfiles repo on Linux / WSL (the Windows counterpart is install.ps1).
#
#   ./bootstrap/bootstrap.sh --dry-run    show what would change
#   ./bootstrap/bootstrap.sh              link configs, activate mise in bash/zsh
#   ./bootstrap/bootstrap.sh --install    ...and run `mise install` afterwards
#   --git-name N --git-email E            git identity for this machine (asked if missing)
#
# Idempotent. Configs are SYMLINKED to this repo, so editing the live file edits
# the repo (no copy drift). Anything replaced is backed up to
# ~/.local/state/dotfiles-backups/<timestamp>/. Never touches credentials.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DRY=0
INSTALL=0
GIT_NAME=""
GIT_EMAIL=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --dry-run) DRY=1 ;;
    --install) INSTALL=1 ;;
    --git-name)  GIT_NAME="${2:?--git-name needs a value}"; shift ;;
    --git-email) GIT_EMAIL="${2:?--git-email needs a value}"; shift ;;
    -h|--help) sed -n '2,12p' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
  shift
done

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles-backups/$STAMP"

say() { printf '  %-10s %s\n' "$1" "$2"; }
run() { if [ "$DRY" -eq 1 ]; then say "would" "$*"; else "$@"; fi; }

link() { # link <repo-relative source> <target> <label>
  local src="$REPO/$1" dst="$2" label="$3"
  if [ ! -e "$src" ]; then say "missing" "$label ($src)"; return; fi
  if [ -L "$dst" ] && [ "$(readlink -f "$dst")" = "$(readlink -f "$src")" ]; then
    say "ok" "$label already linked"; return
  fi
  run mkdir -p "$(dirname "$dst")"
  if [ -e "$dst" ] || [ -L "$dst" ]; then
    run mkdir -p "$BACKUP"
    run mv "$dst" "$BACKUP/$(basename "$dst").bak"
    say "backup" "$label -> $BACKUP"
  fi
  run ln -s "$src" "$dst"
  say "linked" "$label -> $dst"
}

add_block() { # add_block <rc file> <marker id> <line>  (idempotent, marker-delimited)
  local rc="$1" id="$2" line="$3"
  [ -f "$rc" ] || return 0
  if grep -qF ">>> dotfiles: $id >>>" "$rc"; then say "ok" "$id already in $rc"; return; fi
  if [ "$DRY" -eq 1 ]; then say "would" "add $id to $rc"; return; fi
  { printf '\n# >>> dotfiles: %s >>>\n%s\n# <<< dotfiles: %s <<<\n' "$id" "$line" "$id"; } >> "$rc"
  say "added" "$id -> $rc"
}

git_setup() {
  # ~/.gitconfig stays a real, local file (credentials, identity). It only gets an
  # [include] of the shared settings in this repo; name/email are asked for here and
  # never written into the repo.
  local cfg="$HOME/.gitconfig" shared="$REPO/git/.gitconfig" name email
  if [ ! -e "$shared" ]; then say "missing" "git/.gitconfig"; return; fi
  # an older bootstrap symlinked ~/.gitconfig into the repo: `git config --global` would
  # then write the identity INTO the repo. Replace it with a real file.
  if [ -L "$cfg" ] && [ "$(readlink -f "$cfg")" = "$(readlink -f "$shared")" ]; then
    run mkdir -p "$BACKUP"
    run mv "$cfg" "$BACKUP/.gitconfig.symlink.bak"
    say "backup" "old ~/.gitconfig symlink -> $BACKUP"
  fi
  if grep -qF "path = $shared" "$cfg" 2>/dev/null; then
    say "ok" "git include already present"
  elif [ "$DRY" -eq 1 ]; then
    say "would" "include shared git settings in $cfg"
  else
    if [ -f "$cfg" ]; then mkdir -p "$BACKUP"; cp "$cfg" "$BACKUP/.gitconfig.bak"; fi
    printf '[include]
	path = %s
' "$shared" >> "$cfg"
    say "added" "shared git settings -> $cfg"
  fi
  if ! command -v git >/dev/null 2>&1; then
    say "skipped" "git identity (git not installed yet; run bootstrap again afterwards)"; return
  fi
  name="$(git config --file "$cfg" --get user.name 2>/dev/null || true)"
  email="$(git config --file "$cfg" --get user.email 2>/dev/null || true)"
  if [ -n "$name" ] && [ -n "$email" ]; then say "ok" "git identity already set"; return; fi
  if [ -z "$name" ]  && [ -z "$GIT_NAME" ]  && [ -t 0 ] && [ "$DRY" -eq 0 ]; then read -r -p "  Git name for this machine (blank to skip): " GIT_NAME || true; fi
  if [ -z "$email" ] && [ -z "$GIT_EMAIL" ] && [ -t 0 ] && [ "$DRY" -eq 0 ]; then read -r -p "  Git email for this machine (blank to skip): " GIT_EMAIL || true; fi
  [ -z "$name" ]  && name="$GIT_NAME"
  [ -z "$email" ] && email="$GIT_EMAIL"
  if [ "$DRY" -eq 1 ]; then say "would" "ask for / set git identity in $cfg (local only)"; return; fi
  [ -n "$name" ]  && git config --file "$cfg" user.name "$name"
  [ -n "$email" ] && git config --file "$cfg" user.email "$email"
  if [ -n "$name" ] && [ -n "$email" ]; then say "set" "git identity in $cfg (local only)"
  else echo "  warning: git identity incomplete. Run: git config --global user.name \"Your Name\"; git config --global user.email you@example.com" >&2; fi
}

echo "=== dotfiles bootstrap ($REPO)"
[ "$DRY" -eq 1 ] && echo "  (dry run - nothing will be changed)"

echo "[ mise ]"
export PATH="$HOME/.local/bin:$PATH"
if ! command -v mise >/dev/null 2>&1; then
  if [ "$DRY" -eq 1 ]; then say "would" "install mise via https://mise.run"
  else curl -fsSL https://mise.run | sh; fi
else
  say "ok" "mise $(mise --version | awk '{print $1}')"
fi

echo "[ configs ]"
link "mise/config.toml" "$HOME/.config/mise/config.toml" "mise config.toml"
git_setup
link "gh/config.yml"    "$HOME/.config/gh/config.yml"    "gh config.yml"
link "starship/starship.toml" "$HOME/.config/starship.toml" "starship.toml"
link "herdr/config.toml"      "$HOME/.config/herdr/config.toml" "herdr config.toml"
# Ghostty only where it is installed (Arch keeps its own copy under .arch/)
if command -v ghostty >/dev/null 2>&1; then
  link "linux/ghostty/config" "$HOME/.config/ghostty/config" "ghostty config"
fi

echo "[ shell ]"
# mise tool paths must be on PATH even for non-interactive shells
add_block "$HOME/.bashrc" "mise-path" 'export PATH="$HOME/.local/bin:$PATH"'
add_block "$HOME/.bashrc" "mise"      'eval "$(mise activate bash)"'
add_block "$HOME/.zshrc"  "mise-path" 'export PATH="$HOME/.local/bin:$PATH"'
add_block "$HOME/.zshrc"  "mise"      'eval "$(mise activate zsh)"'
# UltraDark palette for terminals without their own themed config (no-op in
# Windows Terminal and Ghostty, see linux/ultradark.sh)
# setup.py writes ~/.config/dotfiles/theme.sh for the chosen theme; fall back to UltraDark
THEME_LINE="if [ -r \"\$HOME/.config/dotfiles/theme.sh\" ]; then . \"\$HOME/.config/dotfiles/theme.sh\"; elif [ -r \"$REPO/linux/ultradark.sh\" ]; then . \"$REPO/linux/ultradark.sh\"; fi"
add_block "$HOME/.bashrc" "ultradark"  "$THEME_LINE"
add_block "$HOME/.zshrc"  "ultradark"  "$THEME_LINE"
# prompt + smarter cd; both come from mise (Linux/macOS tools), so guard on presence
add_block "$HOME/.bashrc" "prompt"     'command -v starship >/dev/null && eval "$(starship init bash)"; command -v zoxide >/dev/null && eval "$(zoxide init bash)"'
add_block "$HOME/.zshrc"  "prompt"     'command -v starship >/dev/null && eval "$(starship init zsh)"; command -v zoxide >/dev/null && eval "$(zoxide init zsh)"'

if [ "$INSTALL" -eq 1 ]; then
  echo "[ tools ]"
  if [ "$DRY" -eq 1 ]; then say "would" "mise install"; else mise install; fi
fi

echo "=== done. Open a new shell; try \`dev\` (jumps to /opt on Linux). ==="
