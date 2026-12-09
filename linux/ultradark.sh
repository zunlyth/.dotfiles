# UltraDark palette for terminals that have no themed config of their own.
# Source it from ~/.bashrc / ~/.zshrc (bootstrap.sh does this). It uses the xterm
# OSC escape sequences, which most terminals honour (GNOME Terminal, Konsole,
# xterm, kitty, alacritty, foot, ...).
#
# It does nothing where the look is already handled elsewhere:
#   - Windows Terminal (WSL)  -> scheme comes from windows-terminal/settings.json
#   - Ghostty                 -> theme comes from linux/ghostty/config
#   - the raw Linux console and non-interactive shells
#
# Palette = the "Ultradark" scheme in windows-terminal/settings.json.

_ultradark() {
  [ -t 1 ] || return 0
  [ -n "${WT_SESSION:-}" ] && return 0
  [ "${TERM_PROGRAM:-}" = "ghostty" ] && return 0
  case "${TERM:-}" in linux|dumb|"") return 0 ;; esac

  local i=0 c
  for c in 000000 F07178 C3E69B FFD47B 83A8FF C992EA 89DFFB CCCCCC \
           333333 F6A9AE DBF1BA FFE6A6 B4CCFF DDC0F2 B8F4FF FFFFFF; do
    printf '\033]4;%d;#%s\033\\' "$i" "$c"
    i=$((i + 1))
  done
  printf '\033]10;#FFFFFF\033\\'   # foreground
  printf '\033]11;#000000\033\\'   # background
  printf '\033]12;#FFFFFF\033\\'   # cursor
}
_ultradark
unset -f _ultradark
