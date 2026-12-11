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
set -Eeuo pipefail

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

# Log of this run (a dry run changes nothing, so it gets no log). `tee` keeps the output on screen.
# fds 3/4 keep the real terminal so error messages still appear if `tee` lags behind at exit.
LOGFILE=""
TEE_PID=""
if [ "$DRY" -eq 0 ] && mkdir -p "${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles-logs" 2>/dev/null; then
  LOGFILE="${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles-logs/bootstrap-$STAMP.log"
  exec 3>&1 4>&2
  exec > >(tee -a "$LOGFILE") 2>&1
  TEE_PID=$!
fi
finish_log() {   # give the original terminal back so `tee` sees EOF and flushes, then wait for it
  if [ -n "$TEE_PID" ]; then exec 1>&3 2>&4; wait "$TEE_PID" 2>/dev/null || true; TEE_PID=""; fi
}
# Any command that fails stops the script (set -e): say which one, and where the log is.
on_error() {
  local rc=$1 line=$2 cmd=$3 out=2
  [ -n "$LOGFILE" ] && out=4
  { echo "  FAILED (exit $rc) at line $line: $cmd"
    echo "=== Finished with problems ==="
    [ -n "$LOGFILE" ] && echo "log: $LOGFILE"; } >&$out
  [ -n "$LOGFILE" ] && printf '  FAILED (exit %s) at line %s: %s
' "$rc" "$line" "$cmd" >> "$LOGFILE"
  return 0
}
trap 'on_error $? $LINENO "$BASH_COMMAND"' ERR
trap finish_log EXIT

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
  local begin="# >>> dotfiles: $id >>>" end="# <<< dotfiles: $id <<<" current tmp
  if grep -qF "$begin" "$rc"; then
    # already there: leave it alone when identical, otherwise update it in place (so improvements reach old machines)
    current="$(awk -v b="$begin" -v e="$end" '$0==b{f=1;next} $0==e{f=0} f' "$rc")"
    if [ "$current" = "$line" ]; then say "ok" "$id already in $rc"; return; fi
    if [ "$DRY" -eq 1 ]; then say "would" "update $id in $rc"; return; fi
    tmp="$(mktemp)"
    NEW="$line" awk -v b="$begin" -v e="$end" '$0==b{print; print ENVIRON["NEW"]; skip=1; next} $0==e{skip=0} !skip' "$rc" > "$tmp" && cat "$tmp" > "$rc"
    rm -f "$tmp"; say "updated" "$id in $rc"; return
  fi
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

zsh_setup() {
  # zsh-completions (completion definitions for many more commands), zsh-autosuggestions (grey suggestion from
  # history, accepted with Right arrow or Ctrl+Space) and zsh-syntax-highlighting. Cloned with git; sourced from
  # ~/.zshrc with the highlighter LAST, as it requires. Completion is case-insensitive with an arrow-key menu.
  local base="$HOME/.local/share/zsh/plugins" spec name url
  echo "[ zsh ]"
  if ! command -v zsh >/dev/null 2>&1; then
    say "skipped" "zsh is not installed (install it with: ./setup.sh custom --packages zsh --yes)"; return 0
  fi
  if ! command -v git >/dev/null 2>&1; then
    say "skipped" "zsh plugins are cloned with git, which is not installed"; return 0
  fi
  for spec in "zsh-completions=https://github.com/zsh-users/zsh-completions" \
              "zsh-autosuggestions=https://github.com/zsh-users/zsh-autosuggestions" \
              "zsh-syntax-highlighting=https://github.com/zsh-users/zsh-syntax-highlighting"; do
    name="${spec%%=*}"; url="${spec#*=}"
    if [ -d "$base/$name/.git" ]; then
      say "ok" "$name already cloned"
    elif [ "$DRY" -eq 1 ]; then
      say "would" "git clone --depth 1 $url -> $base/$name"
    else
      mkdir -p "$base"
      if git clone --depth 1 -q "$url" "$base/$name"; then say "cloned" "$name -> $base/$name"
      else say "FAILED" "could not clone $name (network or proxy?); re-run to retry"; return 0; fi
    fi
  done
  local block
  block='# completions (the extra definitions must be on fpath BEFORE compinit), then autosuggestions
# (history first), then syntax highlighting (must stay last)
fpath=("$HOME/.local/share/zsh/plugins/zsh-completions/src" $fpath)
if ! command -v compdef >/dev/null 2>&1; then autoload -Uz compinit && compinit; fi
zstyle ":completion:*" menu select
zstyle ":completion:*" matcher-list "m:{a-zA-Z}={A-Za-z}"
ZSH_AUTOSUGGEST_STRATEGY=(history completion)
[ -r "$HOME/.local/share/zsh/plugins/zsh-autosuggestions/zsh-autosuggestions.zsh" ] && source "$HOME/.local/share/zsh/plugins/zsh-autosuggestions/zsh-autosuggestions.zsh"
bindkey "^ " autosuggest-accept
[ -r "$HOME/.local/share/zsh/plugins/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh" ] && source "$HOME/.local/share/zsh/plugins/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh"'
  add_block "$HOME/.zshrc" "zsh-plugins" "$block"
}

prereqs() {
  # What this script cannot fix by itself: what is missing, what it affects, how to fix it.
  echo "[ prerequisites ]"
  local problems=0
  if command -v curl >/dev/null 2>&1; then say "ok" "curl"; else
    say "MISSING" "curl - needed to install mise"; say "" "fix: install it with your package manager (apt install curl / pacman -S curl)"; problems=$((problems + 1))
  fi
  if command -v mise >/dev/null 2>&1; then say "ok" "mise $(mise --version | awk '{print $1}')"; else
    say "note" "mise is not installed yet; it is installed in the next step (needs curl and internet)"
  fi
  if command -v git >/dev/null 2>&1; then say "ok" "git"; else
    say "note" "git is not installed: the git identity step is skipped until it is"
  fi
  if [ -n "${WSL_DISTRO_NAME:-}" ]; then say "note" "running inside WSL ($WSL_DISTRO_NAME): this changes the WSL home, not Windows"; fi
  return 0
}

echo "=== dotfiles bootstrap ($REPO)"
[ "$DRY" -eq 1 ] && echo "  (dry run - nothing will be changed)"
if [ -n "$LOGFILE" ]; then echo "  log: $LOGFILE"; fi
prereqs

echo "[ mise ]"
export PATH="$HOME/.local/bin:$PATH"
if ! command -v mise >/dev/null 2>&1; then
  if [ "$DRY" -eq 1 ]; then say "would" "install mise via https://mise.run"
  else
    command -v curl >/dev/null 2>&1 || { echo "  FAILED: mise is missing and curl is not installed, so it cannot be downloaded." >&2; echo "  fix: install curl with your package manager, then re-run." >&2; exit 1; }
    curl -fsSL https://mise.run | sh || { echo "  FAILED: the mise installer did not finish (internet or proxy problem?)." >&2; echo "  fix: check your connection, or install mise yourself (https://mise.jdx.dev), then re-run." >&2; exit 1; }
  fi
else
  say "ok" "mise $(mise --version | awk '{print $1}')"
fi

echo "[ configs ]"
link "mise/config.toml" "$HOME/.config/mise/config.toml" "mise config.toml"
# Running mise inside this repo would otherwise stop with "config files are not trusted".
if [ "$DRY" -eq 0 ] && command -v mise >/dev/null 2>&1; then
  mise trust "$REPO/mise/config.toml" >/dev/null 2>&1 || true
  mise trust "$HOME/.config/mise/config.toml" >/dev/null 2>&1 || true
  say "trusted" "mise config (repo and ~/.config/mise)"
fi
git_setup
link "gh/config.yml"    "$HOME/.config/gh/config.yml"    "gh config.yml"
link "starship/starship.toml" "$HOME/.config/starship.toml" "starship.toml"
link "herdr/config.toml"      "$HOME/.config/herdr/config.toml" "herdr config.toml"
# Ghostty only where it is installed (Arch keeps its own copy under .arch/)
if command -v ghostty >/dev/null 2>&1; then
  link "linux/ghostty/config" "$HOME/.config/ghostty/config" "ghostty config"
fi

echo "[ shell ]"
if command -v zsh >/dev/null 2>&1 && [ ! -f "$HOME/.zshrc" ]; then
  if [ "$DRY" -eq 1 ]; then say "would" "create an empty ~/.zshrc (zsh is installed but has none)"; else : > "$HOME/.zshrc"; say "created" "~/.zshrc"; fi
fi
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

zsh_setup

if [ "$INSTALL" -eq 1 ]; then
  echo "[ tools ]"
  if [ "$DRY" -eq 1 ]; then say "would" "mise install"; else
    command -v mise >/dev/null 2>&1 || { echo "  FAILED: mise is not on PATH yet, so tools cannot be installed." >&2; echo "  fix: open a new shell (or: export PATH=\"\$HOME/.local/bin:\$PATH\") and re-run with --install." >&2; exit 1; }
    mise install || { echo "  FAILED: mise could not install some tools (see the messages above)." >&2; echo "  fix: fix the cause, then re-run with --install; installed tools are skipped." >&2; exit 1; }
  fi
fi

echo "=== Finished. Open a new shell; try \`dev\` (jumps to /opt on Linux). ==="
if [ -n "$LOGFILE" ]; then echo "log: $LOGFILE"; fi
