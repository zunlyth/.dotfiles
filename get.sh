#!/usr/bin/env bash
# One-line entry point for a Linux/macOS machine with NOTHING installed (no git, mise or Python).
# Needs only curl (or a copy of the repo) and tar.
#
#   curl -fsSL https://raw.githubusercontent.com/zunlyth/.dotfiles/main/get.sh | bash
#
# With arguments for setup.py:
#
#   curl -fsSL https://raw.githubusercontent.com/zunlyth/.dotfiles/main/get.sh | bash -s -- custom
#   curl -fsSL https://raw.githubusercontent.com/zunlyth/.dotfiles/main/get.sh | bash -s -- list --json
#
# What it does:
#   1. downloads this repo as a tarball (no git needed) to ~/code/dotfiles
#   2. installs mise with the official installer (https://mise.run) if it is missing
#   3. runs setup.sh, which uses mise's Python 3.12 (mise downloads it on first use)
# With no arguments it runs `default`: it shows a plan and asks before changing anything.
#
# Optional environment variables:
#   DOTFILES_DEST    where to put the repo   (default ~/code/dotfiles)
#   DOTFILES_BRANCH  branch to download      (default main)
#   DOTFILES_LOCAL   copy from this folder instead of downloading (offline)
set -euo pipefail

DEST="${DOTFILES_DEST:-$HOME/code/dotfiles}"
BRANCH="${DOTFILES_BRANCH:-main}"
[ "$#" -gt 0 ] || set -- default

if [ -f "$DEST/setup.py" ]; then
  echo "Using existing dotfiles at $DEST"
else
  echo "Getting dotfiles into $DEST ..."
  mkdir -p "$DEST"
  if [ -n "${DOTFILES_LOCAL:-}" ]; then
    (cd "$DOTFILES_LOCAL" && tar --exclude=.git --exclude=__pycache__ -cf - .) | tar -xf - -C "$DEST"
  else
    curl -fsSL "https://github.com/zunlyth/.dotfiles/archive/refs/heads/$BRANCH.tar.gz" \
      | tar -xzf - -C "$DEST" --strip-components=1
  fi
fi

export PATH="$HOME/.local/bin:$PATH"
if ! command -v mise >/dev/null 2>&1; then
  echo "Installing mise ..."
  curl -fsSL https://mise.run | sh
fi

export MISE_YES=1
rc=0
bash "$DEST/setup.sh" "$@" || rc=$?
if [ "$rc" -ne 0 ] && [ "$rc" -ne 3 ]; then echo "setup.py exited with code $rc" >&2; fi

echo
echo "Next (links shell/git/mise configs into place, backing up anything it replaces):"
echo "  cd $DEST && ./bootstrap/bootstrap.sh --dry-run"
