#!/usr/bin/env bash
# Launcher for setup.py (themes, fonts and tools) - see AGENTS.md.
# Uses mise's Python when available, else python3. All arguments go to setup.py.
#
#   ./setup.sh list
#   ./setup.sh default
#   ./setup.sh custom --theme softblue --fonts jetbrains-mono --apps herdr --yes
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PATH="$HOME/.local/bin:$PATH"

if command -v mise >/dev/null 2>&1; then
  export MISE_YES=1   # let mise fetch Python without asking
  exec mise exec python@3.12 -- python "$HERE/setup.py" "$@"
fi
for py in python3 python; do
  if command -v "$py" >/dev/null 2>&1; then exec "$py" "$HERE/setup.py" "$@"; fi
done
echo "Python 3.11+ not found. Run ./bootstrap/bootstrap.sh --install first." >&2
exit 2
