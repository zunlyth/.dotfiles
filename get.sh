#!/usr/bin/env bash
# One-line entry point for a Linux/macOS machine with NOTHING installed (no git, mise or Python).
# Needs only curl (or a copy of the repo) and tar.
#
#   curl -fsSL https://raw.githubusercontent.com/zunlyth/.dotfiles/main/get.sh | bash
#
# With arguments for setup.py:
#
#   curl -fsSL https://raw.githubusercontent.com/zunlyth/.dotfiles/main/get.sh | bash -s -- custom
#   curl -fsSL https://raw.githubusercontent.com/zunlyth/.dotfiles/main/get.sh | bash -s -- doctor
#
# What it does, step by step (each step says what it is doing and, if it fails, why and how to fix it):
#   1. downloads this repo as a tarball (no git needed) to ~/code/dotfiles
#   2. installs mise with the official installer (https://mise.run) if it is missing
#   3. makes sure Python 3.12 is available through mise (mise downloads it on first use)
#   4. runs setup.sh -> setup.py (with no arguments: `default`, which shows a plan and asks first)
# A log of the run is written to ~/.local/state/dotfiles-logs/get-<time>.log.
#
# Optional environment variables:
#   DOTFILES_DEST    where to put the repo             (default ~/code/dotfiles)
#   DOTFILES_REF     branch, tag or commit to download (default main; pin a tag for a reproducible install)
#   DOTFILES_LOCAL   copy from this folder instead of downloading (offline)
set -uo pipefail

DEST="${DOTFILES_DEST:-$HOME/code/dotfiles}"
REF="${DOTFILES_REF:-${DOTFILES_BRANCH:-main}}"
[ "$#" -gt 0 ] || set -- default

START="$(date +%s)"
LOGDIR="${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles-logs"
LOG=""
if mkdir -p "$LOGDIR" 2>/dev/null; then LOG="$LOGDIR/get-$(date +%Y%m%d-%H%M%S).log"; fi
PROBLEMS=0

log()  { if [ -n "$LOG" ]; then printf '%s [%s] %s\n' "$(date +%Y-%m-%dT%H:%M:%S)" "$1" "$2" >> "$LOG" 2>/dev/null; fi; return 0; }
step() { printf '[%s/4] %s\n' "$1" "$2"; log INFO "$2"; }
ok()   { printf '      ok: %s\n' "$1"; log INFO "ok: $1"; }

finish() {
  local secs=$(( $(date +%s) - START ))
  echo
  if [ "$PROBLEMS" -gt 0 ]; then echo "=== Finished in ${secs}s with problems ==="; else echo "=== Finished in ${secs}s: all steps ok ==="; fi
  if [ -n "$LOG" ]; then echo "log: $LOG"; fi
  if [ "$PROBLEMS" -eq 0 ] && [ -f "$DEST/bootstrap/bootstrap.sh" ]; then
    echo
    echo "Next (links shell/git/mise configs into place, backing up anything it replaces; asks for your git name and email):"
    echo "  cd $DEST && ./bootstrap/bootstrap.sh --dry-run"
  fi
  [ "$PROBLEMS" -eq 0 ]; exit
}

fail() {  # fail <what> <why> <fix>
  PROBLEMS=$((PROBLEMS + 1))
  printf '      FAILED: %s\n      why:    %s\n      fix:    %s\n' "$1" "$2" "$3"
  log ERROR "$1 | $2 | fix: $3"
  finish
}

last_line() { printf '%s' "$1" | grep -v '^[[:space:]]*$' | tail -n 1; }

log INFO "get.sh | bash ${BASH_VERSION} | $(uname -sm) | dest=$DEST | ref=$REF | args=$*"

# --- 1. the repo (no git required) ---------------------------------------------
step 1 "Getting the dotfiles (no git needed)"
if [ -f "$DEST/setup.py" ]; then
  ok "using the existing copy at $DEST (delete that folder to download a fresh one)"
else
  command -v tar >/dev/null 2>&1 || fail "tar is not installed" "it is needed to unpack the download" "install it with your package manager (apt install tar / pacman -S tar)"
  mkdir -p "$DEST" || fail "cannot create $DEST" "mkdir failed (permissions?)" "choose another place with DOTFILES_DEST=<folder>"
  if [ -n "${DOTFILES_LOCAL:-}" ]; then
    [ -d "$DOTFILES_LOCAL" ] || fail "the local folder does not exist" "$DOTFILES_LOCAL" "check DOTFILES_LOCAL, or unset it to download from GitHub"
    (cd "$DOTFILES_LOCAL" && tar --exclude=.git --exclude=__pycache__ -cf - .) | tar -xf - -C "$DEST" \
      || fail "could not copy the local folder" "tar failed while copying $DOTFILES_LOCAL" "check the folder and its permissions"
    ok "copied from $DOTFILES_LOCAL"
  else
    command -v curl >/dev/null 2>&1 || fail "curl is not installed" "it is needed to download the dotfiles" "install it with your package manager (apt install curl / pacman -S curl)"
    URL="https://github.com/zunlyth/.dotfiles/archive/$REF.tar.gz"
    log INFO "downloading $URL"
    ERRFILE="$(mktemp)"; TARBALL="$(mktemp)"
    if ! curl -fsSL "$URL" -o "$TARBALL" 2>"$ERRFILE"; then
      fail "could not download the dotfiles from GitHub" "$(last_line "$(cat "$ERRFILE")")" \
           "check your internet connection, proxy or VPN; or copy the repo yourself and set DOTFILES_LOCAL (also check that '$REF' exists)"
    fi
    if ! tar -xzf "$TARBALL" -C "$DEST" --strip-components=1 2>"$ERRFILE"; then
      fail "the download could not be unpacked" "$(last_line "$(cat "$ERRFILE")")" "re-run to download it again; delete $DEST first if it is half-filled"
    fi
    rm -f "$ERRFILE" "$TARBALL"
    ok "downloaded to $DEST"
  fi
  [ -f "$DEST/setup.py" ] || fail "the downloaded copy looks incomplete" "setup.py is missing in $DEST" "delete that folder and re-run"
fi

# --- 2. mise ---------------------------------------------------------------------
step 2 "Checking mise (the tool manager that also provides Python)"
export PATH="$HOME/.local/bin:$PATH"
if ! command -v mise >/dev/null 2>&1; then
  echo "      mise is not installed: installing it now (official installer, https://mise.run)"
  command -v curl >/dev/null 2>&1 || fail "curl is not installed" "it is needed to install mise" "install it with your package manager, then re-run"
  OUT="$(curl -fsSL https://mise.run 2>&1 | sh 2>&1)"
  RC=$?
  log INFO "mise installer exit $RC: $OUT"
  [ "$RC" -eq 0 ] || fail "mise could not be installed" "$(last_line "$OUT")" "check your internet connection, or install mise yourself (https://mise.jdx.dev), then re-run"
fi
command -v mise >/dev/null 2>&1 || fail "mise is still not found" "expected it in $HOME/.local/bin" "open a new terminal (so PATH updates) and re-run"
ok "$(mise --version 2>&1 | tail -n 1)"

# --- 3. Python through mise -----------------------------------------------------------
step 3 "Making sure Python 3.12 is available through mise (downloaded once, about 30 MB)"
export MISE_YES=1
OUT="$(mise exec python@3.12 -- python --version 2>&1)"
RC=$?
log INFO "mise exec python@3.12 -> exit $RC: $OUT"
[ "$RC" -eq 0 ] || fail "Python could not be set up through mise" "$(last_line "$OUT")" "check your internet connection, then run: mise exec python@3.12 -- python --version"
ok "$(last_line "$OUT")"

# --- 4. setup.py ------------------------------------------------------------------------
step 4 "Running setup: $*"
# Under `curl ... | bash` stdin is the download, not the keyboard, so setup.py would never ask "Apply this plan?".
# Give it the terminal back when there is one.
if [ ! -t 0 ] && ( : </dev/tty ) 2>/dev/null; then
  bash "$DEST/setup.sh" "$@" </dev/tty
else
  bash "$DEST/setup.sh" "$@"
fi
RC=$?
log INFO "setup.sh exit code $RC"
if [ "$RC" -eq 3 ]; then
  echo "      nothing was applied (the plan was not confirmed). Re-run and answer y, or add --yes."
elif [ "$RC" -ne 0 ]; then
  PROBLEMS=$((PROBLEMS + 1))
  echo "      setup reported problems (exit code $RC): see the summary and log path above"
fi
finish
